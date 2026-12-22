import AppKit
import SpriteKit

/// Maple leaves falling on the zen garden now and then: seen from above, a
/// leaf comes down spinning and swaying, shrinking as it falls away from
/// the eye while its shadow closes in on it, then lies on the sand for a
/// while and fades. A moving mouse brushes a lying leaf along, and one on
/// the stream drifts away with it.
///
/// A falling leaf keeps the full frame rate for its few seconds; one lying
/// still asks for nothing. `SWAY_ZEN_EVENT=leaf` drops one at launch.
final class ZenLeaves {
    enum Tuning {
        static let seed: UInt64 = 0x2E_4AF
        /// Seconds between two leaves, and before the first.
        static let interval: ClosedRange<CGFloat> = 40...110
        static let first: ClosedRange<CGFloat> = 12...35
        /// A leaf's size on the sand, in points.
        static let size: ClosedRange<CGFloat> = 30...40
        /// Seconds a fall lasts.
        static let fall: ClosedRange<CGFloat> = 5...7
        /// How much larger a leaf looks as it starts falling, near the eye.
        static let nearness: CGFloat = 0.8
        /// How far its shadow lies from it as it starts falling, in points
        /// (light from the top left), and once it lies on the sand.
        static let shadowFar = CGVector(dx: 46, dy: -46)
        static let shadowNear = CGVector(dx: 2.5, dy: -2.5)
        /// Seconds a leaf lies on the sand, then fades over `fadeOut`.
        static let rest: ClosedRange<CGFloat> = 70...150
        static let fadeOut: CGFloat = 4
        /// At most this many leaves at once; no new one falls past it.
        static let most = 4
        /// A moving mouse this close, in points, brushes a lying leaf along.
        static let brushReach: CGFloat = 26
        /// How much of the mouse's speed a brushed leaf takes, and how fast it stops.
        static let brush: CGFloat = 0.5
        static let friction: CGFloat = 3
        /// Texture pixels a point at the largest a leaf is drawn.
        static let texelsPerPoint: CGFloat = 2
    }

    private struct Leaf {
        let sprite: SKSpriteNode
        let shadow: SKSpriteNode
        let start: CGPoint
        var spot: CGPoint
        let fall: CGFloat
        let spin: CGFloat
        let sway: CGFloat
        let restAngle: CGFloat
        var age: CGFloat = 0
        var rest: CGFloat
        var velocity = CGVector.zero
        var turning: CGFloat = 0
        var angle: CGFloat
    }

    private let node = SKNode()
    private var size: CGSize = .zero
    private var textures: [(leaf: SKTexture, shadow: SKTexture)] = []
    private var leaves: [Leaf] = []
    private var due: CGFloat = 0
    private var lastMouse: CGPoint?
    private var random: SeededRandom

    init(seed: UInt64) {
        random = SeededRandom(seed: Tuning.seed ^ seed)
    }

    func build(in parent: SKNode, size: CGSize, zPosition: CGFloat) {
        self.size = size
        textures = Self.colors.map { Self.draw(color: $0) }
        node.zPosition = zPosition
        parent.addChild(node)
        due = .random(in: Tuning.first, using: &random)
    }

    /// Drops a leaf now, wherever the icons leave room.
    func drop(avoiding icons: [CGRect]) {
        guard leaves.count < Tuning.most else { return }
        var spot = CGPoint.zero
        for _ in 0..<10 {
            spot = CGPoint(x: .random(in: 60...(size.width - 60), using: &random),
                           y: .random(in: 60...(size.height - 60), using: &random))
            if !icons.contains(where: { $0.insetBy(dx: -24, dy: -24).contains(spot) }) { break }
        }
        let look = textures[Int.random(in: 0..<textures.count, using: &random)]
        let side = CGFloat.random(in: Tuning.size, using: &random)
        let sprite = SKSpriteNode(texture: look.leaf, size: CGSize(width: side, height: side))
        let shadow = SKSpriteNode(texture: look.shadow, size: CGSize(width: side, height: side))
        shadow.zPosition = -0.5
        sprite.alpha = 0
        shadow.alpha = 0
        node.addChild(shadow)
        node.addChild(sprite)
        let angle = CGFloat.random(in: 0..<(2 * .pi), using: &random)
        // It comes in from a little upwind, drifting down onto its spot.
        let start = CGPoint(x: spot.x + .random(in: -90...90, using: &random),
                            y: spot.y + .random(in: 20...110, using: &random))
        leaves.append(Leaf(
            sprite: sprite, shadow: shadow, start: start, spot: spot,
            fall: .random(in: Tuning.fall, using: &random),
            spin: .random(in: 2.5...5.5, using: &random) * (Bool.random(using: &random) ? 1 : -1),
            sway: .random(in: 16...30, using: &random) * (Bool.random(using: &random) ? 1 : -1),
            restAngle: angle,
            rest: .random(in: Tuning.rest, using: &random),
            angle: angle))
    }

