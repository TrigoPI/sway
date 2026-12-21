import AppKit
import SpriteKit
import simd

/// A pastel mountain range at the screen's full resolution: ridges fading
/// into the distance, mist lying in the valleys, a streaked sky, and the
/// sun or the moon. It ignores the desktop icons.
///
/// One full-screen sprite draws it all with a fragment shader
/// (`MountainsLandscape`); the CPU only hands it uniforms. The mist and
/// the sky's streaks drift on a slow clock. The light follows the Mac's
/// clock like the Ocean's (`SunClock`, `MountainsPalette`): the real sun
/// at the place given for the weather, else fixed hours; never Location
/// Services. The ridges shift a little with the mouse, the nearer the more.
/// Now and then a flock of birds crosses the sky by day
/// (`MountainsBirds`), a shooting star at night (`SmoothShootingStars`);
/// `SWAY_MOUNTAINS_EVENT=birds|shootingStar` sends one at launch.
package final class MountainsTheme: Theme {
    package let backgroundColor = NSColor(calibratedRed: 0.55, green: 0.62, blue: 0.78, alpha: 1)

    enum Tuning {
        /// The drift's pace: shader time per second.
        static let driftSpeed: Double = 0.02
        /// The clock starts over after this many seconds (a day), before
        /// the shader's float time loses the precision its noise needs.
        static let clockWrap: Double = 86_400
        /// Seconds of the sun's clock between two looks at it.
        static let paletteInterval: Double = 30
        static let shortestPaletteInterval: Double = 0.25
        /// A change smaller than this (in a channel, 0…1) is not written.
        static let paletteThreshold: Float = 0.5 / 255
        /// The sun's and the moon's radius, in screen heights.
        static let sunRadius: Float = 0.034
        static let moonRadius: Float = 0.026
        /// Where they rise and set across the screen, as shares of its width.
        static let left: Float = 0.12
        static let right: Float = 0.88
        /// The height of the horizon behind the far peaks, in screen heights,
        /// and how far above it the sun stands per degree.
        static let horizon: Float = 0.42
        static let perDegree: Float = 0.009
        /// The moon's highest point above the horizon, in screen heights.
        static let moonArc: Float = 0.38
        static let sunLow = SIMD3<Float>(1.0, 0.84, 0.74)
        static let sunHigh = SIMD3<Float>(1.0, 0.98, 0.92)
        static let moon = SIMD3<Float>(0.95, 0.93, 0.86)
        /// How far the nearest hills shift with the mouse at a screen's
        /// edge, in points, across and up; farther ridges shift less (the
        /// shader's `parallaxOf`). Under `MountainsLandscape.margin`.
        static let parallax = CGVector(dx: 36, dy: 10)
        /// How fast the shift catches up with the mouse, per second.
        static let parallaxEase: CGFloat = 2.5
        /// The shift stops being written, and the frame rate drops, once
        /// it is this close to where it is going, in points.
        static let parallaxRest: CGFloat = 0.1
    }

    /// Mixed into the events' seeds: the launch's time, so each launch
    /// draws its own, or 0 while `SWAY_TIME` fixes the clock, so a check
    /// sees the same each time.
    static let eventSeed: UInt64 = ProcessInfo.processInfo.environment["SWAY_TIME"] != nil
        ? 0 : UInt64(Date().timeIntervalSince1970)

    /// Where the sun is; set its coordinate for the real sun there.
    package var clock = SunClock()

    private var size: CGSize = .zero
    /// Starts somewhere else each time, so each launch shows other mist.
    private var drift = Double.random(in: 0..<3_600)
    private var palette: MountainsPalette?
    private var orb: (sun: SIMD4<Float>, moon: SIMD4<Float>, color: SIMD3<Float>)?
    private var nextPaletteCheck: CGFloat?
    /// The ridges' shift for the mouse, in points, and the last one written.
    private var look = CGVector.zero
    private var lookWritten = CGVector.zero
    private let birds = MountainsBirds()
    private let shootingStars = SmoothShootingStars(seed: 0x5_7A26 ^ MountainsTheme.eventSeed)

    private let timeUniform = SKUniform(name: "u_t", float: 0)
    private let lookUniform = SKUniform(name: "u_look", vectorFloat2: vector_float2(0, 0))
    private let topUniform = SKUniform(name: "u_top", vectorFloat3: .zero)
    private let horizonUniform = SKUniform(name: "u_horizon", vectorFloat3: .zero)
    private let glowUniform = SKUniform(name: "u_glow", vectorFloat4: .zero)
    private let farUniform = SKUniform(name: "u_far", vectorFloat3: .zero)
    private let midUniform = SKUniform(name: "u_mid", vectorFloat3: .zero)
    private let nearUniform = SKUniform(name: "u_near", vectorFloat3: .zero)
    private let mistUniform = SKUniform(name: "u_mist", vectorFloat3: .zero)
    private let litUniform = SKUniform(name: "u_lit", float: 0)
    private let starsUniform = SKUniform(name: "u_stars", float: 0)
    private let sunUniform = SKUniform(name: "u_sun", vectorFloat4: .zero)
    private let moonUniform = SKUniform(name: "u_moon", vectorFloat4: .zero)
    private let orbUniform = SKUniform(name: "u_orb", vectorFloat3: .zero)

    package init() {}

    package func build(in scene: SKScene) {
        size = scene.size
        let land = SKSpriteNode(texture: MountainsLandscape.profiles(size: size), size: size)
        land.anchorPoint = .zero
        land.position = .zero
        land.zPosition = -1
        land.shader = SKShader(source: MountainsLandscape.source, uniforms: [
            SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height))),
            timeUniform, lookUniform, topUniform, horizonUniform, glowUniform,
            farUniform, midUniform, nearUniform, mistUniform, litUniform, starsUniform,
            sunUniform, moonUniform, orbUniform,
        ])
        scene.addChild(land)
        birds.build(in: scene, size: size, zPosition: 1)
        shootingStars.build(in: scene, size: size, zPosition: 0)
        lookAtTheSun()
        switch ProcessInfo.processInfo.environment["SWAY_MOUNTAINS_EVENT"] {
        case "birds": birds.fly()
        case "shootingStar": shootingStars.shoot()
        default: break
        }
    }

    package func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        // The mist drifts far too slowly to need the full frame rate.
        drift = (drift + Double(dt)).truncatingRemainder(dividingBy: Tuning.clockWrap)
        timeUniform.floatValue = Float(drift * Tuning.driftSpeed)
        followTheSun(time: time)
        birds.update(dt: dt)
        let shooting = shootingStars.update(dt: dt)
        let shifting = follow(mouse, dt: dt)
        return shooting || shifting
    }

    // MARK: - Parallax

    /// Eases the ridges' shift towards where the mouse puts it (none while
    /// the mouse is on another screen). Asks for the full frame rate only
    /// while the shift is still on its way.
    private func follow(_ mouse: CGPoint?, dt: CGFloat) -> Bool {
        var target = CGVector.zero
        if let mouse, size.width > 0, size.height > 0 {
            let x = min(max(mouse.x / size.width, 0), 1) * 2 - 1
            let y = min(max(mouse.y / size.height, 0), 1) * 2 - 1
            target = CGVector(dx: x * Tuning.parallax.dx, dy: -y * Tuning.parallax.dy)
        }
        let gap = CGVector(dx: target.dx - look.dx, dy: target.dy - look.dy)
        guard abs(gap.dx) > Tuning.parallaxRest || abs(gap.dy) > Tuning.parallaxRest else {
            if look != target {
                look = target
                write(look)
            }
            return false
        }
        let step = 1 - exp(-Tuning.parallaxEase * dt)
        look.dx += gap.dx * step
        look.dy += gap.dy * step
        write(look)
        return true
    }

    private func write(_ shift: CGVector) {
        guard abs(shift.dx - lookWritten.dx) > 0.02 || abs(shift.dy - lookWritten.dy) > 0.02 || shift == .zero else { return }
        lookWritten = shift
        lookUniform.vectorFloat2Value = vector_float2(Float(shift.dx), Float(shift.dy))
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
        lookAtTheSun()
    }

    /// Works out the light and the sun or the moon for now, and writes what
    /// changed enough to show.
    private func lookAtTheSun() {
        let date = clock.now()
        let sun = clock.sun(at: date)
        let new = MountainsPalette.at(elevation: sun.elevation)
        if palette.map({ new.differs(from: $0, by: Tuning.paletteThreshold) }) ?? true {
            palette = new
            topUniform.vectorFloat3Value = new.top
            horizonUniform.vectorFloat3Value = new.horizon
            glowUniform.vectorFloat4Value = new.glow
            farUniform.vectorFloat3Value = new.far
            midUniform.vectorFloat3Value = new.middle
            nearUniform.vectorFloat3Value = new.near
            mistUniform.vectorFloat3Value = new.mist
            litUniform.floatValue = new.lit
            starsUniform.floatValue = new.stars
            // Dark against the sky, a little lighter than the nearest hills.
            let tint = new.near * 0.8 + new.top * 0.08
            birds.setTint(NSColor(calibratedRed: CGFloat(tint.x), green: CGFloat(tint.y), blue: CGFloat(tint.z), alpha: 1))
        }
        birds.welcome = sun.elevation > 1 ? 1 : 0
        shootingStars.welcome = new.stars > 0.6 ? CGFloat(new.stars) : 0
        let newOrb = Self.orb(sun, date: date, aspect: Float(size.width / max(size.height, 1)))
        if let orb, simd_reduce_max(simd_abs(orb.sun - newOrb.sun)) < 0.0002,
           simd_reduce_max(simd_abs(orb.moon - newOrb.moon)) < 0.002,
           simd_reduce_max(simd_abs(orb.color - newOrb.color)) < Tuning.paletteThreshold {
            return
        }
        orb = newOrb
        sunUniform.vectorFloat4Value = newOrb.sun
        moonUniform.vectorFloat4Value = newOrb.moon
        orbUniform.vectorFloat3Value = newOrb.color
    }

    /// The sun while it is up, otherwise the moon: where it stands (in
    /// screen heights), its radius and whether it shows; for the moon, its
    /// phase; its colour.
    static func orb(_ sun: SunClock.Sun, date: Date, aspect: Float)
        -> (sun: SIMD4<Float>, moon: SIMD4<Float>, color: SIMD3<Float>) {
        if let progress = sun.dayProgress {
            // Low on the horizon behind the far peaks, higher with the sun.
            let x = aspect * (Tuning.left + (Tuning.right - Tuning.left) * Float(progress))
            let y = Tuning.horizon + Float(sun.elevation) * Tuning.perDegree
            let warmth = min(max(Float(sun.elevation) / 20, 0), 1)
            let color = simd_mix(Tuning.sunLow, Tuning.sunHigh, SIMD3(repeating: warmth * warmth * (3 - 2 * warmth)))
            return (SIMD4(x, y, Tuning.sunRadius, 1), .zero, color)
        }
        let progress = Float(sun.nightProgress ?? 0)
        let x = aspect * (Tuning.left + (Tuning.right - Tuning.left) * progress)
        let y = Tuning.horizon - 0.04 + Tuning.moonArc * sin(progress * .pi)
        let phase = SunClock.moonPhase(at: date)
        let angle = Float(phase * 2 * .pi)
        // Hidden near the new moon, when it would be a black disc.
        let shows: Float = (1 - cos(angle)) / 2 > 0.03 ? 1 : 0
        return (SIMD4(x, y, Tuning.moonRadius, shows), SIMD4(1, cos(angle), phase < 0.5 ? 1 : -1, 0), Tuning.moon)
    }

    /// Real seconds between two looks at the sun: `paletteInterval` of the
    /// clock, however fast it runs.
    private static let paletteWait: Double = {
        let speed = SunClock.Override.launch.speed ?? 1
        return max(Tuning.paletteInterval / speed, Tuning.shortestPaletteInterval)
    }()
}
