import SpriteKit

/// The Meadow theme's backdrop, drawn once at one texel per art pixel in an
/// exact palette, in two layers:
///
/// - `background`, what stands still: the shade of the wood behind the
///   trees, the trunks, the grass along their foot and the lawn. Clear where
///   the sky shows, so the shader draws the sky and the clouds there.
/// - `foliage`, what the shader sways: the trees' rounded crowns, lit from
///   the upper left, a back row darker than the front one. Clear elsewhere.
///
/// The layout follows the screen's height; a fixed seed keeps it the same
/// between launches.
struct MeadowBackdrop {
    enum Tuning {
        static let seed: UInt64 = 0x3EAD_0
        /// Top of the lawn, in unit height.
        static let ground = 0.10
        /// Where the sky's gradient starts, in unit height, behind the trees.
        /// Must match the shader.
        static let horizon = 0.22
    }

    private enum Palette {
        /// The wood's shade behind the trunks, from the deepest to its lit bumps.
        static let shade = [Pixel(0x0B2A30), Pixel(0x0F3638), Pixel(0x144440), Pixel(0x1A5246)]
        static let farTrunk = Pixel(0x0D2C30)
        /// Bark, from its grooves to its lit side.
        static let bark = [Pixel(0x2E2024), Pixel(0x4A3328), Pixel(0x6A4A30), Pixel(0x8C673E)]
        /// Leaves, from the dark teal in the crowns' hollows to their sunlit tops.
        static let leaves = [Pixel(0x0E3A3C), Pixel(0x135048), Pixel(0x1B6948), Pixel(0x288340),
                             Pixel(0x40A03A), Pixel(0x68BC3C), Pixel(0x9AD64C)]
        /// The lawn and the grass at the trees' foot.
        static let lawn = [Pixel(0x3C9434), Pixel(0x4FAA38), Pixel(0x63BC3E), Pixel(0x7ACA46), Pixel(0x96D856)]
    }

    let background: PixelCanvas
    let foliage: PixelCanvas
    /// For each column, the lowest and highest rows the crowns cover, or nil
    /// where none do: where falling leaves may come from.
    let canopy: [ClosedRange<Int>?]

    /// The lawn's top row, in art pixels from the bottom, on a grid this many rows tall.
    static func groundRow(height: Int) -> Int {
        max(Int(Double(height) * Tuning.ground), 3)
    }

    init(width: Int, height: Int) {
        let layout = Layout(width: width, height: height)
        var background = PixelCanvas(width: width, height: height)
        var foliage = PixelCanvas(width: width, height: height)
        Self.drawShade(&background, layout)
        Self.drawTrunks(&background, layout)
        Self.drawLawn(&background, layout)
        Self.drawCrowns(&foliage, layout)
        self.background = background
        self.foliage = foliage
        canopy = (0..<foliage.width).map { x in
            guard let top = (0..<foliage.height).reversed().first(where: { !foliage.isClear(x, $0) }),
                  let bottom = (0..<foliage.height).first(where: { !foliage.isClear(x, $0) }) else { return nil }
            return bottom...top
        }
    }

    // MARK: - Layout

    /// One tree: where its trunk stands and its crown's centre, radius and
    /// lobes; trees of the back row are darker.
    private struct Tree {
        let x: Double, y: Double, radius: Double
        let back: Bool
        let lobes: [(dx: Double, dy: Double, r: Double)]
        let trunkHalf: Double

        /// Above zero inside the crown, rising towards its middle.
        func inside(_ px: Double, _ py: Double) -> Double {
            let dx = px - x, dy = py - y
            // The crown's underside is flatter than its top.
            var best = 1 - hypot(dx / (radius * 0.85), dy / (radius * (dy < 0 ? 0.62 : 0.8)))
            for lobe in lobes {
                best = max(best, 1 - hypot(dx - lobe.dx, dy - lobe.dy) / lobe.r)
            }
            return best
        }
    }

    /// What every layer shares: the size, the noise, the lawn's top row and
    /// the trees.
    private struct Layout {
        let width: Int, height: Int
        let noise = ValueNoise(seed: Tuning.seed)
        let groundRow: Int
        let trees: [Tree]

