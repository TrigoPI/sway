import AppKit
import SpriteKit

/// The Meadow theme's falling leaves: now and then a leaf lets go somewhere
/// in the tree crowns and flutters down, tumbling, carried sideways by the
/// wind (`MeadowWind`). More of them let go where a gust passes and the
/// harder it blows; a gale tears many off and carries them far, sinking slowly. A leaf settles on the lawn, lies there a moment and
/// fades, or is blown off the screen; its sprite then waits for the next one.
///
/// A leaf tumbles by swapping pixel-art frames (flat, turning, edge-on, its
/// back), drawn once and packed in one atlas, so it stays crisp and every
/// leaf draws in one pass. Leaves glide off the art grid, so they move
/// smoothly at the idle frame rate; they never ask for the full rate. A
/// position write is skipped while a leaf has moved under half a point, a
/// texture write while its frame has not changed. A moving mouse gives a
/// passing leaf a push.
final class MeadowLeaves {
    enum Tuning {
        static let seed: UInt64 = 0x1EAF_FA11
        /// Sprites in the pool: the most leaves in the air or on the lawn at once.
        static let pool = 24
        /// Leaves letting go per second, on a calm day and in a storm,
        /// before the gusts' share.
        static let release: (calm: CGFloat, storm: CGFloat) = (0.4, 2.4)
        /// Share of tries kept between gusts; the rest need a gust at that spot.
        static let calmShare: CGFloat = 0.2
        /// How fast a leaf sinks, in points per second.
        static let fall: ClosedRange<CGFloat> = 16...28
        /// Its side-to-side flutter, in points per second, and its period in seconds.
        static let flutter: ClosedRange<CGFloat> = 14...30
        static let flutterPeriod: ClosedRange<CGFloat> = 1.8...3.2
        /// Sideways speed per radian of the wind's lean at the leaf, in points per second.
        static let carry: CGFloat = 190
        /// How fast a leaf's drift follows the wind, per second.
        static let catchUp: CGFloat = 1.2
        /// In a gale (wind past 0.5, full at 1): how many times more leaves
        /// are torn off, how much further they are carried, and how much
        /// slower they sink, held up by it.
        static let gale: (release: CGFloat, carry: CGFloat, hold: CGFloat) = (1.5, 1.2, 0.5)
        /// Tumbling frames per second, calm, and how much the wind adds per radian of lean.
        static let tumble: ClosedRange<CGFloat> = 2...4
        static let tumbleWind: CGFloat = 2
        /// Seconds a leaf lies on the lawn before fading, and the fade's length.
        static let rest: ClosedRange<CGFloat> = 3...8
        static let fadeTime: CGFloat = 1.5
        /// A moving mouse's reach and push, in points and points per second.
        static let mouseRadius: CGFloat = 80
        static let mousePush: CGFloat = 900
    }

    private enum State { case waiting, falling, resting, fading }

    private struct Leaf {
        let node: SKSpriteNode
        var state = State.waiting
        var frames: [SKTexture] = []
        var position: CGPoint = .zero
        var drift: CGFloat = 0
        var fall: CGFloat = 0
        var flutter: CGFloat = 0
        var flutterRate: CGFloat = 0
        var phase: CGFloat = 0
        var tumble: CGFloat = 0
        var tumbleRate: CGFloat = 0
        /// Where it settles on the lawn, in points from the bottom.
        var landing: CGFloat = 0
        /// Seconds left resting, or fading.
        var clock: CGFloat = 0
        var frame = -1
    }

