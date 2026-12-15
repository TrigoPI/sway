import AppKit
import SpriteKit

/// A few glowing mushrooms at the foot of each icon in the Forest theme, by
/// its lower corners, each glowing up and dimming at its own slow pace.
///
/// Where they go and how they look come from a seed taken from the icon's
/// frame, so an icon keeps its mushrooms until it moves; they are laid out
/// again only when icons move, on the art grid. Glowing only swaps a
/// sprite's texture, so most frames write nothing, and it never asks for
/// the full frame rate.
final class IconMushrooms {
    enum Tuning {
        static let seed: UInt64 = 0x3_0057
        static let perIcon = 2...4
        /// How far past an icon area's side a mushroom may stand, in points.
        static let reach: CGFloat = 16
        /// Seconds per glow, and the share of it spent dim.
        static let period: ClosedRange<CGFloat> = 4...9
        static let dimShare: CGFloat = 0.35
    }

    private struct Mushroom {
        let node: SKSpriteNode
        let look: Int
        let period: CGFloat
        let phase: CGFloat
        var lit = true
    }

    private let layer = SKNode()
    private var art: ForestArt!
    private var mushrooms: [Mushroom] = []
    private var pixel: CGFloat = 4

    func build(in parent: SKNode, art: ForestArt, pixel: CGFloat, zPosition: CGFloat) {
        self.art = art
        self.pixel = pixel
        layer.zPosition = zPosition
        parent.addChild(layer)
    }

    /// Gives every icon its mushrooms again. - Parameter obstacles: icon areas in points.
    func layOut(_ obstacles: [CGRect]) {
        layer.removeAllChildren()
        mushrooms.removeAll()
        for rect in obstacles {
            var random = SeededRandom(seed: Tuning.seed, frame: rect)
            // One side gets a cluster, the other maybe one or none.
            let main: CGFloat = Bool.random(using: &random) ? -1 : 1
            for index in 0..<Int.random(in: Tuning.perIcon, using: &random) {
                let side = index == 0 || index % 2 == 1 ? main : -main
                let corner = side < 0 ? rect.minX : rect.maxX
                let x = corner + side * CGFloat.random(in: -Tuning.reach * 0.5...Tuning.reach, using: &random)
                let y = rect.minY + CGFloat.random(in: -6...10, using: &random)
                let look = Int.random(in: 0..<art.mushrooms.count, using: &random)
                let node = SKSpriteNode(texture: art.mushrooms[look].lit)
                node.anchorPoint = CGPoint(x: 0.5, y: 0)
                node.setScale(pixel)
                if Bool.random(using: &random) { node.xScale = -pixel }
                // On the art grid: the texture's middle column on a cell's centre.
                node.position = CGPoint(x: (floor(x / pixel) + 0.5) * pixel, y: floor(y / pixel) * pixel)
                // Lower on screen is nearer: drawn in front.
                node.zPosition = -y / 10_000
                layer.addChild(node)
                mushrooms.append(Mushroom(node: node, look: look,
                                          period: .random(in: Tuning.period, using: &random),
                                          phase: .random(in: 0...1, using: &random)))
            }
        }
    }

    /// Glows each mushroom up and down; never asks for the full frame rate.
    func update(time: CGFloat) {
        for index in mushrooms.indices {
            let one = mushrooms[index]
            let cycle = (time / one.period + one.phase).truncatingRemainder(dividingBy: 1)
            let lit = cycle >= Tuning.dimShare
            guard lit != one.lit else { continue }
            mushrooms[index].lit = lit
            one.node.texture = lit ? art.mushrooms[one.look].lit : art.mushrooms[one.look].dim
        }
    }
}
