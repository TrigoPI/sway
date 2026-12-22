import AppKit
import SpriteKit
import simd

/// A zen garden seen from above, at the screen's full resolution: raked
/// sand in parallel lines, the desktop icons on patches of grass with
/// rings raked around them, and a few stones of the garden's own, in beds
/// of moss, where no icon is. A stream (`ZenStream`) winds down
/// the left, among plants (`ZenPlants`) and tall grass (`ZenGrass`) that
/// sway a little and bend as the mouse brushes them (`ZenBrush`). The shade
/// of leaves drifts over a corner. The mouse rakes a groove through the
/// sand that fills in slowly (`ZenRake`); only raking, and plants still
/// swinging, keep the full frame rate. Now and then a maple leaf falls
/// and lies on the sand a while (`ZenLeaves`); `SWAY_ZEN_EVENT=leaf` drops
/// one at launch.
///
/// One full-screen sprite draws it all with a fragment shader (`ZenSand`)
/// over the stones' field (`ZenStones`), worked out again only when the
/// icons move; the CPU only hands it the time and the groove.
package final class ZenGardenTheme: Theme {
    package let backgroundColor = NSColor(calibratedRed: 0.75, green: 0.70, blue: 0.62, alpha: 1)

    enum Tuning {
        /// The clock starts over after this many seconds (a day), before
        /// the shader's float time loses the precision its noise needs.
        static let clockWrap: Double = 86_400
    }

    private var size: CGSize = .zero
    private var garden: SKSpriteNode?
    private var icons: [CGRect]?
    private var stream: ZenStream?
    private var course: ZenStones.Course?
    private let waterUniform = SKUniform(name: "u_water", texture: nil)
    /// Starts somewhere else each time, so each launch shows other shade.
    private var clock = Double.random(in: 0..<3_600)

    private let rake = ZenRake()
    private let plants = ZenPlants()
    private let grass = ZenGrass()
    private var brush = ZenBrush()
    /// Each launch drops its own leaves, but the same ones while
    /// `SWAY_TIME` is set, so a check sees the same each time.
    private let leaves = ZenLeaves(seed: ProcessInfo.processInfo.environment["SWAY_TIME"] != nil
        ? 0 : UInt64(Date().timeIntervalSince1970))
    private let timeUniform = SKUniform(name: "u_t", float: 0)

    package init() {}

    package func build(in scene: SKScene) {
        size = scene.size
        rake.build(size: size)
        let stream = ZenStream(size: size)
        self.stream = stream
        course = ZenStones.Course(stream: stream, size: size)
        let sprite = SKSpriteNode(color: .black, size: size)
        sprite.anchorPoint = .zero
        sprite.position = .zero
        sprite.zPosition = -1
        sprite.shader = SKShader(source: ZenSand.source, uniforms: [
            SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height))),
            timeUniform,
            waterUniform,
            rake.texture,
            SKUniform(name: "u_rake_extent", vectorFloat2: vector_float2(Float(rake.extent.width), Float(rake.extent.height))),
            SKUniform(name: "u_rake_texel", vectorFloat2: vector_float2(1 / Float(rake.texels.width), 1 / Float(rake.texels.height))),
        ])
        scene.addChild(sprite)
        garden = sprite
        grass.build(in: scene, zPosition: 0.2)
        plants.build(in: scene, size: size, stream: stream, zPosition: 2)
        layOut(icons: [])
        leaves.build(in: scene, size: size, zPosition: 1)
        if ProcessInfo.processInfo.environment["SWAY_ZEN_EVENT"] == "leaf" {
            leaves.drop(avoiding: [])
        }
    }

    package func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        clock = (clock + Double(dt)).truncatingRemainder(dividingBy: Tuning.clockWrap)
        timeUniform.floatValue = Float(clock)
        layOut(icons: obstacles)
        brush.update(mouse: mouse, dt: dt)
        let brushed = plants.update(dt: dt, time: time, brush: brush)
        let swinging = grass.update(dt: dt, time: time, brush: brush)
        let raking = rake.update(dt: dt, mouse: mouse)
        let falling = leaves.update(dt: dt, mouse: mouse, icons: obstacles, stream: stream)
        return raking || falling || brushed || swinging
    }

    /// Lays the garden out again around the icons, if they moved.
    private func layOut(icons: [CGRect]) {
        guard icons != self.icons, let garden, let stream, let course else { return }
        self.icons = icons
        let stones = ZenStones.stones(icons: icons, stream: stream, in: size)
        let textures = ZenStones.textures(for: stones, icons: icons.count, course: course)
        garden.texture = textures.field
        garden.size = size
        waterUniform.textureValue = textures.water
        plants.layOut(icons: icons, size: size)
        grass.layOut(on: textures.ground, size: size)
    }
}
