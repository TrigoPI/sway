import AppKit
import SpriteKit

/// The Space theme's small sprites in pixel art, drawn once at one texel per
/// art pixel and packed in one atlas, so SpriteKit draws them in one pass:
/// cross-shaped sparkles in a few colours and sizes, moons and planets, and a
/// shooting star. Every texture has an odd side, so its centre texel sits
/// on a node's position.
final class SpaceArt {
    /// One colour of sparkle, from its core outwards.
    private struct Tint {
        let light: Pixel, base: Pixel, dark: Pixel
    }

    private static let tints = [
        Tint(light: Pixel(0xFFE6B8), base: Pixel(0xFFB04A), dark: Pixel(0xA8582A)),
        Tint(light: Pixel(0xD2FFF9), base: Pixel(0x5FF0E0), dark: Pixel(0x2A8FA0)),
        Tint(light: Pixel(0xFFD6F5), base: Pixel(0xF08AD8), dark: Pixel(0x9A3F8E)),
        Tint(light: Pixel(0xFFF8C8), base: Pixel(0xFFD84A), dark: Pixel(0xA8842A)),
        Tint(light: Pixel(0xFFFFFF), base: Pixel(0xD8D8FF), dark: Pixel(0x8A86C0)),
    ]

    /// How a planet looks: its radius in art pixels, four shades from lit to
    /// dark, whether it has bands, and a ring's colour if it has one.
    private struct Body {
        let radius: Int
        let shades: [Pixel]
        var banded = false
        var ring: Pixel?
    }

    private static let bodies = [
        Body(radius: 3, shades: [Pixel(0xFFC27A), Pixel(0xE0894A), Pixel(0xA5522E), Pixel(0x5A2A22)]),
        Body(radius: 3, shades: [Pixel(0xC8FAFF), Pixel(0x6FD6E6), Pixel(0x2F7F9E), Pixel(0x1C3A5A)]),
        Body(radius: 4, shades: [Pixel(0xFFC6EE), Pixel(0xE07AC8), Pixel(0x9A3F8E), Pixel(0x4A1D4E)],
             ring: Pixel(0xF5D8A0)),
        Body(radius: 5, shades: [Pixel(0xD8B8FF), Pixel(0x9A78E0), Pixel(0x5E46A8), Pixel(0x2C2058)],
             banded: true),
        Body(radius: 2, shades: [Pixel(0xE8E4F4), Pixel(0xA8A2C0), Pixel(0x6A6488), Pixel(0x3A3550)]),
        Body(radius: 4, shades: [Pixel(0xB8FFD8), Pixel(0x5ACFA0), Pixel(0x2E8070), Pixel(0x1A4048)],
             ring: Pixel(0xA8E8FF)),
    ]

    /// Sparkle sizes, from a single pixel to a long cross.
    static let sparkleLevels = 4

    /// `sparkles[tint][level]`.
    private(set) var sparkles: [[SKTexture]] = []
    private(set) var moons: [(texture: SKTexture, radius: Int)] = []
    private(set) var shootingStar: SKTexture!

    var tintCount: Int { sparkles.count }

    init() {
        var images: [String: Any] = [:]
        func add(_ name: String, _ canvas: PixelCanvas) {
            let image = canvas.image()
            images[name] = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
        }
        for (tint, colors) in Self.tints.enumerated() {
            for level in 0..<Self.sparkleLevels { add("sparkle\(tint)-\(level)", Self.sparkle(colors, level: level)) }
        }
        for (index, body) in Self.bodies.enumerated() { add("moon\(index)", Self.planet(body)) }
        add("shootingStar", Self.streak())

        let atlas = SKTextureAtlas(dictionary: images)
        func packed(_ name: String) -> SKTexture {
            let texture = atlas.textureNamed(name)
            texture.filteringMode = .nearest
            return texture
        }
        sparkles = Self.tints.indices.map { tint in
            (0..<Self.sparkleLevels).map { packed("sparkle\(tint)-\($0)") }
        }
        moons = Self.bodies.indices.map { (packed("moon\($0)"), Self.bodies[$0].radius) }
        shootingStar = packed("shootingStar")
    }

