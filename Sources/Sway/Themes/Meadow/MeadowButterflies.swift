import AppKit
import SpriteKit

/// The Meadow theme's butterflies: on fine days one comes in from a side
/// now and then, wanders over the lawn in loops and bobs, flapping, and
/// after a while flies off the screen. How many come follows `welcome`,
/// which the theme sets from the light and the weather: none at night, in
/// rain, snow, fog or a strong wind, fewer under cloud. A gust carries them
/// a little.
///
/// A butterfly flaps by swapping pixel-art frames (open, half, closed),
/// drawn once and packed in one atlas, so they draw in one pass; it glides
/// off the art grid, so it moves smoothly at the idle frame rate. They
/// never ask for the full rate; with none out, nothing is updated.
final class MeadowButterflies {
    enum Tuning {
        static let seed: UInt64 = 0xB077_E5
        /// Sprites in the pool: the most out at once.
        static let pool = 4
        /// Seconds between two arrivals when they are most welcome.
        static let interval: ClosedRange<CGFloat> = 10...40
        /// Seconds one stays before leaving.
        static let stay: ClosedRange<CGFloat> = 25...60
        /// Where they wander, in unit height: over the lawn and a little
        /// above it.
        static let band: ClosedRange<CGFloat> = 0.09...0.3
        /// How fast, in points per second.
        static let speed: ClosedRange<CGFloat> = 24...38
        /// How fast the heading wanders, in radians per second.
        static let turn: CGFloat = 2.2
        /// Wing beats per second.
        static let beat: ClosedRange<CGFloat> = 6...9
        /// Sideways drift per radian of the wind's lean, in points per second.
        static let carry: CGFloat = 60
    }

    private struct Butterfly {
        let node: SKSpriteNode
        var out = false
        var leaving = false
        var frames: [SKTexture] = []
        var position: CGPoint = .zero
        var heading: CGFloat = 0
        var speed: CGFloat = 0
        var turning: CGFloat = 0
        var beat: CGFloat = 0
        var beatRate: CGFloat = 0
        var bob: CGFloat = 0
        var clock: CGFloat = 0
        var frame = -1
    }

    private let layer = SKNode()
    private var art: [[SKTexture]] = []
    private var butterflies: [Butterfly] = []
    private var size: CGSize = .zero
    private var pixel: CGFloat = 4
    private var due: CGFloat = 0
    private var random = SeededRandom(seed: Tuning.seed ^ MeadowEvent.seed)
    /// How welcome butterflies are, 0 (none come, those out leave) to 1.
    var welcome: CGFloat = 0

    func build(in parent: SKNode, size: CGSize, pixel: CGFloat, zPosition: CGFloat) {
        self.size = size
        self.pixel = pixel
        layer.zPosition = zPosition
        parent.addChild(layer)
        art = ButterflyArt.frames()
        for _ in 0..<Tuning.pool {
            let node = SKSpriteNode(texture: art[0][0])
            node.setScale(pixel)
            node.isHidden = true
            layer.addChild(node)
            butterflies.append(Butterfly(node: node))
        }
        due = .random(in: 3...15, using: &random)
    }

    /// Multiplies every butterfly by `color`, for the time of day.
    func tint(_ color: NSColor) {
        for butterfly in butterflies {
            butterfly.node.color = color
            butterfly.node.colorBlendFactor = 1
        }
    }

    /// Sends a butterfly in now, welcome or not.
    func arrive() {
        guard let index = butterflies.firstIndex(where: { !$0.out }) else { return }
        launch(&butterflies[index])
    }

    /// - Returns: false: butterflies only wander, so they never need the full frame rate.
    func update(dt: CGFloat, wind: MeadowWind) -> Bool {
        if welcome > 0.02 {
            due -= dt * welcome
            if due <= 0 {
                due = .random(in: Tuning.interval, using: &random)
                arrive()
            }
        }
        for index in butterflies.indices where butterflies[index].out {
            fly(&butterflies[index], dt: dt, wind: wind)
        }
        return false
    }

    private func launch(_ butterfly: inout Butterfly) {
        let fromLeft = Bool.random(using: &random)
        let band = Tuning.band
        butterfly.position = CGPoint(x: fromLeft ? -4 * pixel : size.width + 4 * pixel,
                                     y: .random(in: band, using: &random) * size.height)
        butterfly.heading = fromLeft ? .random(in: -0.4...0.4, using: &random)
                                     : .pi + .random(in: -0.4...0.4, using: &random)
        butterfly.speed = .random(in: Tuning.speed, using: &random)
        butterfly.turning = 0
        butterfly.frames = art[Int.random(in: 0..<art.count, using: &random)]
        butterfly.beat = .random(in: 0..<CGFloat(ButterflyArt.cycle.count), using: &random)
        butterfly.beatRate = .random(in: Tuning.beat, using: &random)
        butterfly.bob = .random(in: 0..<(2 * .pi), using: &random)
        butterfly.clock = .random(in: Tuning.stay, using: &random)
        butterfly.leaving = false
        butterfly.frame = -1
        butterfly.out = true
        butterfly.node.position = butterfly.position
        butterfly.node.isHidden = false
    }

