import CoreGraphics
import SpriteKit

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

    /// The pixel drawn at a point; outside the canvas, clear.
    func pixel(_ x: Int, _ y: Int) -> Pixel {
        guard x >= 0, x < width, y >= 0, y < height else { return .clear }
        let index = ((height - 1 - y) * width + x) * 4
        var pixel = Pixel(0)
        pixel.r = bytes[index]
        pixel.g = bytes[index + 1]
        pixel.b = bytes[index + 2]
        pixel.a = bytes[index + 3]
        return pixel
    }

    /// Whether nothing is drawn at a pixel; outside the canvas counts as clear.
    func isClear(_ x: Int, _ y: Int) -> Bool {
        guard x >= 0, x < width, y >= 0, y < height else { return true }
        return bytes[((height - 1 - y) * width + x) * 4 + 3] == 0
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

/// A 4×4 ordered dither, 0..<1, so shades meet in a checkered edge instead of a line.
func bayer(_ x: Int, _ y: Int) -> Double {
    let matrix = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
    return (Double(matrix[(y & 3) * 4 + (x & 3)]) + 0.5) / 16
}

/// 0 below `edge0`, 1 above `edge1` and a smooth rise between, as in a shader.
/// `edge0` may be above `edge1` for a fall.
func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
    let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
    return t * t * (3 - 2 * t)
}
