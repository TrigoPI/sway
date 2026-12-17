import AppKit
import SpriteKit

/// Fireflies drifting and blinking, each at its own pace, and optionally a
/// few glowing moths flapping slowly. They wander on slow curves over the
/// area their `Look` gives, keep clear of the icons and of that area's edges,
/// and scatter from a moving mouse. `setIntensity` lets a theme bring them
/// out at nightfall: a share of them comes out, dimmed, and none costs
/// anything.
///
/// Drifting is slow enough for the idle frame rate; only fliers fleeing the
/// mouse ask for the full rate. A mouse at rest frightens nothing, so a
/// firefly wandering past the parked pointer does not wake the frame rate.
/// They glide off the art grid, so they move smoothly; a position write is
/// skipped while one has moved under a quarter point, a texture write while
/// its brightness or wing has not changed.
final class Fireflies {
    /// Where the fliers roam and how many there are; the way they fly is the
    /// same for every look.
    struct Look {
        let seed: UInt64
        /// Fireflies per million square points of `area`.
        let density: CGFloat
        /// Glowing moths among them; the moths' textures must be given then.
        let moths: Int
        /// Where they roam, for a screen of a given size, in its points.
        let area: (CGSize) -> CGRect
        /// How much they keep to the bottom of the area: a flier starts at
        /// a height drawn from `pow(random, lowness)`, 1 for anywhere.
        let lowness: CGFloat
        /// Distance from the area's edge at which a flier turns back.
        let edgeMargin: CGFloat
        /// How they are drawn over the scene: `.add` makes their light add
        /// to whatever lies behind, so it glows however dark that is.
        var blendMode: SKBlendMode = .alpha

        /// The Forest's: all over the screen, mostly in the lower part of the
        /// wood, near the flowers, with moths.
        static let forest = Look(seed: 0xF1_2EF1, density: 75, moths: 11,
                                 area: { CGRect(origin: .zero, size: $0) }, lowness: 1.4, edgeMargin: 70)
    }

    enum Tuning {
        /// Drifting speed, in points per second, before each flier's own pace.
        static let fireflySpeed: CGFloat = 16
        static let mothSpeed: CGFloat = 28
        static let fleeSpeed: CGFloat = 240
        /// How close the mouse comes before a flier flees.
        static let fleeRadius: CGFloat = 160
        /// How fast a frightened flier calms down, per second.
        static let calming: CGFloat = 1.1
        /// Panic under which a flier only drifts.
        static let calm: CGFloat = 0.04
        /// How fast a flier's velocity follows where it wants to go, per second.
        static let steering: CGFloat = 2.5
        /// How far beyond an icon area fliers keep away, in points.
        static let iconMargin: CGFloat = 24
        /// Seconds per blink of a firefly.
        static let blinkPeriod: ClosedRange<CGFloat> = 2.4...6.5
        /// Wing beats per second of a moth.
        static let flapRate: CGFloat = 2.6
    }

    private struct Flier {
        let node: SKSpriteNode
        let isMoth: Bool
        let pace: CGFloat
        let wanderPhase: CGFloat
        var position: CGPoint
        var velocity: CGVector = .zero
        var heading: CGFloat
        var panic: CGFloat = 0
        /// A firefly's blink, or a moth's wing beat.
        let period: CGFloat
        let phase: CGFloat
        /// A moth's colour.
        let tint: Int
        /// The texture shown: a firefly's brightness, or a moth's wing.
        var frame = -1
        var facing: CGFloat = 1
        /// The intensity from which it is out, so a dimmer night shows fewer.
        let threshold: CGFloat
    }

    private let look: Look
    private let layer = SKNode()
    private var fireflyTextures: [SKTexture] = []
    private var mothTextures: [[SKTexture]] = []
    private var fliers: [Flier] = []
    private var area: CGRect = .zero
    private var pixel: CGFloat = 4
    private var fields: [ObstacleField] = []
    private var personFields: [ObstacleField] = []
    /// Both, joined when either changes rather than for each flier.
    private var allFields: [ObstacleField] = []
    private var lastMouse: CGPoint?
    private var intensity: CGFloat = 1

    init(look: Look) {
        self.look = look
    }

