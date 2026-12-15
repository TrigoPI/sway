import AppKit
import SpriteKit

/// The Forest theme's small sprites in pixel art, drawn once at one texel per
/// art pixel and packed in one atlas, so SpriteKit draws them in one pass:
/// fireflies at a few brightnesses, glowing moths and butterflies with
/// their wings open and closed, and the halos of light they cast. Every
/// texture has an odd width, so its middle column sits on a node's position.
final class ForestArt {
    /// One colour of glow, from its light to its shade.
    private struct Tint {
        let light: Pixel, base: Pixel, dark: Pixel
    }

    private static let mothTints = [
        Tint(light: Pixel(0xFFF6C8), base: Pixel(0xF6CE6A), dark: Pixel(0xA87C34)),
        Tint(light: Pixel(0xDCFFF6), base: Pixel(0x7AE8D6), dark: Pixel(0x34948C)),
        Tint(light: Pixel(0xFFE2F2), base: Pixel(0xF0A2D0), dark: Pixel(0x9C5484)),
        Tint(light: Pixel(0xE6E0FF), base: Pixel(0xA894F4), dark: Pixel(0x5C4AA8)),
        Tint(light: Pixel(0xFFE4C8), base: Pixel(0xF49A5A), dark: Pixel(0xA0522E)),
    ]

    /// Moth shapes, top row first: L, B, D are the wings' light, base and
    /// shade, the body is D.
    private static let mothOpen = [
        "BL.....LB",
        "BLL...LLB",
        ".BLLDLLB.",
        "..BBDBB..",
        ".BLB.BLB.",
        ".DB...BD.",
    ]
    private static let mothClosed = [
        "...L.L...",
        "...LBL...",
        "...BDB...",
        "...BDB...",
        "....D....",
        ".........",
    ]

    /// Firefly brightnesses, from nearly out to a bright cross.
    static let fireflyLevels = 4

    /// A halo's radius, in art pixels.
    static let haloRadius = 13
    /// The light a firefly casts, before its halo's falloff.
    private static let fireflyLight = Pixel(0x4E6A1E)

    private(set) var fireflies: [SKTexture] = []
    /// `moths[tint][frame]`, frame 0 with the wings open.
    private(set) var moths: [[SKTexture]] = []
    /// Halos of light to draw added over the scene: a firefly's, then one per moth tint.
    private(set) var fireflyHalo: SKTexture!
    private(set) var mothHalos: [SKTexture] = []

    init() {
        var images: [String: CGImage] = [:]
        for level in 0..<Self.fireflyLevels { images["firefly\(level)"] = Self.firefly(level: level).image() }
        for (index, tint) in Self.mothTints.enumerated() {
            images["moth\(index)-0"] = Self.draw(Self.mothOpen, tint: tint).image()
            images["moth\(index)-1"] = Self.draw(Self.mothClosed, tint: tint).image()
            images["halo\(index)"] = Self.halo(Self.dim(tint.base, 0.38)).image()
        }
        images["halo-firefly"] = Self.halo(Self.fireflyLight).image()

        let packed = Bitmap.atlas(images, filtering: .nearest)
        fireflies = (0..<Self.fireflyLevels).map { packed["firefly\($0)"]! }
        moths = Self.mothTints.indices.map { tint in (0...1).map { packed["moth\(tint)-\($0)"]! } }
        fireflyHalo = packed["halo-firefly"]!
        mothHalos = Self.mothTints.indices.map { packed["halo\($0)"]! }
    }

    // MARK: - Drawing

    /// A firefly: a dim dot when nearly out, a cross of light at its brightest.
    private static func firefly(level: Int) -> PixelCanvas {
        var canvas = PixelCanvas(width: 7, height: 7)
        let c = 3
        let cores = [Pixel(0x56682A), Pixel(0xC8E060), Pixel(0xF2FFB0), Pixel(0xFFFFE4)]
        canvas.set(c, c, cores[level])
        if level >= 2 {
            let near = level == 3 ? Pixel(0xDCEE7E) : Pixel(0x86AC3E)
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] { canvas.set(c + dx, c + dy, near) }
        }
        if level == 3 {
            for (dx, dy) in [(2, 0), (-2, 0), (0, 2), (0, -2)] { canvas.set(c + dx, c + dy, Pixel(0x6E9236)) }
            for (dx, dy) in [(1, 1), (1, -1), (-1, 1), (-1, -1)] { canvas.set(c + dx, c + dy, Pixel(0x5A7A30)) }
        }
        return canvas
    }

    /// A pool of light, to be added over the scene: brightest in the middle,
    /// falling off in a few steps that meet in dithered rings, so it stays
    /// pixel art.
    private static func halo(_ light: Pixel) -> PixelCanvas {
        let radius = haloRadius, side = 2 * radius + 1
        var canvas = PixelCanvas(width: side, height: side)
        let steps = 4.0
        for y in 0..<side {
            for x in 0..<side {
                let distance = hypot(Double(x - radius), Double(y - radius)) / (Double(radius) + 0.5)
                guard distance < 1 else { continue }
                let falloff = pow(1 - distance, 1.8)
                let level = min(floor(falloff * steps + bayer(x, y)), steps) / steps
                guard level > 0 else { continue }
                canvas.set(x, y, dim(light, level))
            }
        }
        return canvas
    }

    /// A colour scaled towards black.
    private static func dim(_ pixel: Pixel, _ amount: Double) -> Pixel {
        func scale(_ channel: UInt8) -> UInt32 { UInt32((Double(channel) * amount).rounded()) }
        return Pixel(scale(pixel.r) << 16 | scale(pixel.g) << 8 | scale(pixel.b))
    }

    /// A shape from rows of letters, top row first, in a tint.
    private static func draw(_ rows: [String], tint: Tint) -> PixelCanvas {
        let height = rows.count, width = rows[0].count
        var canvas = PixelCanvas(width: width, height: height)
        for (row, line) in rows.enumerated() {
            for (x, letter) in line.enumerated() {
                let color: Pixel?
                switch letter {
                case "L": color = tint.light
                case "B": color = tint.base
                case "D": color = tint.dark
                default: color = nil
                }
                if let color { canvas.set(x, height - 1 - row, color) }
            }
        }
        return canvas
    }
}
