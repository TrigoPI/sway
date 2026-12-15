import AppKit
import SpriteKit

/// The Forest theme's backdrop, drawn once at one texel per art pixel in an
/// exact palette, in two layers:
///
/// - `background`, what stands still: the dark depths of the wood with far
///   trunks and leaves, two great trunks at the edges and a branch, the
///   ground with a path into a lit clearing, mossy rocks and glowing specks
///   in the grass. Opaque.
/// - `foliage`, what the shader sways and parts around the mouse: the
///   canopy across the top, hanging vines, bushes full of flowers, tall
///   stalks and the grass along the bottom edge. Clear elsewhere.
///
/// The layout follows the screen's proportions; a fixed seed keeps it the
/// same between launches. Glowing things are the only texels brighter than
/// `glowLuminance`, so the shader can make them twinkle.
struct ForestBackdrop {
    enum Tuning {
        static let seed: UInt64 = 0xF0_2E57
        /// Where the clearing's light pools, in unit coordinates, and its half-size.
        static let pool = (x: 0.58, y: 0.13, rx: 0.22, ry: 0.11)
        /// Share of the ground's texels that hold a glowing speck, before the
        /// clearing's light and the flowers add more.
        static let specks = 0.006
        /// Texels brighter than this (by the shader's luminance) glow. Must
        /// match the shader.
        static let glowLuminance = 0.75
    }

    private enum Palette {
        /// The depths of the wood, from black to the dark green between far leaves.
        static let depths = [Pixel(0x040A08), Pixel(0x07120E), Pixel(0x0B1A13), Pixel(0x10241A)]
        static let farLeaves = [Pixel(0x10261A), Pixel(0x16331F), Pixel(0x1D4226)]
        static let farTrunk = Pixel(0x0C1914)
        /// Bark, from its grooves to its lit edge.
        static let bark = [Pixel(0x1A1018), Pixel(0x2E1E26), Pixel(0x463036), Pixel(0x684640)]
        /// Grass, from the shade to the middle of the clearing's light.
        static let grass = [Pixel(0x0C2012), Pixel(0x122E18), Pixel(0x1A401E), Pixel(0x245626),
                            Pixel(0x38702E), Pixel(0x5A8C36), Pixel(0x88AA48), Pixel(0xB4C266)]
        static let path = [Pixel(0x1E2E1A), Pixel(0x2C4020), Pixel(0x44602A), Pixel(0x6E863E), Pixel(0xA6AE62)]
        static let stone = [Pixel(0x121A1C), Pixel(0x1E2A2A), Pixel(0x2E3C38), Pixel(0x42524A)]
        static let moss = [Pixel(0x2A4426), Pixel(0x3E6234), Pixel(0x5A8442)]
        /// The canopy, from the shade under its clumps to their lit tops.
        static let leaves = [Pixel(0x08180F), Pixel(0x0E2716), Pixel(0x15381C), Pixel(0x1F4E24),
                             Pixel(0x2F6A2C), Pixel(0x4A8A36), Pixel(0x76AE48)]
        static let bush = [Pixel(0x06140C), Pixel(0x0B2012), Pixel(0x123018), Pixel(0x1B4320),
                           Pixel(0x2A5E28)]
        static let fern = [Pixel(0x0E2A16), Pixel(0x1A4A22), Pixel(0x2E6E2E), Pixel(0x4E903A)]
        static let stalk = [Pixel(0x24501E), Pixel(0x3C7430)]
        /// Flowers, from their shade to their heart; gold hearts glow.
        static let pink = [Pixel(0x7A2442), Pixel(0xC44A6A), Pixel(0xF08AA2)]
        static let red = [Pixel(0x6E1E24), Pixel(0xB43C38), Pixel(0xE46E58)]
        static let gold = [Pixel(0xA0682A), Pixel(0xE8AE4A), Pixel(0xFFF0B0)]
        static let bud = [Pixel(0xB0522A), Pixel(0xF09A48)]
        /// Glowing specks, and the dim halo around each.
        static let glow = [Pixel(0xFFF4A8), Pixel(0xD6F070), Pixel(0x8AF0D0), Pixel(0xFFB8D4)]
        static let halo = [Pixel(0x5A6436), Pixel(0x4A6630), Pixel(0x2E5C4C), Pixel(0x6A3E50)]
    }

