import AppKit
import SpriteKit

/// Monstera leaves growing in from the edges of the screen around a softly lit
/// centre. Each leaf pivots around the base of its stem: it sways in a slow
/// breeze and bends away from the mouse and the desktop icons.
final class MonsteraTheme: Theme {
    let backgroundColor = NSColor(calibratedRed: 0.02, green: 0.05, blue: 0.035, alpha: 1)

    private struct Leaf {
        let node: SKSpriteNode
        let base: CGPoint
        let restAngle: CGFloat
        let length: CGFloat
        let phase: CGFloat
        /// Offset from the rest angle, and its speed, in radians.
        var angle: CGFloat = 0
        var spin: CGFloat = 0
        var drawnAngle: CGFloat = 0
        /// How see-through the leaf is, from 0 (solid) to 1, to show icons it still covers.
        var fade: CGFloat = 0
        var drawnFade: CGFloat = 0
    }

    private enum Tuning {
        static let leafVariants = 6
        static let textureHeight = 1024
        /// Distance along the screen's edge between two leaves, per depth layer
        /// (back to front).
        static let layerSpacing: [CGFloat] = [190, 210, 260]
        static let spring: CGFloat = 9
        static let damping: CGFloat = 3.5
        static let swayAmplitude: CGFloat = 0.045
        static let maxBend: CGFloat = 1.0
        static let mouseRadius: CGFloat = 170
        static let mouseStrength: CGFloat = 3500
        static let obstacleMargin: CGFloat = 20
        static let obstacleStrength: CGFloat = 9000
        /// Points along a leaf's midrib where pushes apply, as fractions of
        /// its length, with the blade's half-width there (same unit).
        static let samples: [(along: CGFloat, halfWidth: CGFloat)] = [
            (0.45, 0.22), (0.6, 0.3), (0.75, 0.26), (0.9, 0.12),
        ]
        /// How see-through a leaf gets over an icon it cannot bend away from,
        /// and how fast it fades, per second.
        static let maxFade: CGFloat = 0.8
        static let fadeRate: CGFloat = 4
        static let minimumFadeChange: CGFloat = 0.02
        /// Smallest move worth drawing at the leaf tip, in points.
        static let minimumTipMove: CGFloat = 0.25
        /// Tip speed, in points per second, above which the scene counts as active.
        static let activeTipSpeed: CGFloat = 20
    }

    /// Rendering leaves takes a moment, so all screens share the same set.
    private static let textures: [SKTexture] = (0..<Tuning.leafVariants).map {
        MonsteraLeaf.texture(seed: UInt64($0 + 1) &* 7919, height: Tuning.textureHeight)
    }

    private var leaves: [Leaf] = []

    func build(in scene: SKScene) {
        let size = scene.size
        var random = SeededRandom(seed: 42)

        let glow = SKSpriteNode(texture: Self.glowTexture())
        glow.size = CGSize(width: size.width * 1.1, height: size.height * 1.1)
        glow.position = CGPoint(x: size.width / 2, y: size.height / 2)
        glow.zPosition = -1
        scene.addChild(glow)

        let shortSide = min(size.width, size.height)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let layers = Tuning.layerSpacing.count

        for (layer, spacing) in Tuning.layerSpacing.enumerated() {
            let depth = CGFloat(layer) / CGFloat(layers - 1)
            for base in Self.basesAlongEdges(of: size, spacing: spacing, random: &random) {
                // Point roughly at the centre, each leaf a little off.
                let aim = CGPoint(
                    x: center.x + CGFloat.random(in: -0.3...0.3, using: &random) * size.width,
                    y: center.y + CGFloat.random(in: -0.3...0.3, using: &random) * size.height
                )
                let restAngle = atan2(-(aim.x - base.x), aim.y - base.y)
                    + CGFloat.random(in: -0.35...0.35, using: &random)
                let length = shortSide * CGFloat.random(in: 0.28...0.44, using: &random) * (0.8 + 0.3 * depth)

                let texture = Self.textures[Int.random(in: 0..<Self.textures.count, using: &random)]
                let node = SKSpriteNode(texture: texture)
                node.anchorPoint = CGPoint(x: 0.5, y: 0)
                node.size = CGSize(width: length * MonsteraLeaf.aspectRatio, height: length)
                if Bool.random(using: &random) { node.xScale = -1 }
                node.position = base
                node.zRotation = restAngle
                // Leaves further back sink into the dark.
                node.color = .black
                node.colorBlendFactor = 0.3 + 0.45 * (1 - depth) + CGFloat.random(in: 0...0.1, using: &random)
                node.zPosition = CGFloat(layer) + CGFloat.random(in: 0..<1, using: &random)
                scene.addChild(node)

                leaves.append(Leaf(
                    node: node, base: base, restAngle: restAngle, length: length,
                    phase: CGFloat.random(in: 0..<(2 * .pi), using: &random)
                ))
            }
        }
    }

