import AppKit
import SpriteKit

/// The Pond theme's growth around the desktop icons: a few tufts of grass,
/// some with a broad leaf, at each icon's lower corners and sides, and a
/// leaf or two floating at its foot.
///
/// Where they go is drawn from a seed taken from the icon's frame, so an
/// icon keeps the same tufts until it moves; they are laid out again only
/// when icons move, from textures drawn once. A tuft is one sprite turning
/// about its foot: the breeze is a fixed curve of time, cheap enough for the
/// idle frame rate, and only the spring the mouse sets off asks for the full
/// rate. The floating leaves never move.
final class IconTufts {
    enum Tuning {
        static let seed: UInt64 = 0x7_0F75
        static let tuftVariants = 10
        static let tuftHeight: ClosedRange<CGFloat> = 30...56
        static let tuftsPerIcon = 3...5
        static let leafVariants = 6
        static let leafLength: ClosedRange<CGFloat> = 28...40
        static let leavesPerIcon = 1...3
        /// Breeze: amplitude in radians, and its two periods in seconds.
        static let breeze: CGFloat = 0.09
        static let breezePeriods: (CGFloat, CGFloat) = (6.3, 2.7)
        static let stiffness: CGFloat = 16
        static let damping: CGFloat = 4
        /// The mouse's reach around a tuft's middle, and its strength.
        static let mouseRadius: CGFloat = 70
        static let mouseStrength: CGFloat = 30
        static let maximumBend: CGFloat = 0.6
        /// Bend speed, in radians per second, above which a tuft asks for the full rate.
        static let moving: CGFloat = 0.08
    }

    private enum Palette {
        static let blades = [
            NSColor(calibratedRed: 0.20, green: 0.62, blue: 0.27, alpha: 1),
            NSColor(calibratedRed: 0.31, green: 0.74, blue: 0.32, alpha: 1),
            NSColor(calibratedRed: 0.45, green: 0.80, blue: 0.34, alpha: 1),
            NSColor(calibratedRed: 0.12, green: 0.46, blue: 0.24, alpha: 1),
        ]
        static let leaf = NSColor(calibratedRed: 0.24, green: 0.68, blue: 0.33, alpha: 1)
        static let leafVein = NSColor(calibratedRed: 0.14, green: 0.50, blue: 0.26, alpha: 1)
        static let floating = [
            (fill: NSColor(calibratedRed: 0.36, green: 0.66, blue: 0.26, alpha: 1),
             vein: NSColor(calibratedRed: 0.24, green: 0.50, blue: 0.20, alpha: 1)),
            (fill: NSColor(calibratedRed: 0.80, green: 0.58, blue: 0.20, alpha: 1),
             vein: NSColor(calibratedRed: 0.62, green: 0.40, blue: 0.14, alpha: 1)),
        ]
        static let shadow = NSColor(calibratedRed: 0.02, green: 0.08, blue: 0.11, alpha: 0.5)
    }

    private struct Tuft {
        let node: SKSpriteNode
        let base: CGPoint
        let height: CGFloat
        let lean: CGFloat
        let phase: CGFloat
        var bend: CGFloat = 0
        var speed: CGFloat = 0
        /// The angle last written to the node.
        var drawn: CGFloat
    }

    private let layer = SKNode()
    private var tuftTextures: [(texture: SKTexture, height: CGFloat)] = []
    private var leafTextures: [SKTexture] = []
    private var shadowTexture: SKTexture?
    private var tufts: [Tuft] = []
    private var size: CGSize = .zero
    private var tuftZ: CGFloat = 0
    private var leafZ: CGFloat = 0