    let background: PixelCanvas
    let foliage: PixelCanvas

    init(width: Int, height: Int) {
        let layout = Layout(width: width, height: height)
        var background = PixelCanvas(width: width, height: height)
        var foliage = PixelCanvas(width: width, height: height)
        Self.drawWood(&background, layout)
        Self.drawGround(&background, layout)
        Self.drawTrunks(&background, layout)
        Self.drawSpecks(&background, layout)
        Self.drawRocks(&background, layout)
        Self.drawCanopy(&foliage, layout)
        Self.drawBushes(&foliage, layout)
        Self.drawStalks(&foliage, layout)
        Self.drawFlowers(&foliage, layout)
        Self.drawGrassEdge(&foliage, layout)
        self.background = background
        self.foliage = foliage
    }

    // MARK: - Layout

    /// What every layer shares: the size, the noise, where the ground ends and
    /// where the bushes stand.
    private struct Layout {
        let width: Int, height: Int
        let noise = ValueNoise(seed: Tuning.seed)
        let scale: Double

        init(width: Int, height: Int) {
            self.width = width
            self.height = height
            scale = Double(max(width, height))
        }

        func u(_ x: Int) -> Double { (Double(x) + 0.5) / Double(width) }
        func v(_ y: Int) -> Double { (Double(y) + 0.5) / Double(height) }
        /// Noise in unit coordinates of the longer side, so shapes keep their
        /// size on any screen.
        func fbm(_ x: Int, _ y: Int, _ frequency: Double, _ offset: Double = 0) -> Double {
            noise.fbm(Double(x) / scale * frequency + offset, Double(y) / scale * frequency + offset * 0.7)
        }

        /// The row where the ground meets the depths of the wood.
        func groundTop(_ x: Int) -> Double {
            let u = u(x)
            return Double(height) * (0.27 + 0.025 * sin(u * 7 + 1) + 0.05 * noise.fbm(u * 3, 2.5))
        }

        /// How much of the clearing's light reaches a texel, 0...1.
        func light(_ x: Int, _ y: Int) -> Double {
            let dx = (u(x) - Tuning.pool.x) / Tuning.pool.rx
            let dy = (v(y) - Tuning.pool.y) / Tuning.pool.ry
            return exp(-(dx * dx + dy * dy))
        }

        /// Above zero inside the mound of bushes in the lower left.
        func bush(_ x: Int, _ y: Int) -> Double {
            let ragged = 0.3 * (fbm(x, y, 5, 3) - 0.5) + 0.14 * (noise.noise(Double(x) / 2.5, Double(y) / 2.5) - 0.5)
            let u = u(x), v = v(y)
            let left = 1 - pow((u - 0.0) / 0.30, 2) - pow((v + 0.02) / 0.46, 2)
            return left + ragged
        }

        /// The ferns stand in the right half, outside the mound.
        func isFern(_ x: Int) -> Bool { u(x) > 0.5 }

        /// The canopy's density; above 0.5 there are leaves.
        func canopy(_ x: Int, _ y: Int) -> Double {
            let u = u(x), v = v(y)
            let side = smoothstep(0.2, 0.5, abs(u - 0.5))
            let opening = exp(-pow((u - 0.56) / 0.17, 2) - pow((v - 0.70) / 0.14, 2))
            return fbm(x, y, 3.2, 2) * 0.9 + (v - 0.76) * 3.0 + 0.7 * side * (v - 0.35) - 0.45 * opening
                + 0.16 * (noise.noise(Double(x) / 2.5 + 40, Double(y) / 2.5) - 0.5)
        }
    }

    // MARK: - Background

