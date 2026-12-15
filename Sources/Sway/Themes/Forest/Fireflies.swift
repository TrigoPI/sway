import AppKit
import SpriteKit

/// The Forest theme's fliers: fireflies drifting and blinking, each at its
/// own pace, and a few glowing moths flapping slowly. They wander on slow
/// curves, keep clear of the icons and of the screen's edges, and scatter
/// from a moving mouse. Each casts a halo of light added over the scene,
/// a firefly's waxing and waning with its blink; a halo is a child of its
/// flier, so it moves with no write of its own.
///
/// Drifting is slow enough for the idle frame rate; only fliers fleeing the
/// mouse ask for the full rate. A mouse at rest frightens nothing, so a
/// firefly wandering past the parked pointer does not wake the frame rate.
/// They glide off the art grid, so they move smoothly; a position write is
/// skipped while one has moved under a quarter point, a texture write while
/// its brightness or wing has not changed.
final class Fireflies {
    enum Tuning {
        static let seed: UInt64 = 0xF1_2EF1
        /// Fireflies per million square points.
        static let density: CGFloat = 75
        static let moths = 11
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
        /// Distance from the screen edge at which a flier turns back.
        static let edgeMargin: CGFloat = 70
        /// Seconds per blink of a firefly.
        static let blinkPeriod: ClosedRange<CGFloat> = 2.4...6.5
        /// Wing beats per second of a moth.
        static let flapRate: CGFloat = 2.6
        /// A firefly's light at each of its brightnesses, and a moth's.
        static let fireflyLight: [CGFloat] = [0, 0.3, 0.65, 1]
        static let mothLight: CGFloat = 0.8
    }

    private struct Flier {
        let node: SKSpriteNode
        let halo: SKSpriteNode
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
    }

    private let layer = SKNode()
    private var art: ForestArt!
    private var fliers: [Flier] = []
    private var size: CGSize = .zero
    private var pixel: CGFloat = 4
    private var fields: [ObstacleField] = []
    private var lastMouse: CGPoint?

    func build(in parent: SKNode, size: CGSize, art: ForestArt, pixel: CGFloat, zPosition: CGFloat) {
        self.art = art
        self.size = size
        self.pixel = pixel
        layer.zPosition = zPosition
        parent.addChild(layer)
        var random = SeededRandom(seed: Tuning.seed)
        let fireflies = max(Int(size.width * size.height / 1_000_000 * Tuning.density), 8)
        for index in 0..<(fireflies + Tuning.moths) {
            let isMoth = index >= fireflies
            let tint = Int.random(in: 0..<art.moths.count, using: &random)
            let node = SKSpriteNode(texture: isMoth ? art.moths[tint][0] : art.fireflies[0])
            node.setScale(pixel)
            // Moths over fireflies.
            node.zPosition = isMoth ? 1 : 0
            layer.addChild(node)
            let halo = SKSpriteNode(texture: isMoth ? art.mothHalos[tint] : art.fireflyHalo)
            halo.blendMode = .add
            // Under every flier's body; the node's scale already makes it art pixels.
            halo.zPosition = -0.5 - node.zPosition
            halo.alpha = isMoth ? Tuning.mothLight : 0
            node.addChild(halo)
            // Fireflies keep mostly to the lower part of the wood, near the flowers.
            let position = CGPoint(x: .random(in: 0..<size.width, using: &random),
                                   y: size.height * pow(.random(in: 0.05..<1, using: &random), 1.4))
            fliers.append(Flier(
                node: node, halo: halo, isMoth: isMoth, pace: .random(in: 0.6...1.4, using: &random),
                wanderPhase: .random(in: 0...100, using: &random), position: position,
                heading: .random(in: 0..<(2 * .pi), using: &random),
                period: isMoth ? 1 / Tuning.flapRate : .random(in: Tuning.blinkPeriod, using: &random),
                phase: .random(in: 0...1, using: &random), tint: tint
            ))
            node.position = position
        }
    }

    /// - Parameter obstacles: icon areas in points.
    func layOut(_ obstacles: [CGRect]) {
        fields = obstacles.map { ObstacleField(rect: $0, margin: Tuning.iconMargin) }
    }

    /// - Parameter mouse: the pointer in screen points.
    /// - Returns: whether a flier is fleeing, so it moves at the full frame rate.
    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?) -> Bool {
        let mouseMoves = mouse != nil && lastMouse != nil && mouse != lastMouse
        lastMouse = mouse
        var isActive = false
        for index in fliers.indices {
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
            for field in fields where field.mayReach(one.position, padding: 20) {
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

    /// A push back towards the middle near the screen's edges.
    private func edgePush(at point: CGPoint, speed: CGFloat) -> CGVector {
        let margin = Tuning.edgeMargin
        func push(_ distance: CGFloat) -> CGFloat { max(margin - distance, 0) / margin * speed * 3 }
        return CGVector(dx: push(point.x) - push(size.width - point.x),
                        dy: push(point.y) - push(size.height - point.y))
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
                one.node.texture = art.moths[one.tint][frame]
            }
            // Face where it flies, turning only on a clear change of course.
            if abs(one.velocity.dx) > 4, (one.velocity.dx > 0 ? 1 : -1) != one.facing {
                one.facing = one.velocity.dx > 0 ? 1 : -1
                one.node.xScale = one.facing * pixel
            }
        } else {
            // Glowing up once per period, lit about half the time.
            let glow = pow(0.5 + 0.5 * sin(cycle * 2 * .pi), 1.4)
            let level = min(Int(glow * CGFloat(ForestArt.fireflyLevels)), ForestArt.fireflyLevels - 1)
            if level != one.frame {
                one.frame = level
                one.node.texture = art.fireflies[level]
                one.halo.alpha = Tuning.fireflyLight[level]
            }
        }
    }
}