    /// - Parameters:
    ///   - tuftZ: the layer tufts stand in, shared with the reeds.
    ///   - leafZ: the layer floating leaves lie in.
    func build(in parent: SKNode, size: CGSize, tuftZ: CGFloat, leafZ: CGFloat) {
        self.size = size
        self.tuftZ = tuftZ
        self.leafZ = leafZ
        parent.addChild(layer)
        var random = SeededRandom(seed: Tuning.seed)
        tuftTextures = (0..<Tuning.tuftVariants).map { _ in
            let height = CGFloat.random(in: Tuning.tuftHeight, using: &random)
            return (Self.tuftTexture(height: height, random: &random), height)
        }
        leafTextures = (0..<Tuning.leafVariants).map { _ in
            Self.leafTexture(length: .random(in: Tuning.leafLength, using: &random),
                             angle: .random(in: 0...(2 * .pi), using: &random),
                             colors: Palette.floating.randomElement(using: &random)!)
        }
        shadowTexture = Self.shadowTexture()
        packIntoAtlas()
    }

    /// Moves every texture into one atlas, so SpriteKit draws all the tufts
    /// and leaves in one pass instead of one per texture.
    private func packIntoAtlas() {
        var images: [String: Any] = [:]
        func add(_ name: String, _ texture: SKTexture) {
            let image = texture.cgImage()
            images[name] = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
        }
        for (index, variant) in tuftTextures.enumerated() { add("tuft\(index)", variant.texture) }
        for (index, texture) in leafTextures.enumerated() { add("leaf\(index)", texture) }
        if let shadowTexture { add("shadow", shadowTexture) }
        let atlas = SKTextureAtlas(dictionary: images)
        func packed(_ name: String) -> SKTexture {
            let texture = atlas.textureNamed(name)
            texture.filteringMode = .nearest
            return texture
        }
        tuftTextures = tuftTextures.indices.map { (packed("tuft\($0)"), tuftTextures[$0].height) }
        leafTextures = leafTextures.indices.map { packed("leaf\($0)") }
        if shadowTexture != nil { shadowTexture = packed("shadow") }
    }

    /// Lays the tufts and leaves out again around the icons.
    /// - Parameter obstacles: icon areas in screen points.
    func layOut(_ obstacles: [CGRect]) {
        layer.removeAllChildren()
        tufts.removeAll()
        guard !tuftTextures.isEmpty else { return }
        for rect in obstacles {
            var random = SeededRandom(seed: Tuning.seed
                ^ UInt64(bitPattern: Int64(rect.minX.rounded())) &* 0x9E37_79B9
                ^ UInt64(bitPattern: Int64(rect.minY.rounded())) &* 0x85EB_CA6B)
            // Feet outside the icon: its lower corners, its sides, under its middle.
            var spots = [
                CGPoint(x: rect.minX - 2, y: rect.minY + 4),
                CGPoint(x: rect.maxX + 2, y: rect.minY + 4),
                CGPoint(x: rect.minX - 4, y: rect.minY + rect.height * .random(in: 0.3...0.6, using: &random)),
                CGPoint(x: rect.maxX + 4, y: rect.minY + rect.height * .random(in: 0.3...0.6, using: &random)),
                CGPoint(x: rect.midX + rect.width * .random(in: -0.3...0.3, using: &random), y: rect.minY - 8),
            ]
            spots.shuffle(using: &random)
            let count = Int.random(in: Tuning.tuftsPerIcon, using: &random)
            for spot in spots.prefix(count) {
                let base = CGPoint(x: spot.x + .random(in: -4...4, using: &random),
                                   y: spot.y + .random(in: -3...3, using: &random))
                let variant = tuftTextures.randomElement(using: &random)!
                // Leaning out, away from the icon.
                let side: CGFloat = base.x < rect.minX ? 1 : base.x > rect.maxX ? -1 : 0
                let lean = side * 0.12 + .random(in: -0.06...0.06, using: &random)
                let phase = CGFloat.random(in: 0...6, using: &random)
                // Skip a tuft whose foot is under another icon.
                if obstacles.contains(where: { $0 != rect && $0.contains(base) }) { continue }
                addTuft(variant.texture, height: variant.height, at: base, lean: lean, phase: phase)
            }
            for _ in 0..<Int.random(in: Tuning.leavesPerIcon, using: &random) {
                let point = CGPoint(x: rect.minX + rect.width * .random(in: -0.2...1.2, using: &random),
                                    y: rect.minY - .random(in: 6...18, using: &random))
                let texture = leafTextures.randomElement(using: &random)!
                if obstacles.contains(where: { $0.contains(point) }) { continue }
                let leaf = SKSpriteNode(texture: texture)
                leaf.position = point
                leaf.zPosition = leafZ + (1 - point.y / size.height) * 0.5
                layer.addChild(leaf)
            }
        }
    }