    /// The depths of the wood: dark, darker still in the opening of the
    /// canopy, with far trunks and clumps of far leaves.
    private static func drawWood(_ canvas: inout PixelCanvas, _ layout: Layout) {
        var random = SeededRandom(seed: Tuning.seed ^ 0x7A1)
        let trunks = (0..<8).map { _ in
            (x: Double.random(in: 0.14...0.88, using: &random) * Double(layout.width),
             width: Double.random(in: 1.5...3.5, using: &random),
             phase: Double.random(in: 0...6, using: &random))
        }
        for y in 0..<layout.height {
            for x in 0..<layout.width {
                let u = layout.u(x), v = layout.v(y)
                let dither = bayer(x, y)
                let opening = exp(-pow((u - 0.55) / 0.25, 2) - pow((v - 0.70) / 0.25, 2))
                let depth = layout.fbm(x, y, 3, 9) * 3.4 + (1 - v) * 1.4 - 1.2 - 1.1 * opening + dither * 0.6
                var color = Palette.depths[min(max(Int(depth), 0), Palette.depths.count - 1)]

                for trunk in trunks {
                    let center = trunk.x + 1.5 * sin(Double(y) * 0.04 + trunk.phase)
                    if abs(Double(x) - center) < trunk.width { color = Palette.farTrunk }
                }

                let side = smoothstep(0.2, 0.5, abs(u - 0.5))
                let leaves = layout.fbm(x, y, 6, 3) + 0.18 * side - 0.2 * opening
                if leaves + dither * 0.06 > 0.6 {
                    let shade = layout.noise.noise(Double(x) / 3, Double(y) / 3) * 2.2 + (leaves - 0.6) * 4
                    color = Palette.farLeaves[min(max(Int(shade), 0), Palette.farLeaves.count - 1)]
                }
                canvas.set(x, y, color)
            }
        }
    }

    /// The ground: grass in streaks, brighter towards the clearing's light,
    /// and a path winding up into it.
    private static func drawGround(_ canvas: inout PixelCanvas, _ layout: Layout) {
        let w = Double(layout.width)
        for x in 0..<layout.width {
            let top = layout.groundTop(x)
            for y in 0..<min(Int(top.rounded(.up)), layout.height) {
                let dither = bayer(x, y)
                let light = layout.light(x, y)
                // Farther away near the top of the ground: darker, finer.
                let far = smoothstep(top * 0.55, top, Double(y))
                let streaks = layout.noise.fbm(Double(x) / layout.scale * 10, Double(y) / layout.scale * 26)
                let level = streaks * 2.6 + light * 6.2 + dither * 0.9 - 0.4 - far * 1.8
                var color = Palette.grass[min(max(Int(level), 0), Palette.grass.count - 1)]

                let along = Double(y) / top
                let path = Self.path(along: along)
                let edge = (layout.noise.noise(Double(x) / 3, Double(y) / 3) - 0.5) * 3
                if along < 0.9, abs(Double(x) - w * path.center) < w * path.half + 1.5 + edge {
                    let tone = layout.noise.noise(Double(x) / 4, Double(y) / 2) * 1.4 + light * 3.6 + dither * 0.8 - far
                    color = Palette.path[min(max(Int(tone), 0), Palette.path.count - 1)]
                }
                canvas.set(x, y, color)
            }
        }
    }

    /// The path across the ground, `along` it from 0 at the bottom edge to 1
    /// where the ground ends: its middle and half its width, in unit width.
    static func path(along: Double) -> (center: Double, half: Double) {
        (0.50 + 0.07 * sin(along * 3.2 + 1.2) + 0.08 * along, 0.075 * pow(max(1 - along, 0), 1.3))
    }

    /// The far edge of the ground, in unit height, where it is lowest.
    static let groundLow = 0.245