    /// - Parameters:
    ///   - fireflies: a firefly's textures from nearly out to its brightest,
    ///     as `drawing(level:)` draws them.
    ///   - moths: `moths[tint][frame]`, frame 0 with the wings open; may be
    ///     empty when the look has no moths.
    func build(in parent: SKNode, size: CGSize, fireflies: [SKTexture], moths: [[SKTexture]],
               pixel: CGFloat, zPosition: CGFloat) {
        precondition(look.moths == 0 || !moths.isEmpty, "a look with moths needs their textures")
        fireflyTextures = fireflies
        mothTextures = moths
        area = look.area(size)
        self.pixel = pixel
        layer.zPosition = zPosition
        parent.addChild(layer)
        var random = SeededRandom(seed: look.seed)
        let count = max(Int(area.width * area.height / 1_000_000 * look.density), 8)
        for index in 0..<(count + look.moths) {
            let isMoth = index >= count
            let tint = moths.isEmpty ? 0 : Int.random(in: 0..<moths.count, using: &random)
            let node = SKSpriteNode(texture: isMoth ? moths[tint][0] : fireflies[0])
            node.setScale(pixel)
            node.blendMode = look.blendMode
            // Moths over fireflies.
            node.zPosition = isMoth ? 1 : 0
            layer.addChild(node)
            let position = CGPoint(
                x: area.minX + .random(in: 0..<area.width, using: &random),
                y: area.minY + area.height * pow(.random(in: 0.05..<1, using: &random), look.lowness)
            )
            fliers.append(Flier(
                node: node, isMoth: isMoth, pace: .random(in: 0.6...1.4, using: &random),
                wanderPhase: .random(in: 0...100, using: &random), position: position,
                heading: .random(in: 0..<(2 * .pi), using: &random),
                period: isMoth ? 1 / Tuning.flapRate : .random(in: Tuning.blinkPeriod, using: &random),
                phase: .random(in: 0...1, using: &random), tint: tint,
                // Spread evenly over 0..<1 whatever the count, without
                // drawing from `random`, so the fliers stay where they were.
                threshold: (CGFloat(index) * 0.618034).truncatingRemainder(dividingBy: 1)
            ))
            node.position = position
        }
    }

    /// - Parameter obstacles: icon areas in points.
    func layOut(_ obstacles: [CGRect]) {
        fields = obstacles.map { ObstacleField(rect: $0, margin: Tuning.iconMargin) }
        allFields = fields + personFields
    }

    /// - Parameter areas: what a person covers, in points; fliers keep out
    ///   of it as they do of the icons. Can change every frame.
    func setPersonAreas(_ areas: [CGRect]) {
        personFields = areas.map { ObstacleField(rect: $0, margin: Tuning.iconMargin) }
        allFields = fields + personFields
    }

    /// Brings the fliers out or sends them away, 0 (none) to 1 (all of them,
    /// the default): at 0.5 about half of them fly, at half their brightness.
    /// Those that are not out are hidden and not moved, so at 0 they cost
    /// nothing. Meant to change now and then, not every frame.
    func setIntensity(_ value: CGFloat) {
        let value = min(max(value, 0), 1)
        guard value != intensity else { return }
        intensity = value
        layer.isHidden = value == 0
        layer.alpha = value
        for one in fliers {
            let isOut = one.threshold < value
            if one.node.isHidden == isOut { one.node.isHidden = !isOut }
        }
    }