    private func addTuft(_ texture: SKTexture, height: CGFloat, at base: CGPoint, lean: CGFloat, phase: CGFloat) {
        let depth = (1 - base.y / size.height) * 0.5
        if let shadowTexture {
            let shadow = SKSpriteNode(texture: shadowTexture)
            shadow.position = base
            shadow.zPosition = leafZ + depth
            layer.addChild(shadow)
        }
        let sprite = SKSpriteNode(texture: texture)
        sprite.anchorPoint = CGPoint(x: 0.5, y: 0)
        sprite.position = base
        // Lower on screen is nearer: drawn in front, among the reeds.
        sprite.zPosition = tuftZ + 0.1 + depth
        sprite.zRotation = lean
        layer.addChild(sprite)
        tufts.append(Tuft(node: sprite, base: base, height: height, lean: lean, phase: phase, drawn: lean))
    }

    /// - Parameter mouse: the pointer in screen points.
    /// - Returns: whether a tuft moves fast enough to need the full frame rate.
    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?) -> Bool {
        var isActive = false
        let (slow, quick) = Tuning.breezePeriods
        for index in tufts.indices {
            var tuft = tufts[index]
            var push: CGFloat = 0
            if let mouse {
                let angle = tuft.lean + tuft.bend
                let middle = CGPoint(x: tuft.base.x - sin(angle) * tuft.height / 2,
                                     y: tuft.base.y + cos(angle) * tuft.height / 2)
                // Only the sideways push bends a tuft; a push to the right tilts it clockwise.
                push = -repulsion(from: mouse, at: middle, radius: Tuning.mouseRadius,
                                  strength: Tuning.mouseStrength).dx
            }
            if push != 0 || tuft.bend != 0 || tuft.speed != 0 {
                let accel = -Tuning.stiffness * tuft.bend - Tuning.damping * tuft.speed + push
                tuft.speed += accel * dt
                tuft.bend = max(-Tuning.maximumBend, min(Tuning.maximumBend, tuft.bend + tuft.speed * dt))
                if abs(tuft.speed) > Tuning.moving {
                    isActive = true
                } else if push == 0, abs(tuft.bend) < 0.002 {
                    tuft.bend = 0
                    tuft.speed = 0
                }
            }
            let breeze = Tuning.breeze * (sin(2 * .pi * time / slow + tuft.base.x * 0.01 + tuft.phase)
                                          + 0.4 * sin(2 * .pi * time / quick + tuft.phase * 2))
            let angle = tuft.lean + tuft.bend + breeze
            // Skip a write the tip would not show.
            if abs(angle - tuft.drawn) * tuft.height >= 0.5 {
                tuft.node.zRotation = angle
                tuft.drawn = angle
            }
            tufts[index] = tuft
        }
        return isActive
    }

    // MARK: - Drawing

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

    /// A fan of blades from one foot at the bottom middle, sometimes with a
    /// broad leaf on a stalk among them.
    private static func tuftTexture(height: CGFloat, random: inout SeededRandom) -> SKTexture {
        let width = height * 1.2
        let context = context(width: width, height: height)
        let mid = width / 2
        let blades = Int.random(in: 4...7, using: &random)
        let hasLeaf = Bool.random(using: &random)
        var order = Array(0..<blades)
        order.shuffle(using: &random)
        for index in order {
            // Spread from left to right, the middle ones tallest.
            let spread = CGFloat(index) / CGFloat(blades - 1) * 2 - 1
            let tall = height * (1 - 0.35 * abs(spread)) * .random(in: 0.8...1, using: &random)
            let tip = CGPoint(x: mid + spread * width * 0.42 + .random(in: -3...3, using: &random), y: tall)
            let foot = CGFloat.random(in: 7...9, using: &random)
            let footX = mid + spread * 6
            let path = CGMutablePath()
            path.move(to: CGPoint(x: footX - foot / 2, y: 0))
            path.addQuadCurve(to: tip, control: CGPoint(x: footX - foot / 2 + spread * 4, y: tall * 0.55))
            path.addQuadCurve(to: CGPoint(x: footX + foot / 2, y: 0),
                              control: CGPoint(x: footX + foot / 2 + spread * 4, y: tall * 0.55))
            path.closeSubpath()
            context.addPath(path)
            context.setFillColor(Palette.blades.randomElement(using: &random)!.cgColor)
            context.fillPath()
        }
        if hasLeaf {
            // A stalk up one side, and a pointed leaf tilted outwards on it.
            let side: CGFloat = Bool.random(using: &random) ? 1 : -1
            let top = CGPoint(x: mid + side * width * 0.18, y: height * 0.62)
            context.setFillColor(Palette.leafVein.cgColor)
            let stalk = CGMutablePath()
            stalk.move(to: CGPoint(x: mid - 2, y: 0))
            stalk.addLine(to: CGPoint(x: top.x - 2, y: top.y))
            stalk.addLine(to: CGPoint(x: top.x + 2, y: top.y))
            stalk.addLine(to: CGPoint(x: mid + 2, y: 0))
            stalk.closeSubpath()
            context.addPath(stalk)
            context.fillPath()
            let length = min(height * 0.5, width * 0.45)
            let angle = CGFloat.pi / 2 - side * 0.7
            let along = CGVector(dx: cos(angle), dy: sin(angle))
            let across = CGVector(dx: -along.dy, dy: along.dx)
            func at(_ a: CGFloat, _ c: CGFloat) -> CGPoint {
                CGPoint(x: top.x + along.dx * a + across.dx * c, y: top.y + along.dy * a + across.dy * c)
            }
            let leaf = CGMutablePath()
            leaf.move(to: at(0, 0))
            leaf.addQuadCurve(to: at(length, 0), control: at(length * 0.4, length * 0.45))
            leaf.addQuadCurve(to: at(0, 0), control: at(length * 0.4, -length * 0.45))
            context.addPath(leaf)
            context.setFillColor(Palette.leaf.cgColor)
            context.fillPath()
            let vein = CGMutablePath()
            vein.move(to: at(0, -1))
            vein.addLine(to: at(length * 0.8, -1))
            vein.addLine(to: at(length * 0.8, 1))
            vein.addLine(to: at(0, 1))
            vein.closeSubpath()
            context.addPath(vein)
            context.setFillColor(Palette.leafVein.cgColor)
            context.fillPath()
        }
        return texture(context)
    }

    /// A pointed leaf lying on the water, drawn already squashed by the
    /// perspective, with its middle at the texture's centre.
    private static func leafTexture(length: CGFloat, angle: CGFloat,
                                    colors: (fill: NSColor, vein: NSColor)) -> SKTexture {
        let side = length + 4
        let context = context(width: side, height: side)
        context.translateBy(x: side / 2, y: side / 2)
        context.scaleBy(x: 1, y: PondTheme.Perspective.squash)
        context.rotate(by: angle)
        let half = length / 2
        let leaf = CGMutablePath()
        leaf.move(to: CGPoint(x: -half, y: 0))
        leaf.addQuadCurve(to: CGPoint(x: half, y: 0), control: CGPoint(x: 0, y: length * 0.42))
        leaf.addQuadCurve(to: CGPoint(x: -half, y: 0), control: CGPoint(x: 0, y: -length * 0.42))
        context.addPath(leaf)
        context.setFillColor(colors.fill.cgColor)
        context.fillPath()
        context.setFillColor(colors.vein.cgColor)
        context.fill(CGRect(x: -half * 0.8, y: -1, width: half * 1.6, height: 2.5))
        return texture(context)
    }

    /// The dark patch on the water at a tuft's foot.
    private static func shadowTexture() -> SKTexture {
        let width: CGFloat = 40
        let height = width * 0.4
        let context = context(width: width, height: height)
        context.setFillColor(Palette.shadow.cgColor)
        context.fillEllipse(in: CGRect(x: 0, y: 0, width: width, height: height))
        return texture(context)
    }
}
