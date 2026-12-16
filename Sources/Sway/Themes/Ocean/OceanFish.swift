import SpriteKit

/// The Ocean's kinds of fish, each a school on its own layer of depth: small,
/// pale and slow far back, larger, brighter and quicker in front, so the
/// layers read as distance (parallax) without any blur.
///
/// Each kind is drawn once per livery and per tilt, seen from the side and
/// facing right, at one texel per art pixel in an exact palette; all of them
/// go in one atlas so every fish draws in one pass. A fish climbing or diving
/// shows a frame drawn sheared column by column rather than a rotated
/// sprite, so its pixels stay square and level. Farther kinds are drawn with
/// their colours already faded towards the water around them.
struct OceanFish {
    let name: String
    /// Rows from the top, facing right; each character is a key of the
    /// palettes, `.` is clear.
    let art: [String]
    /// One palette per livery; the school's fish take them in turn.
    let liveries: [[Character: UInt32]]
    /// Share of the theme's fish.
    let share: Double
    /// How many loose schools they start in.
    let groups: Int
    /// Where they swim, as a share of the screen's height from the bottom.
    let band: ClosedRange<CGFloat>
    /// 0 in front … 1 lost in the water: how far colours fade towards the water.
    let fog: Double
    /// Speeds and reach, relative to the nearest layer: farther looks slower.
    let pace: Float
    /// Keys that glow, and their light: drawn in the body in the livery's
    /// colour, and alone in `glowImages`, which are laid over the fish with
    /// additive blending and never darkened by the night.
    var glow: [Character: UInt32] = [:]

    /// Tilt frames run from `-maxTilt` (diving) to `maxTilt` (climbing).
    static let maxTilt = 2
    /// How many art pixels a column shifts per art pixel along the fish, per tilt step.
    static let shearPerTilt = 0.18

    var width: Int { art[0].count }
    var height: Int { art.count }
    /// Rows added above and below the art so every tilt frame fits the same size.
    var shearPadding: Int {
        Int((Self.shearPerTilt * Double(Self.maxTilt) * Double(width - 1) / 2).rounded(.up))
    }
    var frameHeight: Int { height + 2 * shearPadding }

    func textureName(livery: Int, tilt: Int) -> String { "\(name)-\(livery)-\(tilt)" }
    func glowTextureName(tilt: Int) -> String { "\(name)-glow-\(tilt)" }

    /// Their boid tuning, scaled to their size and pace.
    func tuning(pixel: CGFloat) -> BoidSchool.Tuning {
        var tuning = BoidSchool.Tuning()
        let length = Float(CGFloat(width) * pixel)
        tuning.separationRadius = length * 0.5
        tuning.neighbourRadius = length
        tuning.cruiseSpeed = 46 * pace
        tuning.fleeSpeed = 190 * pace
        tuning.wrapMargin = length + 8
        tuning.obstaclePadding = length * 0.5
        tuning.threatReach = 0.55 + 0.45 * pace
        return tuning
    }

    /// Every livery and tilt frame, named by `textureName`, faded towards
    /// `water`, and the glow's frames, named by `glowTextureName`.
    func images(water: (r: Double, g: Double, b: Double)) -> [String: CGImage] {
        precondition(art.allSatisfy { $0.count == width }, "\(name): rows differ in length")
        var images: [String: CGImage] = [:]
        if !glow.isEmpty {
            let light = glow.mapValues { Pixel($0) }
            for tilt in -Self.maxTilt...Self.maxTilt {
                images[glowTextureName(tilt: tilt)] = frame(tilt: tilt, colours: light, skipping: true)
            }
        }
        for (livery, palette) in liveries.enumerated() {
            var faded: [Character: Pixel] = [:]
            for (key, hex) in palette {
                func channel(_ shift: UInt32, _ target: Double) -> UInt32 {
                    let value = Double(hex >> shift & 0xFF) / 255
                    return UInt32(((value + (target - value) * fog) * 255).rounded())
                }
                faded[key] = Pixel(channel(16, water.r) << 16 | channel(8, water.g) << 8 | channel(0, water.b))
            }
            for tilt in -Self.maxTilt...Self.maxTilt {
                images[textureName(livery: livery, tilt: tilt)] = frame(tilt: tilt, colours: faded, skipping: false)
            }
        }
        return images
    }

    /// One tilt frame in `colours`; with `skipping`, keys without a colour
    /// are left clear (the glow alone), else they are an error.
    private func frame(tilt: Int, colours: [Character: Pixel], skipping: Bool) -> CGImage {
        var canvas = PixelCanvas(width: width, height: frameHeight)
        let middle = Double(width - 1) / 2
        for (row, line) in art.enumerated() {
            for (x, key) in line.enumerated() where key != "." {
                guard let pixel = colours[key] else {
                    if skipping { continue }
                    preconditionFailure("\(name): no colour for \(key)")
                }
                // Facing right, the head is on the right: climbing lifts it.
                let shift = Int((Self.shearPerTilt * Double(tilt) * (Double(x) - middle)).rounded())
                canvas.set(x, shearPadding + height - 1 - row + shift, pixel)
            }
        }
        return canvas.image()
    }

