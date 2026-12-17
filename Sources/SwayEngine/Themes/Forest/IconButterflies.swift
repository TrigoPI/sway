import AppKit
import SpriteKit

/// Two or three glowing butterflies fluttering around each icon in the
/// Forest theme, each on its own loop just wide enough to clear the icon
/// area, bobbing as it flaps and facing the way it flies. Their colours,
/// pace and direction come from a seed taken from the icon's frame, so an
/// icon keeps its butterflies until it moves.
///
/// They glide off the art grid, so they move smoothly; a position write is
/// skipped while one has moved under a quarter point, a texture write while
/// its wing has not changed. They never ask for the full frame rate.
final class IconButterflies {
    enum Tuning {
        static let seed: UInt64 = 0xB_077E
        static let perIcon = 2...3
        /// Gap between the icon area and the loop, in points, sideways and
        /// up and down; each butterfly adds up to `spread` to it.
        static let clearance = CGSize(width: 18, height: 14)
        static let spread: CGFloat = 16
        /// Seconds per loop.
        static let period: ClosedRange<CGFloat> = 9...17
        /// How far a butterfly bobs up and down as it flaps, in points.
        static let bob: CGFloat = 5
        /// Wing beats per second.
        static let flapRate: CGFloat = 3
    }

    private struct Butterfly {
        let node: SKSpriteNode
        let tint: Int
        let center: CGPoint
        let radii: CGSize
        /// Radians per second; negative turns clockwise.
        let speed: CGFloat
        let phase: CGFloat
        /// The loop's slow wobble in and out, so it is not a plain ellipse.
        let wobble: CGFloat
        var frame = -1
        var facing: CGFloat = 1
    }

    private let layer = SKNode()
    private var art: ForestArt!
    private var butterflies: [Butterfly] = []
    private var pixel: CGFloat = 4

    func build(in parent: SKNode, art: ForestArt, pixel: CGFloat, zPosition: CGFloat) {
        self.art = art
        self.pixel = pixel
        layer.zPosition = zPosition
        parent.addChild(layer)
    }

    /// Gives every icon its butterflies again. - Parameter obstacles: icon areas in points.
    func layOut(_ obstacles: [CGRect]) {
        layer.removeAllChildren()
        butterflies.removeAll()
        for rect in obstacles {
            var random = SeededRandom(seed: Tuning.seed, frame: rect)
            let count = Int.random(in: Tuning.perIcon, using: &random)
            // Spread evenly round the loop, so they do not bunch up.
            let start = CGFloat.random(in: 0..<(2 * .pi), using: &random)
            for index in 0..<count {
                let tint = Int.random(in: 0..<art.moths.count, using: &random)
                let node = SKSpriteNode(texture: art.moths[tint][0])
                node.setScale(pixel)
                layer.addChild(node)
                let wing = node.size.width / 2
                let extra = CGFloat.random(in: 0...Tuning.spread, using: &random)
                let period = CGFloat.random(in: Tuning.period, using: &random)
                butterflies.append(Butterfly(
                    node: node, tint: tint,
                    center: CGPoint(x: rect.midX, y: rect.midY),
                    radii: CGSize(width: rect.width / 2 + Tuning.clearance.width + wing + extra,
                                  height: rect.height / 2 + Tuning.clearance.height + wing + extra),
                    speed: (Bool.random(using: &random) ? 1 : -1) * 2 * .pi / period,
                    phase: start + CGFloat(index) / CGFloat(count) * 2 * .pi,
                    wobble: .random(in: 0...(2 * .pi), using: &random)
                ))
            }
        }
    }

    /// Moves each butterfly along its loop and flaps its wings; never asks
    /// for the full frame rate.
    func update(time: CGFloat) {
        for index in butterflies.indices {
            var one = butterflies[index]
            let angle = one.phase + (one.speed * time).truncatingRemainder(dividingBy: 2 * .pi)
            // Only ever wider than the loop, so it never crosses the icon.
            let swell = 1 + 0.12 * (0.5 + 0.5 * sin(angle * 3 + one.wobble))
            let beat = time * Tuning.flapRate + one.wobble
            let point = CGPoint(x: one.center.x + cos(angle) * one.radii.width * swell,
                                y: one.center.y + sin(angle) * one.radii.height * swell
                                    + Tuning.bob * sin(beat * 2 * .pi))
            let last = one.node.position
            if abs(point.x - last.x) >= 0.25 || abs(point.y - last.y) >= 0.25 { one.node.position = point }

            let frame = beat.truncatingRemainder(dividingBy: 1) < 0.5 ? 0 : 1
            if frame != one.frame {
                one.frame = frame
                one.node.texture = art.moths[one.tint][frame]
            }
            // Faces the way it goes round: the sign of its sideways speed.
            let facing: CGFloat = -sin(angle) * one.speed >= 0 ? 1 : -1
            if facing != one.facing {
                one.facing = facing
                one.node.xScale = facing * pixel
            }
            butterflies[index] = one
        }
    }
}