    private let layer = SKNode()
    private var art: [[SKTexture]] = []
    /// The art's tints, repeated by how often each falls.
    private var tintOdds: [Int] = []
    private var leaves: [Leaf] = []
    /// Per art column, the rows the crowns cover.
    private var canopy: [ClosedRange<Int>?] = []
    private var canopyColumns: [Int] = []
    private var size: CGSize = .zero
    private var pixel: CGFloat = 4
    private var lawnTop: CGFloat = 0
    private var zBase: CGFloat = 0
    private var due: CGFloat = 0
    private var random = SeededRandom(seed: Tuning.seed)
    private var lastMouse: CGPoint?
    /// How many leaves let go, against the wind's own rate: more in rain,
    /// none in snow.
    var abundance: CGFloat = 1

    /// - Parameters:
    ///   - canopy: per art column, the rows the tree crowns cover.
    ///   - lawnTop: the lawn's top, in art pixels from the bottom.
    ///   - zPosition: the grass's own; a leaf draws among the tufts by where it lands.
    func build(in parent: SKNode, size: CGSize, pixel: CGFloat, canopy: [ClosedRange<Int>?],
               lawnTop: Int, zPosition: CGFloat) {
        self.size = size
        self.pixel = pixel
        self.canopy = canopy
        canopyColumns = canopy.indices.filter { canopy[$0] != nil }
        self.lawnTop = CGFloat(lawnTop) * pixel
        zBase = zPosition
        parent.addChild(layer)

        let drawn = LeafArt()
        art = drawn.frames
        tintOdds = drawn.odds
        for _ in 0..<Tuning.pool {
            let node = SKSpriteNode(texture: art[0][0])
            node.setScale(pixel)
            node.isHidden = true
            layer.addChild(node)
            leaves.append(Leaf(node: node))
        }
    }

    /// Multiplies every leaf by `color`, for the time of day.
    func tint(_ color: NSColor) {
        for leaf in leaves {
            leaf.node.color = color
            leaf.node.colorBlendFactor = 1
        }
    }

    /// - Parameter mouse: the pointer in screen points.
    /// - Returns: false: leaves only drift, so they never need the full frame rate.
    func update(dt: CGFloat, mouse: CGPoint?, wind: MeadowWind) -> Bool {
        let mouseMoves = mouse != nil && lastMouse != nil && mouse != lastMouse
        lastMouse = mouse
        release(dt: dt, wind: wind)

        for index in leaves.indices where leaves[index].state != .waiting {
            var leaf = leaves[index]
            switch leaf.state {
            case .falling:
                fall(&leaf, dt: dt, wind: wind, push: mouseMoves ? mouse : nil)
            case .resting:
                leaf.clock -= dt
                if leaf.clock <= 0 {
                    leaf.state = .fading
                    leaf.clock = Tuning.fadeTime
                }
            case .fading:
                leaf.clock -= dt
                if leaf.clock <= 0 {
                    leaf.state = .waiting
                    leaf.node.isHidden = true
                } else {
                    leaf.node.alpha = leaf.clock / Tuning.fadeTime
                }
            case .waiting:
                break
            }
            leaves[index] = leaf
        }
        return false
    }

    /// Lets leaves go at random spots in the crowns, more of them in a
    /// stronger wind and where a gust is passing.
    private func release(dt: CGFloat, wind: MeadowWind) {
        guard !canopyColumns.isEmpty else { return }
        let s = min(max(wind.strength, 0), 1)
        let rate = (Tuning.release.calm + (Tuning.release.storm - Tuning.release.calm) * s) * max(abundance, 0)
            * (1 + Tuning.gale.release * Self.gale(wind))
        // Tries come at twice the rate; between gusts most are let pass.
        due += dt * rate * 2
        while due >= 1 {
            due -= 1
            let column = canopyColumns.randomElement(using: &random)!
            let x = (CGFloat(column) + .random(in: 0..<1, using: &random)) * pixel
            let keep = Tuning.calmShare + (1 - Tuning.calmShare) * wind.gust(at: x)
            guard CGFloat.random(in: 0..<1, using: &random) < keep,
                  let rows = canopy[column],
                  let index = leaves.firstIndex(where: { $0.state == .waiting }) else { continue }
            // Not from the crowns' ragged undersides: their upper part.
            let low = CGFloat(rows.lowerBound) + CGFloat(rows.count) * 0.15
            let y = CGFloat.random(in: low...CGFloat(rows.upperBound), using: &random) * pixel
            launch(&leaves[index], at: CGPoint(x: x, y: y), wind: wind)
        }
    }