    // MARK: - Drawing

    /// A cross of light: a white core and arms fading through the tint, with
    /// short diagonal glints on the larger ones.
    private static func sparkle(_ tint: Tint, level: Int) -> PixelCanvas {
        let half = 4
        var canvas = PixelCanvas(width: half * 2 + 1, height: half * 2 + 1)
        let arms: [[Pixel]] = [
            [],
            [tint.base],
            [tint.light, tint.dark],
            [tint.light, tint.base, tint.base, tint.dark],
        ]
        let core = level == 0 ? tint.base : (level == 1 ? tint.light : Pixel(0xFFFFFF))
        canvas.set(half, half, core)
        for (step, color) in arms[level].enumerated() {
            let d = step + 1
            canvas.set(half + d, half, color)
            canvas.set(half - d, half, color)
            canvas.set(half, half + d, color)
            canvas.set(half, half - d, color)
        }
        if level >= 2 {
            let glint = level == 3 ? tint.base : tint.dark
            for (dx, dy) in [(1, 1), (1, -1), (-1, 1), (-1, -1)] { canvas.set(half + dx, half + dy, glint) }
        }
        return canvas
    }

    /// A ball lit from the upper left, in four flat shades, maybe with bands
    /// and a tilted ring passing in front of it.
    private static func planet(_ body: Body) -> PixelCanvas {
        let r = body.radius
        let half = body.ring == nil ? r : r * 2
        var canvas = PixelCanvas(width: half * 2 + 1, height: half * 2 + 1)
        let ringA = Double(r) * 1.9, ringB = Double(r) * 0.55

        func onRing(_ dx: Int, _ dy: Int) -> Bool {
            let x = Double(dx), y = Double(dy) + Double(dx) * 0.25
            let e = (x * x) / (ringA * ringA) + (y * y) / (ringB * ringB)
            return abs(e - 1) < 0.32
        }

        for dy in -half...half {
            for dx in -half...half {
                let x = Double(dx), y = Double(dy)
                let distance = (x * x + y * y).squareRoot()
                let isFront = Double(dy) + Double(dx) * 0.25 < 0
                if let ring = body.ring, onRing(dx, dy), isFront || distance > Double(r) + 0.3 {
                    canvas.set(half + dx, half + dy, ring)
                    continue
                }
                guard distance <= Double(r) + 0.3 else { continue }
                // Light from the upper left, a little towards the viewer.
                let nx = x / (Double(r) + 0.5), ny = y / (Double(r) + 0.5)
                let nz = max(1 - nx * nx - ny * ny, 0).squareRoot()
                var light = -0.55 * nx + 0.55 * ny + 0.62 * nz
                if body.banded { light += 0.18 * sin(y * 1.9) }
                let shade = light > 0.75 ? 0 : light > 0.4 ? 1 : light > 0.05 ? 2 : 3
                canvas.set(half + dx, half + dy, body.shades[shade])
            }
        }
        return canvas
    }

    /// A shooting star heading down to the left at 45°: a white head and a
    /// tail fading through cyan into violet.
    private static func streak() -> PixelCanvas {
        let length = 15
        var canvas = PixelCanvas(width: length * 2 + 1, height: length * 2 + 1)
        let tail = [Pixel(0xFFFFFF), Pixel(0xFFFFFF), Pixel(0xD2FFF9), Pixel(0x9AF0F0), Pixel(0x6FD6E6),
                    Pixel(0x5AA8D8), Pixel(0x6A7AC8), Pixel(0x6A5AB0), Pixel(0x5E4898), Pixel(0x4E3A80)]
        // The head sits at the centre, so the node's position is the star itself.
        let head = length
        canvas.set(head - 1, head, Pixel(0xD2FFF9))
        canvas.set(head, head - 1, Pixel(0xD2FFF9))
        for step in 0..<length {
            let color = tail[min(step * tail.count / length, tail.count - 1)]
            canvas.set(head + step, head + step, color)
            if step < length / 2 { canvas.set(head + step + 1, head + step, color) }
        }
        return canvas
    }
}