        init(width: Int, height: Int) {
            self.width = width
            self.height = height
            let h = Double(height)
            groundRow = MeadowBackdrop.groundRow(height: height)
            var random = SeededRandom(seed: Tuning.seed ^ 0x7EE)
            var trees: [Tree] = []
            // The back row, smaller and higher, then the front row between its trees.
            for back in [true, false] {
                let typical = h * (back ? 0.15 : 0.18)
                var x = back ? -typical * 0.4 : typical * .random(in: 0.2...0.9, using: &random)
                while x < Double(width) + typical {
                    let radius = typical * .random(in: 0.85...1.15, using: &random)
                    let y = Double(groundRow) + h * (back ? 0.24 : 0.20) * .random(in: 0.9...1.1, using: &random)
                    let lobes = (0..<Int.random(in: 5...8, using: &random)).map { _ in
                        let angle = Double.random(in: -0.25...(.pi + 0.25), using: &random)
                        let reach = radius * .random(in: 0.45...0.65, using: &random)
                        return (dx: cos(angle) * reach, dy: sin(angle) * reach * 0.9,
                                r: radius * .random(in: 0.36...0.52, using: &random))
                    }
                    trees.append(Tree(x: x, y: y, radius: radius, back: back, lobes: lobes,
                                      trunkHalf: radius * (back ? 0.06 : 0.085)))
                    x += typical * .random(in: 1.45...1.95, using: &random)
                }
            }
            self.trees = trees
        }

        func v(_ y: Int) -> Double { (Double(y) + 0.5) / Double(height) }

        /// The row where the wood's shade meets the sky behind the trees.
        func shadeTop(_ x: Int) -> Double {
            let bumps = noise.fbm(Double(x) / 22, 5.5)
            return Double(groundRow) + Double(height) * (0.17 + 0.12 * bumps)
        }
    }

    // MARK: - Background

    /// The shade under the trees: a dark teal mass, its top bumpy where far
    /// crowns rise, darkest near the ground, with thin far trunks.
    private static func drawShade(_ canvas: inout PixelCanvas, _ layout: Layout) {
        var random = SeededRandom(seed: Tuning.seed ^ 0x5AD)
        let trunks = (0..<max(layout.width / 40, 4)).map { _ in Int.random(in: 0..<layout.width, using: &random) }
        for x in 0..<layout.width {
            let top = layout.shadeTop(x)
            for y in layout.groundRow..<min(Int(top.rounded(.up)), layout.height) {
                let rise = (Double(y) - Double(layout.groundRow)) / max(top - Double(layout.groundRow), 1)
                let speckle = layout.noise.noise(Double(x) / 2.5, Double(y) / 2.5)
                var level = rise * 2.4 + speckle * 1.2 + bayer(x, y) * 0.6 - 0.6
                if top - Double(y) < 2 { level += 0.8 }
                var color = Palette.shade[min(max(Int(level), 0), Palette.shade.count - 1)]
                if trunks.contains(where: { $0 == x || $0 + 1 == x }) && rise < 0.7 { color = Palette.farTrunk }
                canvas.set(x, y, color)
            }
        }
    }

    /// Each tree's trunk, from a flared foot on the lawn up into its crown,
    /// lit on the left and forking under the crown.
    private static func drawTrunks(_ canvas: inout PixelCanvas, _ layout: Layout) {
        let ground = Double(layout.groundRow)
        for tree in layout.trees {
            let top = tree.y
            let darker = tree.back ? 1.0 : 0.0
            for y in (layout.groundRow - 1)..<Int(top) {
                let flare = 2.2 * exp(-(Double(y) - ground) / 2.5)
                let center = tree.x + 0.8 * sin(Double(y) * 0.11 + tree.x)
                let half = tree.trunkHalf + flare
                for x in Int(center - half - 1)...Int(center + half + 1) {
                    let across = (Double(x) + 0.5 - center) / half
                    guard abs(across) <= 1 else { continue }
                    let groove = layout.noise.noise(Double(x) * 0.8 + 50, Double(y) * 0.15)
                    var shade = 1.8 - across * 1.4 + bayer(x, y) * 0.6 - darker
                    if groove > 0.7 { shade -= 1.2 }
                    if across > 0.75 { shade = 0 }
                    canvas.set(x, y, Palette.bark[min(max(Int(shade), 0), Palette.bark.count - 1)])
                }
            }
            // Two boughs leaving the trunk for the crown.
            let fork = tree.y - tree.radius * 0.45
            for side in [-1.0, 1.0] {
                let steps = Int(tree.radius * 0.5)
                for step in 0..<max(steps, 1) {
                    let t = Double(step)
                    let x = Int(tree.x + side * t * 0.8), y = Int(fork + t)
                    canvas.set(x, y, Palette.bark[Int(max(1 - darker + (side < 0 ? 1 : 0), 0))])
                    canvas.set(x + 1, y, Palette.bark[0])
                }
            }
        }
    }

