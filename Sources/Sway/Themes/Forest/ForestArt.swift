import AppKit
import SpriteKit

/// The Forest theme's small sprites in pixel art, drawn once at one texel per
/// art pixel and packed in one atlas, so SpriteKit draws them in one pass:
/// fireflies at a few brightnesses, glowing moths with their wings open and
/// closed, and glowing mushrooms, lit and dim. Every texture has an odd
/// width, so its middle column sits on a node's position.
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

    /// A mushroom's cap, lit and dim, its spots and its stem.
    private struct Cap {
        let lit: Tint, dim: Tint
        let spot: Pixel
    }

    private static let caps = [
        Cap(lit: Tint(light: Pixel(0xC8FFF4), base: Pixel(0x5EE6D4), dark: Pixel(0x2A8C8A)),
            dim: Tint(light: Pixel(0x6CC0B6), base: Pixel(0x34948E), dark: Pixel(0x1E5A5C)),
            spot: Pixel(0xF0FFFC)),
        Cap(lit: Tint(light: Pixel(0xFFD8F0), base: Pixel(0xF08ACB), dark: Pixel(0xA0457E)),
            dim: Tint(light: Pixel(0xC07AA6), base: Pixel(0x9A4C7E), dark: Pixel(0x5E2A4E)),
            spot: Pixel(0xFFF0FA)),
        Cap(lit: Tint(light: Pixel(0xFFF0B4), base: Pixel(0xF4B84E), dark: Pixel(0xA8702C)),
            dim: Tint(light: Pixel(0xC49A58), base: Pixel(0x9E7034), dark: Pixel(0x5E421E)),
            spot: Pixel(0xFFFBE6)),
    ]

    private static let stem = (light: Pixel(0xE8E0C8), dark: Pixel(0x9C9482))

    /// Mushroom shapes, top row first: L, B, D are the cap's light, base and
    /// shade, W a spot, S and s the stem's light and shade.
    private static let mushroomShapes = [
        [".LLL.",
         "LWBBL",
         "DBBWD",
         ".DDD.",
         "..S..",
         "..s.."],
        ["..LLL..",
         ".LBWBL.",
         "LBBBBWB",
         "DBWBBBD",
         ".DDDDD.",
         "...Ss..",
         "...Ss..",
         "...Ss.."],
        ["...LL....",
         "..LBWL...",
         ".DBBBBD..",
         "..DDDD...",
         "...Sl.L..",
         "...SlLWD.",
         "...Ss.S..",
         "...Ss.s.."],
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

    private(set) var fireflies: [SKTexture] = []
    /// `moths[tint][frame]`, frame 0 with the wings open.
    private(set) var moths: [[SKTexture]] = []
    private(set) var mushrooms: [(lit: SKTexture, dim: SKTexture)] = []

    init() {
        var images: [String: CGImage] = [:]
        for level in 0..<Self.fireflyLevels { images["firefly\(level)"] = Self.firefly(level: level).image() }
        for (index, tint) in Self.mothTints.enumerated() {
            images["moth\(index)-0"] = Self.draw(Self.mothOpen, tint: tint).image()
            images["moth\(index)-1"] = Self.draw(Self.mothClosed, tint: tint).image()
        }
        for (shape, rows) in Self.mushroomShapes.enumerated() {
            for (index, cap) in Self.caps.enumerated() {
                images["mushroom\(shape)-\(index)-lit"] = Self.draw(rows, tint: cap.lit, spot: cap.spot).image()
                images["mushroom\(shape)-\(index)-dim"] = Self.draw(rows, tint: cap.dim, spot: cap.dim.light).image()
            }
        }

        let packed = Bitmap.atlas(images, filtering: .nearest)
        fireflies = (0..<Self.fireflyLevels).map { packed["firefly\($0)"]! }
        moths = Self.mothTints.indices.map { tint in (0...1).map { packed["moth\(tint)-\($0)"]! } }
        for shape in Self.mushroomShapes.indices {
            for index in Self.caps.indices {
                mushrooms.append((packed["mushroom\(shape)-\(index)-lit"]!, packed["mushroom\(shape)-\(index)-dim"]!))
            }
        }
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

    /// A shape from rows of letters, top row first, in a tint.
    private static func draw(_ rows: [String], tint: Tint, spot: Pixel? = nil) -> PixelCanvas {
        let height = rows.count, width = rows[0].count
        var canvas = PixelCanvas(width: width, height: height)
        for (row, line) in rows.enumerated() {
            for (x, letter) in line.enumerated() {
                let color: Pixel?
                switch letter {
                case "L": color = tint.light
                case "B": color = tint.base
                case "D": color = tint.dark
                case "W": color = spot ?? tint.light
                case "S": color = stem.light
                case "s": color = stem.dark
                case "l": color = stem.dark
                default: color = nil
                }
                if let color { canvas.set(x, height - 1 - row, color) }
            }
        }
        return canvas
    }
}
