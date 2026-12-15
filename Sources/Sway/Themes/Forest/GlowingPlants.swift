import AppKit
import SpriteKit

/// The Forest theme's glowing plants: bluebells, lanterns, fiddleheads and
/// buds standing in the grass along the bottom of the wood, swaying in the
/// breeze and bending away from the mouse. Each casts a pool of light, which
/// flares when the mouse brushes the plant and dims again.
///
/// A plant does not turn: its stem is drawn bent, one frame per art pixel
/// its tip leans, so it bends on the grid and stays crisp. The bend comes
/// from a `SwayingBlade`, whose breeze is cheap enough for the idle frame
/// rate; only the spring the mouse sets off asks for the full rate. A
/// texture is swapped only when the frame changes. A plant an icon area
/// overlaps fades out.
final class GlowingPlants {
    enum Tuning {
        static let seed: UInt64 = 0x6_10_9A27
        /// Plants per hundred points of screen width.
        static let density: CGFloat = 2.6
        /// The band they grow in, in unit screen height.
        static let band: CGFloat = 0.2
        /// Variants drawn per species; each plant picks one and may mirror it.
        static let variants = 3
        static let sway = SwayingBlade.Tuning(
            breeze: 0.05, breezePeriods: (6.5, 2.9), stiffness: 16, damping: 3.2,
            maximumBend: 0.7, moving: 0.08, mouseRadius: 90, mouseStrength: 30
        )
        /// The light a plant casts at rest, and how fast a flare dims, per second.
        static let restingLight: CGFloat = 0.45
        static let dimming: CGFloat = 0.5
        /// Bend speed, in radians per second, at which a brushed plant flares.
        static let brush: CGFloat = 0.5
        /// How far beyond an icon area a plant fades, in points.
        static let iconMargin: CGFloat = 8
        /// How fast a plant fades in or out, per second.
        static let fadeRate: CGFloat = 2
    }

    private struct Plant {
        var blade: SwayingBlade
        let node: SKSpriteNode
        let halo: SKSpriteNode
        let variant: Variant
        /// -1 when the variant is drawn mirrored.
        let side: CGFloat
        let bounds: CGRect
        var frame = Int.min
        var flare: CGFloat = 0
        var alpha: CGFloat = 1
        var hidden = false
    }

    private var plants: [Plant] = []
    private var pixel: CGFloat = 4

    func build(in parent: SKNode, size: CGSize, pixel: CGFloat, zPosition: CGFloat) {
        self.pixel = pixel
        var random = SeededRandom(seed: Tuning.seed)
        let variants = Species.all.flatMap { species in
            (0..<Tuning.variants).map { _ in Variant(species: species, random: &random) }
        }
        Variant.pack(variants)

        let count = Int(size.width / 100 * Tuning.density)
        for _ in 0..<count {
            let variant = variants.randomElement(using: &random)!
            // On the grid: the middle column's centre and the bottom row's foot.
            let x = (CGFloat.random(in: 0..<size.width, using: &random) / pixel).rounded(.down) * pixel + pixel / 2
            let y = (size.height * Tuning.band * pow(.random(in: 0...1, using: &random), 1.3) / pixel)
                .rounded(.down) * pixel
            let side: CGFloat = Bool.random(using: &random) ? 1 : -1
            let node = SKSpriteNode(texture: variant.frames[variant.reach])
            node.anchorPoint = CGPoint(x: 0.5, y: 0)
            node.xScale = side * pixel
            node.yScale = pixel
            node.position = CGPoint(x: x, y: y)
            // Lower on screen is nearer: drawn in front.
            let depth = 0.3 * (1 - y / size.height)
            node.zPosition = zPosition + depth
            parent.addChild(node)

            let halo = SKSpriteNode(texture: variant.halo)
            halo.blendMode = .add
            halo.alpha = Tuning.restingLight
            // Every plant's light at one depth over all the plants, so they draw together.
            halo.zPosition = 0.4 - depth
            node.addChild(halo)

            let height = CGFloat(variant.height) * pixel
            let reach = CGFloat(variant.reach + Variant.crownHalfWidth) * pixel
            let bounds = CGRect(x: x - reach, y: y, width: 2 * reach, height: height + 6 * pixel)
            plants.append(Plant(
                blade: SwayingBlade(node: node, base: node.position, height: height,
                                    lean: .random(in: -0.08...0.08, using: &random),
                                    phase: .random(in: 0...1.5, using: &random)),
                node: node, halo: halo, variant: variant, side: side, bounds: bounds
            ))
        }
    }

    /// Fades out the plants an icon area overlaps.
    func layOut(_ obstacles: [CGRect]) {
        for index in plants.indices {
            let bounds = plants[index].bounds.insetBy(dx: -Tuning.iconMargin, dy: -Tuning.iconMargin)
            plants[index].hidden = obstacles.contains { $0.intersects(bounds) }
        }
    }

