import AppKit
import SpriteKit

/// The Meadow theme's grass in the foreground: tufts of blades over the
/// lawn, thickest and tallest in a strip along the bottom of the screen and
/// shorter towards the trees, a few with a daisy or a buttercup. They lean
/// in the wind (`MeadowWind`), gusts sweeping across them, and a moving
/// mouse brushes them aside.
///
/// A tuft does not turn: its blades are drawn bent, one frame per art pixel
/// the tallest blade's tip leans, so it bends on the grid and stays crisp.
/// Every frame is packed in one atlas, so the tufts draw in one pass, and a
/// texture is swapped only when the frame changes. The wind and the flutter
/// are curves of time, cheap enough for the idle frame rate; only the
/// spring the mouse sets off (a `SwayingBlade`) asks for the full rate. A
/// tuft an icon area overlaps fades out.
final class MeadowGrass {
    enum Tuning {
        static let seed: UInt64 = 0x6_2A55
        /// Tufts per hundred points of screen width, and the most on one screen.
        static let density: CGFloat = 20
        static let maximumCount = 520
        /// Share of the tufts packed in the strip along the bottom, and its
        /// height in art pixels; the rest spread over the lawn, more of them
        /// nearer the front.
        static let stripShare = 0.3
        static let stripRows = -2...3
        /// Variants drawn: plain tufts from short to tall, and tufts with a flower.
        static let plainVariants = 22
        static let plainHeights = 3...21
        static let flowerVariants = 6
        static let flowerHeights = 8...15
        /// Chance that a tuft below the lawn's far edge carries a flower.
        static let flowerChance = 0.09
        /// How far the tallest blade's tip leans, in art pixels, for a lean
        /// of one radian, per art pixel of its height.
        static let leanScale: CGFloat = 0.8
        /// The furthest a tip leans, per art pixel of the blade's height.
        static let reach = 0.62
        /// The spring the mouse sets off; the breeze here is the wind's flutter.
        static let sway = SwayingBlade.Tuning(
            breeze: 0, breezePeriods: MeadowWind.Tuning.flutterPeriods, stiffness: 18, damping: 3.6,
            maximumBend: 0.8, moving: 0.08, mouseRadius: 70, mouseStrength: 90
        )
        /// How a moving mouse stirs the grass: only while it moves.
        static let stir = MouseStir.Tuning(fullSpeed: 500, rise: 10, fade: 4)
        /// How far beyond an icon area a tuft fades, in points.
        static let iconMargin: CGFloat = 6
        /// How fast a tuft fades in or out, per second.
        static let fadeRate: CGFloat = 2
    }

    private struct Tuft {
        var blade: SwayingBlade
        let node: SKSpriteNode
        let variant: TuftVariant
        /// -1 when the variant is drawn mirrored.
        let side: CGFloat
        let bounds: CGRect
        var frame = Int.min
        var alpha: CGFloat = 1
        var hidden = false
    }

    private var tufts: [Tuft] = []
    private var stir = MouseStir(Tuning.stir)