    private func fly(_ butterfly: inout Butterfly, dt: CGFloat, wind: MeadowWind) {
        butterfly.clock -= dt
        if butterfly.clock <= 0 || welcome <= 0.02 { butterfly.leaving = true }
        // The heading wanders in loops; the band's edges turn it back, and
        // one leaving heads for the nearer side.
        butterfly.turning += .random(in: -1...1, using: &random) * Tuning.turn * dt * 3
        butterfly.turning = min(max(butterfly.turning, -Tuning.turn), Tuning.turn)
        butterfly.heading += butterfly.turning * dt
        let low = Tuning.band.lowerBound * size.height, high = Tuning.band.upperBound * size.height
        var aim: CGFloat?
        if butterfly.leaving {
            aim = butterfly.position.x < size.width / 2 ? .pi : 0
        } else if butterfly.position.y > high {
            aim = -.pi / 2
        } else if butterfly.position.y < low {
            aim = .pi / 2
        } else if butterfly.position.x < 0 {
            aim = 0
        } else if butterfly.position.x > size.width {
            aim = .pi
        }
        if let aim {
            let off = atan2(sin(aim - butterfly.heading), cos(aim - butterfly.heading))
            butterfly.heading += off * min(dt * 1.5, 1)
        }
        butterfly.beat += butterfly.beatRate * dt
        let step = Int(butterfly.beat) % ButterflyArt.cycle.count
        // A beat lifts it; between beats it sinks a little: the bob.
        let lift = sin(butterfly.beat * 2 * .pi / CGFloat(ButterflyArt.cycle.count) + butterfly.bob) * 14
        butterfly.position.x += (cos(butterfly.heading) * butterfly.speed - wind.lean(at: butterfly.position.x) * Tuning.carry) * dt
        butterfly.position.y += (sin(butterfly.heading) * butterfly.speed * 0.6 + lift) * dt

        let margin = 6 * pixel
        if butterfly.leaving, butterfly.position.x < -margin || butterfly.position.x > size.width + margin {
            butterfly.out = false
            butterfly.node.isHidden = true
            return
        }
        let frame = ButterflyArt.cycle[step]
        if frame != butterfly.frame {
            butterfly.frame = frame
            butterfly.node.texture = butterfly.frames[frame]
        }
        let last = butterfly.node.position
        if abs(butterfly.position.x - last.x) >= 0.5 || abs(butterfly.position.y - last.y) >= 0.5 {
            butterfly.node.position = butterfly.position
        }
    }
}

// MARK: - Art

/// Butterflies in pixel art at one texel per art pixel, seen from above:
/// wings open, half closed and closed, in a few colours.
private enum ButterflyArt {
    /// Frames in a wing beat: open, half, closed, half.
    static let cycle = [0, 1, 2, 1]

    private struct Wings {
        let wing: Pixel, edge: Pixel
    }

    private static let body = Pixel(0x2A2028)
    private static let kinds = [
        // A cabbage white, a brimstone, an orange tip, a blue.
        Wings(wing: Pixel(0xF4F4EA), edge: Pixel(0x5A5A58)),
        Wings(wing: Pixel(0xF6E25A), edge: Pixel(0xC8A830)),
        Wings(wing: Pixel(0xF8F2E2), edge: Pixel(0xF08A2A)),
        Wings(wing: Pixel(0x7AB8F4), edge: Pixel(0x3A68B8)),
    ]

    /// Shapes, top row first: W a wing, E its edge, B the body.
    private static let shapes: [[String]] = [
        ["EW.WE", "WWBWW", ".WBW.", ".W.W."],
        [".....", ".EBE.", ".WBW.", "..B.."],
        [".....", "..E..", "..B..", "..B.."],
    ]

    /// `frames[kind][frame]`, packed in one atlas.
    static func frames() -> [[SKTexture]] {
        var images: [String: CGImage] = [:]
        for (k, kind) in kinds.enumerated() {
            for (f, rows) in shapes.enumerated() { images["fly\(k)-\(f)"] = draw(rows, kind).image() }
        }
        let packed = Bitmap.atlas(images, filtering: .nearest)
        return kinds.indices.map { k in shapes.indices.map { packed["fly\(k)-\($0)"]! } }
    }

    private static func draw(_ rows: [String], _ wings: Wings) -> PixelCanvas {
        let height = rows.count, width = rows[0].count
        var canvas = PixelCanvas(width: width, height: height)
        for (row, line) in rows.enumerated() {
            for (x, letter) in line.enumerated() {
                let color: Pixel?
                switch letter {
                case "W": color = wings.wing
                case "E": color = wings.edge
                case "B": color = body
                default: color = nil
                }
                if let color { canvas.set(x, height - 1 - row, color) }
            }
        }
        return canvas
    }
}
