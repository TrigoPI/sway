import AppKit
import SpriteKit

/// The Meadow theme's birds: now and then a flock crosses the sky far off,
/// above the trees, in a V or a loose band, flapping and gliding. How often
/// one comes follows `welcome`, which the theme sets from the light and the
/// weather: by day and in fair weather, none at night, in rain, snow, fog
/// or a storm. In a strong wind they fly the way it blows, and faster.
///
/// A bird flaps by swapping pixel-art frames, drawn once and packed in one
/// atlas, so every bird draws in one pass; it glides off the art grid, so
/// it moves smoothly at the idle frame rate. Birds never ask for the full
/// rate. Between flocks nothing is updated.
final class MeadowBirds {
    enum Tuning {
        static let seed: UInt64 = 0xB1_4D5
        /// Sprites in the pool: the largest flock.
        static let pool = 11
        static let flockSize = 3...11
        /// Seconds between two flocks when they are most welcome.
        static let interval: ClosedRange<CGFloat> = 35...110
        /// Where a flock flies, in unit height: above the crowns.
        static let altitude: ClosedRange<CGFloat> = 0.66...0.9
        /// How fast, in points per second, and how much a strong wind adds.
        static let speed: ClosedRange<CGFloat> = 38...62
        static let windSpeed: CGFloat = 70
        /// Wing beats per second, and the share of beats spent gliding.
        static let beat: ClosedRange<CGFloat> = 4...6
        static let glide: CGFloat = 0.35
        /// Spacing in a flock, in points.
        static let spacing: CGFloat = 26
    }

    private struct Bird {
        let node: SKSpriteNode
        var frames: [SKTexture] = []
        /// Its place in the flock, from the flock's leader, in points.
        var offset: CGPoint = .zero
        var beat: CGFloat = 0
        var beatRate: CGFloat = 0
        var gliding = false
        var bob: CGFloat = 0
        var frame = -1
    }

    private let layer = SKNode()
    private var art: [[SKTexture]] = []
    private var birds: [Bird] = []
    private var flying = 0
    private var leader: CGPoint = .zero
    private var velocity: CGFloat = 0
    private var time: CGFloat = 0
    private var size: CGSize = .zero
    private var pixel: CGFloat = 4
    private var due: CGFloat = 0
    private var random = SeededRandom(seed: Tuning.seed ^ MeadowEvent.seed)
    /// How welcome birds are, 0 (none come) to 1: the longer the wait between
    /// flocks, the lower it is. A flock in the air finishes its crossing.
    var welcome: CGFloat = 0

    func build(in parent: SKNode, size: CGSize, pixel: CGFloat, zPosition: CGFloat) {
        self.size = size
        self.pixel = pixel
        layer.zPosition = zPosition
        parent.addChild(layer)
        art = BirdArt.frames()
        for _ in 0..<Tuning.pool {
            let node = SKSpriteNode(texture: art[0][0])
            node.setScale(pixel)
            node.isHidden = true
            layer.addChild(node)
            birds.append(Bird(node: node))
        }
        flying = 0
        due = .random(in: 8...25, using: &random)
    }

    /// Multiplies every bird by `color`, for the time of day.
    func tint(_ color: NSColor) {
        for bird in birds {
            bird.node.color = color
            bird.node.colorBlendFactor = 1
        }
    }

    /// Sends a flock across now, welcome or not.
    func sendFlock(wind: MeadowWind) {
        guard flying == 0 else { return }
        launch(wind: wind)
    }

    /// - Returns: false: birds only glide, so they never need the full frame rate.
    func update(dt: CGFloat, wind: MeadowWind) -> Bool {
        if flying == 0 {
            guard welcome > 0.02 else { return false }
            due -= dt * welcome
            if due <= 0 {
                due = .random(in: Tuning.interval, using: &random)
                launch(wind: wind)
            }
            return false
        }
        time += dt
        // A strong wind carries them along; a headwind would only slow them.
        let gale = max(wind.strength - 0.4, 0) / 0.6 * Tuning.windSpeed
        leader.x += (velocity + (velocity > 0 ? gale : -gale)) * dt
        let margin = 12 * pixel + Tuning.spacing * CGFloat(Tuning.pool)
        if (velocity > 0 && leader.x > size.width + margin) || (velocity < 0 && leader.x < -margin) {
            for index in 0..<flying { birds[index].node.isHidden = true }
            flying = 0
            return false
        }
        for index in 0..<flying {
            var bird = birds[index]
            bird.beat += bird.beatRate * dt
            // Each beat, a bird may glide for a while with its wings out.
            if bird.beat >= CGFloat(BirdArt.cycle.count) {
                bird.beat -= CGFloat(BirdArt.cycle.count)
                bird.gliding = CGFloat.random(in: 0..<1, using: &random) < Tuning.glide
            }
            let step = Int(bird.beat) % BirdArt.cycle.count
            let frame = bird.gliding ? BirdArt.gliding : BirdArt.cycle[step]
            if frame != bird.frame {
                bird.frame = frame
                bird.node.texture = bird.frames[frame]
            }
            let y = leader.y + bird.offset.y + 3 * sin(time * 1.3 + bird.bob)
            let position = CGPoint(x: leader.x + bird.offset.x, y: y)
            let last = bird.node.position
            if abs(position.x - last.x) >= 0.5 || abs(position.y - last.y) >= 0.5 {
                bird.node.position = position
            }
            birds[index] = bird
        }
        return false
    }

