import AppKit
import SpriteKit
import simd

/// A meadow in pixel art: a sky, lighter towards the horizon, with big
/// clouds drifting across it, a row of rounded leafy trees and a lawn at
/// their foot. The leaves sway in a breeze.
///
/// It follows the Mac's clock: a `SunClock` says where the sun stands and a
/// `MeadowPalette` gives the colours for it (dawn, day, dusk, night). They
/// are worked out again only every `Tuning.paletteInterval` and written only
/// when they change: the sky's and clouds' colours, and how the rest of the
/// scene is greyed and tinted. The sun by day and the moon by night
/// (`MeadowOrb`) cross the sky on the same cadence, and stars come out as it
/// darkens.
///
/// Everything is one full-screen sprite with a fragment shader. The sky is
/// worked out in the shader from a few colours, so another palette can drive
/// it later; the clouds (`MeadowClouds`), the still ground and trunks and the
/// tree crowns (`MeadowBackdrop`) are textures drawn once at one texel per art
/// pixel. The shader layers them: sky, far clouds, near clouds, the still
/// layer, then the crowns shifted by whole art pixels to sway. Clouds drift by
/// whole art pixels too and loop on `u_t`, so the CPU only passes the time.
///
/// Over the lawn stand tufts of grass (`MeadowGrass`), leaning in the wind
/// (`MeadowWind`, which the theme owns) and brushed aside by a moving mouse,
/// and leaves fall from the crowns on the wind (`MeadowLeaves`). At night
/// fireflies drift low over the lawn (`Fireflies`, `Fireflies.Look.meadow`),
/// coming out at dusk on the palette's cadence; by day they are hidden and
/// not updated.
final class MeadowTheme: Theme {
    let backgroundColor = NSColor(calibratedRed: 0.54, green: 0.80, blue: 0.92, alpha: 1)

    enum Tuning {
        /// Side of one art pixel, in points. Must match the shader.
        static let pixel: CGFloat = 4
        /// `u_t` wraps after this many seconds: the near clouds drift across
        /// their texture twice and the far ones once, and the sway's
        /// frequencies are multiples of 2π over it, so all of it loops.
        static let period: Double = 1800
        /// Seconds of the clock between two looks at the sun. The light
        /// changes slowly enough that nothing is seen to jump.
        static let paletteInterval: Double = 30
        /// The shortest wait between two looks, in real seconds, when
        /// `SWAY_TIME_SPEED` runs the clock faster.
        static let shortestPaletteInterval: Double = 0.25
        /// A palette change smaller than this (in a channel, 0…1) is not written.
        static let paletteThreshold: Float = 0.5 / 255
    }

    /// Where the sun is; set its coordinate for the real sun there.
    var clock = SunClock()
    private(set) var palette = MeadowPalette.day
    /// Scene time of the next look at the sun; nil before the first.
    private var nextPaletteCheck: CGFloat?

    private let timeUniform = SKUniform(name: "u_t", float: 0)
    private let skyTopUniform = SKUniform(name: "u_sky_top", vectorFloat3: .zero)
    private let skyHorizonUniform = SKUniform(name: "u_sky_horizon", vectorFloat3: .zero)
    private let cloudShadeUniform = SKUniform(name: "u_cloud_shade", vectorFloat3: .zero)
    private let cloudLightUniform = SKUniform(name: "u_cloud_light", vectorFloat3: .zero)
    private let cloudHighlightUniform = SKUniform(name: "u_cloud_highlight", vectorFloat3: .zero)
    private let tintUniform = SKUniform(name: "u_tint", vectorFloat3: .one)
    private let glowUniform = SKUniform(name: "u_glow", vectorFloat4: .zero)
    private let starsUniform = SKUniform(name: "u_stars", float: 0)
    private let desaturationUniform = SKUniform(name: "u_desaturation", float: 0)
    private let orbUniform = SKUniform(name: "u_orb", vectorFloat4: .zero)
    private let orbPhaseUniform = SKUniform(name: "u_orb_phase", vectorFloat2: .zero)
    private let orbColorUniform = SKUniform(name: "u_orb_color", vectorFloat3: .zero)
    private let orbHaloUniform = SKUniform(name: "u_orb_halo", vectorFloat4: .zero)
    /// The sun or the moon, as last written; nil before the first.
    private var orb: MeadowOrb?
    /// The backdrop's grid, in art pixels.
    private var columns = 0
    private var rows = 0
    /// What bends the grass; its strength turns a calm day into a storm.
    var wind = MeadowWind()
    private let grass = MeadowGrass()
    private let leaves = MeadowLeaves()
    private let fireflies = Fireflies(look: .meadow)
    private var obstacles: [CGRect] = []