    /// - Parameter mouse: the pointer in screen points.
    /// - Returns: whether a plant moves fast enough to need the full frame rate.
    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?) -> Bool {
        var isActive = false
        for index in plants.indices {
            var plant = plants[index]
            fade(&plant, dt: dt)
            if plant.alpha == 0 {
                plants[index] = plant
                continue
            }
            let (angle, moving) = plant.blade.sway(dt: dt, time: time, mouse: mouse, tuning: Tuning.sway)
            if moving { isActive = true }

            // The tip leans by whole art pixels; a mirrored plant leans its frames the other way.
            let variant = plant.variant
            let lean = Int((-sin(angle) * CGFloat(variant.height) * plant.side).rounded())
            let frame = max(-variant.reach, min(variant.reach, lean))
            if frame != plant.frame {
                plant.frame = frame
                plant.node.texture = variant.frames[frame + variant.reach]
                plant.halo.position = variant.glow(frame)
            }

            if abs(plant.blade.speed) > Tuning.brush {
                plant.flare = 1
            } else if plant.flare > 0 {
                plant.flare = max(plant.flare - Tuning.dimming * dt, 0)
            }
            let light = Tuning.restingLight + (1 - Tuning.restingLight) * plant.flare
            if abs(light - plant.halo.alpha) >= 0.02 { plant.halo.alpha = light }
            plants[index] = plant
        }
        return isActive
    }

    private func fade(_ plant: inout Plant, dt: CGFloat) {
        let target: CGFloat = plant.hidden ? 0 : 1
        guard plant.alpha != target else { return }
        let step = Tuning.fadeRate * dt
        plant.alpha = abs(target - plant.alpha) <= step
            ? target : plant.alpha + (target > plant.alpha ? step : -step)
        plant.node.alpha = plant.alpha
    }
}

// MARK: - Art

/// A kind of plant: its colours, its height in art pixels and what crowns it.
private struct Species {
    enum Crown { case bells, lantern, fiddlehead, bud }

    let crown: Crown
    let heights: ClosedRange<Int>
    let stem: Pixel
    let leaf: Pixel, leafLight: Pixel
    let light: Pixel, base: Pixel, dark: Pixel

    static let all = [
        Species(crown: .bells, heights: 18...27, stem: Pixel(0x2C6A3A), leaf: Pixel(0x3B8A40),
                leafLight: Pixel(0x62B252), light: Pixel(0xE4F8FF), base: Pixel(0x86CCFF), dark: Pixel(0x3E6EC4)),
        Species(crown: .lantern, heights: 14...23, stem: Pixel(0x33703A), leaf: Pixel(0x41903F),
                leafLight: Pixel(0x6CBA50), light: Pixel(0xFFF4BE), base: Pixel(0xFFB84C), dark: Pixel(0xB0622C)),
        Species(crown: .fiddlehead, heights: 10...17, stem: Pixel(0x3A7E36), leaf: Pixel(0x4C9C3E),
                leafLight: Pixel(0x7CC85A), light: Pixel(0xEEFFD2), base: Pixel(0xA6EC70), dark: Pixel(0x4E9A3A)),
        Species(crown: .bud, heights: 12...20, stem: Pixel(0x2E6C3C), leaf: Pixel(0x3E8C44),
                leafLight: Pixel(0x66B456), light: Pixel(0xFFE2F4), base: Pixel(0xF59CD8), dark: Pixel(0xA0509A)),
    ]
}

/// One drawn plant: a frame for every art pixel its tip may lean, from
/// leaning `reach` pixels left to `reach` right, and the halo it casts.
private final class Variant {
    /// The widest a crown reaches beside the stem, in art pixels.
    static let crownHalfWidth = 4

    let species: Species
    let height: Int
    let reach: Int
    /// A slight S in the stem, in art pixels.
    let curl: Double
    /// Rows a leaf grows from, and which side it grows on.
    let leaves: [(row: Int, side: Int)]
    private(set) var frames: [SKTexture] = []
    private(set) var halo: SKTexture!
    private var images: [CGImage] = []
    private var haloImage: CGImage!

    init(species: Species, random: inout SeededRandom) {
        self.species = species
        height = Int.random(in: species.heights, using: &random)
        reach = Int((sin(GlowingPlants.Tuning.sway.maximumBend + 0.1) * Double(height)).rounded())
        curl = .random(in: -1.5...1.5, using: &random)
        var leaves: [(Int, Int)] = []
        var row = Int.random(in: 1...3, using: &random)
        var side = Bool.random(using: &random) ? 1 : -1
        while row < height * 3 / 5 {
            leaves.append((row, side))
            side = -side
            row += Int.random(in: 3...5, using: &random)
        }
        self.leaves = leaves
        images = (-reach...reach).map { draw(lean: $0).image() }
        haloImage = ForestArt.halo(ForestArt.dim(species.base, 0.34)).image()
    }