    /// Advances the leaves; returns whether one is falling or sliding.
    func update(dt: CGFloat, mouse: CGPoint?, icons: [CGRect], stream: ZenStream?) -> Bool {
        due -= dt
        if due <= 0 {
            due = .random(in: Tuning.interval, using: &random)
            drop(avoiding: icons)
        }
        let stroke: CGVector? = {
            guard let mouse, let last = lastMouse, dt > 0 else { return nil }
            let v = CGVector(dx: (mouse.x - last.x) / dt, dy: (mouse.y - last.y) / dt)
            return v.dx == 0 && v.dy == 0 ? nil : v
        }()
        lastMouse = mouse

        var moving = false
        for index in leaves.indices.reversed() {
            var leaf = leaves[index]
            leaf.age += dt
            if leaf.age < leaf.fall {
                place(&leaf, falling: leaf.age / leaf.fall)
                moving = true
            } else {
                if let stroke, let mouse,
                   hypot(mouse.x - leaf.spot.x, mouse.y - leaf.spot.y) < Tuning.brushReach {
                    leaf.velocity = CGVector(dx: stroke.dx * Tuning.brush, dy: stroke.dy * Tuning.brush)
                    leaf.turning = (stroke.dx - stroke.dy) * 0.004
                }
                let speed = hypot(leaf.velocity.dx, leaf.velocity.dy)
                if speed > 1 {
                    leaf.spot.x = min(max(leaf.spot.x + leaf.velocity.dx * dt, 0), size.width)
                    leaf.spot.y = min(max(leaf.spot.y + leaf.velocity.dy * dt, 0), size.height)
                    leaf.angle += leaf.turning * dt
                    let keep = exp(-Tuning.friction * dt)
                    leaf.velocity.dx *= keep
                    leaf.velocity.dy *= keep
                    leaf.turning *= keep
                    moving = true
                }
                // On the water it drifts away, slowly enough for the idle frame rate.
                if let stream, !icons.contains(where: { $0.insetBy(dx: -18, dy: -18).contains(leaf.spot) }) {
                    let water = stream.water(at: leaf.spot)
                    if water.distance < 0 {
                        // Kept off the banks, or it would run aground in a bend.
                        let slope = CGVector(dx: stream.water(at: CGPoint(x: leaf.spot.x + 1, y: leaf.spot.y)).distance - water.distance,
                                             dy: stream.water(at: CGPoint(x: leaf.spot.x, y: leaf.spot.y + 1)).distance - water.distance)
                        let push = min(max((water.distance + 16) / 16, 0), 1)
                        leaf.spot.x += (water.direction.dx - slope.dx * push) * ZenStream.Tuning.speed * dt
                        leaf.spot.y += (water.direction.dy - slope.dy * push) * ZenStream.Tuning.speed * dt
                        leaf.angle += 0.12 * dt
                    }
                }
                place(&leaf, falling: 1)
                let left = leaf.fall + leaf.rest - leaf.age
                if left <= 0 {
                    leaf.sprite.removeFromParent()
                    leaf.shadow.removeFromParent()
                    leaves.remove(at: index)
                    continue
                }
                if left < Tuning.fadeOut {
                    leaf.sprite.alpha = left / Tuning.fadeOut
                    leaf.shadow.alpha = Self.shadowAlpha * left / Tuning.fadeOut
                }
            }
            leaves[index] = leaf
        }
        return moving
    }

    private static let shadowAlpha: CGFloat = 0.32

    /// Sets a leaf where it is in its fall, from 0 (just in view) to 1 (on the sand).
    private func place(_ leaf: inout Leaf, falling k: CGFloat) {
        // Slows as it comes down; height above the sand from 1 to 0.
        let eased = 1 - (1 - k) * (1 - k)
        let height = 1 - eased
        let x = leaf.start.x + (leaf.spot.x - leaf.start.x) * eased
            + leaf.sway * sin(k * .pi * 2.6) * height
        let y = leaf.start.y + (leaf.spot.y - leaf.start.y) * eased
        let angle = leaf.angle + leaf.spin * height * height
        leaf.sprite.position = CGPoint(x: x, y: y)
        leaf.sprite.zRotation = angle
        leaf.sprite.setScale(1 + Tuning.nearness * height)
        // Its shadow lies on the sand: offset by its height, and softer then.
        let offset = CGVector(
            dx: Tuning.shadowNear.dx + (Tuning.shadowFar.dx - Tuning.shadowNear.dx) * height,
            dy: Tuning.shadowNear.dy + (Tuning.shadowFar.dy - Tuning.shadowNear.dy) * height)
        leaf.shadow.position = CGPoint(x: x + offset.dx, y: y + offset.dy)
        leaf.shadow.zRotation = angle
        leaf.shadow.setScale(1 + 0.25 * height)
        if k < 1 {
            let appear = min(k / 0.15, 1)
            leaf.sprite.alpha = appear
            leaf.shadow.alpha = Self.shadowAlpha * appear * (1 - 0.6 * height)
        }
    }

