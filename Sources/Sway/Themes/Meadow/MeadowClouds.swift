import SpriteKit

/// The Meadow theme's clouds, drawn once at one texel per art pixel in two
/// layers the shader drifts at different speeds: `near`, big cumulus high in
/// the sky, and `far`, smaller ones lower down, slower and hazier, partly
/// behind the trees.
///
/// Each layer is `width` texels wide, wider than the screen, and wraps
/// around: a cloud crossing the right edge comes back at the left, so the
/// drift can loop forever. A texel holds a cloud's tone in its red channel
/// (1 the shaded underside, 2 the body, 3 the sunlit top) and is clear
/// elsewhere, so the colours stay the shader's to choose.
struct MeadowClouds {
    enum Tuning {
        static let seed: UInt64 = 0xC10_0D5
        /// The layers' width, in screen widths.
        static let screens = 2
    }

    let width: Int
    let near: PixelCanvas
    let far: PixelCanvas

    init(columns: Int, rows: Int) {
        width = max(columns, 1) * Tuning.screens
        let h = Double(rows)
        near = Self.layer(width: width, height: rows, seed: Tuning.seed, count: max(width / 160, 3),
                          size: h * 0.30...h * 0.56, base: h * 0.56...h * 0.76)
        far = Self.layer(width: width, height: rows, seed: Tuning.seed ^ 0xFA2, count: max(width / 120, 4),
                         size: h * 0.14...h * 0.26, base: h * 0.34...h * 0.52)
    }

    private static func layer(width: Int, height: Int, seed: UInt64, count: Int,
                              size: ClosedRange<Double>, base: ClosedRange<Double>) -> PixelCanvas {
        var canvas = PixelCanvas(width: width, height: height)
        var random = SeededRandom(seed: seed)
        let noise = ValueNoise(seed: seed)
        let slot = Double(width) / Double(count)
        for index in 0..<count {
            // One cloud per slot, so they spread out instead of bunching up.
            let x = (Double(index) + .random(in: 0.15...0.85, using: &random)) * slot
            let wide = Double.random(in: size, using: &random)
            let cloud = Cloud(x: x, base: .random(in: base, using: &random), width: wide,
                              height: wide * .random(in: 0.42...0.56, using: &random),
                              noiseOffset: Double(index) * 97.3, using: &random)
            cloud.draw(&canvas, noise: noise)
        }
        return canvas
    }

    /// A cumulus: round puffs on a flat base, the biggest in the middle.
    private struct Cloud {
        let x: Double, base: Double, width: Double, height: Double
        let noiseOffset: Double
        /// Centre (across from `x`, up from the canvas's bottom) and radius.
        var puffs: [(dx: Double, y: Double, r: Double)] = []

        init(x: Double, base: Double, width: Double, height: Double, noiseOffset: Double,
             using random: inout SeededRandom) {
            self.x = x
            self.base = base
            self.width = width
            self.height = height
            self.noiseOffset = noiseOffset
            let count = max(Int(width / (height * 0.5)), 3)
            for index in 0..<count {
                let along = (Double(index) + 0.5) / Double(count)
                let bell = pow(sin(along * .pi), 0.6)
                let r = height * (0.26 + 0.36 * bell) * .random(in: 0.85...1.15, using: &random)
                puffs.append((dx: (along - 0.5) * width * 0.9, y: base + r * .random(in: 0.5...0.75, using: &random),
                              r: r))
            }
            // A few puffs heaped on top.
            for _ in 0..<Int.random(in: 2...4, using: &random) {
                let along = Double.random(in: 0.2...0.75, using: &random)
                let r = height * .random(in: 0.24...0.36, using: &random)
                puffs.append((dx: (along - 0.5) * width, y: base + height - r * .random(in: 0.9...1.1, using: &random),
                              r: r))
            }
        }

        func draw(_ canvas: inout PixelCanvas, noise: ValueNoise) {
            let reach = Int(width * 0.5 + height * 0.6)
            let top = Int(base + height * 1.3)
            for dx in -reach...reach {
                // Wrapped around the canvas, so a cloud on the seam is whole.
                let column = ((Int(x) + dx) % canvas.width + canvas.width) % canvas.width
                let lx = Double(dx) + 0.5
                for y in max(Int(base) - 1, 0)...min(top, canvas.height - 1) {
                    let ly = Double(y) + 0.5
                    var best = -Double.infinity
                    var puff = puffs[0]
                    for candidate in puffs {
                        let inside = 1 - hypot(lx - candidate.dx, ly - candidate.y) / candidate.r
                        if inside > best { best = inside; puff = candidate }
                    }
                    // Noise follows the cloud, not the canvas, so it wraps with it.
                    let nx = lx + noiseOffset
                    let ragged = noise.noise(nx / 3.5, ly / 3.5) - 0.5
                    let flatBase = base + noise.noise(nx / 5, 33) * 1.5
                    guard best + ragged * 0.18 > 0, ly >= flatBase else { continue }

                    // Lit from above: each puff's top and the cloud's upper part
                    // are bright, its underside in shade.
                    let up = (ly - puff.y) / puff.r
                    let across = (lx - puff.dx) / puff.r
                    let rise = (ly - base) / height
                    let mottle = noise.fbm(nx / 9, ly / 6) - 0.5
                    let light = 0.2 + up * 0.5 - across * 0.12 + rise * 0.55 + mottle * 0.9
                        + (bayer(column, y) - 0.5) * 0.15
                    let tone = ly - flatBase < 1.5 ? 1 : light < 0.3 ? 1 : light < 0.62 ? 2 : 3
                    var pixel = Pixel(0)
                    pixel.r = UInt8(tone * 85)
                    canvas.set(column, y, pixel)
                }
            }
        }
    }
}
