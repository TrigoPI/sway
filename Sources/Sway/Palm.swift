import AppKit
import SpriteKit

/// Palm trees on the Water theme's islands, seen from above: a trunk leaning
/// out from a corner or side of an icon area and a crown of fronds over the
/// water, so a crown never sits on an icon's name. Each casts a shadow on the
/// sand and the water, and its crown sways a little in the wind.
///
/// Palms are placed when the icons move, from a seed taken from the icons'
/// positions, so they stay put while the icons do. The sway is slow and small:
/// it never asks for the full frame rate, and node writes under a fraction of a
/// point are skipped.
final class PalmGrove {
    enum Tuning {
        static let trunkLength: ClosedRange<CGFloat> = 56...74
        static let trunkWidth: CGFloat = 11
        static let crownRadius: ClosedRange<CGFloat> = 52...64
        /// How far a crown's centre keeps from any icon area, as a share of its radius:
        /// about one, so fronds stop at the edge of an icon's name.
        static let crownClearance: CGFloat = 0.95
        /// Icon areas closer than this share an island, as the sand melts them into one.
        static let islandGap: CGFloat = 70
        /// A second palm grows on islands of at least this many icons.
        static let iconsForSecondPalm = 4
        /// Where the shadows fall, in points: the sun is high, to the upper left.
        static let shadowOffset = CGVector(dx: 11, dy: -15)
        static let shadowAlpha: CGFloat = 0.28
        static let swayDistance: CGFloat = 2.4
        static let swayAngle: CGFloat = 0.04
        static let swayPeriod: CGFloat = 5.5
        /// Smallest change written to a node, in points.
        static let minimumMove: CGFloat = 0.2
        static let variants = 4
        /// Pixels per point in the textures, sharp on Retina screens.
        static let textureScale: CGFloat = 2
    }

    private enum Palette {
        static let trunk = NSColor(calibratedRed: 0.56, green: 0.43, blue: 0.29, alpha: 1)
        static let frondDark = NSColor(calibratedRed: 0.13, green: 0.40, blue: 0.18, alpha: 1)
        static let frondLight = NSColor(calibratedRed: 0.30, green: 0.60, blue: 0.24, alpha: 1)
        static let rib = NSColor(calibratedRed: 0.55, green: 0.68, blue: 0.34, alpha: 1)
        static let coconut = NSColor(calibratedRed: 0.42, green: 0.30, blue: 0.16, alpha: 1)
    }

    private struct Palm {
        let nodes: [SKNode]
        let crown: SKSpriteNode
        let crownShadow: SKSpriteNode
        let rest: CGPoint
        let radius: CGFloat
        let phase: CGFloat
        var shown = CGVector.zero
        var shownAngle: CGFloat = 0
    }

    /// The wind's direction, the way crowns lean as they sway.
    private let wind = CGVector(dx: 0.94, dy: 0.34)
    private weak var scene: SKScene?
    private var zPosition: CGFloat = 0
    private var shadowZPosition: CGFloat = 0
    private var crowns: [SKTexture] = []
    private var trunk: SKTexture?
    private var obstacles: [CGRect] = []
    private var palms: [Palm] = []

    func build(in scene: SKScene, zPosition: CGFloat, shadowZPosition: CGFloat) {
        self.scene = scene
        self.zPosition = zPosition
        self.shadowZPosition = shadowZPosition
        crowns = (0..<Tuning.variants).map { Self.crownTexture(seed: 0x9A1_3000 + UInt64($0)) }
        trunk = Self.trunkTexture()
    }

    /// Replants the palms for these icon areas, if they changed.
    func layOut(_ obstacles: [CGRect]) {
        guard obstacles != self.obstacles else { return }
        self.obstacles = obstacles
        palms.flatMap(\.nodes).forEach { $0.removeFromParent() }
        palms = []
        guard let scene, let trunk, !crowns.isEmpty else { return }

        let screen = CGRect(origin: .zero, size: scene.size)
        var planted: [(center: CGPoint, radius: CGFloat)] = []
        for island in Self.islands(of: obstacles) {
            var random = SeededRandom(seed: Self.seed(for: island))
            let wanted = island.count >= Tuning.iconsForSecondPalm ? 2 : 1
            var spots = Self.candidates(on: island, random: &random)
            var grown = 0
            while grown < wanted, !spots.isEmpty {
                let spot = spots.removeFirst()
                let length = CGFloat.random(in: Tuning.trunkLength, using: &random)
                let radius = CGFloat.random(in: Tuning.crownRadius, using: &random)
                let center = CGPoint(x: spot.root.x + spot.direction.dx * length,
                                     y: spot.root.y + spot.direction.dy * length)
                guard screen.insetBy(dx: radius * 0.5, dy: radius * 0.5).contains(center),
                      obstacles.allSatisfy({ !$0.contains(spot.root) || island.contains($0) }),
                      obstacles.allSatisfy({ Self.distance(from: center, to: $0) >= radius * Tuning.crownClearance }),
                      planted.allSatisfy({ hypot($0.center.x - center.x, $0.center.y - center.y) >= ($0.radius + radius) * 0.9 })
                else { continue }
                let crown = crowns[Int.random(in: 0..<crowns.count, using: &random)]
                plant(root: spot.root, center: center, length: length, radius: radius,
                      crown: crown, trunk: trunk, phase: .random(in: 0...(2 * .pi), using: &random), in: scene)
                planted.append((center, radius))
                grown += 1
            }
        }
    }