    /// Packs every variant's frames and halo in one atlas, so they draw in one pass.
    static func pack(_ variants: [Variant]) {
        var all: [String: CGImage] = [:]
        for (v, variant) in variants.enumerated() {
            for (f, image) in variant.images.enumerated() { all["plant\(v)-\(f)"] = image }
            all["halo\(v)"] = variant.haloImage
        }
        let packed = Bitmap.atlas(all, filtering: .nearest)
        for (v, variant) in variants.enumerated() {
            variant.frames = variant.images.indices.map { packed["plant\(v)-\($0)"]! }
            variant.halo = packed["halo\(v)"]!
            variant.images = []
        }
    }

    private var width: Int { 2 * (reach + Self.crownHalfWidth) + 1 }
    private var middle: Int { reach + Self.crownHalfWidth }

    /// The stem's column at a row, for a tip leaning `lean` pixels.
    private func stemX(_ row: Int, lean: Int) -> Int {
        let t = Double(row) / Double(height - 1)
        return middle + Int((Double(lean) * t * t + curl * sin(.pi * t)).rounded())
    }

    /// Where the crown glows, in art pixels from the foot, for a halo node.
    func glow(_ lean: Int) -> CGPoint {
        // The top bell hangs two pixels beside the stem.
        let bells = species.crown == .bells
        let x = stemX(height - 1, lean: lean) - middle + (bells ? 2 : 0)
        return CGPoint(x: CGFloat(x), y: CGFloat(height) + (bells ? -3 : 2.5))
    }

    private func draw(lean: Int) -> PixelCanvas {
        var canvas = PixelCanvas(width: width, height: height + 6)
        // The stem, filled across where it steps sideways so it never breaks.
        var last = stemX(0, lean: lean)
        for row in 0..<height {
            let x = stemX(row, lean: lean)
            for fill in min(last, x)...max(last, x) { canvas.set(fill, row, species.stem) }
            last = x
        }
        for leaf in leaves { drawLeaf(&canvas, x: stemX(leaf.row, lean: lean), y: leaf.row, side: leaf.side) }

        let tip = stemX(height - 1, lean: lean), top = height - 1
        switch species.crown {
        case .bells:
            // A crook at the tip, bells hanging from it and lower on alternate sides.
            for (index, row) in [top, top - 4, top - 8].enumerated() where row > height / 2 {
                let side = index % 2 == 0 ? 1 : -1
                drawBell(&canvas, x: stemX(row, lean: lean) + 2 * side, y: row, side: side)
            }
        case .lantern:
            canvas.set(tip, top + 1, species.stem)
            drawShape(&canvas, x: tip, y: top + 2, rows: [".DBD.", "BLLLB", "BLLLB", ".BLB.", "..D.."])
        case .fiddlehead:
            drawShape(&canvas, x: tip, y: top + 1, rows: [".BBB.", "B...B", "B.L.B", ".B..B", "....B"])
        case .bud:
            drawShape(&canvas, x: tip, y: top + 1, rows: ["L...L", "BL.LB", "BLLLB", ".BLB.", "..D.."])
        }
        return canvas
    }

    private func drawLeaf(_ canvas: inout PixelCanvas, x: Int, y: Int, side: Int) {
        canvas.set(x + side, y, species.leaf)
        canvas.set(x + 2 * side, y + 1, species.leaf)
        canvas.set(x + 2 * side, y, species.leafLight)
        canvas.set(x + 3 * side, y + 1, species.leafLight)
        canvas.set(x + 3 * side, y + 2, species.leaf)
    }

    /// A bell on a short stalk, its mouth down and glowing.
    private func drawBell(_ canvas: inout PixelCanvas, x: Int, y: Int, side: Int) {
        canvas.set(x - side, y, species.stem)
        canvas.set(x, y, species.stem)
        canvas.set(x, y - 1, species.dark)
        canvas.set(x - 1, y - 2, species.base)
        canvas.set(x, y - 2, species.light)
        canvas.set(x + 1, y - 2, species.base)
        for dx in -1...1 { canvas.set(x + dx, y - 3, species.light) }
        canvas.set(x - 1, y - 4, species.base)
        canvas.set(x + 1, y - 4, species.base)
    }

    /// Rows of letters, top row first, whose bottom row's middle sits at (x, y).
    private func drawShape(_ canvas: inout PixelCanvas, x: Int, y: Int, rows: [String]) {
        for (index, line) in rows.reversed().enumerated() {
            for (column, letter) in line.enumerated() {
                let color: Pixel?
                switch letter {
                case "L": color = species.light
                case "B": color = species.base
                case "D": color = species.dark
                default: color = nil
                }
                if let color { canvas.set(x + column - line.count / 2, y + index, color) }
            }
        }
    }
}
