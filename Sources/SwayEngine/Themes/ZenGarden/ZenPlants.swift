import AppKit
import SpriteKit
import simd

/// The zen garden's plants, seen from above: a pine on the island,
/// clipped bushes, ferns and grasses along the stream, and foliage
/// reaching in from the corners. Each is drawn once, its shadow baked in,
/// and sways a little about its foot at the idle frame rate; a clipped
/// bush stands still. The mouse pushes the foliage it brushes, which
/// swings back: a net of springs over the sprite warps it, dropped once at
/// rest. A plant an icon area comes under is hidden, and so
/// is one whose group of stones is left out.
final class ZenPlants {
    enum Tuning {
        static let seed: UInt64 = 0x9_1A47
        /// Texture pixels a point.
        static let scale: CGFloat = 2
        /// A sway is written once it moves a plant's tip this far, in points.
        static let step: CGFloat = 0.2
        /// How far the mouse reaches, in points.
        static let reach: Float = 78
        /// A net's cell, in points, at least; and its cells across, at most.
        static let cell: CGFloat = 26
        static let mostCells = 14
        /// Speed, in points per second, that asks for the full frame rate.
        static let moving: Float = 6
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

        /// How far the mouse bends it at its rim, in points, and its
        /// spring: the bigger the slower, a clipped bush stiff.
        var spring: (bend: Float, stiffness: Float, damping: Float) {
            switch self {
            case .bush: (7, 110, 7)
            case .pine: (27, 40, 3)
            case .fern: (15, 55, 3.4)
            case .grass: (15, 62, 3.4)
            case .rosettes, .maple: (42, 30, 2.6)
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
        /// The net bent by the mouse, while it moves.
        var net: Net?
    }

    /// A square net of springs over a sprite, held at its middle.
    private struct Net {
        let cells: Int
        let side: Float
        private var offsets: [SIMD2<Float>]
        private var velocities: [SIMD2<Float>]
        private let rest: [SIMD2<Float>]

        init(side: CGFloat) {
            cells = min(max(Int(side / Tuning.cell), 4), Tuning.mostCells)
            self.side = Float(side)
            let across = cells + 1
            offsets = Array(repeating: .zero, count: across * across)
            velocities = offsets
            rest = (0..<(across * across)).map {
                SIMD2(Float($0 % across), Float($0 / across)) / Float(across - 1)
            }
        }

        /// - Returns: its fastest speed, and whether it is back at rest.
        mutating func step(dt: Float, center: SIMD2<Float>, radius: Float, spring: (bend: Float, stiffness: Float, damping: Float),
                           reach: Float, brush: ZenBrush) -> (speed: Float, isAtRest: Bool) {
            var fastest: Float = 0, farthest: Float = 0
            for i in rest.indices {
                let arm = (rest[i] - 0.5) * side
                // Stiffer near the foot, and nothing past the tips.
                let give = min(simd_length(arm) / radius * 0.8 + 0.2, 1)
                let push = brush.push(at: center + arm + offsets[i], radius: reach) * spring.bend * give * 1.8
                velocities[i] += (spring.stiffness * (push - offsets[i]) - spring.damping * velocities[i]) * dt
                offsets[i] += velocities[i] * dt
                let far = simd_length(offsets[i])
                if far > spring.bend { offsets[i] *= spring.bend / far }
                fastest = max(fastest, simd_length(velocities[i]))
                farthest = max(farthest, far)
            }
            return (fastest, farthest < 0.25 && fastest < 1.5)
        }

        var warp: SKWarpGeometryGrid {
            SKWarpGeometryGrid(columns: cells, rows: cells, sourcePositions: rest,
                               destinationPositions: rest.indices.map { rest[$0] + offsets[$0] / side })
        }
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

    /// Sways them in a slow breeze, and bends those the mouse brushes.
    /// - Returns: whether one still swings enough to need the full frame rate.
    func update(dt: CGFloat, time: CGFloat, brush: ZenBrush) -> Bool {
        var isActive = false
        for index in plants.indices where !plants[index].sprite.isHidden {
            let plant = plants[index]
            if bend(index, dt: Float(dt), brush: brush) { isActive = true }
            guard plant.kind.sway > 0 else { continue }
            let t = time + plant.phase
            // Gusts come and go over the garden.
            let gust = 0.6 + 0.4 * sin(time * 0.13 + plant.sprite.position.x * 0.002)
            let angle = plant.kind.sway * gust * (0.65 * sin(t * 0.55) + 0.35 * sin(t * 1.27 + 1.1))
            guard abs(angle - plant.written) * plant.radius >= Tuning.step else { continue }
            plant.sprite.zRotation = angle
            plants[index].written = angle
        }
        return isActive
    }

    /// Steps a plant's net, made as the mouse first touches it and dropped at rest.
    private func bend(_ index: Int, dt: Float, brush: ZenBrush) -> Bool {
        let sprite = plants[index].sprite
        let center = SIMD2(Float(sprite.position.x), Float(sprite.position.y))
        let radius = Float(plants[index].radius)
        // A small plant is brushed from less far.
        let reach = min(Tuning.reach, radius + 22)
        if plants[index].net == nil {
            guard brush.reaches(center, radius: radius + reach * 0.6) else { return false }
            plants[index].net = Net(side: sprite.size.width)
        }
        let (speed, isAtRest) = plants[index].net!.step(dt: dt, center: center, radius: radius,
                                                        spring: plants[index].kind.spring, reach: reach, brush: brush)
        if isAtRest, !brush.reaches(center, radius: radius + reach * 0.6) {
            plants[index].net = nil
            sprite.warpGeometry = nil
            return false
        }
        sprite.warpGeometry = plants[index].net!.warp
        return speed > Tuning.moving
    }
}