    /// - Parameter mouse: the pointer in screen points.
    /// - Returns: whether a flier is fleeing, so it moves at the full frame rate.
    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?) -> Bool {
        let mouseMoves = mouse != nil && lastMouse != nil && mouse != lastMouse
        lastMouse = mouse
        guard intensity > 0 else { return false }
        var isActive = false
        for index in fliers.indices where fliers[index].threshold < intensity {
            var one = fliers[index]
            // Wander: the heading drifts on two slow curves.
            let wander = 0.7 * sin(time * 0.29 + one.wanderPhase) + 0.5 * sin(time * 0.83 + one.wanderPhase * 1.7)
            one.heading += wander * dt * (one.isMoth ? 1.4 : 2.2)
            let speed = (one.isMoth ? Tuning.mothSpeed : Tuning.fireflySpeed) * one.pace
            var desire = CGVector(dx: cos(one.heading) * speed, dy: sin(one.heading) * speed)

            if mouseMoves, let mouse {
                let distance = hypot(one.position.x - mouse.x, one.position.y - mouse.y)
                if distance < Tuning.fleeRadius {
                    one.panic = max(one.panic, 1 - distance / Tuning.fleeRadius * 0.6)
                }
            }
            if one.panic > 0, let mouse {
                let away = repulsion(from: mouse, at: one.position, radius: Tuning.fleeRadius * 1.5, strength: 1)
                let length = max(hypot(away.dx, away.dy), 0.001)
                desire.dx += away.dx / length * Tuning.fleeSpeed * one.panic
                desire.dy += away.dy / length * Tuning.fleeSpeed * one.panic
            }
            for field in allFields where field.mayReach(one.position, padding: 20) {
                desire += repulsion(from: field.center, at: one.position, radius: field.radius + 20,
                                    strength: speed * 4)
            }
            desire += edgePush(at: one.position, speed: speed)

            let follow = min(dt * Tuning.steering * (1 + one.panic * 3), 1)
            one.velocity.dx += (desire.dx - one.velocity.dx) * follow
            one.velocity.dy += (desire.dy - one.velocity.dy) * follow
            // Turn the wander's heading towards where it actually goes, so an
            // edge or an icon does not hold it against them.
            let course = atan2(one.velocity.dy, one.velocity.dx)
            one.heading += atan2(sin(course - one.heading), cos(course - one.heading)) * min(dt * 2, 1)
            one.position.x += one.velocity.dx * dt
            one.position.y += one.velocity.dy * dt
            one.panic = max(one.panic - Tuning.calming * dt, 0)
            if one.panic > Tuning.calm { isActive = true }

            draw(&one, time: time)
            fliers[index] = one
        }
        return isActive
    }

    /// A push back towards the middle near the area's edges.
    private func edgePush(at point: CGPoint, speed: CGFloat) -> CGVector {
        let margin = look.edgeMargin
        func push(_ distance: CGFloat) -> CGFloat { max(margin - distance, 0) / margin * speed * 3 }
        return CGVector(dx: push(point.x - area.minX) - push(area.maxX - point.x),
                        dy: push(point.y - area.minY) - push(area.maxY - point.y))
    }

    private func draw(_ one: inout Flier, time: CGFloat) {
        let last = one.node.position
        if abs(one.position.x - last.x) >= 0.25 || abs(one.position.y - last.y) >= 0.25 {
            one.node.position = one.position
        }
        let cycle = (time / one.period + one.phase).truncatingRemainder(dividingBy: 1)
        if one.isMoth {
            let frame = cycle < 0.5 ? 0 : 1
            if frame != one.frame {
                one.frame = frame
                one.node.texture = mothTextures[one.tint][frame]
            }
            // Face where it flies, turning only on a clear change of course.
            if abs(one.velocity.dx) > 4, (one.velocity.dx > 0 ? 1 : -1) != one.facing {
                one.facing = one.velocity.dx > 0 ? 1 : -1
                one.node.xScale = one.facing * pixel
            }
        } else {
            // Glowing up once per period, lit about half the time.
            let glow = pow(0.5 + 0.5 * sin(cycle * 2 * .pi), 1.4)
            let levels = fireflyTextures.count
            let level = min(Int(glow * CGFloat(levels)), levels - 1)
            if level != one.frame {
                one.frame = level
                one.node.texture = fireflyTextures[level]
            }
        }
    }

    // MARK: - Drawing

    /// A firefly's textures, from nearly out to its brightest, packed in an
    /// atlas of their own, for a theme that has no atlas to put them in.
    static func textures() -> [SKTexture] {
        var images: [String: CGImage] = [:]
        for level in 0..<levels { images["firefly\(level)"] = drawing(level: level).image() }
        let packed = Bitmap.atlas(images, filtering: .nearest)
        return (0..<levels).map { packed["firefly\($0)"]! }
    }

    /// Firefly brightnesses, from nearly out to a bright cross.
    static let levels = 4

    /// A firefly in pixel art, 7 art pixels square with its light in the
    /// middle: a dim dot when nearly out, a cross of light at its brightest
    /// (`levels - 1`).
    static func drawing(level: Int) -> PixelCanvas {
        var canvas = PixelCanvas(width: 7, height: 7)
        let c = 3
        let cores = [Pixel(0x56682A), Pixel(0xC8E060), Pixel(0xF2FFB0), Pixel(0xFFFFE4)]
        canvas.set(c, c, cores[level])
        if level >= 2 {
            let near = level == 3 ? Pixel(0xDCEE7E) : Pixel(0x86AC3E)
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] { canvas.set(c + dx, c + dy, near) }
        }
        if level == 3 {
            for (dx, dy) in [(2, 0), (-2, 0), (0, 2), (0, -2)] { canvas.set(c + dx, c + dy, Pixel(0x6E9236)) }
            for (dx, dy) in [(1, 1), (1, -1), (-1, 1), (-1, -1)] { canvas.set(c + dx, c + dy, Pixel(0x5A7A30)) }
        }
        return canvas
    }
}