    /// - Parameter lawnTop: the lawn's top, in art pixels from the bottom.
    func build(in parent: SKNode, size: CGSize, pixel: CGFloat, lawnTop: Int, zPosition: CGFloat) {
        var random = SeededRandom(seed: Tuning.seed)
        let plain = (0..<Tuning.plainVariants).map { index -> TuftVariant in
            let t = Double(index) / Double(Tuning.plainVariants - 1)
            let heights = Tuning.plainHeights
            let height = heights.lowerBound + Int((t * Double(heights.upperBound - heights.lowerBound)).rounded())
            return TuftVariant(height: height, flower: nil, random: &random)
        }
        let flowers = (0..<Tuning.flowerVariants).map { index in
            TuftVariant(height: .random(in: Tuning.flowerHeights, using: &random),
                        flower: Flower.all[index % Flower.all.count], random: &random)
        }
        TuftVariant.pack(plain + flowers)

        let columns = Int((size.width / pixel).rounded(.up))
        let count = min(Int(size.width / 100 * Tuning.density), Tuning.maximumCount)
        for _ in 0..<count {
            // The foot, in art pixels: the strip along the bottom, or anywhere
            // on the lawn, more often nearer the front.
            let row = Double.random(in: 0..<1, using: &random) < Tuning.stripShare
                ? Int.random(in: Tuning.stripRows, using: &random)
                : Int(Double(lawnTop - 1) * pow(.random(in: 0..<1, using: &random), 1.2))
            let column = Int.random(in: 0..<columns, using: &random)
            // Nearer the front, taller.
            let front = 1 - min(max(Double(row) / Double(max(lawnTop - 1, 1)), 0), 1)
            let variant: TuftVariant
            if front > 0.15, Double.random(in: 0..<1, using: &random) < Tuning.flowerChance {
                variant = flowers.randomElement(using: &random)!
            } else {
                let heights = Tuning.plainHeights
                let wanted = (4.5 + 11.5 * pow(front, 1.4)) * .random(in: 0.65...1.3, using: &random)
                let index = Int((wanted - Double(heights.lowerBound))
                                / Double(heights.upperBound - heights.lowerBound) * Double(plain.count - 1))
                variant = plain[min(max(index, 0), plain.count - 1)]
            }

            let x = CGFloat(column) * pixel + pixel / 2
            let y = CGFloat(row) * pixel
            let side: CGFloat = Bool.random(using: &random) ? 1 : -1
            let node = SKSpriteNode(texture: variant.frames[variant.reach])
            node.anchorPoint = CGPoint(x: 0.5, y: 0)
            node.xScale = side * pixel
            node.yScale = pixel
            node.position = CGPoint(x: x, y: y)
            // Lower on screen is nearer: drawn in front.
            node.zPosition = zPosition + 0.5 * (1 - y / size.height)
            parent.addChild(node)

            let height = CGFloat(variant.height) * pixel
            let half = CGFloat(variant.margin) * pixel * 0.7
            tufts.append(Tuft(
                blade: SwayingBlade(node: node, base: node.position, height: height,
                                    lean: .random(in: -0.05...0.05, using: &random),
                                    phase: .random(in: 0...(2 * .pi), using: &random)),
                node: node, variant: variant, side: side,
                bounds: CGRect(x: x - half, y: y, width: 2 * half, height: height + 2 * pixel)
            ))
        }
    }

    /// Multiplies every tuft by `color`, for the time of day.
    func tint(_ color: NSColor) {
        for tuft in tufts {
            tuft.node.color = color
            tuft.node.colorBlendFactor = 1
        }
    }

    /// Whitens every tuft by `amount` (0…1) towards `color`, for settled
    /// snow; a multiply cannot whiten, so the tufts take a small shader while
    /// there is any, and none otherwise.
    func settle(snow amount: Float, color: SIMD3<Float>) {
        let isSnowy = amount > 0.004
        if isSnowy != self.isSnowy {
            self.isSnowy = isSnowy
            for tuft in tufts { tuft.node.shader = isSnowy ? snowShader : nil }
        }
        if snowUniform.floatValue != amount { snowUniform.floatValue = amount }
        if snowColorUniform.vectorFloat3Value != color { snowColorUniform.vectorFloat3Value = color }
    }

    private var isSnowy = false
    private let snowUniform = SKUniform(name: "u_snow", float: 0)
    private let snowColorUniform = SKUniform(name: "u_snow_color", vectorFloat3: .one)
    /// One shader for every tuft, so they still draw in one pass.
    private lazy var snowShader = SKShader(source: """
        void main() {
            vec4 c = SKDefaultShading();
            // Premultiplied: the snow's colour as opaque as the texel.
            gl_FragColor = vec4(mix(c.rgb, u_snow_color * c.a, u_snow), c.a);
        }
        """, uniforms: [snowUniform, snowColorUniform])

    /// Fades out the tufts an icon area overlaps.
    func layOut(_ obstacles: [CGRect]) {
        for index in tufts.indices {
            let bounds = tufts[index].bounds.insetBy(dx: -Tuning.iconMargin, dy: -Tuning.iconMargin)
            tufts[index].hidden = obstacles.contains { $0.intersects(bounds) }
        }
    }