    func update(time: CGFloat) {
        let omega = 2 * .pi / Tuning.swayPeriod
        for index in palms.indices {
            let palm = palms[index]
            // Two slow swings, so the gusts do not repeat exactly.
            let gust = sin(time * omega + palm.phase) * 0.75 + sin(time * omega * 2.3 + palm.phase * 1.7) * 0.25
            let offset = CGVector(dx: wind.dx * gust * Tuning.swayDistance, dy: wind.dy * gust * Tuning.swayDistance)
            let angle = gust * Tuning.swayAngle
            let moved = hypot(offset.dx - palm.shown.dx, offset.dy - palm.shown.dy)
            let turned = abs(angle - palm.shownAngle) * palm.radius
            guard moved >= Tuning.minimumMove || turned >= Tuning.minimumMove else { continue }
            palm.crown.position = CGPoint(x: palm.rest.x + offset.dx, y: palm.rest.y + offset.dy)
            palm.crown.zRotation = angle
            palm.crownShadow.position = CGPoint(x: palm.crown.position.x + Tuning.shadowOffset.dx,
                                                y: palm.crown.position.y + Tuning.shadowOffset.dy)
            palm.crownShadow.zRotation = angle
            palms[index].shown = offset
            palms[index].shownAngle = angle
        }
    }

    // MARK: - Placement

    private struct Spot {
        let root: CGPoint
        let direction: CGVector
    }

    /// Icon areas grouped by island: areas close enough for their sand to merge.
    private static func islands(of obstacles: [CGRect]) -> [[CGRect]] {
        var groups: [[CGRect]] = []
        for rect in obstacles {
            let near = groups.indices.filter { index in
                groups[index].contains { gap(between: $0, and: rect) < Tuning.islandGap }
            }
            var merged = [rect]
            for index in near.reversed() { merged += groups.remove(at: index) }
            groups.append(merged)
        }
        return groups
    }

