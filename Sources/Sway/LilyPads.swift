import AppKit
import SpriteKit

/// The Pond theme's floating things: lily pads gathered in clusters, some
/// with a white flower, and small red leaves drifting across the water.
///
/// Each is held to a resting place by a spring: the mouse pushes them aside
/// and they come back. A resting place under an icon moves to the icon's edge,
/// so the icons stay clear. Leaves' resting places drift slowly across the
/// pond, wrapping at its edges. All of it is worked out on the water plane and
/// drawn in screen space: pads are drawn already squashed, with a darker rim
/// below them for their thickness, and flowers stand upright on them.
final class LilyPads {
    enum Tuning {
        static let seed: UInt64 = 0x1_11E5
        static let padsPerCluster = 13...18
        /// How far from its cluster's centre a pad rests, in plane points.
        static let clusterSpread: CGFloat = 200
        static let loosePads = 4
        static let padRadius: ClosedRange<CGFloat> = 20...46
        static let flowerChance = 0.3
        static let leaves = 9
        static let leafLength: ClosedRange<CGFloat> = 24...36
        /// How fast leaves drift, in plane points per second.
        static let leafDrift: ClosedRange<CGFloat> = 3...7
        /// Spring back to the resting place, and its damping, per second.
        static let stiffness: CGFloat = 5
        static let damping: CGFloat = 3.2
        /// The mouse's push: its reach beyond a pad's edge, and its strength.
        static let mouseRadius: CGFloat = 80
        static let mouseStrength: CGFloat = 1400
        /// How far beyond an icon area a resting place moves, in plane points.
        static let iconMargin: CGFloat = 16
        /// Speed, in plane points per second, above which a pad asks for the full frame rate.
        static let moving: CGFloat = 6
        /// Bob of each resting place, in plane points.
        static let bob: CGFloat = 3
    }

    private enum Palette {
        static let pads = [
            (fill: NSColor(calibratedRed: 0.16, green: 0.60, blue: 0.32, alpha: 1),
             light: NSColor(calibratedRed: 0.28, green: 0.74, blue: 0.40, alpha: 1)),
            (fill: NSColor(calibratedRed: 0.11, green: 0.50, blue: 0.29, alpha: 1),
             light: NSColor(calibratedRed: 0.20, green: 0.63, blue: 0.35, alpha: 1)),
            (fill: NSColor(calibratedRed: 0.20, green: 0.68, blue: 0.36, alpha: 1),
             light: NSColor(calibratedRed: 0.34, green: 0.80, blue: 0.45, alpha: 1)),
        ]
        static let rim = NSColor(calibratedRed: 0.06, green: 0.30, blue: 0.20, alpha: 1)
        static let petal = NSColor(calibratedRed: 0.96, green: 0.96, blue: 0.92, alpha: 1)
        static let petalShade = NSColor(calibratedRed: 0.78, green: 0.84, blue: 0.82, alpha: 1)
        static let heart = NSColor(calibratedRed: 0.98, green: 0.84, blue: 0.30, alpha: 1)
        static let leaves = [
            NSColor(calibratedRed: 0.58, green: 0.13, blue: 0.13, alpha: 1),
            NSColor(calibratedRed: 0.48, green: 0.20, blue: 0.13, alpha: 1),
        ]
    }

    private struct Floater {
        let node: SKSpriteNode
        /// Where it rests before icons move it, on the plane.
        var home: CGPoint
        var rest: CGPoint
        var position: CGPoint
        var velocity: CGVector = .zero
        let radius: CGFloat
        let phase: CGFloat
        /// Leaves only: how the resting place drifts, in plane points per second.
        let drift: CGVector
        /// Where the node was last put, in screen points.
        var drawn: CGPoint
    }

    private var floaters: [Floater] = []
    private var plane: CGSize = .zero
    private var lastMouse: CGPoint?

    /// - Parameter clusters: where pads gather, in unit screen coordinates.
    func build(in parent: SKNode, size: CGSize, clusters: [CGPoint], zPosition: CGFloat) {
        plane = CGSize(width: size.width, height: size.height / PondTheme.Perspective.squash)
        var random = SeededRandom(seed: Tuning.seed)
        var homes: [(CGPoint, CGFloat, Bool)] = []
        for cluster in clusters {
            let center = CGPoint(x: cluster.x * plane.width, y: cluster.y * plane.height)
            for _ in 0..<Int.random(in: Tuning.padsPerCluster, using: &random) {
                let angle = CGFloat.random(in: 0...(2 * .pi), using: &random)
                let distance = sqrt(CGFloat.random(in: 0...1, using: &random)) * Tuning.clusterSpread
                homes.append((CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance),
                              .random(in: Tuning.padRadius, using: &random), false))
            }
        }
        for _ in 0..<Tuning.loosePads {
            homes.append((CGPoint(x: .random(in: 0...plane.width, using: &random),
                                  y: .random(in: 0...plane.height, using: &random)),
                          .random(in: Tuning.padRadius, using: &random), false))
        }
        for _ in 0..<Tuning.leaves {
            homes.append((CGPoint(x: .random(in: 0...plane.width, using: &random),
                                  y: .random(in: 0...plane.height, using: &random)),
                          .random(in: Tuning.leafLength, using: &random), true))
        }

