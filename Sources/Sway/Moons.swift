import AppKit
import SpriteKit

/// A small moon or planet orbiting each icon in the Space theme, on an
/// ellipse just wide enough to clear the icon area. Its look, pace and
/// direction come from a seed taken from the icon's frame, so an icon keeps
/// its moon between launches. The moon steps along the art grid: a node write
/// only happens when it reaches the next art pixel.
final class IconMoons {
    enum Tuning {
        static let seed: UInt64 = 0x40_0715
        /// Gap between the icon area and the orbit, in points, sideways and
        /// up and down.
        static let clearance = CGSize(width: 26, height: 14)
        /// Seconds per orbit.
        static let period: ClosedRange<CGFloat> = 26...44
    }

    private struct Moon {
        let node: SKSpriteNode
        let center: CGPoint
        let radii: CGSize
        /// Radians per second; negative turns clockwise.
        let speed: CGFloat
        let phase: CGFloat
    }

    private let layer = SKNode()
    private var art: SpaceArt!
    private var moons: [Moon] = []
    private var pixel: CGFloat = 4

    func build(in parent: SKNode, art: SpaceArt, pixel: CGFloat, zPosition: CGFloat) {
        self.art = art
        self.pixel = pixel
        layer.zPosition = zPosition
        parent.addChild(layer)
    }

    /// Gives every icon its moon again. - Parameter obstacles: icon areas in points.
    func layOut(_ obstacles: [CGRect]) {
        layer.removeAllChildren()
        moons.removeAll()
        for rect in obstacles {
            let x = UInt64(bitPattern: Int64(rect.minX.rounded())), y = UInt64(bitPattern: Int64(rect.minY.rounded()))
            var random = SeededRandom(seed: Tuning.seed ^ (x &* 0x9E37_79B9) ^ (y &* 0x85EB_CA6B))
            let look = art.moons[Int.random(in: 0..<art.moons.count, using: &random)]
            let node = SKSpriteNode(texture: look.texture)
            node.setScale(pixel)
            layer.addChild(node)
            let body = CGFloat(look.radius) * pixel
            let period = CGFloat.random(in: Tuning.period, using: &random)
            moons.append(Moon(
                node: node,
                center: CGPoint(x: rect.midX, y: rect.midY),
                radii: CGSize(width: rect.width / 2 + Tuning.clearance.width + body,
                              height: rect.height / 2 + Tuning.clearance.height + body),
                speed: (Bool.random(using: &random) ? 1 : -1) * 2 * .pi / period,
                phase: .random(in: 0..<(2 * .pi), using: &random)
            ))
        }
    }

    /// Moves each moon along its orbit; never asks for the full frame rate.
    func update(time: CGFloat) {
        for moon in moons {
            let angle = moon.phase + (moon.speed * time).truncatingRemainder(dividingBy: 2 * .pi)
            let point = CGPoint(x: moon.center.x + cos(angle) * moon.radii.width,
                                y: moon.center.y + sin(angle) * moon.radii.height)
            let snapped = CGPoint(x: (floor(point.x / pixel) + 0.5) * pixel,
                                  y: (floor(point.y / pixel) + 0.5) * pixel)
            if snapped != moon.node.position { moon.node.position = snapped }
        }
    }
}
