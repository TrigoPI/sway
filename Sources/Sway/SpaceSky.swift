import AppKit
import SpriteKit

/// The Space theme's still pictures, drawn once at one texel per art pixel in
/// an exact palette: the sky behind everything, and the galaxy seen face-on
/// (the shader tilts and turns it). Fixed seeds keep them the same between
/// launches.
enum SpaceSky {
    enum Tuning {
        static let seed: UInt64 = 0x5_9ACE
        /// Share of the sky's texels that hold a star.
        static let starDensity = 0.0045
        /// How tightly the galaxy's arms wind: turns of the arm per e-fold of radius.
        static let winding = 3.0
    }

    private enum Palette {
        /// The sky, from the bottom of the screen to the top.
        static let sky = [Pixel(0x1A1430), Pixel(0x151027), Pixel(0x100C1E)]
        /// A dark blue band of nebula across the top, in two shades.
        static let nebula = [Pixel(0x15203E), Pixel(0x1C2B52)]
        static let haze = Pixel(0x221634)
        static let stars = [Pixel(0x8E8AB0), Pixel(0xC9C6E8), Pixel(0x5EC8E0), Pixel(0xE0A060),
                            Pixel(0xD88AD0)]
        static let brightStar = Pixel(0xFFFFFF)
        /// The galaxy, from its faint rim to its core.
        static let galaxy = [Pixel(0x2B1638), Pixel(0x41194D), Pixel(0x5E2468), Pixel(0x87317F),
                             Pixel(0xAE459A), Pixel(0xD465B9), Pixel(0xEE9EDC), Pixel(0xFFF2FD)]
        static let galaxySpark = Pixel(0xFFD6F4)
    }

    /// Where the galaxy's density crosses into each shade of `Palette.galaxy`.
    private static let galaxyLevels: [Double] = [0.05, 0.12, 0.22, 0.34, 0.47, 0.62, 0.80, 0.95]

    /// A 4×4 ordered dither, 0..<1, so shades meet in a checkered edge instead of a line.
    private static func bayer(_ x: Int, _ y: Int) -> Double {
        let matrix = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
        return (Double(matrix[(y & 3) * 4 + (x & 3)]) + 0.5) / 16
    }

    /// The sky: a dark violet gradient, a band of blue nebula, some haze and stars.
    static func background(width: Int, height: Int) -> SKTexture {
        var canvas = PixelCanvas(width: width, height: height)
        let noise = ValueNoise(seed: Tuning.seed)
        var random = SeededRandom(seed: Tuning.seed)
        let scale = Double(max(width, height))
        for y in 0..<height {
            for x in 0..<width {
                let u = Double(x) / Double(width), v = Double(y) / Double(height)
                let dither = bayer(x, y)
                let level = min(max(Int(v * 2.6 + dither - 0.3), 0), Palette.sky.count - 1)
                var color = Palette.sky[level]

                let nx = Double(x) / scale, ny = Double(y) / scale
                let haze = noise.fbm(nx * 3 + 5, ny * 3 + 1) * (1.2 - v)
                if haze + dither * 0.12 > 0.72 { color = Palette.haze }

                // The band runs across the top, falling to the right.
                let center = 0.84 - 0.22 * u + 0.08 * (noise.fbm(nx * 2, 9) - 0.5)
                let band = exp(-pow((v - center) / 0.11, 2)) * (0.35 + 1.1 * noise.fbm(nx * 5, ny * 5 + 3))
                if band + dither * 0.18 > 0.75 {
                    color = Palette.nebula[1]
                } else if band + dither * 0.18 > 0.45 {
                    color = Palette.nebula[0]
                }

                let roll = Double.random(in: 0..<1, using: &random)
                if roll < Tuning.starDensity * 0.15 {
                    color = Palette.brightStar
                } else if roll < Tuning.starDensity {
                    color = Palette.stars[Int.random(in: 0..<Palette.stars.count, using: &random)]
                }
                canvas.set(x, y, color)
            }
        }
        return canvas.texture()
    }