    /// How much of a gale blows: 0 up to a fresh wind (0.5), 1 in a storm.
    private static func gale(_ wind: MeadowWind) -> CGFloat {
        min(max((wind.strength - 0.5) * 2, 0), 1)
    }

    private func launch(_ leaf: inout Leaf, at point: CGPoint, wind: MeadowWind) {
        leaf.state = .falling
        leaf.frames = art[tintOdds.randomElement(using: &random)!]
        leaf.position = point
        let gale = Self.gale(wind)
        leaf.drift = -wind.lean(at: point.x) * Tuning.carry * (1 + Tuning.gale.carry * gale) * 0.5
        leaf.fall = .random(in: Tuning.fall, using: &random) * (1 - Tuning.gale.hold * gale)
        leaf.flutter = .random(in: Tuning.flutter, using: &random)
        leaf.flutterRate = 2 * .pi / .random(in: Tuning.flutterPeriod, using: &random)
        leaf.phase = .random(in: 0..<(2 * .pi), using: &random)
        leaf.tumble = .random(in: 0..<CGFloat(LeafArt.cycle.count), using: &random)
        leaf.tumbleRate = .random(in: Tuning.tumble, using: &random) * (Bool.random(using: &random) ? 1 : -1)
        // Anywhere on the lawn, more often nearer its back.
        leaf.landing = max(lawnTop - pixel, 0) * sqrt(.random(in: 0..<1, using: &random))
        leaf.frame = -1
        // Among the tufts as if it stood where it lands: lower on screen is nearer.
        leaf.node.zPosition = zBase + 0.5 * (1 - leaf.landing / size.height) + 0.001
        leaf.node.alpha = 1
        leaf.node.isHidden = false
        leaf.node.position = point
        draw(&leaf)
    }

    private func fall(_ leaf: inout Leaf, dt: CGFloat, wind: MeadowWind, push mouse: CGPoint?) {
        let lean = wind.lean(at: leaf.position.x)
        let target = -lean * Tuning.carry * (1 + Tuning.gale.carry * Self.gale(wind))
        leaf.drift += (target - leaf.drift) * min(dt * Tuning.catchUp, 1)
        if let mouse {
            let away = repulsion(from: mouse, at: leaf.position, radius: Tuning.mouseRadius,
                                 strength: Tuning.mousePush)
            leaf.drift += away.dx * dt
            leaf.position.y += max(away.dy, 0) * dt * 0.3
        }
        leaf.phase += leaf.flutterRate * dt
        // Swinging side to side, it sinks fastest through the middle of each swing.
        let swing = sin(leaf.phase)
        leaf.position.x += (leaf.drift + swing * leaf.flutter) * dt
        leaf.position.y -= leaf.fall * (0.55 + 0.9 * (1 - abs(swing))) * dt
        leaf.tumble += leaf.tumbleRate * (1 + abs(lean) * Tuning.tumbleWind) * dt

        let margin = 4 * pixel
        if leaf.position.x < -margin || leaf.position.x > size.width + margin {
            leaf.state = .waiting
            leaf.node.isHidden = true
            return
        }
        if leaf.position.y <= leaf.landing {
            leaf.position.y = leaf.landing
            leaf.state = .resting
            leaf.clock = .random(in: Tuning.rest, using: &random)
            // It settles flat, face up or down.
            leaf.tumble = Bool.random(using: &random) ? 0 : CGFloat(LeafArt.cycle.firstIndex(of: 3)!)
        }
        draw(&leaf)
    }

