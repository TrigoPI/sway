import AppKit
import SpriteKit

/// The zen garden's plants, seen from above: a pine on the island,
/// clipped bushes, ferns and grasses along the stream, and foliage
/// reaching in from the corners. Each is a few branches, drawn once with
/// their shadow, that swing about their foot like the Monstera's leaves: in
/// a slow breeze at the idle frame rate, and out of the mouse's way on a
/// damped spring, the only thing that asks for the full one. A clipped
/// bush is one piece that only leans aside. A plant an icon area comes
/// under is hidden, and so is one whose group of stones is left out.
final class ZenPlants {
    enum Tuning {
        static let seed: UInt64 = 0x9_1A47
        /// Texture pixels a point.
        static let scale: CGFloat = 2
        /// A branch is written once its tip moves this far, in points.
        static let step: CGFloat = 0.25
        /// Tip speed, in points per second, that asks for the full frame rate.
        static let moving: CGFloat = 10
        /// Where along a branch the mouse pushes, as shares of its length.
        static let samples: [CGFloat] = [0.5, 0.75, 1]
        /// How far a bush leans aside, in points.
        static let lean: CGFloat = 6
    }

    enum Kind {
        case pine
        case bush(flowers: Bool)
        case fern
        case grass
        /// Foliage over the sand, hanging from a corner of the screen: leafy
        /// rosettes, or a maple in its autumn colours, over a range of
        /// directions, in turns from the right.
        case rosettes(ClosedRange<CGFloat>)
        case maple(ClosedRange<CGFloat>)

        /// How its branches swing: the breeze and the furthest the mouse
        /// turns them, in radians, their spring, and how far from their
        /// leaves the mouse reaches, in points.
        var swing: (breeze: CGFloat, bend: CGFloat, stiffness: CGFloat, damping: CGFloat, reach: CGFloat) {
            switch self {
            case .bush: (0, 0, 40, 5, 26)
            case .pine: (0.018, 0.55, 16, 3.2, 45)
            case .fern: (0.045, 0.8, 18, 3.2, 40)
            case .grass: (0.06, 0.8, 18, 3.2, 40)
            case .rosettes, .maple: (0.028, 0.6, 11, 2.8, 110)
            }
        }
    }

    private struct Branch {
        let sprite: SKSpriteNode
        let kind: Kind
        let foot: CGPoint
        /// Its direction at rest, in radians, and its length and half width, in points.
        let direction: CGFloat
        let length: CGFloat
        let halfWidth: CGFloat
        let phase: CGFloat
        /// The mouse's part of its angle, in radians, and its speed.
        var bend: CGFloat = 0
        var spin: CGFloat = 0
        /// A bush's, in points instead.
        var offset = CGVector.zero
        var velocity = CGVector.zero
        var written: CGFloat = .infinity
    }

    private struct Plant {
        let branches: Range<Int>
        let group: ZenStones.Group?
        /// Where it covers the screen, to keep off the icons.
        let cover: CGRect
    }

    private let node = SKNode()
    private var plants: [Plant] = []
    private var branches: [Branch] = []
    /// The branches' pictures, until they are packed in one atlas.
    private var images: [CGImage] = []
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

        add(.maple(-0.29...0.04), at: CGPoint(x: -14, y: size.height + 14), radius: 270, z: 3)
        add(.rosettes(0.21...0.54), at: CGPoint(x: size.width + 14, y: -14), radius: 250, z: 3)
        add(.rosettes(-0.46 ... -0.04), at: CGPoint(x: size.width * 0.80, y: size.height + 60), radius: 190, z: 3)
    
