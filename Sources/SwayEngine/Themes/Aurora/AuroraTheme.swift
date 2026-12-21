import AppKit
import SpriteKit

/// Northern lights over a still lake at night, at the screen's full
/// resolution: curtains of aurora waving over a starry sky, a shore of
/// firs and low hills in silhouette, all mirrored in the water. It ignores
/// the desktop icons and is always night.
///
/// One full-screen sprite draws it all with a fragment shader
/// (`AuroraSky`); the CPU only hands it the time and the mouse's ripples.
/// The aurora moves on its own at the idle frame rate. The mouse moving
/// over the lake leaves rings that spread and break the reflection; they
/// keep the full frame rate while they last. Now and then a shooting star
/// crosses the sky (`SmoothShootingStars`); `SWAY_AURORA_EVENT=shootingStar`
/// sends one at launch.
package final class AuroraTheme: Theme {
    package let backgroundColor = NSColor(calibratedRed: 0.01, green: 0.02, blue: 0.05, alpha: 1)

    enum Tuning {
        /// The clock starts over after this many seconds (a day), before
        /// the shader's float time loses the precision its noise needs.
        static let clockWrap: Double = 86_400
        /// The mouse travels this far over the lake between two rings, in points.
        static let rippleSpacing: CGFloat = 45
        /// Mouse speed, in points per second, that gives a full-strength ring.
        static let fullSpeed: CGFloat = 500
        static let weakest: CGFloat = 0.35
        /// Seconds a ring lasts. Must match `RIPPLE_LIFE`.
        static let rippleLife: CGFloat = 4
        /// How often a shooting star comes, 0 … 1.
        static let shootingStars: CGFloat = 0.8
    }

    private struct Ripple {
        var center: CGPoint
        var age: CGFloat
        var strength: CGFloat
    }

    private var size: CGSize = .zero
    /// Starts somewhere else each time, so each launch shows other lights.
    private var clock = Double.random(in: 0..<3_600)
    private var ripples: [Ripple?] = Array(repeating: nil, count: AuroraSky.rippleSlots)
    private var lastMouse: CGPoint?
    private var lastMouseTime: CGFloat = 0
    private let shootingStars = SmoothShootingStars(
        seed: 0xA_0207 ^ (ProcessInfo.processInfo.environment["SWAY_TIME"] != nil ? 0 : UInt64(Date().timeIntervalSince1970)))

    private let timeUniform = SKUniform(name: "u_t", float: 0)
    private let rippleUniforms = (0..<AuroraSky.rippleSlots).map {
        SKUniform(name: "u_r\($0)", vectorFloat4: vector_float4(0, 0, 0, 0))
    }

    package init() {}

    package func build(in scene: SKScene) {
        size = scene.size
        let sky = SKSpriteNode(color: .black, size: size)
        sky.anchorPoint = .zero
        sky.position = .zero
        sky.zPosition = -1
        sky.shader = SKShader(source: AuroraSky.source, uniforms: [
            SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height))),
            timeUniform,
        ] + rippleUniforms)
        scene.addChild(sky)
        shootingStars.build(in: scene, size: size, zPosition: 0)
        shootingStars.welcome = Tuning.shootingStars
        if ProcessInfo.processInfo.environment["SWAY_AURORA_EVENT"] == "shootingStar" {
            shootingStars.shoot()
        }
    }

    package func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        clock = (clock + Double(dt)).truncatingRemainder(dividingBy: Tuning.clockWrap)
        timeUniform.floatValue = Float(clock)
        stir(mouse, time: time, dt: dt)
        let rippling = age(dt: dt)
        let shooting = shootingStars.update(dt: dt)
        return rippling || shooting
    }

    // MARK: - Ripples

    /// Drops a ring every `rippleSpacing` the mouse travels over the lake,
    /// stronger the faster it goes.
    private func stir(_ mouse: CGPoint?, time: CGFloat, dt: CGFloat) {
        guard let mouse, mouse.y < size.height * AuroraSky.waterline else {
            lastMouse = nil
            return
        }
        guard let last = lastMouse else {
            lastMouse = mouse
            lastMouseTime = time
            return
        }
        let travelled = hypot(mouse.x - last.x, mouse.y - last.y)
        guard travelled >= Tuning.rippleSpacing else { return }
        let speed = travelled / max(time - lastMouseTime, dt, 1.0 / 60)
        let strength = max(min(speed / Tuning.fullSpeed, 1), Tuning.weakest)
        lastMouse = mouse
        lastMouseTime = time
        // A free slot, else the oldest ring makes way.
        let slot = ripples.firstIndex { $0 == nil }
            ?? ripples.indices.max { ripples[$0]!.age < ripples[$1]!.age }!
        ripples[slot] = Ripple(center: mouse, age: 0, strength: strength)
    }

    /// Ages the rings and writes them; returns whether one is still spreading.
    private func age(dt: CGFloat) -> Bool {
        var any = false
        for index in ripples.indices {
            guard var ripple = ripples[index] else { continue }
            ripple.age += dt
            if ripple.age >= Tuning.rippleLife {
                ripples[index] = nil
                rippleUniforms[index].vectorFloat4Value = vector_float4(0, 0, 0, 0)
                continue
            }
            ripples[index] = ripple
            any = true
            let unit = size.height
            rippleUniforms[index].vectorFloat4Value = vector_float4(
                Float(ripple.center.x / unit), Float(ripple.center.y / unit), Float(ripple.age), Float(ripple.strength))
        }
        return any
    }
}