    // MARK: - Drawing

    private static let colors: [(NSColor, NSColor)] = [
        (NSColor(srgbRed: 0.72, green: 0.10, blue: 0.08, alpha: 1), NSColor(srgbRed: 0.90, green: 0.26, blue: 0.12, alpha: 1)),
        (NSColor(srgbRed: 0.86, green: 0.28, blue: 0.08, alpha: 1), NSColor(srgbRed: 0.97, green: 0.50, blue: 0.16, alpha: 1)),
        (NSColor(srgbRed: 0.88, green: 0.52, blue: 0.10, alpha: 1), NSColor(srgbRed: 0.98, green: 0.74, blue: 0.26, alpha: 1)),
    ]

    /// A Japanese maple leaf, its tip up, filling the texture, and its
    /// shadow: the same shape, blurred.
    private static func draw(color: (NSColor, NSColor)) -> (leaf: SKTexture, shadow: SKTexture) {
        let side = Int((Tuning.size.upperBound * (1 + Tuning.nearness) * Tuning.texelsPerPoint).rounded(.up))
        let s = CGFloat(side)
        let center = CGPoint(x: s / 2, y: s * 0.46)
        let radius = s * 0.44
        let path = leafPath(center: center, radius: radius)

        let leaf = Bitmap.context(width: side, height: side)
        leaf.saveGState()
        leaf.addPath(path)
        leaf.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: [color.1.cgColor, color.0.cgColor] as CFArray, locations: [0, 1])!
        leaf.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                endCenter: center, endRadius: radius, options: .drawsAfterEndLocation)
        // Veins from the stem to each tip.
        leaf.setStrokeColor(color.0.blended(withFraction: 0.45, of: .black)!.withAlphaComponent(0.45).cgColor)
        leaf.setLineWidth(s * 0.012)
        leaf.setLineCap(.round)
        for lobe in lobes {
            let angle = lobe.angle * .pi / 180
            leaf.move(to: center)
            leaf.addLine(to: CGPoint(x: center.x + cos(angle) * radius * lobe.length * 0.85,
                                     y: center.y + sin(angle) * radius * lobe.length * 0.85))
        }
        leaf.strokePath()
        leaf.restoreGState()
        // The stem.
        leaf.setStrokeColor(color.0.blended(withFraction: 0.3, of: .black)!.cgColor)
        leaf.setLineWidth(s * 0.018)
        leaf.setLineCap(.round)
        leaf.move(to: center)
        leaf.addLine(to: CGPoint(x: center.x + s * 0.02, y: center.y - radius * 0.95))
        leaf.strokePath()

        // The shadow: the shape drawn off the bitmap, its blurred shadow cast back onto it.
        let shadow = Bitmap.context(width: side, height: side)
        let away = s * 4
        shadow.setShadow(offset: CGSize(width: -away, height: 0), blur: s * 0.05,
                         color: NSColor.black.cgColor)
        shadow.translateBy(x: away, y: 0)
        shadow.addPath(path)
        shadow.setFillColor(NSColor.black.cgColor)
        shadow.fillPath()

        return (Bitmap.texture(leaf, filtering: .linear), Bitmap.texture(shadow, filtering: .linear))
    }

    /// The lobes: their direction in degrees (90 is up) and length against the leaf's radius.
    private static let lobes: [(angle: CGFloat, length: CGFloat)] = [
        (90, 1), (50, 0.9), (130, 0.9), (12, 0.74), (168, 0.74), (-28, 0.46), (208, 0.46),
    ]

    static func leafPath(center: CGPoint, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let steps = 360
        for step in 0...steps {
            let theta = CGFloat(step) / CGFloat(steps) * 2 * .pi
            var r: CGFloat = 0.3
            for lobe in lobes {
                var delta = theta - lobe.angle * .pi / 180
                delta = atan2(sin(delta), cos(delta))
                // A pointed lobe, narrowing to its tip.
                let width: CGFloat = 0.62
                let shape = max(0, 1 - abs(delta) / width)
                // Broad near the middle, drawn to a point at the tip.
                r = max(r, lobe.length * pow(shape, 0.8))
            }
            // Fine teeth along the edges.
            r *= 1 + 0.035 * sin(theta * 70)
            let point = CGPoint(x: center.x + cos(theta) * radius * r, y: center.y + sin(theta) * radius * r)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}
