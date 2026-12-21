import AppKit
import SpriteKit
import simd

/// A pastel mountain range at the screen's full resolution: ridges fading
/// into the distance, mist lying in the valleys, a streaked sky and a low
/// sun. It ignores the desktop icons.
///
/// One full-screen sprite draws it all with a fragment shader
/// (`MountainsLandscape`); the CPU only hands it uniforms. The mist and
/// the sky's streaks drift on a slow clock.
final class MountainsTheme: Theme {
    let backgroundColor = NSColor(calibratedRed: 0.55, green: 0.62, blue: 0.78, alpha: 1)

    enum Tuning {
        /// The drift's pace: shader time per second.
        static let driftSpeed: Double = 0.02
        /// The clock starts over after this many seconds (a day), before
        /// the shader's float time loses the precision its noise needs.
        static let clockWrap: Double = 86_400
    }

    private var size: CGSize = .zero
    /// Starts somewhere else each time, so each launch shows other mist.
    private var clock = Double.random(in: 0..<3_600)
    private let timeUniform = SKUniform(name: "u_t", float: 0)
    private let lookUniform = SKUniform(name: "u_look", vectorFloat2: vector_float2(0, 0))

    func build(in scene: SKScene) {
        size = scene.size
        let aspect = Float(size.width / max(size.height, 1))
        let land = SKSpriteNode(texture: MountainsLandscape.profiles(size: size), size: size)
        land.anchorPoint = .zero
        land.position = .zero
        land.zPosition = -1
        land.shader = SKShader(source: MountainsLandscape.source, uniforms: [
            SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height))),
            timeUniform,
            lookUniform,
            SKUniform(name: "u_top", vectorFloat3: SIMD3(0.62, 0.70, 0.80)),
            SKUniform(name: "u_horizon", vectorFloat3: SIMD3(0.93, 0.70, 0.82)),
            SKUniform(name: "u_glow", vectorFloat4: SIMD4(1.0, 0.62, 0.80, 0.55)),
            SKUniform(name: "u_far", vectorFloat3: SIMD3(0.68, 0.60, 0.84)),
            SKUniform(name: "u_mid", vectorFloat3: SIMD3(0.36, 0.62, 0.84)),
            SKUniform(name: "u_near", vectorFloat3: SIMD3(0.05, 0.25, 0.52)),
            SKUniform(name: "u_mist", vectorFloat3: SIMD3(0.80, 0.93, 0.98)),
            SKUniform(name: "u_lit", float: 0.22),
            SKUniform(name: "u_sun", vectorFloat4: SIMD4(aspect * 0.54, 0.6, 0.034, 1)),
        ])
        scene.addChild(land)
    }

    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        // The mist drifts far too slowly to need the full frame rate.
        clock = (clock + Double(dt)).truncatingRemainder(dividingBy: Tuning.clockWrap)
        timeUniform.floatValue = Float(clock * Tuning.driftSpeed)
        return false
    }
}