    /// Where a palm may grow on an island: from an icon area's corners first,
    /// leaning out diagonally, then from the middle of its sides, in a shuffled order.
    private static func candidates(on island: [CGRect], random: inout SeededRandom) -> [Spot] {
        var corners: [Spot] = []
        var sides: [Spot] = []
        for rect in island {
            for (sx, sy) in [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0)] as [(CGFloat, CGFloat)] {
                let root = CGPoint(x: rect.midX + sx * rect.width / 2, y: rect.midY + sy * rect.height / 2)
                let tilt = CGFloat.random(in: -0.35...0.35, using: &random)
                corners.append(Spot(root: root, direction: unit(atan2(sy, sx) + tilt)))
            }
            for (nx, ny) in [(0.0, 1.0), (0.0, -1.0), (1.0, 0.0), (-1.0, 0.0)] as [(CGFloat, CGFloat)] {
                let root = CGPoint(x: rect.midX + nx * (rect.width / 2 + 6), y: rect.midY + ny * (rect.height / 2 + 6))
                let tilt = CGFloat.random(in: -0.3...0.3, using: &random)
                sides.append(Spot(root: root, direction: unit(atan2(ny, nx) + tilt)))
            }
        }
        return corners.shuffled(using: &random) + sides.shuffled(using: &random)
    }

    private static func unit(_ angle: CGFloat) -> CGVector { CGVector(dx: cos(angle), dy: sin(angle)) }

    private static func distance(from p: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - p.x, 0, p.x - rect.maxX)
        let dy = max(rect.minY - p.y, 0, p.y - rect.maxY)
        return hypot(dx, dy)
    }

    private static func gap(between a: CGRect, and b: CGRect) -> CGFloat {
        let dx = max(b.minX - a.maxX, 0, a.minX - b.maxX)
        let dy = max(b.minY - a.maxY, 0, a.minY - b.maxY)
        return hypot(dx, dy)
    }

    /// The same island always gets the same palms.
    private static func seed(for island: [CGRect]) -> UInt64 {
        island.reduce(UInt64(0x9A1_5EED)) { seed, rect in
            var random = SeededRandom(seed: seed ^ UInt64(bitPattern: Int64(rect.minX.rounded())) << 20
                ^ UInt64(bitPattern: Int64(rect.minY.rounded())))
            return random.next()
        }
    }

    private func plant(root: CGPoint, center: CGPoint, length: CGFloat, radius: CGFloat,
                       crown: SKTexture, trunk: SKTexture, phase: CGFloat, in scene: SKScene) {
        let angle = atan2(center.y - root.y, center.x - root.x)
        func trunkSprite() -> SKSpriteNode {
            let sprite = SKSpriteNode(texture: trunk)
            sprite.anchorPoint = CGPoint(x: 0, y: 0.5)
            sprite.size = CGSize(width: length, height: Tuning.trunkWidth)
            sprite.zRotation = angle
            return sprite
        }
        func crownSprite() -> SKSpriteNode {
            let sprite = SKSpriteNode(texture: crown)
            sprite.size = CGSize(width: radius * 2 * Self.crownPadding, height: radius * 2 * Self.crownPadding)
            sprite.position = center
            return sprite
        }
        let shadowTrunk = trunkSprite()
        // The trunk's shadow starts at its foot and reaches the crown's shadow.
        let shadowEnd = CGPoint(x: center.x + Tuning.shadowOffset.dx, y: center.y + Tuning.shadowOffset.dy)
        shadowTrunk.position = root
        shadowTrunk.zRotation = atan2(shadowEnd.y - root.y, shadowEnd.x - root.x)
        shadowTrunk.size.width = hypot(shadowEnd.x - root.x, shadowEnd.y - root.y)
        let shadowCrown = crownSprite()
        shadowCrown.position = shadowEnd
        for shadow in [shadowTrunk, shadowCrown] {
            shadow.color = .black
            shadow.colorBlendFactor = 1
            shadow.alpha = Tuning.shadowAlpha
            shadow.zPosition = shadowZPosition
        }
        let trunkNode = trunkSprite()
        trunkNode.position = root
        trunkNode.zPosition = zPosition
        let crownNode = crownSprite()
        crownNode.zPosition = zPosition + 0.01
        let nodes: [SKNode] = [shadowTrunk, shadowCrown, trunkNode, crownNode]
        nodes.forEach(scene.addChild)
        palms.append(Palm(nodes: nodes, crown: crownNode, crownShadow: shadowCrown,
                          rest: center, radius: radius, phase: phase))
    }

    // MARK: - Drawing

    /// The crown texture spans this much more than the crown's radius, for curled tips.
    private static let crownPadding: CGFloat = 1.1

    private static func context(width: Int, height: Int) -> CGContext {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
    }

    /// A leaning trunk seen from above, along +x from its foot: tapered, ringed,
    /// lit on one side.
    private static func trunkTexture() -> SKTexture {
        let length = 160, width = 26
        let context = context(width: length, height: width)
        let l = CGFloat(length), w = CGFloat(width)
        func half(_ t: CGFloat) -> CGFloat { w / 2 * (0.92 - 0.38 * t) }
        let outline = CGMutablePath()
        let steps = 24
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let point = CGPoint(x: t * l, y: w / 2 + half(t))
            step == 0 ? outline.move(to: point) : outline.addLine(to: point)
        }
        for step in stride(from: steps, through: 0, by: -1) {
            let t = CGFloat(step) / CGFloat(steps)
            outline.addLine(to: CGPoint(x: t * l, y: w / 2 - half(t)))
        }
        outline.closeSubpath()
        context.saveGState()
        context.addPath(outline)
        context.clip()
        let trunk = Palette.trunk
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [
            trunk.shaded(0.62).cgColor, trunk.cgColor, trunk.shaded(1.28).cgColor,
        ] as CFArray, locations: [0, 0.55, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: w), options: [])
        // Rings left by old fronds.
        context.setStrokeColor(trunk.shaded(0.55).withAlphaComponent(0.7).cgColor)
        context.setLineWidth(1.6)
        var x: CGFloat = 6
        while x < l {
            let t = x / l
            context.move(to: CGPoint(x: x, y: w / 2 - half(t)))
            context.addQuadCurve(to: CGPoint(x: x, y: w / 2 + half(t)), control: CGPoint(x: x + 3, y: w / 2))
            x += 9
        }
        context.strokePath()
        context.restoreGState()
        return SKTexture(cgImage: context.makeImage()!)
    }

    /// A crown of pinnate fronds radiating from the top of the trunk, a darker
    /// lower tier under a lighter upper one, with coconuts at the heart.
    private static func crownTexture(seed: UInt64) -> SKTexture {
        var random = SeededRandom(seed: seed)
        let radius = 100 * Tuning.textureScale / 2
        let size = Int((radius * 2 * crownPadding).rounded())
        let context = context(width: size, height: size)
        let middle = CGFloat(size) / 2
        context.translateBy(x: middle, y: middle)

        let lower = Int.random(in: 6...7, using: &random)
        let upper = Int.random(in: 5...6, using: &random)
        let start = CGFloat.random(in: 0...(2 * .pi), using: &random)
        for index in 0..<lower {
            let angle = start + CGFloat(index) / CGFloat(lower) * 2 * .pi + .random(in: -0.2...0.2, using: &random)
            drawFrond(angle: angle, length: radius * .random(in: 0.88...1.0, using: &random),
                      color: Palette.frondDark, random: &random, in: context)
        }
        for index in 0..<upper {
            let angle = start + (CGFloat(index) + 0.5) / CGFloat(upper) * 2 * .pi + .random(in: -0.25...0.25, using: &random)
            drawFrond(angle: angle, length: radius * .random(in: 0.66...0.82, using: &random),
                      color: Palette.frondLight, random: &random, in: context)
        }
        let nut = radius * 0.09
        for index in 0..<3 {
            let a = start + CGFloat(index) * 2.1
            let c = CGPoint(x: cos(a) * nut * 0.9, y: sin(a) * nut * 0.9)
            context.setFillColor(Palette.coconut.cgColor)
            context.fillEllipse(in: CGRect(x: c.x - nut, y: c.y - nut, width: nut * 2, height: nut * 2))
            context.setFillColor(Palette.coconut.shaded(1.5).withAlphaComponent(0.6).cgColor)
            context.fillEllipse(in: CGRect(x: c.x - nut * 0.6, y: c.y - nut * 0.1, width: nut * 0.7, height: nut * 0.7))
        }
        let texture = SKTexture(cgImage: context.makeImage()!)
        texture.filteringMode = .linear
        return texture
    }

    /// One frond: a curved rib with leaflets on both sides, longest in the middle,
    /// pointing towards the tip.
    private static func drawFrond(angle: CGFloat, length: CGFloat, color: NSColor,
                                  random: inout SeededRandom, in context: CGContext) {
        let curl = CGFloat.random(in: -0.28...0.28, using: &random)
        let reach = length * 0.24
        func rib(_ t: CGFloat) -> CGPoint { CGPoint(x: t * length, y: curl * length * t * t) }

        context.saveGState()
        context.rotate(by: angle)
        context.setLineCap(.round)
        var t: CGFloat = 0.08
        while t < 0.98 {
            let base = rib(t)
            let leaflet = reach * pow(sin(.pi * min(t * 1.1, 1)), 0.7) * .random(in: 0.85...1.1, using: &random)
            let slope = atan2(2 * curl * t, 1)
            for side in [-1.0, 1.0] as [CGFloat] {
                let a = slope + side * (0.95 - 0.5 * t)
                let tip = CGPoint(x: base.x + cos(a) * leaflet, y: base.y + sin(a) * leaflet)
                let shade = CGFloat.random(in: 0.85...1.15, using: &random) * (side > 0 ? 1.08 : 0.92)
                context.setStrokeColor(color.shaded(shade).cgColor)
                context.setLineWidth(max(2.6 * (1 - t * 0.6), 1.0))
                context.move(to: base)
                context.addQuadCurve(to: tip, control: CGPoint(x: (base.x + tip.x) / 2 + leaflet * 0.15,
                                                               y: (base.y + tip.y) / 2))
                context.strokePath()
            }
            t += 0.035
        }
        context.setStrokeColor(Palette.rib.withAlphaComponent(0.55).cgColor)
        context.setLineWidth(1.8)
        context.move(to: rib(0))
        for step in 1...16 { context.addLine(to: rib(CGFloat(step) / 16)) }
        context.strokePath()
        context.restoreGState()
    }
}

private extension NSColor {
    func shaded(_ factor: CGFloat) -> NSColor {
        let rgb = usingColorSpace(.sRGB) ?? self
        return NSColor(srgbRed: min(rgb.redComponent * factor, 1), green: min(rgb.greenComponent * factor, 1),
                       blue: min(rgb.blueComponent * factor, 1), alpha: rgb.alphaComponent)
    }
}