    /// The lawn, bright with streaks of darker grass, and the grass at the
    /// trees' foot, blades of all heights rising against the shade.
    private static func drawLawn(_ canvas: inout PixelCanvas, _ layout: Layout) {
        var random = SeededRandom(seed: Tuning.seed ^ 0x1A3)
        let scale = Double(layout.height)
        for y in 0..<layout.groundRow {
            for x in 0..<layout.width {
                let streaks = layout.noise.fbm(Double(x) / scale * 14, Double(y) / scale * 40)
                var level = 1.2 + (streaks - 0.5) * 3.2 + bayer(x, y) * 0.9 + layout.v(y) * 4
                if Double.random(in: 0..<1, using: &random) < 0.03 { level -= 1.5 }
                canvas.set(x, y, Palette.lawn[min(max(Int(level), 0), Palette.lawn.count - 1)])
            }
        }
        for x in 0..<layout.width where Double.random(in: 0..<1, using: &random) < 0.7 {
            let reach = layout.noise.noise(Double(x) / 4, 91) * 7 + 1
            let tall = Int.random(in: 1...max(Int(reach), 1), using: &random)
            let lean = Int.random(in: -1...1, using: &random)
            for step in 0..<tall {
                let tip = step == tall - 1
                let bx = x + (step > tall / 2 ? lean : 0)
                let tone = tip ? 4 : 2 + (step + x) % 2
                canvas.set(bx, layout.groundRow + step, Palette.lawn[tone])
            }
        }
    }

    // MARK: - Foliage

    /// Every crown, back row first: a dark silhouette filled with clumps of
    /// leaves, each lit on its upper left, lower clumps overlapping the ones
    /// above them.
    private static func drawCrowns(_ canvas: inout PixelCanvas, _ layout: Layout) {
        var random = SeededRandom(seed: Tuning.seed ^ 0xC20)
        for tree in layout.trees {
            let reach = Int(tree.radius * 1.3)
            let cx = Int(tree.x), cy = Int(tree.y)
            let base = tree.back ? 1.6 : 2.7

            // The silhouette, in the crown's shade.
            for y in (cy - reach)...(cy + reach) {
                for x in (cx - reach)...(cx + reach) {
                    let ragged = layout.noise.noise(Double(x) / 1.8 + 7, Double(y) / 1.8) - 0.5
                    guard tree.inside(Double(x) + 0.5, Double(y) + 0.5) + ragged * 0.2 > 0 else { continue }
                    let nx = (Double(x) - tree.x) / tree.radius, ny = (Double(y) - tree.y) / tree.radius
                    let shade = base - 1.8 + ny * 0.9 - nx * 0.3 + bayer(x, y) * 0.6
                    canvas.set(x, y, Palette.leaves[min(max(Int(shade), 0), Palette.leaves.count - 1)])
                }
            }

            // Clumps of leaves inside it, from the top down.
            let area = tree.radius * tree.radius * 3
            var clumps: [(x: Int, y: Int)] = []
            for _ in 0..<Int(area / 14) {
                let x = cx + Int.random(in: -reach...reach, using: &random)
                let y = cy + Int.random(in: -reach...reach, using: &random)
                if tree.inside(Double(x), Double(y)) > 0.12 { clumps.append((x, y)) }
            }
            for clump in clumps.sorted(by: { $0.y > $1.y }) {
                let nx = (Double(clump.x) - tree.x) / tree.radius, ny = (Double(clump.y) - tree.y) / tree.radius
                let tone = base + ny * 1.3 - nx * 0.6
                leafClump(&canvas, clump.x, clump.y, radius: .random(in: 2.5...5, using: &random),
                          tone: tone, tree: tree, layout: layout)
            }
        }
    }

    /// A rounded clump of leaves: lit on its upper left, darker towards its
    /// lower right, with a ragged rim kept inside the crown.
    /// - Parameter tone: the clump's middle shade, as an index into the leaves.
    private static func leafClump(_ canvas: inout PixelCanvas, _ cx: Int, _ cy: Int, radius: Double,
                                  tone: Double, tree: Tree, layout: Layout) {
        let reach = Int(radius.rounded(.up))
        for dy in -reach...reach {
            for dx in -reach...reach {
                let x = cx + dx, y = cy + dy
                let nx = Double(dx) / radius, ny = Double(dy) / radius
                let d = (nx * nx + ny * ny).squareRoot()
                let ragged = layout.noise.noise(Double(x) / 1.5 + 19, Double(y) / 1.5) - 0.5
                guard d + ragged * 0.4 < 1, tree.inside(Double(x) + 0.5, Double(y) + 0.5) > -0.04 else { continue }
                var shade = tone + (ny * 0.9 - nx * 0.5) * 1.1 + (bayer(x, y) - 0.5) * 0.8
                if ny < -0.5, d > 0.7 { shade -= 1 }
                // Glints where the sun catches the top of the clump.
                if ny > 0.3, nx < 0.1, d < 0.75, bayer(x, y) > 0.6 { shade += 1.2 }
                canvas.set(x, y, Palette.leaves[min(max(Int(shade), 0), Palette.leaves.count - 1)])
            }
        }
    }
}