    /// - Parameter mouse: the pointer in screen points.
    /// - Returns: whether a tuft springs back fast enough to need the full frame rate.
    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, wind: MeadowWind) -> Bool {
        _ = stir.update(mouse: mouse, dt: dt)
        // A still mouse leaves the grass be; a moving one pushes as hard as it is quick.
        let push = stir.strength > 0 ? mouse : nil
        let base = Tuning.sway
        let tuning = SwayingBlade.Tuning(
            breeze: wind.flutter, breezePeriods: base.breezePeriods, stiffness: base.stiffness,
            damping: base.damping, maximumBend: base.maximumBend, moving: base.moving,
            mouseRadius: base.mouseRadius, mouseStrength: base.mouseStrength * stir.strength
        )

        var isActive = false
        for index in tufts.indices {
            var tuft = tufts[index]
            fade(&tuft, dt: dt)
            if tuft.alpha == 0 {
                tufts[index] = tuft
                continue
            }
            let (angle, moving) = tuft.blade.sway(dt: dt, time: time, mouse: push, tuning: tuning)
            if moving { isActive = true }

            // The tip leans by whole art pixels; a mirrored tuft leans its frames the other way.
            let variant = tuft.variant
            let lean = -sin(angle + wind.lean(at: tuft.blade.base.x)) * CGFloat(variant.height) * Tuning.leanScale
            let frame = max(-variant.reach, min(variant.reach, Int((lean * tuft.side).rounded())))
            if frame != tuft.frame {
                tuft.frame = frame
                tuft.node.texture = variant.frames[frame + variant.reach]
            }
            tufts[index] = tuft
        }
        return isActive
    }

    private func fade(_ tuft: inout Tuft, dt: CGFloat) {
        let target: CGFloat = tuft.hidden ? 0 : 1
        guard tuft.alpha != target else { return }
        let step = Tuning.fadeRate * dt
        tuft.alpha = abs(target - tuft.alpha) <= step
            ? target : tuft.alpha + (target > tuft.alpha ? step : -step)
        tuft.node.alpha = tuft.alpha
    }
}

// MARK: - Art

/// The greens of the blades, from the shade at their foot to their sunlit
/// tips: the lawn's own five, a darker two under them and a brighter one.
private enum GrassPalette {
    static let greens = [Pixel(0x1F5C2C), Pixel(0x2A7430), Pixel(0x3C9434), Pixel(0x4FAA38),
                         Pixel(0x63BC3E), Pixel(0x7ACA46), Pixel(0x96D856), Pixel(0xB6E46C)]
}

/// A small flower on a blade's tip: petals around a heart.
private struct Flower {
    let petal: Pixel, petalShade: Pixel, heart: Pixel

    static let all = [
        // A daisy.
        Flower(petal: Pixel(0xFAFAF0), petalShade: Pixel(0xD8DCD0), heart: Pixel(0xF2C230)),
        // A buttercup.
        Flower(petal: Pixel(0xF8DC40), petalShade: Pixel(0xD8A828), heart: Pixel(0xFFF4B0)),
    ]
}

/// One drawn tuft: a few blades from one foot, a frame for every art pixel
/// the tallest blade's tip may lean, from `reach` pixels left to `reach` right.
private final class TuftVariant {
    private struct Blade {
        /// Its foot, in art pixels from the tuft's middle.
        let root: Int
        let height: Int
        /// The angle it splays at, in radians; positive leans it right.
        let splay: Double
        /// Its foot's shade, an index into the greens.
        let tone: Int
        /// Whether its lower part is two pixels wide.
        let thick: Bool
    }

    let height: Int
    let reach: Int
    /// How far a blade may reach beside the foot, in art pixels.
    let margin: Int
    private let blades: [Blade]
    private let flower: Flower?
    private(set) var frames: [SKTexture] = []
    private var images: [CGImage] = []