    /// Back to front.
    static let kinds: [OceanFish] = [anchovy, sardine, anthias, chromis, fusilier]

    /// Lanternfish, out only at night: they rise from the depths at dusk
    /// and sink back at dawn. Dark, with a big silver eye and rows of
    /// photophores glowing blue along the belly and one by the eye. Not in
    /// `kinds`: the theme keeps their school apart.
    static let lantern = OceanFish(
        name: "lantern",
        art: [
            "t....dddd....",
            "tt.ddddddddd.",
            ".tdddddddEEdh",
            ".tsssssssEess",
            "tt.g.g.g.g.s.",
            "t...g.g.g....",
        ],
        liveries: [
            ["t": 0x2C4260, "d": 0x1C2A40, "s": 0x3E5674, "E": 0xA8C4D8, "e": 0x060C16,
             "g": 0x2A4A66, "h": 0x2A4A66],
        ],
        share: 0, groups: 2, band: 0.14...0.66, fog: 0.15, pace: 0.75,
        glow: ["g": 0x6CE4FF, "h": 0x9CF4FF]
    )

    /// Tiny anchovies in large, far schools: green-blue backs, silver sides.
    static let anchovy = OceanFish(
        name: "anchovy",
        art: [
            "t.bbbb.",
            "tssssse",
            "t.www..",
        ],
        liveries: [
            ["t": 0x5FA0A0, "b": 0x3E8C8A, "s": 0xB0D4D4, "w": 0xDCEEEA, "e": 0x12302E],
        ],
        share: 0.32, groups: 3, band: 0.25...0.88, fog: 0.42, pace: 0.55
    )

    /// Sardines: deep blue backs, silver sides.
    static let sardine = OceanFish(
        name: "sardine",
        art: [
            "t..bbbbb..",
            "tt.bbbbbbb",
            ".tsssssses",
            "tt.wwwwww.",
            "t.........",
        ],
        liveries: [
            ["t": 0x6E9AC8, "b": 0x2A58A0, "s": 0xB8D2E2, "w": 0xEEF4F6, "e": 0x10202C],
        ],
        share: 0.24, groups: 2, band: 0.15...0.80, fog: 0.25, pace: 0.7
    )

    /// Anthias, the reef's swarms of colour: orange females, magenta males
    /// with yellow fins.
    static let anthias = OceanFish(
        name: "anthias",
        art: [
            "t...ff...",
            "tt.bbbbb.",
            ".tbbbbbeb",
            "tt.ssssss",
            "t...ss...",
        ],
        liveries: [
            ["t": 0xF07A30, "f": 0xF8A040, "b": 0xF26A2A, "s": 0xFFB870, "e": 0x2A1008],
            ["t": 0xE04AA0, "f": 0xF8D040, "b": 0xC83C90, "s": 0xF290C8, "e": 0x2A0A20],
            ["t": 0xF8C040, "f": 0xF8C040, "b": 0xF27A4A, "s": 0xFFC090, "e": 0x2A1008],
        ],
        share: 0.18, groups: 3, band: 0.10...0.62, fog: 0.12, pace: 0.8
    )

    /// Small, deep-bodied damselfish: blue-green chromis, and royal blue
    /// ones with a yellow tail.
    static let chromis = OceanFish(
        name: "chromis",
        art: [
            "...bb...",
            "t.bbbbb.",
            "tbbbbbeb",
            ".bbbbbbb",
            "tbssssss",
            "t..ss...",
        ],
        liveries: [
            ["t": 0x30C0C8, "b": 0x22A8D0, "s": 0x80E0E0, "e": 0x0E2230],
            ["t": 0xF8D040, "b": 0x2A60E0, "s": 0x5A90F0, "e": 0x0A1440],
        ],
        share: 0.14, groups: 2, band: 0.12...0.70, fog: 0.05, pace: 0.88
    )

    /// Fusiliers in front: blue with a yellow stripe and tail, or with a
    /// pink belly.
    static let fusilier = OceanFish(
        name: "fusilier",
        art: [
            "y.....fff.....",
            "yy.bbbbbbbbb..",
            ".y.bbbbbbbbbe.",
            "..yyyyyyyyyyyy",
            ".y.ssssssssss.",
            "yy..wwwwwww...",
        ],
        liveries: [
            ["y": 0xF8D040, "f": 0x2C5CA0, "b": 0x2E78C8, "s": 0x9CC8E8, "w": 0xE8F2F6, "e": 0x0E1C2A],
            ["y": 0xF8D040, "f": 0x2C5CA0, "b": 0x3484D0, "s": 0xF4A0B0, "w": 0xFCD8DE, "e": 0x0E1C2A],
        ],
        share: 0.12, groups: 2, band: 0.18...0.72, fog: 0, pace: 1
    )
}