    /// A great trunk at each edge, lit from the clearing, with roots at its
    /// foot, and a branch leaving the left one for the canopy.
    private static func drawTrunks(_ canvas: inout PixelCanvas, _ layout: Layout) {
        let w = Double(layout.width), h = Double(layout.height)
        // Centre at the foot, lean, half-width, and which side faces the light.
        let trunks: [(foot: Double, lean: Double, half: Double, litSide: Double)] = [
            (0.06, 0.025, 0.042, 1), (0.955, -0.015, 0.036, -1),
        ]
        for trunk in trunks {
            for y in 0..<layout.height {
                let v = layout.v(y)
                let ground = layout.groundTop(Int(trunk.foot * w))
                let roots = w * 0.045 * exp(-max(Double(y) - ground * 0.7, 0) / (h * 0.05))
                let center = w * (trunk.foot + trunk.lean * v) + 1.2 * sin(Double(y) * 0.05)
                let half = w * trunk.half * (1 - 0.15 * v) + roots
                for x in max(Int(center - half - 1), 0)...min(Int(center + half + 1), layout.width - 1) {
                    let across = (Double(x) + 0.5 - center) / half
                    guard abs(across) <= 1 else { continue }
                    let groove = layout.noise.noise(Double(x) * 0.7, Double(y) * 0.06)
                    var shade = 1.2 + across * trunk.litSide * 1.3 + bayer(x, y) * 0.6
                    if groove > 0.68 { shade -= 1.5 }
                    if abs(across) > 0.88 { shade = 0 }
                    canvas.set(x, y, Palette.bark[min(max(Int(shade), 0), Palette.bark.count - 1)])
                }
            }
        }
        // The branch, thinning as it climbs into the canopy.
        let start = (x: w * 0.085, y: h * 0.56), end = (x: w * 0.40, y: h * 1.02)
        let steps = Int(hypot(end.x - start.x, end.y - start.y))
        for step in 0...steps {
            let t = Double(step) / Double(max(steps, 1))
            let bow = sin(t * .pi) * w * 0.03
            let cx = start.x + (end.x - start.x) * t - bow * 0.5
            let cy = start.y + (end.y - start.y) * t + bow
            let half = 4.2 - 2.4 * t
            for dy in -5...5 {
                let across = Double(dy) / half
                guard abs(across) <= 1 else { continue }
                let shade = across > 0.3 ? 3 : across > -0.5 ? 2 : 1
                canvas.set(Int(cx), Int(cy) + dy, Palette.bark[shade])
            }
        }
    }

    /// Two mossy rocks in the lower right, behind the ferns.
    private static func drawRocks(_ canvas: inout PixelCanvas, _ layout: Layout) {
        let rocks: [(x: Double, y: Double, rx: Double, ry: Double)] = [(0.84, 0.16, 0.10, 0.11), (0.74, 0.09, 0.05, 0.06)]
        for rock in rocks {
            for y in 0..<layout.height {
                for x in 0..<layout.width {
                    let dx = (layout.u(x) - rock.x) / rock.rx, dy = (layout.v(y) - rock.y) / rock.ry
                    let lump = layout.fbm(x, y, 9, 5)
                    let r = dx * dx + dy * dy + 0.5 * (lump - 0.5)
                    guard r < 1 else { continue }
                    let dither = bayer(x, y)
                    let color: Pixel
                    if dy + 0.5 * (lump - 0.5) > 0.15 {
                        let tone = (dy - 0.15) * 2 - dx * 0.6 + lump + dither * 0.6
                        color = Palette.moss[min(max(Int(tone), 0), Palette.moss.count - 1)]
                    } else {
                        let tone = 1.6 + dy * 1.2 - dx * 1.0 + dither * 0.7 - r * 0.8
                        color = Palette.stone[min(max(Int(tone), 0), Palette.stone.count - 1)]
                    }
                    canvas.set(x, y, color)
                }
            }
        }
    }

