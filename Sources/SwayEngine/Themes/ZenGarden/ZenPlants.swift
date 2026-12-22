import AppKit
import SpriteKit

/// The zen garden's plants, seen from above: a pine on the island,
/// clipped bushes, ferns and grasses along the stream, and foliage
/// reaching in from the corners. Each is drawn once, its shadow baked in,
/// and sways a little about its foot at the idle frame rate; a clipped
/// bush stands still. A plant an icon area comes under is hidden, and so
/// is one whose group of stones is left out.
final class ZenPlants {
    enum Tuning {
        static let seed: UInt64 = 0x9_1A47
        /// Texture pixels a point.
        static let scale: CGFloat = 2
        /// A sway is written once it moves a plant's tip this far, in points.
        static let step: CGFloat = 0.2
    }

    enum Kind {
        case pine
        case bush(flowers: Bool)
        case fern
        case grass
        /// Foliage over the sand, hanging from a corner of the screen: leafy
        /// rosettes, or a maple in its autumn colours.
        case rosettes
        case maple

        /// How far it sways, in radians.
        var sway: CGFloat {
            switch self {
            case .bush: 0
            case .pine: 0.010
            case .fern: 0.030
            case .grass: 0.045
            case .rosettes, .maple: 0.016
            }
        }

        /// Its shadow's offset and blur, in points: longer the taller it stands.
        var shadow: (offset: CGFloat, blur: CGFloat) {
            switch self {
            case .pine: (13, 9)
            case .bush: (7, 6)
            case .fern, .grass: (4, 4)
            case .rosettes, .maple: (20, 12)
            }
        }
    }

    private struct Plant {
        let sprite: SKSpriteNode
        let kind: Kind
        let radius: CGFloat
        let group: ZenStones.Group?
        /// Where it covers the screen, to keep off the icons.
        let cover: CGRect
        let phase: CGFloat
        var written: CGFloat = .infinity
    }

    private let node = SKNode()
    private var plants: [Plant] = []
    private var random = SeededRandom(seed: Tuning.seed)

    func build(in parent: SKNode, size: CGSize, stream: ZenStream, zPosition: CGFloat) {
        node.zPosition = zPosition
        parent.addChild(node)

        let island = ZenStones.Group.island.position(in: size)
        add(.pine, at: CGPoint(x: island.x - 18, y: island.y + 14), radius: 78, group: .island, z: 2)
        add(.bush(flowers: true), at: CGPoint(x: island.x + 60, y: island.y - 34), radius: 22, group: .island)
        let trio = ZenStones.Group.trio.position(in: size)
        add(.bush(flowers: false), at: CGPoint(x: trio.x + 40, y: trio.y + 50), radius: 25, group: .trio)
        add(.fern, at: CGPoint(x: trio.x - 34, y: trio.y - 48), radius: 27, group: .trio)

        // Along the banks: how far down the stream, which side, how far from the water.
        let banks: [(Kind, along: CGFloat, side: CGFloat, out: CGFloat, radius: CGFloat)] = [
            (.bush(flowers: false), 0.175, 1, 22, 24), (.grass, 0.20, -1, 5, 20),
            (.fern, 0.235, -1, 14, 26), (.grass, 0.33, 1, 6, 18),
            (.bush(flowers: true), 0.36, -1, 24, 27), (.bush(flowers: false), 0.405, -1, 20, 19),
            (.fern, 0.475, 1, 16, 25), (.grass, 0.52, -1, 5, 19),
            (.bush(flowers: false), 0.555, -1, 21, 23), (.grass, 0.645, -1, 6, 18),
            (.fern, 0.68, 1, 15, 23), (.bush(flowers: true), 0.80, 1, 22, 25), (.grass, 0.83, -1, 5, 20),
        ]
        for b in banks {
            add(b.0, at: stream.bank(along: b.along, side: b.side, out: b.out), radius: b.radius)
        }

        add(.maple, at: CGPoint(x: -14, y: size.height + 14), radius: 270, z: 3)
        add(.rosettes, at: CGPoint(x: size.width + 14, y: -14), radius: 250, z: 3)
        add(.rosettes, at: CGPoint(x: size.width * 0.80, y: size.height + 60), radius: 190, z: 3)
    }

    private func add(_ kind: Kind, at point: CGPoint, radius: CGFloat, group: ZenStones.Group? = nil, z: CGFloat = 1) {
        var cover = CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
        switch kind {
        case .rosettes, .maple:
            cover = cover.insetBy(dx: radius * 0.15, dy: radius * 0.15)
        default: cover = cover.insetBy(dx: radius * 0.2, dy: radius * 0.2)
        }
        let sprite = SKSpriteNode(texture: ZenPlantArt.draw(kind, radius: radius, random: &random))
        let side = ZenPlantArt.side(kind, radius: radius)
        sprite.size = CGSize(width: side, height: side)
        sprite.position = point
        sprite.zPosition = z
        node.addChild(sprite)
        plants.append(Plant(sprite: sprite, kind: kind, radius: radius, group: group, cover: cover,
                            phase: .random(in: 0..<100, using: &random)))
    }

    /// Hides the plants in the icons' way.
    func layOut(icons: [CGRect], size: CGSize) {
        for plant in plants {
            let gone = plant.group.map { !$0.isPresent(icons: icons, in: size) } ?? false
            plant.sprite.isHidden = gone || icons.contains { $0.intersects(plant.cover) }
        }
    }

    /// Sways them in a slow breeze.
    func update(time: CGFloat) {
        for index in plants.indices where !plants[index].sprite.isHidden {
            let plant = plants[index]
            guard plant.kind.sway > 0 else { continue }
            let t = time + plant.phase
            // Gusts come and go over the garden.
            let gust = 0.6 + 0.4 * sin(time * 0.13 + plant.sprite.position.x * 0.002)
            let angle = plant.kind.sway * gust * (0.65 * sin(t * 0.55) + 0.35 * sin(t * 1.27 + 1.1))
            guard abs(angle - plant.written) * plant.radius >= Tuning.step else { continue }
            plant.sprite.zRotation = angle
            plants[index].written = angle
        }
    }
}
