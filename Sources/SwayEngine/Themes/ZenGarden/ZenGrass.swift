import AppKit
import SpriteKit
import simd

/// Tall grass growing out of the zen garden's short grass: around the
/// icons, on the island and along the stream. Each tuft is one sprite from
/// a few drawn once; a breeze passes over them at the idle frame rate, and
/// the mouse bends those it brushes, which swing back and settle. Only a
/// tuft still swinging asks for the full frame rate.
final class ZenGrass {
    enum Tuning {
        /// One tuft a cell of this many points, moved about in it.
        static let spacing: CGFloat = 16
        /// How much of the grass stays short, in clumps.
        static let bare: CGFloat = 0.25
        /// Tufts on a screen; past that they are thinned out evenly. Each
        /// costs about a microsecond of CPU a frame, moving or not: fewer,
        /// fuller tufts are cheaper.
        static let most = 500
        static let kinds = 12
        /// A tuft's height, in points, before its own scale (0.75…1.15).
        static let height: CGFloat = 30
        /// How far the mouse reaches, and how far it bends a tip, in points.
        static let reach: Float = 46
        static let bend: Float = 29
        static let stiffness: Float = 62
        static let damping: Float = 3.4
        /// Tip speed, in points per second, that asks for the full frame rate.
        static let moving: Float = 7
        /// How far the breeze moves a tip, in points.
        static let breeze: Float = 2.2
        /// A tuft is written once its tip moves this far, in points.
        static let step: Float = 0.5
    }

    private struct Tuft {
        let cell: Int
        let sprite: SKSpriteNode
        let foot: SIMD2<Float>
        let height: Float
        let scale: CGFloat
        let phase: Float
        /// The tip's offset from upright, the mouse's part, and its speed.
        var offset = SIMD2<Float>()
        var velocity = SIMD2<Float>()
        var isAwake = false
        var written = SIMD2<Float>(repeating: .infinity)
    }

    private let node = SKNode()
    private var tufts: [Tuft] = []
    private var textures: [SKTexture] = []

    func build(in parent: SKNode, zPosition: CGFloat) {
        node.zPosition = zPosition
        parent.addChild(node)
        textures = ZenPlantArt.tufts(count: Tuning.kinds, height: Tuning.height)
    }

    /// Grows tufts where the ground is grass. A tuft's place and look come
    /// from its cell, so those still on grass stay as they are.
    func layOut(on ground: ZenStones.Ground, size: CGSize) {
        let columns = Int(size.width / Tuning.spacing) + 1, rows = Int(size.height / Tuning.spacing) + 1
        var places: [(cell: Int, foot: CGPoint, rank: CGFloat)] = []
        for row in 0..<rows {
            for column in 0..<columns {
                let cell = row * 4096 + column
                var random = SeededRandom(seed: UInt64(cell))
                let foot = CGPoint(x: (CGFloat(column) + .random(in: 0..<1, using: &random)) * Tuning.spacing,
                                   y: (CGFloat(row) + .random(in: 0..<1, using: &random)) * Tuning.spacing)
                guard ground.isGrass(at: foot) else { continue }
                // Clumps: soft waves across the screen, never quite regular.
                let clump = 0.5 + 0.25 * sin(foot.x * 0.071 + 2 * sin(foot.y * 0.031)) + 0.25 * sin(foot.y * 0.083 + foot.x * 0.027)
                let rank = CGFloat.random(in: 0..<1, using: &random)
                guard clump * 0.7 + rank * 0.3 > Tuning.bare else { continue }
                places.append((cell, foot, rank))
            }
        }
        let kept = CGFloat(Tuning.most) / CGFloat(max(places.count, 1))
        if kept < 1 { places.removeAll { $0.rank >= kept } }

        var old = Dictionary(uniqueKeysWithValues: tufts.map { ($0.cell, $0) })
        tufts = places.map { place in
            old.removeValue(forKey: place.cell) ?? grow(cell: place.cell, foot: place.foot, screen: size)
        }
        old.values.forEach { $0.sprite.removeFromParent() }
    }

    private func grow(cell: Int, foot: CGPoint, screen: CGSize) -> Tuft {
        var random = SeededRandom(seed: UInt64(cell) ^ 0x6A55)
        let scale = CGFloat.random(in: 0.75...1.15, using: &random)
        let sprite = SKSpriteNode(texture: textures.randomElement(using: &random)!)
        sprite.size = ZenPlantArt.tuftSize(height: Tuning.height)
        sprite.anchorPoint = CGPoint(x: 0.5, y: ZenPlantArt.tuftFoot)
        sprite.position = foot
        // Lower on screen in front.
        sprite.zPosition = 0.5 * (1 - foot.y / screen.height)
        node.addChild(sprite)
        return Tuft(cell: cell, sprite: sprite, foot: SIMD2(Float(foot.x), Float(foot.y)),
                    height: Float(Tuning.height * scale), scale: scale, phase: .random(in: 0..<6, using: &random))
    }

    /// - Returns: whether a tuft still swings enough to need the full frame rate.
    func update(dt: CGFloat, time: CGFloat, brush: ZenBrush) -> Bool {
        let dt = Float(dt), t = Float(time.truncatingRemainder(dividingBy: 3_600))
        var isActive = false
        for index in tufts.indices {
            var tuft = tufts[index]
            // The mouse passes over the blades, not their foot.
            let push = brush.strength > 0
                ? brush.push(at: tuft.foot + SIMD2(0, tuft.height * 0.4), radius: Tuning.reach) : .zero
            if push != .zero { tuft.isAwake = true }
            if tuft.isAwake {
                tuft.velocity += (Tuning.stiffness * (push * Tuning.bend * 2 - tuft.offset) - Tuning.damping * tuft.velocity) * dt
                tuft.offset += tuft.velocity * dt
                let far = simd_length(tuft.offset)
                if far > Tuning.bend { tuft.offset *= Tuning.bend / far }
                let speed = simd_length(tuft.velocity)
                if speed > Tuning.moving {
                    isActive = true
                } else if far < 0.3, push == .zero {
                    tuft.isAwake = false
                    tuft.offset = .zero
                    tuft.velocity = .zero
                }
            }
            // Gusts travel across the garden.
            let gust = 0.55 + 0.45 * sin(t * 0.21 - tuft.foot.x * 0.004)
            let lean = Tuning.breeze * gust * (sin(t * 0.9 - tuft.foot.x * 0.021 - tuft.foot.y * 0.009) + 0.3 * sin(t * 1.9 + tuft.phase))
            let tip = tuft.offset + SIMD2(lean, 0)
            if simd_distance_squared(tip, tuft.written) >= Tuning.step * Tuning.step {
                tuft.written = tip
                // Bent towards the eye or away, a blade looks shorter.
                let up = max(tuft.height + tip.y, tuft.height * 0.35)
                tuft.sprite.zRotation = CGFloat(-atan2(tip.x, up))
                tuft.sprite.yScale = tuft.scale * CGFloat(min(simd_length(SIMD2(tip.x, up)) / tuft.height, 1.2))
                tuft.sprite.xScale = tuft.scale
            }
            tufts[index] = tuft
        }
        return isActive
    }
}