    func build(in scene: SKScene) {
        let size = scene.size
        columns = Int((size.width / Tuning.pixel).rounded(.up))
        rows = Int((size.height / Tuning.pixel).rounded(.up))
        let backdrop = MeadowBackdrop(width: columns, height: rows)
        let clouds = MeadowClouds(columns: columns, rows: rows)

        let meadow = SKSpriteNode(texture: backdrop.background.texture())
        meadow.size = size
        meadow.anchorPoint = .zero
        meadow.position = .zero
        meadow.zPosition = -1
        meadow.shader = SKShader(
            source: Self.shaderSource,
            uniforms: [
                SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height))),
                SKUniform(name: "u_grid", vectorFloat2: vector_float2(Float(columns), Float(rows))),
                SKUniform(name: "u_foliage", texture: backdrop.foliage.texture()),
                SKUniform(name: "u_clouds_near", texture: clouds.near.texture()),
                SKUniform(name: "u_clouds_far", texture: clouds.far.texture()),
                SKUniform(name: "u_cloud_width", float: Float(clouds.width)),
                skyTopUniform, skyHorizonUniform,
                cloudShadeUniform, cloudLightUniform, cloudHighlightUniform,
                tintUniform, glowUniform, starsUniform, desaturationUniform,
                orbUniform, orbPhaseUniform, orbColorUniform, orbHaloUniform,
                timeUniform,
            ]
        )
        scene.addChild(meadow)

        let lawnTop = MeadowBackdrop.groundRow(height: rows)
        grass.build(in: scene, size: size, pixel: Tuning.pixel, lawnTop: lawnTop, zPosition: 0)
        leaves.build(in: scene, size: size, pixel: Tuning.pixel, canopy: backdrop.canopy,
                     lawnTop: lawnTop, zPosition: 0)
        // Over the grass and the leaves, which reach up to half a step.
        fireflies.build(in: scene, size: size, fireflies: Fireflies.textures(), moths: [],
                        pixel: Tuning.pixel, zPosition: 1)
        orb = nil
        lookAtTheSky(writingAll: true)
        nextPaletteCheck = nil
    }

    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        // Wrapping keeps the shader's float precise for days; the drift and
        // the sway both loop over the period.
        timeUniform.floatValue = Float(Double(time).truncatingRemainder(dividingBy: Tuning.period))
        followTheSun(time: time)
        if obstacles != self.obstacles {
            self.obstacles = obstacles
            grass.layOut(obstacles)
            fireflies.layOut(obstacles)
        }
        wind.advance(dt: dt)
        // Leaves only drift: they never ask for the full frame rate.
        _ = leaves.update(dt: dt, mouse: mouse, wind: wind)
        let fleeing = fireflies.update(dt: dt, time: time, mouse: mouse)
        let bending = grass.update(dt: dt, time: time, mouse: mouse, wind: wind)
        return bending || fleeing
    }

    // MARK: - Time of day

    /// Looks at the sun every `paletteInterval` of the clock; never asks for
    /// the full frame rate, the light changes far too slowly.
    private func followTheSun(time: CGFloat) {
        guard let next = nextPaletteCheck else {
            nextPaletteCheck = time + CGFloat(Self.paletteWait)
            return
        }
        guard time >= next else { return }
        nextPaletteCheck = time + CGFloat(Self.paletteWait)
        lookAtTheSky(writingAll: false)
    }

    /// Works out the palette and the sun or the moon for now, and writes
    /// what changed enough to show.
    private func lookAtTheSky(writingAll: Bool) {
        let date = clock.now()
        let sun = clock.sun(at: date)
        let palette = MeadowPalette.at(sun)
        if writingAll || palette.distance(to: self.palette) >= Tuning.paletteThreshold { apply(palette) }
        let orb = MeadowOrb.at(sun, date: date, columns: columns, rows: rows)
        if self.orb.map({ orb.distance(to: $0) >= Tuning.paletteThreshold }) ?? true { apply(orb) }
    }

    /// Real seconds between two looks at the sun: `paletteInterval` of the
    /// clock, however fast it runs.
    private static let paletteWait: Double = {
        let speed = SunClock.Override.launch.speed ?? 1
        return max(Tuning.paletteInterval / speed, Tuning.shortestPaletteInterval)
    }()

    private func apply(_ palette: MeadowPalette) {
        self.palette = palette
        skyTopUniform.vectorFloat3Value = palette.skyTop
        skyHorizonUniform.vectorFloat3Value = palette.skyHorizon
        cloudShadeUniform.vectorFloat3Value = palette.cloudShade
        cloudLightUniform.vectorFloat3Value = palette.cloudLight
        cloudHighlightUniform.vectorFloat3Value = palette.cloudHighlight
        tintUniform.vectorFloat3Value = palette.tint
        glowUniform.vectorFloat4Value = palette.glow
        starsUniform.floatValue = palette.stars
        desaturationUniform.floatValue = palette.desaturation
        // The sprites can only be multiplied: by what greys and tints the lawn's green.
        let sprites = palette.spriteTint
        let tint = NSColor(srgbRed: CGFloat(sprites.x), green: CGFloat(sprites.y),
                           blue: CGFloat(sprites.z), alpha: 1)
        grass.tint(tint)
        leaves.tint(tint)
        // Fireflies glow: never tinted, only brought out.
        fireflies.setIntensity(CGFloat(palette.fireflies))
    }

    private func apply(_ orb: MeadowOrb) {
        self.orb = orb
        orbUniform.vectorFloat4Value = orb.disc
        orbPhaseUniform.vectorFloat2Value = orb.phase
        orbColorUniform.vectorFloat3Value = orb.color
        orbHaloUniform.vectorFloat4Value = orb.halo
    }

    // MARK: - Shader

    /// u_texture is the still layer (clear where the sky shows), u_foliage the
    /// crowns over it, both u_grid texels; u_clouds_near and u_clouds_far are
    /// u_cloud_width texels wide and as tall as the grid, a cloud's tone in
    /// their red channel.
    private static let shaderSource = """
    #define PIXEL \(Double(Tuning.pixel))
    #define PERIOD \(Tuning.period)
    #define HORIZON \(MeadowBackdrop.Tuning.horizon)
    #define SKY_BANDS 7.0
    // Frequencies are multiples of W = 2π/PERIOD, so the sway loops when u_t wraps.
    #define W (6.2831853 / PERIOD)
    // Stars: one chance in STAR_ODDS that a 3×3 block of art pixels holds a
    // star, one in PLUS_ODDS that it is a bigger, plus-shaped one.
    #define STAR_ODDS 0.04
    #define PLUS_ODDS 0.0015
    #define STAR_COLOR vec3(0.86, 0.90, 1.0)
    #define LUMA vec3(0.30, 0.59, 0.11)

    // A 4×4 ordered dither, 0..<1.
    float bayer2(vec2 a) { a = floor(a); return fract(a.x / 2.0 + a.y * a.y * 0.75); }
    float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a) + 0.03125; }

    // Helpers cannot see the uniforms, so they get what they need as arguments.

    // A cloud texel's colour from its tone: 1 shade, 2 body, 3 sunlit top.
    vec3 cloudColor(float r, vec3 shade, vec3 light, vec3 highlight) {
        float tone = floor(r * 3.0 + 0.5);
        return tone < 1.5 ? shade : (tone < 2.5 ? light : highlight);
    }

    // A scene colour for the time of day: greyed, then tinted.
    vec3 shade(vec3 c, vec3 tint, float desaturation) {
        return mix(c, vec3(dot(c, LUMA)), desaturation) * tint;
    }

    float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }

    // How bright a star is in this art pixel, 0 where there is none: a few
    // one-pixel stars in three brightnesses and rare plus-shaped ones, each
    // twinkling at its own pace on loops of t.
    float star(vec2 cell, float t) {
        vec2 block = floor(cell / 3.0);
        float h = hash(block);
        vec2 spot = cell - block * 3.0 - 1.0;
        float arm = abs(spot.x) + abs(spot.y);
        float plus = step(h, PLUS_ODDS) * step(arm, 1.0) * (1.0 - 0.5 * arm);
        float at = floor(fract(h * 97.0) * 9.0);
        float here = step(abs(spot.x + 1.0 + (spot.y + 1.0) * 3.0 - at), 0.5);
        float single = step(PLUS_ODDS, h) * step(h, STAR_ODDS) * here
            * (0.4 + 0.3 * floor(fract(h * 13.0) * 3.0));
        float twinkle = 0.7 + 0.3 * sin(t * W * (40.0 + floor(fract(h * 31.0) * 80.0)) + h * 40.0);
        return max(plus, single) * twinkle;
    }

    // The sun (kind 0) or the moon (kind 1) over the sky colour: a disc on
    // the grid in a few tones and a stepped halo around it. orb is its centre,
    // radius and kind; phase the cosine of the moon's phase angle and the side
    // it is lit from.
    vec3 orbOver(vec3 sky, vec2 cell, vec4 orb, vec2 phase, vec3 body, vec4 halo) {
        vec2 off = cell - orb.xy;
        float r = length(off);
        float radius = orb.z;
        float ring = clamp(ceil((1.0 - (r - radius) / radius) * 3.0) / 3.0, 0.0, 1.0);
        // Towards the light's colour, never darker than the sky: no grey ring.
        vec3 color = mix(sky, max(sky, halo.rgb), halo.a * ring * ring);

        float rim = step(radius - 1.0, r);
        // The sun: a hot core, a deeper rim.
        vec3 sun = mix(body, mix(body, vec3(1.0), 0.6), step(r, radius * 0.55));
        sun = mix(sun, body * vec3(1.0, 0.86, 0.68), rim);
        // The moon: grey seas and a soft rim where it is lit, its dark side
        // barely lighter than the sky.
        vec2 n = off / radius;
        float lit = step(phase.x * sqrt(max(1.0 - n.y * n.y, 0.0)), phase.y * n.x);
        float sea = max(step(length(n - vec2(-0.3, 0.25)), 0.34),
                        max(step(length(n - vec2(0.3, 0.05)), 0.26), step(length(n - vec2(0.0, -0.45)), 0.22)));
        vec3 moon = body * (1.0 - 0.13 * sea) * (1.0 - 0.08 * rim);
        moon = mix(mix(sky, body, 0.1), moon, lit);
        return mix(color, mix(sun, moon, orb.w), step(r, radius));
    }

    // Where a cloud texture is sampled: the clouds drift right by whole art
    // pixels, crossing the texture `laps` times a period, and it wraps.
    vec2 cloudCoord(vec2 cell, float laps, float t, float width, float rows) {
        float drift = floor(t * width * laps / PERIOD);
        return vec2(fract((cell.x - drift + 0.5) / width), (cell.y + 0.5) / rows);
    }

    void main() {
        vec2 cell = floor(v_tex_coord * u_size / PIXEL);
        float v = (cell.y + 0.5) / u_grid.y;

        // The sky in bands, lighter towards the horizon, dithered where two meet.
        float level = clamp((v - HORIZON) / (1.0 - HORIZON), 0.0, 1.0) * (SKY_BANDS - 1.0);
        float band = floor(level);
        float edge = clamp((level - band - 0.5) * 3.0 + 0.5, 0.0, 1.0);
        band = min(band + step(bayer4(cell), edge), SKY_BANDS - 1.0);
        vec3 sky = mix(u_sky_horizon, u_sky_top, band / (SKY_BANDS - 1.0));
        // At dawn and dusk, a band of light low down.
        float low = 1.0 - band / (SKY_BANDS - 1.0);
        sky = mix(sky, u_glow.rgb, u_glow.a * low * low * low);
        // The stars as it darkens, fading towards the horizon, then the sun or the moon.
        float stars = u_stars * star(cell, u_t) * clamp((v - HORIZON) * 4.0, 0.0, 1.0);
        vec3 color = mix(sky, STAR_COLOR, stars);
        color = orbOver(color, cell, u_orb, u_orb_phase, u_orb_color, u_orb_halo);

        // Far clouds, slower and hazier, then near ones.
        vec4 far = texture2D(u_clouds_far, cloudCoord(cell, 1.0, u_t, u_cloud_width, u_grid.y));
        color = mix(color, mix(cloudColor(far.r, u_cloud_shade, u_cloud_light, u_cloud_highlight), sky, 0.3), step(0.5, far.a));
        vec4 near = texture2D(u_clouds_near, cloudCoord(cell, 2.0, u_t, u_cloud_width, u_grid.y));
        color = mix(color, cloudColor(near.r, u_cloud_shade, u_cloud_light, u_cloud_highlight), step(0.5, near.a));

        vec4 still = texture2D(u_texture, (cell + 0.5) / u_grid);
        color = mix(color, shade(still.rgb, u_tint, u_desaturation), step(0.5, still.a));

        // The breeze: crowns sway more the higher they reach, by whole art
        // pixels so the leaves stay crisp.
        float weight = clamp((v - 0.15) / 0.35, 0.0, 1.0);
        float sway = weight * (0.9 * sin(u_t * W * 131.0 + cell.y * 0.05 + cell.x * 0.012)
                             + 0.45 * sin(u_t * W * 337.0 + cell.x * 0.07 + cell.y * 0.03));
        vec4 leaf = texture2D(u_foliage, (cell - vec2(floor(sway + 0.5), 0.0) + 0.5) / u_grid);
        color = mix(color, shade(leaf.rgb, u_tint, u_desaturation), step(0.5, leaf.a));

        gl_FragColor = vec4(color, 1.0);
    }
    """
}