    private func draw(_ leaf: inout Leaf) {
        let last = leaf.node.position
        if abs(leaf.position.x - last.x) >= 0.5 || abs(leaf.position.y - last.y) >= 0.5 {
            leaf.node.position = leaf.position
        }
        let count = CGFloat(LeafArt.cycle.count)
        let step = Int(floor(leaf.tumble.truncatingRemainder(dividingBy: count) + count)) % LeafArt.cycle.count
        let frame = LeafArt.cycle[step]
        if frame != leaf.frame {
            leaf.frame = frame
            leaf.node.texture = leaf.frames[frame]
        }
    }
}

// MARK: - Art

/// The leaves in pixel art, at one texel per art pixel: two shapes, each in
/// four tumbling frames (flat, turning, edge-on, its back), in a few greens
/// and a couple of autumn colours, all packed in one atlas.
private struct LeafArt {
    /// One leaf colour, from its lit side to its shade.
    private struct Tint {
        let light: Pixel, base: Pixel, dark: Pixel
        /// How many of every twenty leaves fall in it.
        let odds: Int
    }

    private static let tints = [
        Tint(light: Pixel(0xB6E46C), base: Pixel(0x7ACA46), dark: Pixel(0x3C9434), odds: 6),
        Tint(light: Pixel(0x9AD64C), base: Pixel(0x63BC3E), dark: Pixel(0x2A7430), odds: 5),
        Tint(light: Pixel(0xD8E87A), base: Pixel(0xB0CC48), dark: Pixel(0x6E8A30), odds: 4),
        Tint(light: Pixel(0xF8E480), base: Pixel(0xE4BC3C), dark: Pixel(0x9A7A2A), odds: 3),
        Tint(light: Pixel(0xF8B860), base: Pixel(0xE07E2E), dark: Pixel(0x9A4A22), odds: 2),
    ]

    /// Frames in a turn: flat, turning, edge-on, its back, and back again.
    static let cycle = [0, 1, 2, 3, 2, 1]

    /// Shapes, top row first: L, B, D are the leaf's light, base and shade.
    private static let shapes: [[[String]]] = [
        // A pointed leaf on its stalk, lying on a diagonal; its back is paler.
        [
            [".....LL", "...LLBB", "..LBBBD", ".LBBBD.", ".BBDD..", "D......"],
            ["......L", "....LB.", "...LBD.", "..LBD..", ".BD....", "D......"],
            ["......D", ".....B.", "....B..", "...B...", "..D....", ".D....."],
            [".....BB", "...BBLL", "..BLLLB", ".BLLLB.", ".BLBB..", "D......"],
        ],
        // A small rounded leaf.
        [
            [".LLB.", "LLBBB", "LBBBD", ".BBD.", "..D.."],
            ["..LB.", ".LBB.", ".LBD.", "..BD.", "..D.."],
            [".....", ".....", "LBBBD", "..D..", "....."],
            [".BBL.", "BBLLL", "BLLLB", ".LLB.", "..D.."],
        ],
    ]

    /// `frames[variant][frame]`, a variant being a shape in a tint.
    let frames: [[SKTexture]]
    /// Variants, each repeated by its tint's odds.
    let odds: [Int]

    init() {
        var images: [String: CGImage] = [:]
        var variants: [(shape: Int, tint: Int)] = []
        for shape in Self.shapes.indices {
            for tint in Self.tints.indices {
                let v = variants.count
                variants.append((shape, tint))
                for (f, rows) in Self.shapes[shape].enumerated() {
                    images["leaf\(v)-\(f)"] = Self.draw(rows, tint: Self.tints[tint]).image()
                }
            }
        }
        let packed = Bitmap.atlas(images, filtering: .nearest)
        frames = variants.indices.map { v in (0..<4).map { packed["leaf\(v)-\($0)"]! } }
        odds = variants.indices.flatMap { v in Array(repeating: v, count: Self.tints[variants[v].tint].odds) }
    }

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
