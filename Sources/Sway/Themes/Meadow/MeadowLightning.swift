import SpriteKit
import simd

/// A thunderstorm's lightning over the Meadow. Now and then a flash: one to
/// three bright flickers in about half a second, lighting the sky and the
/// clouds from behind and lifting the whole scene; some show a bolt from
/// the clouds down behind the trees. Between them, dim distant flashes
/// light only the clouds.
///
/// It owns `u_flash`, which the backdrop's shader and the veil read, and
/// `u_bolt`, the bolts drawn once at build in pixel art (a few variants side
/// by side, one picked per flash), which the backdrop draws on its grid
/// between the clouds and the trees. Between flashes nothing is written:
/// `update` only compares the time, and asks for the full frame rate only
/// while a flash lasts.
final class MeadowLightning {
    enum Tuning {
        static let seed: UInt64 = 0xB017_7EE5
        /// Seconds between two strong flashes, in the lightest storm and the heaviest.
        static let interval: (light: ClosedRange<Double>, heavy: ClosedRange<Double>) = (15...25, 6...13)
        /// Share of strong flashes that show a bolt.
        static let boltOdds = 0.65
        /// Odds of a dim, distant flash between two strong ones, and how bright it is.
        static let distantOdds = 0.6
        static let distantStrength: Float = 0.35
        /// Bolts drawn at build, and how wide each is, in art pixels.
        static let variants = 4
        static let boltWidth = 48
        /// Where a bolt starts and ends, in unit height: at the top of the
        /// sky, out of the clouds' ceiling, and below the crowns' tops, which
        /// hide its foot.
        static let boltTop = 1.0
        static let boltFoot = 0.34
        /// A flash's brightness comes in steps of this, so it reads as pixel art.
        static let brightnessStep: Float = 1.0 / 6
    }

    /// A flicker: when it starts (scene seconds), how long it lasts, how bright.
    private struct Flicker {
        var start: Double, length: Double, strength: Float
    }

    /// x lights the sky and clouds from behind, y lifts the scene, z is the
    /// column the light comes from, w the bolt's variant plus one while it
    /// shows (0: none).
    let flashUniform = SKUniform(name: "u_flash", vectorFloat4: .zero)
    private(set) var boltUniform = SKUniform(name: "u_bolt", texture: nil)

    /// How much of a thunderstorm it is, 0 (none, no flashes) to 1.
    var intensity: Float = 0 {
        didSet {
            if (intensity > Self.threshold) != (oldValue > Self.threshold) { nextFlash = nil }
        }
    }
    private static let threshold: Float = 0.15

    private var random = SeededRandom(seed: Tuning.seed)
    private var columns = 1
    /// Scene time of the next flash; nil to pick one.
    private var nextFlash: Double?
    private var flickers: [Flicker] = []
    /// The column the flash lights from, and its bolt (a variant), if it shows one.
    private var column: Float = 0
    private var bolt: Int?

    /// Draws the bolts, on a grid `rows` tall.
    func build(columns: Int, rows: Int) {
        self.columns = max(columns, 1)
        var canvas = PixelCanvas(width: Tuning.boltWidth * Tuning.variants, height: rows)
        var draw = SeededRandom(seed: Tuning.seed ^ 0xB0)
        for variant in 0..<Tuning.variants {
            Self.drawBolt(&canvas, left: variant * Tuning.boltWidth, rows: rows, using: &draw)
        }
        boltUniform = SKUniform(name: "u_bolt", texture: canvas.texture())
        flickers = []
        nextFlash = nil
        flashUniform.vectorFloat4Value = .zero
    }

    /// Advances to `time` (scene seconds); returns whether a flash is on,
    /// which needs the full frame rate.
    func update(time: Double) -> Bool {
        if flickers.isEmpty {
            guard intensity > Self.threshold else { return false }
            guard let next = nextFlash else {
                nextFlash = time + wait()
                return false
            }
            guard time >= next else { return false }
            let distant = Double.random(in: 0..<1, using: &random) < Self.distantShare
            strike(at: time, bolt: !distant && Double.random(in: 0..<1, using: &random) < Tuning.boltOdds,
                   distant: distant)
        }
        let flash = brightness(at: time)
        guard let last = flickers.last, time < last.start + last.length else {
            flickers = []
            nextFlash = time + wait()
            write(.zero)
            return false
        }
        write(flash)
        return true
    }

    /// Starts a flash at `time`: a strong one, with a bolt or not, or a dim
    /// distant one.
    func strike(at time: Double, bolt showsBolt: Bool, distant: Bool = false) {
        let count = distant ? 1 : Int.random(in: 1...3, using: &random)
        var start = time
        flickers = (0..<count).map { index in
            let length = Double.random(in: 0.06...0.14, using: &random) * (index == 0 ? 1.4 : 1)
            let strength = (distant ? Tuning.distantStrength : 1) * (index == 0 ? 1 : .random(in: 0.55...0.9, using: &random))
            let flicker = Flicker(start: start, length: length, strength: strength)
            start += length + .random(in: 0.04...0.16, using: &random)
            return flicker
        }
        column = Float.random(in: 0.1...0.9, using: &random) * Float(columns)
        bolt = showsBolt ? Int.random(in: 0..<Tuning.variants, using: &random) : nil
    }

