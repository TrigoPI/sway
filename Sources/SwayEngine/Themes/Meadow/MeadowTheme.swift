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
/// layer, then the crowns shifted by whole art pixels to sway. Clouds glide
/// smoothly, sampled at each screen point rather than each cell, and loop on
/// `u_t`, so the CPU only passes the time.
///
/// Over the lawn stand tufts of grass (`MeadowGrass`), leaning in the wind
/// (`MeadowWind`, which the theme owns) and brushed aside by a moving mouse,
/// and leaves fall from the crowns on the wind (`MeadowLeaves`). At night
/// fireflies drift low over the lawn (`Fireflies`, `Fireflies.Look.meadow`),
/// coming out at dusk on the palette's cadence; by day they are hidden and
/// not updated.
///
/// It shows the `weather` it is given. A change fades in over
/// `Tuning.weatherFade`, a step each frame at the rate the scene already
/// runs (it never asks for the full frame rate): the shown weather (`MeadowWeather`) eases towards the
/// new one and the palette is `adjusted(for:)` it. Clouds cover the sky as
/// the cover grows (`MeadowClouds.deck`), greying it; rain, snow and fog
/// are drawn in front of everything by `MeadowVeil`. Snow settles: the
/// lawn, the tops of the crowns and the grass whiten while it snows
/// (`snowCover`, over minutes) and clear slowly after. The weather sets the
/// wind's strength; rain keeps the fireflies in and shakes more leaves
/// down, snow none.
///
/// A strong wind swings the crowns wider, bends them downwind in gusts and
/// hurries the clouds along: their drift runs at a pace the weather sets,
/// from offsets moved whenever the pace changes or `u_t` wraps, so they
/// never jump. A thunderstorm darkens the clouds and brings lightning
/// (`MeadowLightning`): flashes light the sky and lift the scene, some with
/// a bolt drawn between the clouds and the trees; only while one lasts
/// does the theme ask for the full frame rate.
package final class MeadowTheme: Theme {
    package let backgroundColor = NSColor(calibratedRed: 0.54, green: 0.80, blue: 0.92, alpha: 1)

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
        /// Seconds a change of weather takes to fade in. It steps every
        /// frame meanwhile, so the clouds roll in smoothly.
        static let weatherFade: Float = 5
        /// Seconds between two looks at the settled snow while only it changes.
        static let snowStep: Double = 2
        /// Seconds for snow to cover the lawn at the lightest and the
        /// heaviest fall, and for a full cover to melt.
        static let snowSettling: (light: Float, heavy: Float) = (900, 240)
        static let snowMelting: Float = 1500
        /// A change of the settled snow smaller than this is not written.
        static let snowThreshold: Float = 0.01
        /// How much faster the clouds drift per unit of wind above 0.5: a
        /// storm's (1) drive them 3.5 times as fast as a calm day's.
        static let cloudHurry: Float = 5
        /// Seconds between two steps of a rainbow.
        static let rainbowStep: Double = 0.25
    }

    /// The weather to show; a change fades in over `Tuning.weatherFade`.
    package var weather: Weather = Weather.Override.launch ?? .clear {
        didSet {
            guard weather != oldValue else { return }
            target = MeadowWeather(weather)
            nextWeatherStep = nil
        }
    }
    /// How much snow lies, 0 (none) to 1 (the lawn white): rises while it
    /// snows and melts after. Settable, to start with snow already down.
    var snowCover: Float = 0 {
        didSet { snowCover = min(max(snowCover, 0), 1) }
    }
    /// The weather as shown, easing towards `target`.
    private var shown = MeadowWeather()
    private lazy var target = MeadowWeather(weather)
    /// Scene time of the next step of the weather; nil to take one at once.
    private var nextWeatherStep: CGFloat?
    private var lastWeatherTime: CGFloat?
    /// The settled snow as last written.
    private var shownSnowCover: Float = -1

    /// Where the sun is; set its coordinate for the real sun there.
    package var clock = SunClock()
    private(set) var palette = MeadowPalette.day
    /// The time of day's palette, before the weather.
    private var daylight = MeadowPalette.day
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
    private let weatherUniform = SKUniform(name: "u_weather", vectorFloat4: .zero)
    private let driftUniform = SKUniform(name: "u_drift", vectorFloat4: .zero)
    private let mistUniform = SKUniform(name: "u_mist", vectorFloat3: .zero)
    /// The sun or the moon, as last worked out; nil before the first.
    private var orb: MeadowOrb?
    /// It as last written, dimmed by the clouds.
    private var shownOrb: MeadowOrb?
    /// The sun's elevation, in degrees, as last worked out.
    private var sunElevation: Double = 0
    /// The backdrop's grid, in art pixels.
    private var columns = 0
    private var rows = 0
    /// What bends the grass; its strength turns a calm day into a storm.
    var wind = MeadowWind()
    private let grass = MeadowGrass()
    private let leaves = MeadowLeaves()
    private let fireflies = Fireflies(look: .meadow)
    private let birds = MeadowBirds()
    private let butterflies = MeadowButterflies()
    private let shootingStars = MeadowShootingStars()
    private var rainbow = MeadowRainbow()
    /// Scene time of the rainbow's last step, and its strength as last written.
    private var lastRainbowStep: CGFloat?
    private var shownRainbow: Double = -1
    private let rainbowUniform = SKUniform(name: "u_rainbow", vectorFloat4: .zero)
    private let veil = MeadowVeil()
    /// A thunderstorm's flashes; `strike` starts one now.
    let lightning = MeadowLightning()
    private var obstacles: [CGRect] = []
    /// The clouds' textures' width, in art pixels; how much faster than on
    /// a calm day they drift; and where their drift starts, in art pixels,
    /// near and far, so a change of pace or the wrap of `u_t` never moves them.
    private var cloudWidth = 1
    private var cloudPace: Double = 1
    private var cloudOffsets = SIMD2<Double>(0, 0)
    /// `u_t` as last written.
    private var cycleTime: Double = 0

    package func build(in scene: SKScene) {
        let size = scene.size
        columns = Int((size.width / Tuning.pixel).rounded(.up))
        rows = Int((size.height / Tuning.pixel).rounded(.up))
        let backdrop = MeadowBackdrop(width: columns, height: rows)
        let clouds = MeadowClouds(columns: columns, rows: rows)
        cloudWidth = clouds.width
        cloudPace = 1
        cloudOffsets = .zero
        cycleTime = 0
        writeDrift()
        lightning.build(columns: columns, rows: rows)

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
                SKUniform(name: "u_clouds_deck", texture: clouds.deck.texture()),
                SKUniform(name: "u_cloud_width", float: Float(clouds.width)),
                SKUniform(name: "u_ground", float: Float(MeadowBackdrop.groundRow(height: rows))),
                weatherUniform, mistUniform, driftUniform, rainbowUniform,
                lightning.flashUniform, lightning.boltUniform,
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
        // High in the sky, where nothing else is drawn.
        birds.build(in: scene, size: size, pixel: Tuning.pixel, zPosition: 0)
        shootingStars.build(in: scene, size: size, pixel: Tuning.pixel, zPosition: 0)
        // Over the grass and the leaves.
        butterflies.build(in: scene, size: size, pixel: Tuning.pixel, zPosition: 0.6)
        // Over the grass and the leaves, which reach up to half a step.
        fireflies.build(in: scene, size: size, fireflies: Fireflies.textures(), moths: [],
                        pixel: Tuning.pixel, zPosition: 1)
        // In front of the grass and the leaves, behind the fireflies, which glow through it.
        veil.build(in: scene, size: size, pixel: Tuning.pixel, lawnTop: lawnTop, time: timeUniform,
                   flash: lightning.flashUniform, zPosition: 0.9)
        // The weather at launch shows at once.
        shown = target
        shownSnowCover = -1
        nextWeatherStep = nil
        lastWeatherTime = nil
        orb = nil
        shownOrb = nil
        rainbow = MeadowRainbow()
        lastRainbowStep = nil
        shownRainbow = -1
        lookAtTheSky(writingAll: true)
        nextPaletteCheck = nil
        switch MeadowEvent.launch {
        case .birds: birds.sendFlock(wind: wind)
        case .butterflies: butterflies.arrive()
        case .shootingStar: shootingStars.shoot()
        case .rainbow: rainbow.appear()
        case nil: break
        }
    }

    package func setPersonAreas(_ areas: [CGRect]) {
        fireflies.setPersonAreas(areas)
    }

    package func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        // Wrapping keeps the shader's float precise for days; the drift and
        // the sway both loop over the period.
        let cycle = Double(time).truncatingRemainder(dividingBy: Tuning.period)
        timeUniform.floatValue = Float(cycle)
        if cycle < cycleTime { timeWrapped() }
        cycleTime = cycle
        followTheSun(time: time)
        followTheWeather(time: time)
        veil.update(time: Float(cycle))
        if obstacles != self.obstacles {
            self.obstacles = obstacles
            grass.layOut(obstacles)
            fireflies.layOut(obstacles)
        }
        wind.advance(dt: dt)
        // Leaves only drift: they never ask for the full frame rate.
        _ = leaves.update(dt: dt, mouse: mouse, wind: wind)
        _ = birds.update(dt: dt, wind: wind)
        _ = butterflies.update(dt: dt, wind: wind)
        // A shooting star needs the full frame rate for its moment.
        let shooting = shootingStars.update(dt: dt)
        followTheRainbow(time: time)
        let fleeing = fireflies.update(dt: dt, time: time, mouse: mouse)
        let bending = grass.update(dt: dt, time: time, mouse: mouse, wind: wind)
        // A flash needs the full frame rate for its half second.
        let flashing = lightning.update(time: Double(time))
        if flashing != veil.isFlashing { veil.isFlashing = flashing }
        return bending || fleeing || flashing || shooting
    }

    // MARK: - Clouds' drift

    /// The clouds' speeds, in art pixels a second, at a calm day's pace:
    /// the near ones cross their texture twice a period, the far ones and
    /// the cover once.
    private var calmCloudSpeeds: SIMD2<Double> {
        SIMD2(2, 1) * Double(cloudWidth) / Tuning.period
    }

    /// Sets how much faster than on a calm day the clouds drift, moving
    /// where their drift starts so they go on from where they are.
    private func setCloudPace(_ pace: Double) {
        guard pace != cloudPace else { return }
        cloudOffsets += calmCloudSpeeds * (cloudPace - pace) * cycleTime
        cloudPace = pace
        writeDrift()
    }

    /// `u_t` went back to 0: the drift starts where it had come to.
    private func timeWrapped() {
        cloudOffsets += calmCloudSpeeds * cloudPace * Tuning.period
        writeDrift()
        veil.settle()
    }

    private func writeDrift() {
        let width = Double(cloudWidth)
        cloudOffsets = SIMD2(cloudOffsets.x.truncatingRemainder(dividingBy: width),
                             cloudOffsets.y.truncatingRemainder(dividingBy: width))
        let speeds = calmCloudSpeeds * cloudPace
        driftUniform.vectorFloat4Value = SIMD4(Float(speeds.x), Float(cloudOffsets.x),
                                               Float(speeds.y), Float(cloudOffsets.y))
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
        sunElevation = sun.elevation
        daylight = MeadowPalette.at(sun)
        orb = MeadowOrb.at(sun, date: date, columns: columns, rows: rows)
        show(writingAll: writingAll)
    }

    /// Writes the palette under the shown weather, the sun or the moon behind
    /// its clouds and what the weather draws, each only if it changed enough.
    private func show(writingAll: Bool) {
        let palette = daylight.adjusted(for: shown)
        let paletteChanged = writingAll || palette.distance(to: self.palette) >= Tuning.paletteThreshold
        if paletteChanged { apply(palette) }
        if var orb {
            // Clouds dim the halo; the cover hides the disc itself.
            orb.halo.w *= 1 - 0.9 * max(shown.gloom, shown.fog)
            if shownOrb.map({ orb.distance(to: $0) >= Tuning.paletteThreshold }) ?? true { apply(orb) }
        }
        let snowChanged = abs(snowCover - shownSnowCover) >= Tuning.snowThreshold
            || (snowCover == 0) != (shownSnowCover <= 0)
        if paletteChanged || snowChanged {
            shownSnowCover = snowCover
            mistUniform.vectorFloat3Value = self.palette.mist
            grass.settle(snow: snowCover * 0.75, color: Self.snow(in: self.palette))
        }
        let weather = SIMD4<Float>(shown.cover, shownSnowCover, self.palette.haze, shown.wind * Float(wind.direction))
        if weatherUniform.vectorFloat4Value != weather { weatherUniform.vectorFloat4Value = weather }
        veil.show(shown, palette: self.palette, time: Float(cycleTime))
        wind.strength = CGFloat(shown.wind)
        // A strong wind hurries the clouds along.
        setCloudPace(1 + Double(Tuning.cloudHurry * max(shown.wind - 0.5, 0)))
        lightning.intensity = shown.thunder
        // Rain shakes more leaves down; snow leaves none to fall.
        leaves.abundance = CGFloat((1 + 0.8 * shown.rain) * max(1 - 3 * shown.snow, 0))
        // Fireflies stay in out of the rain and the snow.
        let wet = min((shown.rain + shown.snow) * 3, 1)
        fireflies.setIntensity(CGFloat(daylight.fireflies * (1 - wet)))
        // Birds fly from dawn to dusk in fair weather.
        let day = min(max((sunElevation + 2) / 8, 0), 1)
        let foul = max(min(shown.rain * 3, 1), min(shown.snow * 3, 1), shown.thunder, shown.fog)
        birds.welcome = CGFloat(day) * CGFloat((1 - foul) * (1 - 0.6 * shown.gloom))
        // Butterflies want the sun well up, little cloud and a light wind.
        let sunny = min(max((sunElevation - 4) / 10, 0), 1)
        let calm = min(max((0.65 - shown.wind) / 0.2, 0), 1)
        butterflies.welcome = CGFloat(sunny) * CGFloat((1 - foul) * (1 - 0.8 * shown.gloom) * calm)
        // Shooting stars need the stars out and a clear sky.
        let clear = max(1 - shown.cover * 1.5, 0)
        shootingStars.welcome = CGFloat(daylight.stars * clear * (1 - foul))
    }

    /// Settled snow's colour in this light, as the grass needs it: already
    /// greyed and tinted like the rest of the scene.
    private static func snow(in palette: MeadowPalette) -> SIMD3<Float> {
        let white = SIMD3<Float>(0.90, 0.94, 1.0)
        let luma = simd_dot(white, SIMD3(0.30, 0.59, 0.11))
        let shaded = simd_mix(white, SIMD3(repeating: luma), SIMD3(repeating: palette.desaturation)) * palette.tint
        return simd_min(simd_mix(shaded, palette.mist, SIMD3(repeating: palette.haze)), SIMD3(repeating: 1))
    }

    // MARK: - Rainbow

    /// Steps the rainbow every `Tuning.rainbowStep`, and writes it when it
    /// changed enough to show; it stands opposite the sun.
    private func followTheRainbow(time: CGFloat) {
        guard let last = lastRainbowStep else {
            lastRainbowStep = time
            return
        }
        guard time - last >= CGFloat(Tuning.rainbowStep) else { return }
        lastRainbowStep = time
        rainbow.update(dt: Double(time - last), time: Double(time), rain: shown.rain,
                       cover: shown.cover, sunElevation: sunElevation)
        guard abs(rainbow.strength - shownRainbow) >= 0.004 || (rainbow.strength == 0) != (shownRainbow <= 0) else { return }
        shownRainbow = rainbow.strength
        let sunX = orb.map { $0.disc.w < 0.5 ? $0.disc.x : Float(columns) / 2 } ?? Float(columns) / 2
        let x = min(max(Float(columns) - sunX, Float(columns) * 0.2), Float(columns) * 0.8)
        let ground = Float(MeadowBackdrop.groundRow(height: rows))
        rainbowUniform.vectorFloat4Value = SIMD4(x, ground - Float(rows) * 0.12, Float(rows) * 0.62,
                                                 Float(rainbow.strength))
    }

    // MARK: - Weather

    /// Steps the shown weather towards the one given, and the settled snow,
    /// the fade every frame, the snow on a timer; does nothing while both are still.
    private func followTheWeather(time: CGFloat) {
        let snowing = shown.snow > 0.01
        let settling = snowing ? snowCover < 1 : snowCover > 0
        guard shown != target || settling else {
            lastWeatherTime = nil
            return
        }
        if let next = nextWeatherStep, time < next { return }
        let elapsed = Float(lastWeatherTime.map { time - $0 } ?? 0)
        lastWeatherTime = time
        let fading = shown != target
        // A fade steps every frame, at whatever rate the scene runs; the
        // snow alone only now and then.
        nextWeatherStep = fading ? nil : time + CGFloat(Tuning.snowStep)

        if fading {
            shown = shown.approaching(target, by: elapsed / Tuning.weatherFade)
        }
        if snowing {
            let heaviness = min(max((shown.snow - MeadowWeather.Tuning.lightest) / (1 - MeadowWeather.Tuning.lightest), 0), 1)
            let seconds = Tuning.snowSettling.light + (Tuning.snowSettling.heavy - Tuning.snowSettling.light) * heaviness
            snowCover += elapsed / seconds
        } else if snowCover > 0 {
            snowCover -= elapsed / Tuning.snowMelting
        }
        show(writingAll: false)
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
        birds.tint(tint)
        butterflies.tint(tint)
    }

    private func apply(_ orb: MeadowOrb) {
        shownOrb = orb
        orbUniform.vectorFloat4Value = orb.disc
        orbPhaseUniform.vectorFloat2Value = orb.phase
        orbColorUniform.vectorFloat3Value = orb.color
        orbHaloUniform.vectorFloat4Value = orb.halo
    }

    // MARK: - Shader

    /// u_texture is the still layer (clear where the sky shows), u_foliage the
    /// crowns over it, both u_grid texels; u_clouds_near and u_clouds_far are
    /// u_cloud_width texels wide and as tall as the grid, a cloud's tone in
    /// their red channel; u_clouds_deck as wide, the grey cover's density in
    /// red and its mottle in green. u_drift: the near clouds' speed (art
    /// pixels a second) and offset, then the far ones' and the cover's.
    /// u_weather: the cloud cover, the settled snow, the haze towards u_mist
    /// and the wind (its sign the way it blows); u_ground the lawn's top row.
    /// u_flash and u_bolt: `MeadowLightning`'s. u_rainbow: the rainbow's
    /// centre and radius in art pixels, and its strength (0 for none).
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
    #define SNOW vec3(0.90, 0.94, 1.0)
    // Lightning's colour, and the bolts' texture: BOLTS columns BOLT_W wide.
    #define FLASH vec3(0.86, 0.90, 1.0)
    #define BOLT_GLOW vec3(0.62, 0.72, 1.0)
    #define BOLT_W \(Double(MeadowLightning.Tuning.boltWidth))
    #define BOLTS \(Double(MeadowLightning.Tuning.variants))

    // A 4×4 ordered dither, 0..<1.
    float bayer2(vec2 a) { a = floor(a); return fract(a.x / 2.0 + a.y * a.y * 0.75); }
    float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a) + 0.03125; }

    // Helpers cannot see the uniforms, so they get what they need as arguments.

    // A cloud texel's colour from its tone: 1 shade, 2 body, 3 sunlit top.
    vec3 cloudColor(float r, vec3 shade, vec3 light, vec3 highlight) {
        float tone = floor(r * 3.0 + 0.5);
        return tone < 1.5 ? shade : (tone < 2.5 ? light : highlight);
    }

    // A scene colour for the time of day: greyed, then tinted, then hazed.
    vec3 shade(vec3 c, vec3 tint, float desaturation, vec3 mist, float haze) {
        return mix(mix(c, vec3(dot(c, LUMA)), desaturation) * tint, mist, haze);
    }

    // A rainbow's band, 0 (red, outside) to 5 (violet).
    vec3 rainbowColor(float band) {
        return band < 0.5 ? vec3(0.91, 0.35, 0.31) : band < 1.5 ? vec3(0.94, 0.63, 0.25)
            : band < 2.5 ? vec3(0.95, 0.88, 0.44) : band < 3.5 ? vec3(0.49, 0.80, 0.42)
            : band < 4.5 ? vec3(0.42, 0.66, 0.91) : vec3(0.60, 0.51, 0.85);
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

    // Where a cloud texture is sampled: the clouds drift right `speed` art
    // pixels a second from `offset`, and the texture wraps. `x` is the
    // screen point in art pixels, not its cell, so a cloud's blocks glide
    // smoothly between the grid's columns instead of stepping a whole art
    // pixel at a time; rows stay on the grid.
    vec2 cloudCoord(float x, float row, float speed, float offset, float t, float width, float rows) {
        return vec2(fract((x - (t * speed + offset)) / width), (row + 0.5) / rows);
    }

    // A colour lifted by a lightning flash: brighter, and lit more the darker
    // the scene's tint, so a night leaps out of the dark while a grey day
    // only brightens; added, so its details stay.
    vec3 flashed(vec3 c, float lift, vec3 tint) {
        float dark = clamp(1.0 - dot(tint, LUMA), 0.0, 1.0);
        dark *= dark;
        return c * (1.0 + (0.25 + 1.6 * dark) * lift) + FLASH * (0.22 * lift * dark);
    }

    void main() {
        vec2 pos = v_tex_coord * u_size / PIXEL;
        vec2 cell = floor(pos);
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
        // A lightning flash lights the sky from behind the clouds, most
        // around where it strikes, in rings with dithered seams.
        float reach = clamp(1.0 - length(vec2((cell.x - u_flash.z) / (u_grid.x * 0.45),
                                              (cell.y - u_grid.y * 0.85) / (u_grid.y * 0.55))), 0.0, 1.0) * 3.0;
        reach = (floor(reach) + step(bayer4(cell), clamp((fract(reach) - 0.5) * 3.0 + 0.5, 0.0, 1.0))) / 3.0;
        float behind = u_flash.x * (0.5 + 0.5 * reach);
        sky = mix(sky, FLASH, behind * 0.7);
        vec3 cloudShade = mix(u_cloud_shade, FLASH, behind * 0.3);
        vec3 cloudLight = mix(u_cloud_light, FLASH, behind * 0.45);
        vec3 cloudHighlight = mix(u_cloud_highlight, FLASH, behind * 0.6);
        // The stars as it darkens, fading towards the horizon, then the sun or the moon.
        float stars = u_stars * star(cell, u_t) * clamp((v - HORIZON) * 4.0, 0.0, 1.0);
        vec3 color = mix(sky, STAR_COLOR, stars);
        color = orbOver(color, cell, u_orb, u_orb_phase, u_orb_color, u_orb_halo);
        // A rainbow after a shower, behind the clouds: six bands three art
        // pixels wide, red outside, fading towards its feet.
        if (u_rainbow.w > 0.0) {
            float band = floor((u_rainbow.z - length(cell - u_rainbow.xy)) / 3.0);
            if (band >= 0.0 && band < 6.0) {
                float feet = clamp((v - HORIZON) * 3.0, 0.0, 1.0);
                vec3 bow = shade(rainbowColor(band), u_tint, u_desaturation, u_mist, u_weather.z);
                color = mix(color, bow, 0.55 * u_rainbow.w * feet);
            }
        }

        // The grey cover, where its density passes what the cover asks: in
        // patches with a few clouds, a sheet overcast. Behind the cumulus.
        vec4 deck = texture2D(u_clouds_deck, cloudCoord(pos.x, cell.y, u_drift.z, u_drift.w, u_t, u_cloud_width, u_grid.y));
        // Below a few clouds there is none; from there it grows texel by
        // texel instead of appearing at once.
        float inside = deck.r - mix(1.01, 1.0 - 0.78 * pow(u_weather.x, 1.5),
                                    clamp((u_weather.x - 0.25) * 10.0, 0.0, 1.0));
        float mottle = deck.g - 0.5;
        // Thin and lit at its edges, heavier where it is thick.
        float deckTone = 3.0 - step(0.05, inside + mottle * 0.1) - step(0.2, inside + mottle * 0.35);
        vec3 deckColor = mix(cloudColor(deckTone / 3.0, cloudShade, cloudLight, cloudHighlight), sky, 0.12);
        color = mix(color, deckColor, step(0.0, inside));

        // Far clouds, slower and hazier, then near ones.
        vec4 far = texture2D(u_clouds_far, cloudCoord(pos.x, cell.y, u_drift.z, u_drift.w, u_t, u_cloud_width, u_grid.y));
        color = mix(color, mix(cloudColor(far.r, cloudShade, cloudLight, cloudHighlight), sky, 0.3), step(0.5, far.a));
        // A bolt, in front of the far clouds and behind the near ones and the trees.
        if (u_flash.w > 0.5) {
            float bx = cell.x - floor(u_flash.z - BOLT_W * 0.5);
            if (bx >= 0.0 && bx < BOLT_W) {
                vec4 bolt = texture2D(u_bolt, vec2((bx + (u_flash.w - 1.0) * BOLT_W + 0.5) / (BOLT_W * BOLTS),
                                                   (cell.y + 0.5) / u_grid.y));
                // The core white, a branch a little bluer, the glow beside them half seen.
                vec3 boltColor = bolt.r > 0.8 ? vec3(1.0) : (bolt.r > 0.5 ? mix(vec3(1.0), BOLT_GLOW, 0.35) : BOLT_GLOW);
                color = mix(color, boltColor, step(0.5, bolt.a) * (bolt.r > 0.5 ? 1.0 : 0.6));
            }
        }
        vec4 near = texture2D(u_clouds_near, cloudCoord(pos.x, cell.y, u_drift.x, u_drift.y, u_t, u_cloud_width, u_grid.y));
        color = mix(color, cloudColor(near.r, cloudShade, cloudLight, cloudHighlight), step(0.5, near.a));

        vec4 still = texture2D(u_texture, (cell + 0.5) / u_grid);
        vec3 ground = still.rgb;
        // Settled snow on the lawn: the brighter streaks first, in a dither,
        // until it is all white, the lawn's streaks still showing through.
        float snowCover = u_weather.y;
        float lawn = step(cell.y, u_ground - 1.0);
        float patchy = 0.6 * bayer4(cell) + 0.4 * (1.0 - clamp(dot(still.rgb, LUMA) / 0.7, 0.0, 1.0));
        float settled = lawn * step(patchy, snowCover * 1.2 - 0.1);
        ground = mix(ground, SNOW * (0.84 + 0.22 * dot(still.rgb, LUMA)), settled);
        color = mix(color, flashed(shade(ground, u_tint, u_desaturation, u_mist, u_weather.z), u_flash.y, u_tint), step(0.5, still.a));

        // The breeze: crowns sway more the higher they reach, by whole art
        // pixels so the leaves stay crisp. A strong wind swings them wider,
        // bends them the way it blows in gusts sweeping along the row, and
        // shakes them.
        float weight = clamp((v - 0.15) / 0.35, 0.0, 1.0);
        float strong = clamp((abs(u_weather.w) - 0.5) * 2.0, 0.0, 1.0);
        float downwind = u_weather.w < 0.0 ? -1.0 : 1.0;
        float sway = weight * ((1.0 + 1.2 * strong) * (0.9 * sin(u_t * W * 131.0 + cell.y * 0.05 + cell.x * 0.012)
                                                       + 0.45 * sin(u_t * W * 337.0 + cell.x * 0.07 + cell.y * 0.03))
                             + strong * downwind * (1.3 + 1.1 * sin(u_t * W * 71.0 - downwind * cell.x * 0.02))
                             + strong * 0.6 * sin(u_t * W * 613.0 + cell.x * 0.09 + cell.y * 0.13));
        vec2 leafCell = cell - vec2(floor(sway + 0.5), 0.0);
        vec4 leaf = texture2D(u_foliage, (leafCell + 0.5) / u_grid);
        // Settled snow on the crowns: a cap where the sky is just above, one
        // art pixel thick, then up to three, and on the sunlit tops of the clumps.
        float clear1 = 1.0 - step(0.5, texture2D(u_foliage, (leafCell + vec2(0.0, 1.5)) / u_grid).a);
        float clear2 = 1.0 - step(0.5, texture2D(u_foliage, (leafCell + vec2(0.0, 2.5)) / u_grid).a);
        float clear3 = 1.0 - step(0.5, texture2D(u_foliage, (leafCell + vec2(0.0, 3.5)) / u_grid).a);
        float cap = max(max(clear1 * step(0.12, snowCover), clear2 * step(0.45, snowCover)),
                        clear3 * step(0.8, snowCover));
        float sunlit = step(0.5, dot(leaf.rgb, LUMA)) * step(bayer4(cell), snowCover * 1.3 - 0.35);
        vec3 crown = mix(leaf.rgb, SNOW * (0.92 + 0.12 * clear1), min(cap + sunlit, 1.0));
        color = mix(color, flashed(shade(crown, u_tint, u_desaturation, u_mist, u_weather.z), u_flash.y, u_tint), step(0.5, leaf.a));

        gl_FragColor = vec4(color, 1.0);
    }
    """
}
