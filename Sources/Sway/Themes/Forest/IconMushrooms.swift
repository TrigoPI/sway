import AppKit
import SpriteKit

/// A ring of glowing mushrooms around each icon in the Forest theme, each
/// glowing up and dimming at its own slow pace.
///
/// Where they go and how they look come from a seed taken from the icon's
/// frame, so an icon keeps its mushrooms until it moves; they are laid out
/// again only when icons move, on the art grid. Glowing only swaps a
/// sprite's texture, so most frames write nothing, and it never asks for
/// the full frame rate.
final class IconMushrooms {
    enum Tuning {
        static let seed: UInt64 = 0x3_0057
        static let perIcon = 7...10
        /// Gap between the icon area and the ring, in points, sideways and
        /// up and down.
        static let clearance = CGSize(width: 8, height: 4)
        /// How far a mushroom strays outwards from its place on the ring, in points.
        static let jitter: CGFloat = 6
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
            let count = Int.random(in: Tuning.perIcon, using: &random)
            let start = CGFloat.random(in: 0..<(2 * .pi), using: &random)
            let radii = CGSize(width: rect.width / 2 + Tuning.clearance.width,
                               height: rect.height / 2 + Tuning.clearance.height)
            for index in 0..<count {
                // Evenly round the ring, each a little off its place.
                let angle = start + CGFloat(index) / CGFloat(count) * 2 * .pi
                    + .random(in: -0.25...0.25, using: &random)
                let along = CGPoint(x: rect.midX + cos(angle) * radii.width,
                                    y: rect.midY + sin(angle) * radii.height)
                let look = Int.random(in: 0..<art.mushrooms.count, using: &random)
                let node = SKSpriteNode(texture: art.mushrooms[look].lit)
                node.anchorPoint = CGPoint(x: 0.5, y: 0)
                node.setScale(pixel)
                // Out from the icon: below it, the whole mushroom stands under
                // the ring; beside it, it straddles it.
                let tall = node.size.height
                let wide = node.size.width / 2
                // Strays only outwards, so it never covers the icon.
                let out = CGFloat.random(in: 0...Tuning.jitter, using: &random)
                let x = along.x + cos(angle) * (wide + out)
                let y = along.y - tall * (0.5 - 0.5 * sin(angle)) + sin(angle) * out * 0.5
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