    /// Share of flashes that are distant ones: as many as the odds give one
    /// between two strong ones.
    private static let distantShare = Tuning.distantOdds / (1 + Tuning.distantOdds)

    private func wait() -> Double {
        let heavy = Double(min(max((intensity - 0.2) / 0.8, 0), 1))
        let low = Tuning.interval.light.lowerBound + (Tuning.interval.heavy.lowerBound - Tuning.interval.light.lowerBound) * heavy
        let high = Tuning.interval.light.upperBound + (Tuning.interval.heavy.upperBound - Tuning.interval.light.upperBound) * heavy
        // Strong flashes come every `low...high`; distant ones fill in between.
        return Double.random(in: low...high, using: &random) / (1 + Tuning.distantOdds)
    }

    /// The flash now: each flicker at full strength for its first part,
    /// then dying away, in steps.
    private func brightness(at time: Double) -> SIMD4<Float> {
        var light: Float = 0
        for flicker in flickers {
            let t = (time - flicker.start) / flicker.length
            guard t >= 0, t < 1 else { continue }
            let fade = t < 0.35 ? 1 : Float(1 - (t - 0.35) / 0.65)
            light = max(light, flicker.strength * (0.25 + 0.75 * fade))
        }
        light = (light / Tuning.brightnessStep).rounded(.up) * Tuning.brightnessStep
        let distant = (flickers.first?.strength ?? 0) <= Tuning.distantStrength
        let showsBolt = bolt != nil && light >= 0.5
        return SIMD4(light, distant ? 0 : light, column, showsBolt ? Float(bolt! + 1) : 0)
    }

    private func write(_ value: SIMD4<Float>) {
        if flashUniform.vectorFloat4Value != value { flashUniform.vectorFloat4Value = value }
    }

    // MARK: - Art

    /// One bolt in a column of the canvas: a jagged path down from the
    /// clouds in short zigzags, a forked branch or two; its core in red 255,
    /// branches 170, the glow beside them 85.
    private static func drawBolt(_ canvas: inout PixelCanvas, left: Int, rows: Int,
                                 using random: inout SeededRandom) {
        let width = Tuning.boltWidth
        let top = Int(Double(rows) * Tuning.boltTop), foot = Int(Double(rows) * Tuning.boltFoot)
        func put(_ x: Int, _ y: Int, _ tone: UInt8) {
            guard x >= 1, x < width - 1 else { return }
            let column = left + x
            if !canvas.isClear(column, y), tone <= 85 { return }
            var pixel = Pixel(0)
            pixel.r = tone
            canvas.set(column, y, pixel)
        }
        func glow(_ x: Int, _ y: Int) {
            for dx in [-1, 1] where canvas.isClear(left + x + dx, y) { put(x + dx, y, 85) }
        }

        /// A path from (x, y) down `length` rows, zigzagging; returns the points.
        func path(from x: Int, _ y: Int, length: Int, lean: Int) -> [(Int, Int)] {
            var points: [(Int, Int)] = []
            var x = x, y = y
            var direction = Bool.random(using: &random) ? 1 : -1
            while y > foot, points.count < length {
                // A run of a few rows on a slope, then a sharp turn.
                let run = Int.random(in: 3...9, using: &random)
                let slope = Int.random(in: 0...2, using: &random)
                for _ in 0..<run where y > foot && points.count < length {
                    points.append((x, y))
                    y -= 1
                    // Move across at most one pixel a row, so the line stays joined.
                    if slope > 0, Int.random(in: 0..<2, using: &random) < slope { x += direction }
                }
                // A kink: a short sideways jog.
                let jog = Int.random(in: 1...3, using: &random)
                for _ in 0..<jog { x += direction; points.append((x, y)) }
                direction = Int.random(in: 0..<4, using: &random) == 0 ? direction : -direction
                if lean != 0, Int.random(in: 0..<3, using: &random) == 0 { direction = lean }
                // Kept inside its column.
                if x < 6 { direction = 1 } else if x > width - 7 { direction = -1 }
            }
            return points
        }

        let main = path(from: width / 2 + Int.random(in: -4...4, using: &random), top, length: .max, lean: 0)
        for (x, y) in main { put(x, y, 255) }
        for (x, y) in main { glow(x, y) }
        // A branch or two, leaving the main path partway down and leaning out.
        for _ in 0..<Int.random(in: 1...2, using: &random) {
            guard main.count > 20 else { break }
            let from = main[Int.random(in: main.count / 6...main.count / 2, using: &random)]
            let lean = from.0 < width / 2 ? -1 : 1
            let branch = path(from: from.0 + lean, from.1 - 1, length: Int.random(in: 10...28, using: &random),
                              lean: lean)
            for (x, y) in branch { put(x, y, 170) }
        }
    }
}