    private func launch(wind: MeadowWind) {
        // Downwind in a strong wind, else either way.
        let rightward = wind.strength > 0.55 ? wind.direction > 0 : Bool.random(using: &random)
        let direction: CGFloat = rightward ? 1 : -1
        velocity = direction * .random(in: Tuning.speed, using: &random)
        flying = Int.random(in: Tuning.flockSize, using: &random)
        let vee = flying >= 5 && Double.random(in: 0..<1, using: &random) < 0.6
        let altitude = CGFloat.random(in: Tuning.altitude, using: &random) * size.height
        leader = CGPoint(x: rightward ? -12 * pixel : size.width + 12 * pixel, y: altitude)
        time = 0
        // A flock's birds are all of one kind.
        let kind = Int.random(in: 0..<art.count, using: &random)
        for index in 0..<flying {
            var bird = birds[index]
            let rank = CGFloat((index + 1) / 2), side: CGFloat = index % 2 == 0 ? 1 : -1
            if vee {
                // Behind the leader, two lines spreading back.
                bird.offset = CGPoint(x: -direction * rank * Tuning.spacing,
                                      y: side * rank * Tuning.spacing * 0.55)
            } else {
                bird.offset = CGPoint(x: -direction * CGFloat.random(in: 0...(Tuning.spacing * 4), using: &random),
                                      y: .random(in: -Tuning.spacing...Tuning.spacing, using: &random))
            }
            bird.offset.x += .random(in: -4...4, using: &random)
            bird.frames = art[kind]
            bird.beat = .random(in: 0..<CGFloat(BirdArt.cycle.count), using: &random)
            bird.beatRate = .random(in: Tuning.beat, using: &random)
            bird.gliding = false
            bird.bob = .random(in: 0..<(2 * .pi), using: &random)
            bird.frame = -1
            bird.node.xScale = direction * pixel
            bird.node.position = CGPoint(x: leader.x + bird.offset.x, y: leader.y + bird.offset.y)
            bird.node.isHidden = false
            birds[index] = bird
        }
    }
}

// MARK: - Art

/// Birds far off, in pixel art at one texel per art pixel: dark shapes
/// against the sky, wings up, out and down, in two sizes.
private enum BirdArt {
    /// Frames in a wing beat: up, out, down, out.
    static let cycle = [0, 1, 2, 1]
    /// The frame a gliding bird holds.
    static let gliding = 1

    private static let body = Pixel(0x2C3440)
    private static let wing = Pixel(0x4A5462)

    /// Shapes, top row first, facing right: B the body, W the wings.
    private static let shapes: [[[String]]] = [
        // A small one, far away.
        [
            ["W...W", ".W.W.", "..B..", "....."],
            [".....", "WWBWW", "..B..", "....."],
            [".....", "..B..", ".WBW.", "W...W"],
        ],
        // A larger one, its head forward.
        [
            ["W.....W.", ".W...W..", "..WBBBB.", "...BB...", "........"],
            ["........", "........", "WWWBBBBW", "...BB...", "........"],
            ["........", "........", "..BBBBB.", ".W.BB.W.", "W.....W."],
        ],
    ]

    /// `frames[kind][frame]`, packed in one atlas.
    static func frames() -> [[SKTexture]] {
        var images: [String: CGImage] = [:]
        for (k, kind) in shapes.enumerated() {
            for (f, rows) in kind.enumerated() { images["bird\(k)-\(f)"] = draw(rows).image() }
        }
        let packed = Bitmap.atlas(images, filtering: .nearest)
        return shapes.indices.map { k in shapes[k].indices.map { packed["bird\(k)-\($0)"]! } }
    }

    private static func draw(_ rows: [String]) -> PixelCanvas {
        let height = rows.count, width = rows[0].count
        var canvas = PixelCanvas(width: width, height: height)
        for (row, line) in rows.enumerated() {
            for (x, letter) in line.enumerated() {
                switch letter {
                case "B": canvas.set(x, height - 1 - row, body)
                case "W": canvas.set(x, height - 1 - row, wing)
                default: break
                }
            }
        }
        return canvas
    }
}
