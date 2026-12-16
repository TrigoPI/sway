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
/// when they change: the sky's and clouds' colours and a tint the rest of the
/// scene is multiplied by.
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
/// and leaves fall from the crowns on the wind (`MeadowLeaves`).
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
    /// What bends the grass; its strength turns a calm day into a storm.
    var wind = MeadowWind()
    private let grass = MeadowGrass()
    private let leaves = MeadowLeaves()
    private var obstacles: [CGRect] = []

    func build(in scene: SKScene) {
        let size = scene.size
        let columns = Int((size.width / Tuning.pixel).rounded(.up))
        let rows = Int((size.height / Tuning.pixel).rounded(.up))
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
                tintUniform, glowUniform,
                timeUniform,
            ]
        )
        scene.addChild(meadow)

        let lawnTop = MeadowBackdrop.groundRow(height: rows)
        grass.build(in: scene, size: size, pixel: Tuning.pixel, lawnTop: lawnTop, zPosition: 0)
        leaves.build(in: scene, size: size, pixel: Tuning.pixel, canopy: backdrop.canopy,
                     lawnTop: lawnTop, zPosition: 0)
        apply(MeadowPalette.at(clock.sun(at: clock.now())))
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
        }
        wind.advance(dt: dt)
        // Leaves only drift: they never ask for the full frame rate.
        _ = leaves.update(dt: dt, mouse: mouse, wind: wind)
        return grass.update(dt: dt, time: time, mouse: mouse, wind: wind)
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
        let palette = MeadowPalette.at(clock.sun(at: clock.now()))
        if palette.distance(to: self.palette) >= Tuning.paletteThreshold { apply(palette) }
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
        let tint = NSColor(srgbRed: CGFloat(palette.tint.x), green: CGFloat(palette.tint.y),
                           blue: CGFloat(palette.tint.z), alpha: 1)
        grass.tint(tint)
        leaves.tint(tint)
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

    // A 4×4 ordered dither, 0..<1.
    float bayer2(vec2 a) { a = floor(a); return fract(a.x / 2.0 + a.y * a.y * 0.75); }
    float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a) + 0.03125; }

    // Helpers cannot see the uniforms, so they get what they need as arguments.

    // A cloud texel's colour from its tone: 1 shade, 2 body, 3 sunlit top.
    vec3 cloudColor(float r, vec3 shade, vec3 light, vec3 highlight) {
        float tone = floor(r * 3.0 + 0.5);
        return tone < 1.5 ? shade : (tone < 2.5 ? light : highlight);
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
        vec3 color = sky;

        // Far clouds, slower and hazier, then near ones.
        vec4 far = texture2D(u_clouds_far, cloudCoord(cell, 1.0, u_t, u_cloud_width, u_grid.y));
        color = mix(color, mix(cloudColor(far.r, u_cloud_shade, u_cloud_light, u_cloud_highlight), sky, 0.3), step(0.5, far.a));
        vec4 near = texture2D(u_clouds_near, cloudCoord(cell, 2.0, u_t, u_cloud_width, u_grid.y));
        color = mix(color, cloudColor(near.r, u_cloud_shade, u_cloud_light, u_cloud_highlight), step(0.5, near.a));

        vec4 still = texture2D(u_texture, (cell + 0.5) / u_grid);
        color = mix(color, still.rgb * u_tint, step(0.5, still.a));

        // The breeze: crowns sway more the higher they reach, by whole art
        // pixels so the leaves stay crisp.
        float weight = clamp((v - 0.15) / 0.35, 0.0, 1.0);
        float sway = weight * (0.9 * sin(u_t * W * 131.0 + cell.y * 0.05 + cell.x * 0.012)
                             + 0.45 * sin(u_t * W * 337.0 + cell.x * 0.07 + cell.y * 0.03));
        vec4 leaf = texture2D(u_foliage, (cell - vec2(floor(sway + 0.5), 0.0) + 0.5) / u_grid);
        color = mix(color, leaf.rgb * u_tint, step(0.5, leaf.a));

        gl_FragColor = vec4(color, 1.0);
    }
    """
}