    /// Glowing specks in the grass, gathering in the clearing's light, each
    /// with a dim halo.
    private static func drawSpecks(_ canvas: inout PixelCanvas, _ layout: Layout) {
        var random = SeededRandom(seed: Tuning.seed ^ 0x5EC)
        for x in 0..<layout.width {
            let top = layout.groundTop(x)
            for y in 0..<min(Int(top), layout.height) {
                let chance = Tuning.specks * (0.5 + 3.5 * layout.light(x, y) + 2 * max(layout.bush(x, y) + 0.3, 0))
                guard Double.random(in: 0..<1, using: &random) < chance else { continue }
                let kind = Int.random(in: 0..<Palette.glow.count, using: &random)
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    canvas.set(x + dx, y + dy, Palette.halo[kind])
                }
                canvas.set(x, y, Palette.glow[kind])
            }
        }
    }

    // MARK: - Foliage

    /// The canopy across the top: overlapping clumps of leaves, lit from
    /// above, an opening in the middle, and vines hanging from it, some
    /// flowering.
    private static func drawCanopy(_ canvas: inout PixelCanvas, _ layout: Layout) {
        var clumps = SeededRandom(seed: Tuning.seed ^ 0xC1A)
        let area = layout.width * layout.height / 2
        let spots = (0..<area / 9).map { _ in
            (x: Int.random(in: -4..<layout.width + 4, using: &clumps),
             y: Int.random(in: layout.height / 3..<layout.height + 4, using: &clumps))
        }
        // From the top down, so lower clumps overlap the ones above them.
        for spot in spots.sorted(by: { $0.y > $1.y }) where layout.canopy(spot.x, spot.y) > 0.5 {
            let deep = min(layout.canopy(spot.x, spot.y) - 0.5, 1)
            let radius = Double.random(in: 2.5...5.5, using: &clumps)
            leafClump(&canvas, spot.x, spot.y, radius: radius, palette: Palette.leaves,
                      tone: 2.4 - deep * 1.4, layout: layout)
        }

        var random = SeededRandom(seed: Tuning.seed ^ 0x71E)
        let count = max(layout.width / 28, 6)
        for _ in 0..<count {
            let x0 = Int.random(in: 0..<layout.width, using: &random)
            // From the lowest leaf of the column down.
            guard let start = (layout.height / 2..<layout.height).first(where: { layout.canopy(x0, $0) > 0.5 }) else {
                continue
            }
            let length = Int.random(in: 8...Int(Double(layout.height) * 0.22), using: &random)
            let flowering = Double.random(in: 0..<1, using: &random) < 0.4
            let phase = Double.random(in: 0...6, using: &random)
            let bottom = max(start - length, layout.height / 2)
            guard bottom < start else { continue }
            for y in bottom...start {
                let x = x0 + Int((1.4 * sin(Double(y) * 0.16 + phase)).rounded())
                canvas.set(x, y, Palette.leaves[3])
                if y % 4 == 0 { canvas.set(x + (y % 8 == 0 ? 1 : -1), y, Palette.leaves[4]) }
                if flowering, y % 7 == 3 {
                    blossom(&canvas, x, y, Palette.pink, large: false)
                }
            }
        }
    }

    /// Dark shrubs along the far edge of the clearing, the mound of bushes
    /// in the lower left and the ferns in the lower right.
    private static func drawBushes(_ canvas: inout PixelCanvas, _ layout: Layout) {
        var random = SeededRandom(seed: Tuning.seed ^ 0xB05)
        for _ in 0..<layout.width / 2 {
            let x = Int.random(in: 0..<layout.width, using: &random)
            let rise = Double.random(in: -0.1...1, using: &random)
            let y = Int(layout.groundTop(x) + rise * rise * Double(layout.height) * 0.12)
            leafClump(&canvas, x, y, radius: .random(in: 3...7, using: &random), palette: Palette.bush,
                      tone: 0.4 + layout.light(x, y) * 3, layout: layout)
        }

        for y in 0..<layout.height / 2 {
            for x in 0..<layout.width where !layout.isFern(x) {
                let inside = layout.bush(x, y)
                guard inside > 0 else { continue }
                // Lit towards the top edge, where the mound faces the sky.
                let rim = 1 - smoothstep(0, 0.12, inside)
                let leaf = layout.noise.noise(Double(x) / 3, Double(y) / 3)
                let tone = 1.0 + leaf * 2.4 + rim * 1.6 + bayer(x, y) * 0.7 - inside * 1.2
                canvas.set(x, y, Palette.bush[min(max(Int(tone), 0), Palette.bush.count - 1)])
            }
        }

        // Fern fronds arching up and to the left out of the lower right corner,
        // the back ones darker.
        let w = Double(layout.width), h = Double(layout.height)
        let fronds = 14
        for index in 0..<fronds {
            let t = Double(index) / Double(fronds - 1)
            let foot = (x: w * Double.random(in: 0.86...1.02, using: &random), y: -2.0)
            let reach = h * Double.random(in: 0.16...0.30, using: &random)
            let angle = 1.75 + t * 0.9 + Double.random(in: -0.12...0.12, using: &random)
            let droop = Double.random(in: 0.5...0.9, using: &random)
            let tone = index < fronds / 2 ? 0 : 1
            frond(&canvas, from: foot, angle: angle, length: reach, droop: droop,
                  colors: [Palette.fern[tone], Palette.fern[tone + 1], Palette.fern[min(tone + 2, 3)]])
        }
    }

    /// A rounded clump of leaves: lit on its upper right, darker towards its
    /// lower edge, with a ragged rim.
    /// - Parameter tone: the clump's middle shade, as an index into `palette`.
    private static func leafClump(_ canvas: inout PixelCanvas, _ cx: Int, _ cy: Int, radius: Double,
                                  palette: [Pixel], tone: Double, layout: Layout) {
        let reach = Int(radius.rounded(.up))
        for dy in -reach...reach {
            for dx in -reach...reach {
                let x = cx + dx, y = cy + dy
                let nx = Double(dx) / radius, ny = Double(dy) / radius
                let d = (nx * nx + ny * ny).squareRoot()
                let ragged = layout.noise.noise(Double(x) / 1.6 + 7, Double(y) / 1.6) - 0.5
                guard d + ragged * 0.35 < 1 else { continue }
                let light = ny * 1.1 + nx * 0.35
                var shade = tone + light * 1.3 + (bayer(x, y) - 0.5) * 0.8
                if ny < -0.55, d > 0.75 { shade -= 1 }
                // A glint of light on the top of the clump.
                if ny > 0.35, nx > -0.1, d < 0.75, bayer(x, y) > 0.55 { shade += 1.5 }
                canvas.set(x, y, palette[min(max(Int(shade), 0), palette.count - 1)])
            }
        }
    }

    /// A fern frond: a stem curving as it grows, with leaflets on both sides
    /// shortening towards its tip.
    private static func frond(_ canvas: inout PixelCanvas, from foot: (x: Double, y: Double), angle: Double,
                              length: Double, droop: Double, colors: [Pixel]) {
        let steps = Int(length)
        var x = foot.x, y = foot.y, heading = angle
        for step in 0..<steps {
            let t = Double(step) / Double(steps)
            // Bends down towards its tip.
            heading += (angle > .pi / 2 ? 1 : -1) * droop * 2.2 / Double(steps) * t * 2
            x += cos(heading)
            y += sin(heading)
            canvas.set(Int(x), Int(y), colors[1])
            guard step % 2 == 0, step > 1 else { continue }
            let leaflet = Int((1 - t) * 7 + 1)
            for side in [-1.0, 1.0] {
                let a = heading + side * 1.1
                for k in 1...leaflet {
                    let lx = x + cos(a) * Double(k), ly = y + sin(a) * Double(k) - Double(k) * 0.25
                    canvas.set(Int(lx), Int(ly), k == leaflet ? colors[0] : colors[side > 0 ? 2 : 1])
                }
            }
        }
    }

    /// Tall thin stalks rising out of the left mound, with a bud at the top.
    private static func drawStalks(_ canvas: inout PixelCanvas, _ layout: Layout) {
        var random = SeededRandom(seed: Tuning.seed ^ 0x57A)
        let count = max(layout.width / 45, 5)
        for _ in 0..<count {
            let x = Int(Double.random(in: 0.08...0.30, using: &random) * Double(layout.width))
            guard let foot = (0..<layout.height / 2).last(where: { layout.bush(x, $0) > 0.05 }) else { continue }
            let tall = Int.random(in: 14...Int(Double(layout.height) * 0.18), using: &random)
            let bud = Palette.bud.randomElement(using: &random)!
            for y in foot...(foot + tall) {
                canvas.set(x, y, Palette.stalk[y % 5 == 0 ? 1 : 0])
                if y % 6 == 2, y < foot + tall - 4 { canvas.set(x + (y % 12 == 2 ? 1 : -1), y + 1, Palette.stalk[1]) }
            }
            for dy in 0..<3 { canvas.set(x, foot + tall + 1 + dy, bud) }
            canvas.set(x, foot + tall + 4, Palette.bud[1])
        }
    }

    /// Flowers over the left mound: pink and red higher up, glowing gold
    /// lower down; a few gold ones in the grass in front of it.
    private static func drawFlowers(_ canvas: inout PixelCanvas, _ layout: Layout) {
        var random = SeededRandom(seed: Tuning.seed ^ 0xF10)
        let count = layout.width * layout.height / 260
        for _ in 0..<count {
            let x = Int.random(in: 0..<layout.width / 2, using: &random)
            let y = Int.random(in: 0..<layout.height / 2, using: &random)
            let inside = layout.bush(x, y)
            guard inside > 0.04, !layout.isFern(x) else { continue }
            let low = layout.v(y) < 0.22 && layout.u(x) < 0.25
            let colors = low && Double.random(in: 0..<1, using: &random) < 0.75
                ? Palette.gold
                : (Bool.random(using: &random) ? Palette.pink : Palette.red)
            blossom(&canvas, x, y, colors, large: Double.random(in: 0..<1, using: &random) < 0.55)
        }
        // Gold flowers on short stems in the grass before the mound.
        for _ in 0..<max(layout.width / 30, 4) {
            let x = Int(Double.random(in: 0.12...0.42, using: &random) * Double(layout.width))
            let foot = Int.random(in: 0..<max(Int(layout.groundTop(x) * 0.6), 1), using: &random)
            let tall = Int.random(in: 2...6, using: &random)
            for y in foot..<(foot + tall) { canvas.set(x, y, Palette.stalk[0]) }
            blossom(&canvas, x, foot + tall + 1, Palette.gold, large: Bool.random(using: &random))
        }
    }

    /// One flower: a heart and four petals, or a single pixel when small.
    private static func blossom(_ canvas: inout PixelCanvas, _ x: Int, _ y: Int, _ colors: [Pixel], large: Bool) {
        if large {
            for (dx, dy) in [(1, 1), (1, -1), (-1, 1), (-1, -1)] { canvas.set(x + dx, y + dy, colors[0]) }
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] { canvas.set(x + dx, y + dy, colors[1]) }
            canvas.set(x, y, colors[2])
        } else {
            canvas.set(x, y, colors[2])
            canvas.set(x, y - 1, colors[0])
        }
    }

    /// A fringe of blades along the bottom edge, in front of everything.
    private static func drawGrassEdge(_ canvas: inout PixelCanvas, _ layout: Layout) {
        var random = SeededRandom(seed: Tuning.seed ^ 0x6A5)
        for x in 0..<layout.width where Double.random(in: 0..<1, using: &random) < 0.45 {
            let reach = layout.noise.noise(Double(x) / 9, 77) * 9 + 1
            let tall = Int.random(in: 1...max(Int(reach), 1), using: &random)
            let lit = layout.light(x, 0)
            for y in 0..<tall {
                let tone = 1 + Int(Double(y) / Double(tall) * 2 + lit * 2)
                canvas.set(x, y, Palette.leaves[min(tone, Palette.leaves.count - 1)])
            }
        }
    }
}