    init(height: Int, flower: Flower?, random: inout SeededRandom) {
        self.height = height
        self.flower = flower
        reach = max(Int((MeadowGrass.Tuning.reach * Double(height)).rounded()), 1)
        margin = height + 3
        // The tallest blade stands in the middle; the others splay outwards.
        var blades = [Blade(root: 0, height: height, splay: .random(in: -0.05...0.05, using: &random),
                            tone: .random(in: 1...2, using: &random), thick: height >= 9)]
        let count = height <= 6 ? Int.random(in: 1...3, using: &random) : Int.random(in: 3...6, using: &random)
        let spread = max(min(height / 4, 2), 1)
        for _ in 0..<count {
            let root = Int.random(in: -spread...spread, using: &random)
            let tall = max(Int(Double(height) * .random(in: 0.4...0.9, using: &random)), 2)
            blades.append(Blade(root: root, height: tall,
                                splay: Double(root) * 0.12 + .random(in: -0.15...0.15, using: &random),
                                tone: .random(in: 0...2, using: &random), thick: tall >= 10))
        }
        // The darkest drawn first, so the bright blades stand out in front.
        self.blades = [blades[0]] + blades.dropFirst().sorted { $0.tone < $1.tone }
        images = (-reach...reach).map { draw(lean: $0).image() }
    }

    /// Packs every variant's frames in one atlas, so the tufts draw in one pass.
    static func pack(_ variants: [TuftVariant]) {
        var all: [String: CGImage] = [:]
        for (v, variant) in variants.enumerated() {
            for (f, image) in variant.images.enumerated() { all["tuft\(v)-\(f)"] = image }
        }
        let packed = Bitmap.atlas(all, filtering: .nearest)
        for (v, variant) in variants.enumerated() {
            variant.frames = variant.images.indices.map { packed["tuft\(v)-\($0)"]! }
            variant.images = []
        }
    }

    /// The bend, in radians from foot to tip, that leans a blade's tip
    /// `ratio` of its height sideways: a blade bent evenly through `a`
    /// leans (1 - cos a) / a.
    private static func curvature(for ratio: Double) -> Double {
        let target = min(abs(ratio), 0.66)
        var low = 0.0, high = 1.7
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if (1 - cos(middle)) / middle < target { low = middle } else { high = middle }
        }
        return (low + high) / 2 * (ratio < 0 ? -1 : 1)
    }

    private func draw(lean: Int) -> PixelCanvas {
        var canvas = PixelCanvas(width: 2 * margin + 1, height: height + 3)
        let bend = Self.curvature(for: Double(lean) / Double(height))
        let greens = GrassPalette.greens
        var flowerAt: (x: Int, y: Int)?
        for (index, blade) in blades.enumerated() {
            // Walk up the blade in small steps, turning evenly from its splay.
            var x = Double(margin + blade.root) + 0.5, y = 0.0
            let length = Double(blade.height)
            let steps = blade.height * 4
            var last = (x: Int(x), y: 0)
            for step in 0...steps {
                let s = Double(step) / Double(steps)
                let column = Int(floor(x)), row = Int(floor(y))
                let tone = min(blade.tone + Int(s * 5.8), greens.count - 1)
                canvas.set(column, row, greens[tone])
                // The lower part of a tall blade is wider, its far side in shade.
                if blade.thick, s < 0.35 { canvas.set(column + 1, row, greens[max(tone - 1, 0)]) }
                last = (column, row)
                let angle = blade.splay + bend * s
                x += sin(angle) * length / Double(steps)
                y += cos(angle) * length / Double(steps)
            }
            if index == 0 { flowerAt = last }
        }
        if let flower, let at = flowerAt { drawFlower(&canvas, flower, x: at.x, y: at.y) }
        return canvas
    }

    /// A flower of five pixels, its heart on the tip.
    private func drawFlower(_ canvas: inout PixelCanvas, _ flower: Flower, x: Int, y: Int) {
        canvas.set(x - 1, y, flower.petal)
        canvas.set(x + 1, y, flower.petalShade)
        canvas.set(x, y + 1, flower.petal)
        canvas.set(x, y - 1, flower.petalShade)
        canvas.set(x, y, flower.heart)
    }
}