        plant()
    }

    private func add(_ kind: Kind, at point: CGPoint, radius: CGFloat, group: ZenStones.Group? = nil, z: CGFloat = 1) {
        let first = branches.count
        for piece in ZenPlantArt.draw(kind, radius: radius, random: &random) {
            images.append(piece.image)
            let sprite = SKSpriteNode(color: .clear, size: piece.size)
            sprite.anchorPoint = piece.anchor
            let foot = CGPoint(x: point.x + piece.foot.x, y: point.y + piece.foot.y)
            sprite.position = foot
            // Each over the last.
            sprite.zPosition = z + CGFloat(branches.count) * 0.001
            node.addChild(sprite)
            branches.append(Branch(sprite: sprite, kind: kind, foot: foot,
                                   direction: atan2(piece.reach.dy, piece.reach.dx),
                                   length: hypot(piece.reach.dx, piece.reach.dy), halfWidth: piece.halfWidth,
                                   phase: .random(in: 0..<(2 * .pi), using: &random)))
        }
        let inset: CGFloat
        switch kind {
        case .rosettes, .maple: inset = radius * 0.15
        default: inset = radius * 0.2
        }
        plants.append(Plant(branches: first..<branches.count, group: group,
                            cover: CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
                                .insetBy(dx: inset, dy: inset)))
    }

    /// Hands every branch its picture, all from one atlas so they draw together.
    private func plant() {
        let textures = Bitmap.atlas(Dictionary(uniqueKeysWithValues: images.enumerated().map { ("\($0)", $1) }), filtering: .linear)
        for (index, branch) in branches.enumerated() {
            let size = branch.sprite.size
            branch.sprite.texture = textures["\(index)"]
            branch.sprite.size = size
        }
        images = []
    }

    /// Hides the plants in the icons' way.
    func layOut(icons: [CGRect], size: CGSize) {
        for plant in plants {
            let gone = plant.group.map { !$0.isPresent(icons: icons, in: size) } ?? false
            let isHidden = gone || icons.contains { $0.intersects(plant.cover) }
            for branch in branches[plant.branches] { branch.sprite.isHidden = isHidden }
        }
    }

    /// Swings the branches in the breeze and out of the mouse's way.
    /// - Returns: whether one still swings enough to need the full frame rate.
    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?) -> Bool {
        var isActive = false
        for index in branches.indices where !branches[index].sprite.isHidden {
            var branch = branches[index]
            if case .bush = branch.kind {
                if lean(&branch, dt: dt, mouse: mouse) { isActive = true }
            } else if swing(&branch, dt: dt, time: time, mouse: mouse) {
                isActive = true
            }
            branches[index] = branch
        }
        return isActive
    }

    private func swing(_ branch: inout Branch, dt: CGFloat, time: CGFloat, mouse: CGPoint?) -> Bool {
        let tuning = branch.kind.swing
        var push: CGFloat = 0
        if let mouse, hypot(mouse.x - branch.foot.x, mouse.y - branch.foot.y)
            < branch.length + branch.halfWidth + tuning.reach {
            // Pushes on points along the branch turn it around its foot.
            let angle = branch.direction + branch.bend
            for along in Tuning.samples {
                let point = CGPoint(x: branch.foot.x + cos(angle) * branch.length * along,
                                    y: branch.foot.y + sin(angle) * branch.length * along)
                let force = repulsion(from: mouse, at: point, radius: tuning.reach, strength: 1, padding: branch.halfWidth)
                push += (force.dy * cos(angle) - force.dx * sin(angle)) * along
            }
        }
        // A branch at rest skips the spring.
        var isActive = false
        if push != 0 || branch.bend != 0 || branch.spin != 0 {
            let pull = tuning.stiffness * (push * tuning.bend - branch.bend)
            branch.spin = (branch.spin + pull * dt) * exp(-tuning.damping * dt)
            branch.bend = min(max(branch.bend + branch.spin * dt, -tuning.bend * 1.4), tuning.bend * 1.4)
            if abs(branch.spin) * branch.length > Tuning.moving {
                isActive = true
            } else if push == 0, abs(branch.bend) * branch.length < 0.3 {
                branch.bend = 0
                branch.spin = 0
            }
        }
        // A slow breeze that rolls across the garden.
        let breeze = tuning.breeze * (sin(time * 0.55 + branch.foot.x * 0.003 + branch.phase)
                                      + 0.4 * sin(time * 1.3 + branch.phase * 2))
        let angle = branch.bend + breeze
        if abs(angle - branch.written) * branch.length >= Tuning.step {
            branch.sprite.zRotation = angle
            branch.written = angle
        }
        return isActive
    }

    private func lean(_ branch: inout Branch, dt: CGFloat, mouse: CGPoint?) -> Bool {
        let tuning = branch.kind.swing
        let push = mouse.map { repulsion(from: $0, at: branch.foot, radius: tuning.reach, strength: Tuning.lean,
                                         padding: branch.halfWidth * 0.5) } ?? .zero
        guard push != .zero || branch.offset != .zero || branch.velocity != .zero else { return false }
        let decay = exp(-tuning.damping * dt)
        branch.velocity.dx = (branch.velocity.dx + tuning.stiffness * (push.dx - branch.offset.dx) * dt) * decay
        branch.velocity.dy = (branch.velocity.dy + tuning.stiffness * (push.dy - branch.offset.dy) * dt) * decay
        branch.offset.dx += branch.velocity.dx * dt
        branch.offset.dy += branch.velocity.dy * dt
        let speed = hypot(branch.velocity.dx, branch.velocity.dy)
        if push == .zero, speed < 1, hypot(branch.offset.dx, branch.offset.dy) < 0.2 {
            branch.offset = .zero
            branch.velocity = .zero
        }
        branch.sprite.position = CGPoint(x: branch.foot.x + branch.offset.dx, y: branch.foot.y + branch.offset.dy)
        return speed > Tuning.moving * 0.5
    }
}