    /// The galaxy seen face-on: a white core, two lumpy arms winding out in
    /// pinks and violets with darker lanes along them, a ragged rim. A square
    /// of `2 × radius` texels, transparent outside the disc.
    static func galaxy(radius: Int) -> SKTexture {
        let side = radius * 2
        var canvas = PixelCanvas(width: side, height: side)
        let noise = ValueNoise(seed: Tuning.seed ^ 0x6A1A)
        var random = SeededRandom(seed: Tuning.seed ^ 0x6A1A)
        let r0 = Double(radius)
        // First the shade of every texel, -1 outside the disc.
        var levels = Array(repeating: -1, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                let dx = (Double(x) + 0.5 - r0) / r0, dy = (Double(y) + 0.5 - r0) / r0
                let r = hypot(dx, dy)
                guard r < 1.1 else { continue }
                let lump = noise.fbm(dx * 9 + 11, dy * 9 + 4)
                let warp = 1.1 * (noise.fbm(dx * 2.2 + 7, dy * 2.2 + 3) - 0.5)
                let spiral = atan2(dy, dx) - Tuning.winding * log(max(r, 0.02)) + warp
                let arm = pow(0.5 + 0.5 * cos(2 * spiral), 1.1)
                let fall = max(1 - r, 0)
                var density = arm * pow(fall, 0.6) * (0.3 + 1.6 * lump * lump) * 1.05
                density += exp(-pow(r / 0.09, 2)) * 1.1 + exp(-pow(r / 0.26, 2)) * 0.45
                // Dust lanes on the inner side of each arm, away from the core.
                let lane = pow(0.5 + 0.5 * cos(2 * spiral - 1.0), 12) * smoothstep(0.08, 0.25, r) * fall
                density -= 0.4 * lane * (0.6 + lump)
                // A faint, ragged glow around the whole disc.
                let rim = r + 0.3 * (lump - 0.5)
                density = max(density, 0.09 * smoothstep(1.0, 0.55, rim))
                density *= smoothstep(1.05, 0.8, rim)

                let dithered = density + (bayer(x, y) - 0.5) * 0.015
                guard let level = galaxyLevels.lastIndex(where: { dithered >= $0 }) else { continue }
                levels[y * side + x] = level
            }
        }
        // Then a darker outline where a lump stands two shades above its
        // neighbour, so the clouds read as shapes, not a smooth glow.
        func level(_ x: Int, _ y: Int) -> Int {
            x >= 0 && x < side && y >= 0 && y < side ? levels[y * side + x] : -1
        }
        for y in 0..<side {
            for x in 0..<side {
                var shade = level(x, y)
                guard shade >= 0 else { continue }
                let lowest = min(level(x - 1, y), level(x + 1, y), level(x, y - 1), level(x, y + 1))
                if shade >= 2, shade < Palette.galaxy.count - 1, lowest >= 0, shade - lowest >= 2 {
                    shade -= 1
                }
                var color = Palette.galaxy[shade]
                if shade >= 2, shade <= 5, Double.random(in: 0..<1, using: &random) < 0.012 {
                    color = Palette.galaxySpark
                }
                canvas.set(x, y, color)
            }
        }
        return canvas.texture()
    }

    private static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// One opaque colour of a pixel-art palette, or clear.
struct Pixel {
    var r: UInt8, g: UInt8, b: UInt8, a: UInt8

    init(_ hex: UInt32) {
        r = UInt8(hex >> 16 & 0xFF)
        g = UInt8(hex >> 8 & 0xFF)
        b = UInt8(hex & 0xFF)
        a = 255
    }

    static let clear: Pixel = { var pixel = Pixel(0); pixel.a = 0; return pixel }()
}

/// A bitmap drawn one pixel at a time, so pixel art keeps its exact palette.
/// `y` runs up from the bottom row, as in SpriteKit.
struct PixelCanvas {
    let width: Int
    let height: Int
    private var bytes: [UInt8]

    init(width: Int, height: Int) {
        self.width = max(width, 1)
        self.height = max(height, 1)
        bytes = Array(repeating: 0, count: self.width * self.height * 4)
    }

    mutating func set(_ x: Int, _ y: Int, _ pixel: Pixel) {
        guard x >= 0, x < width, y >= 0, y < height else { return }
        let index = ((height - 1 - y) * width + x) * 4
        // Premultiplied: a pixel is either opaque or clear, so only clear needs it.
        let keep = pixel.a == 0 ? 0 : 1
        bytes[index] = pixel.r * UInt8(keep)
        bytes[index + 1] = pixel.g * UInt8(keep)
        bytes[index + 2] = pixel.b * UInt8(keep)
        bytes[index + 3] = pixel.a
    }

    func image() -> CGImage {
        let data = CFDataCreate(nil, bytes, bytes.count)!
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: data)!, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent
        )!
    }

    func texture() -> SKTexture {
        let texture = SKTexture(cgImage: image())
        texture.filteringMode = .nearest
        return texture
    }
}

/// Smooth random values on a lattice, summed over a few octaves: soft,
/// cloud-like shapes from a seed.
struct ValueNoise {
    let seed: UInt64

    private func lattice(_ x: Int, _ y: Int) -> Double {
        var h = seed &+ UInt64(bitPattern: Int64(x)) &* 0x9E37_79B9_7F4A_7C15
        h ^= UInt64(bitPattern: Int64(y)) &* 0xC2B2_AE3D_27D4_EB4F
        h = (h ^ (h >> 31)) &* 0xBF58_476D_1CE4_E5B9
        h ^= h >> 29
        return Double(h >> 11) / Double(1 << 53)
    }

    /// One octave, 0...1.
    func noise(_ x: Double, _ y: Double) -> Double {
        let x0 = Int(floor(x)), y0 = Int(floor(y))
        let fx = x - floor(x), fy = y - floor(y)
        let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
        let bottom = lattice(x0, y0) + (lattice(x0 + 1, y0) - lattice(x0, y0)) * sx
        let top = lattice(x0, y0 + 1) + (lattice(x0 + 1, y0 + 1) - lattice(x0, y0 + 1)) * sx
        return bottom + (top - bottom) * sy
    }

    /// Four octaves, each twice as fine and half as strong, 0...1.
    func fbm(_ x: Double, _ y: Double) -> Double {
        var sum = 0.0, amplitude = 0.5, frequency = 1.0
        for _ in 0..<4 {
            sum += noise(x * frequency, y * frequency) * amplitude
            frequency *= 2
            amplitude *= 0.5
        }
        return sum / 0.9375
    }
}