        for (home, radius, isLeaf) in homes {
            let texture: SKTexture
            var drift = CGVector.zero
            if isLeaf {
                texture = Self.leafTexture(length: radius, angle: .random(in: 0...(2 * .pi), using: &random),
                                           color: Palette.leaves.randomElement(using: &random)!)
                let angle = CGFloat.random(in: 0...(2 * .pi), using: &random)
                let speed = CGFloat.random(in: Tuning.leafDrift, using: &random)
                drift = CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed)
            } else {
                texture = Self.padTexture(radius: radius, notch: .random(in: 0...(2 * .pi), using: &random),
                                          colors: Palette.pads.randomElement(using: &random)!,
                                          flower: Double.random(in: 0...1, using: &random) < Tuning.flowerChance)
            }
            let node = SKSpriteNode(texture: texture)
            // The pad's centre on the water sits at the texture's padCenter.
            node.anchorPoint = Self.anchor(for: texture, radius: radius, isLeaf: isLeaf)
            let screen = PondTheme.Perspective.toScreen(home)
            node.position = screen
            // Lower on screen is nearer: drawn in front. Leaves lie under the pads.
            node.zPosition = zPosition + (isLeaf ? 0 : 0.1) + (1 - min(max(home.y / plane.height, 0), 1)) * 0.5
            parent.addChild(node)
            floaters.append(Floater(node: node, home: home, rest: home, position: home, radius: radius,
                                    phase: .random(in: 0...100, using: &random), drift: drift, drawn: screen))
        }
    }

    /// Moves resting places out from under the icons.
    /// - Parameter obstacles: icon areas on the plane.
    func layOut(_ obstacles: [CGRect]) {
        for index in floaters.indices {
            floaters[index].rest = clear(floaters[index].home, radius: floaters[index].radius, of: obstacles)
        }
    }

    /// - Parameter mouse: the pointer on the plane.
    /// - Returns: whether something moves fast enough to need the full frame rate.
    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        defer { lastMouse = mouse }
        var isActive = false
        for index in floaters.indices {
            var one = floaters[index]
            if one.drift != .zero {
                one.home.x = wrap(one.home.x + one.drift.dx * dt, one.radius, plane.width)
                one.home.y = wrap(one.home.y + one.drift.dy * dt, one.radius, plane.height)
                let wrapped = abs(one.home.x - one.rest.x) > plane.width / 2 || abs(one.home.y - one.rest.y) > plane.height / 2
                one.rest = clear(one.home, radius: one.radius, of: obstacles)
                if wrapped { one.position = one.rest; one.velocity = .zero }
            }
            let bob = CGVector(dx: Tuning.bob * sin(time * 0.21 + one.phase),
                               dy: Tuning.bob * sin(time * 0.17 + one.phase * 1.7))
            var force = CGVector(
                dx: (one.rest.x + bob.dx - one.position.x) * Tuning.stiffness - one.velocity.dx * Tuning.damping,
                dy: (one.rest.y + bob.dy - one.position.y) * Tuning.stiffness - one.velocity.dy * Tuning.damping
            )
            if let mouse {
                force += repulsion(from: mouse, at: one.position, radius: Tuning.mouseRadius,
                                   strength: Tuning.mouseStrength, padding: one.radius)
            }
            one.velocity.dx += force.dx * dt
            one.velocity.dy += force.dy * dt
            one.position.x += one.velocity.dx * dt
            one.position.y += one.velocity.dy * dt
            // A leaf's own drift is slow enough for the idle rate: only motion beyond it counts.
            if hypot(one.velocity.dx - one.drift.dx, one.velocity.dy - one.drift.dy) > Tuning.moving { isActive = true }

            let screen = PondTheme.Perspective.toScreen(one.position)
            if abs(screen.x - one.drawn.x) >= 0.5 || abs(screen.y - one.drawn.y) >= 0.5 {
                one.node.position = screen
                one.drawn = screen
            }
            floaters[index] = one
        }
        return isActive
    }

    private func wrap(_ value: CGFloat, _ margin: CGFloat, _ length: CGFloat) -> CGFloat {
        if value < -margin { return value + length + 2 * margin }
        if value > length + margin { return value - length - 2 * margin }
        return value
    }

    /// `point`, or the nearest place beside every icon area it falls in.
    private func clear(_ point: CGPoint, radius: CGFloat, of obstacles: [CGRect]) -> CGPoint {
        var point = point
        for rect in obstacles {
            let area = rect.insetBy(dx: -(radius + Tuning.iconMargin), dy: -(radius + Tuning.iconMargin))
            guard area.contains(point) else { continue }
            let exits = [
                (point.x - area.minX, CGPoint(x: area.minX, y: point.y)),
                (area.maxX - point.x, CGPoint(x: area.maxX, y: point.y)),
                (point.y - area.minY, CGPoint(x: point.x, y: area.minY)),
                (area.maxY - point.y, CGPoint(x: point.x, y: area.maxY)),
            ]
            point = exits.min { $0.0 < $1.0 }!.1
        }
        return point
    }

    // MARK: - Drawing

    /// How much taller than its squashed disc a pad's texture is: the rim below
    /// and room for a flower above, in plane-radius units.
    private static let rimDepth: CGFloat = 4
    private static let flowerRoom: CGFloat = 26

    private static func anchor(for texture: SKTexture, radius: CGFloat, isLeaf: Bool) -> CGPoint {
        guard !isLeaf else { return CGPoint(x: 0.5, y: 0.5) }
        let height = texture.size().height
        let center = rimDepth + radius * PondTheme.Perspective.squash
        return CGPoint(x: 0.5, y: center / height)
    }

    private static func context(width: CGFloat, height: CGFloat) -> CGContext {
        let context = CGContext(
            data: nil, width: Int(width.rounded(.up)), height: Int(height.rounded(.up)),
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Hard edges, so the pixelation picks only the palette's colours.
        context.setShouldAntialias(false)
        return context
    }

    private static func texture(_ context: CGContext) -> SKTexture {
        let texture = SKTexture(cgImage: context.makeImage()!)
        texture.filteringMode = .nearest
        return texture
    }

    /// A round pad with a notch, squashed onto the water, a darker rim showing
    /// below it, a lighter patch on its far side, and maybe a flower on top.
    private static func padTexture(radius: CGFloat, notch: CGFloat,
                                   colors: (fill: NSColor, light: NSColor), flower: Bool) -> SKTexture {
        let squash = PondTheme.Perspective.squash
        let width = radius * 2 + 2
        let height = rimDepth + radius * 2 * squash + (flower ? flowerRoom : 2)
        let context = context(width: width, height: height)
        let center = CGPoint(x: width / 2, y: rimDepth + radius * squash)

        func disc(radius: CGFloat, offset: CGFloat) -> CGPath {
            let path = CGMutablePath()
            let c = CGPoint(x: center.x, y: center.y - offset)
            path.move(to: c)
            let steps = 40
            for step in 0...steps {
                let angle = notch + 0.32 + (2 * .pi - 0.64) * CGFloat(step) / CGFloat(steps)
                path.addLine(to: CGPoint(x: c.x + cos(angle) * radius, y: c.y + sin(angle) * radius * squash))
            }
            path.closeSubpath()
            return path
        }

        context.addPath(disc(radius: radius, offset: rimDepth))
        context.setFillColor(Palette.rim.cgColor)
        context.fillPath()
        context.addPath(disc(radius: radius, offset: 0))
        context.setFillColor(colors.fill.cgColor)
        context.fillPath()
        // A lighter crescent on the far side.
        context.saveGState()
        context.addPath(disc(radius: radius, offset: 0))
        context.clip()
        context.setFillColor(colors.light.cgColor)
        context.fillEllipse(in: CGRect(x: center.x - radius * 0.9, y: center.y - radius * squash * 0.1,
                                       width: radius * 1.5, height: radius * squash * 1.2))
        context.setFillColor(colors.fill.cgColor)
        context.fillEllipse(in: CGRect(x: center.x - radius * 0.75, y: center.y - radius * squash * 0.35,
                                       width: radius * 1.5, height: radius * squash * 1.2))
        context.restoreGState()

        if flower {
            // A small blossom standing on the pad: shaded petals, then lit ones, then its heart.
            let base = CGPoint(x: center.x + radius * 0.1, y: center.y + 2)
            context.setFillColor(Palette.petalShade.cgColor)
            context.fillEllipse(in: CGRect(x: base.x - 11, y: base.y, width: 22, height: 10))
            context.setFillColor(Palette.petal.cgColor)
            for dx in [-7, 0, 7] as [CGFloat] {
                context.fillEllipse(in: CGRect(x: base.x + dx - 4.5, y: base.y + 4, width: 9, height: 14))
            }
            context.setFillColor(Palette.heart.cgColor)
            context.fillEllipse(in: CGRect(x: base.x - 3, y: base.y + 7, width: 6, height: 5))
        }
        return texture(context)
    }

    /// A small pointed leaf lying on the water.
    private static func leafTexture(length: CGFloat, angle: CGFloat, color: NSColor) -> SKTexture {
        let squash = PondTheme.Perspective.squash
        let side = length * 1.2 + 2
        let context = context(width: side, height: side)
        let center = CGPoint(x: side / 2, y: side / 2)
        func at(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
            let x = cos(angle) * along - sin(angle) * across
            let y = sin(angle) * along + cos(angle) * across
            return CGPoint(x: center.x + x, y: center.y + y * squash)
        }
        let leaf = CGMutablePath()
        leaf.move(to: at(-length / 2, 0))
        leaf.addQuadCurve(to: at(length / 2, 0), control: at(0, length * 0.5))
        leaf.addQuadCurve(to: at(-length / 2, 0), control: at(0, -length * 0.5))
        context.addPath(leaf)
        context.setFillColor(color.cgColor)
        context.fillPath()
        return texture(context)
    }
}