    private var personAreas: [CGRect] = []

    func setPersonAreas(_ areas: [CGRect]) {
        personAreas = areas
    }

    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        var isActive = false
        let decay = exp(-Tuning.damping * dt)
        let fields = (personAreas.isEmpty ? obstacles : obstacles + personAreas).map { ObstacleField(rect: $0, margin: Tuning.obstacleMargin) }

        for index in leaves.indices {
            var leaf = leaves[index]

            // A slow breeze that rolls across the screen.
            let sway = Tuning.swayAmplitude * (
                sin(time * 0.55 + leaf.base.x * 0.003 + leaf.phase)
                    + 0.4 * sin(time * 1.3 + leaf.phase * 2)
            )
            var acceleration = (sway - leaf.angle) * Tuning.spring

            // Pushes on points along the leaf turn it around its base.
            let direction = leaf.restAngle + leaf.angle
            let along = CGVector(dx: -sin(direction), dy: cos(direction))
            let tangent = CGVector(dx: -cos(direction), dy: -sin(direction))
            var cover: CGFloat = 0
            for sample in Tuning.samples {
                let distance = leaf.length * sample.along
                let halfWidth = leaf.length * sample.halfWidth
                let point = CGPoint(x: leaf.base.x + along.dx * distance, y: leaf.base.y + along.dy * distance)
                var push = CGVector.zero
                if let mouse {
                    push += repulsion(from: mouse, at: point, radius: Tuning.mouseRadius,
                                      strength: Tuning.mouseStrength, padding: halfWidth)
                }
                for field in fields where field.mayReach(point, padding: halfWidth) {
                    push += repulsion(from: field.center, at: point, radius: field.radius,
                                      strength: Tuning.obstacleStrength, padding: halfWidth)
                    // How deep the blade around this point lies over the icon itself.
                    let core = field.radius * 0.6
                    let distance = hypot(point.x - field.center.x, point.y - field.center.y)
                    cover = max(cover, min(max((halfWidth + core - distance) / core, 0), 1))
                }
                acceleration += (push.dx * tangent.dx + push.dy * tangent.dy) / distance
            }

            leaf.spin = (leaf.spin + acceleration * dt) * decay
            leaf.angle = min(max(leaf.angle + leaf.spin * dt, -Tuning.maxBend), Tuning.maxBend)

            if abs(leaf.spin) * leaf.length > Tuning.activeTipSpeed {
                isActive = true
            }
            leaf.fade += (cover * Tuning.maxFade - leaf.fade) * min(dt * Tuning.fadeRate, 1)
            if abs(leaf.fade - leaf.drawnFade) >= Tuning.minimumFadeChange
                || (leaf.fade < Tuning.minimumFadeChange && leaf.drawnFade != 0) {
                leaf.node.alpha = 1 - leaf.fade
                leaf.drawnFade = leaf.fade < Tuning.minimumFadeChange ? 0 : leaf.fade
            }
            if abs(leaf.angle - leaf.drawnAngle) * leaf.length >= Tuning.minimumTipMove {
                leaf.node.zRotation = leaf.restAngle + leaf.angle
                leaf.drawnAngle = leaf.angle
            }
            leaves[index] = leaf
        }
        return isActive
    }

    /// Stem bases spread along the four edges, just outside the screen so the
    /// stems come in from beyond it.
    private static func basesAlongEdges(of size: CGSize, spacing: CGFloat, random: inout SeededRandom) -> [CGPoint] {
        var bases: [CGPoint] = []
        let perimeter = 2 * (size.width + size.height)
        var walked = CGFloat.random(in: 0..<spacing, using: &random)
        while walked < perimeter {
            let outside = CGFloat.random(in: 10...70, using: &random)
            let point: CGPoint
            switch walked {
            case ..<size.width:
                point = CGPoint(x: walked, y: -outside)
            case ..<(size.width + size.height):
                point = CGPoint(x: size.width + outside, y: walked - size.width)
            case ..<(2 * size.width + size.height):
                point = CGPoint(x: 2 * size.width + size.height - walked, y: size.height + outside)
            default:
                point = CGPoint(x: -outside, y: perimeter - walked)
            }
            bases.append(point)
            walked += spacing * CGFloat.random(in: 0.7...1.3, using: &random)
        }
        return bases
    }

    /// Soft green light in the middle, fading into the background at the edges.
    private static func glowTexture() -> SKTexture {
        let image = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { rect in
            let gradient = NSGradient(colors: [
                NSColor(calibratedRed: 0.09, green: 0.2, blue: 0.13, alpha: 1),
                NSColor(calibratedRed: 0.02, green: 0.05, blue: 0.035, alpha: 0),
            ])
            gradient?.draw(in: rect, relativeCenterPosition: .zero)
            return true
        }
        return SKTexture(image: image)
    }
}
