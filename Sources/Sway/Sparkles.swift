import AppKit
import SpriteKit

/// The Space theme's bright stars: crosses of light in a few colours, each
/// resting at its own size and flaring now and then. A flare only swaps the
/// sprite's texture, a step at a time, so most frames write nothing.
///
/// Each star has its own short list of spots, from a seed; it takes the first
/// one no icon covers, so when icons move only the stars they reach move.
final class StarSparkles {
    enum Tuning {
        static let seed: UInt64 = 0x57A_25
        /// Stars per million square points.
        static let density: CGFloat = 17
        /// Spots tried per star before it gives up and hides.
        static let spots = 8
        /// How far from an icon area a star stays, in points.
        static let margin: CGFloat = 24
        /// Seconds between two flares of one star.
        static let flareGap: ClosedRange<CGFloat> = 3...11
        /// How long a flare lasts, in seconds.
        static let flareLength: CGFloat = 0.9
    }

    private struct Star {
        let node: SKSpriteNode
        let tint: Int
        let rest: Int
        let peak: Int
        let spots: [CGPoint]
        var level: Int
        /// When the next flare starts; nil until the first frame gives a time.
        var nextFlare: CGFloat?
    }

    private let layer = SKNode()
    private var art: SpaceArt!
    private var stars: [Star] = []
    private var pixel: CGFloat = 4

    func build(in parent: SKNode, size: CGSize, art: SpaceArt, pixel: CGFloat, zPosition: CGFloat) {
        self.art = art
        self.pixel = pixel
        layer.zPosition = zPosition
        parent.addChild(layer)
        var random = SeededRandom(seed: Tuning.seed)
        let count = max(Int(size.width * size.height / 1_000_000 * Tuning.density), 4)
        for _ in 0..<count {
            let tint = Int.random(in: 0..<art.tintCount, using: &random)
            // Most rest as a dot or a small cross; a few stay large.
            let rest = [0, 0, 1, 1, 1, 2].randomElement(using: &random)!
            let peak = min(rest + Int.random(in: 1...2, using: &random), SpaceArt.sparkleLevels - 1)
            let spots = (0..<Tuning.spots).map { _ in
                CGPoint(x: CGFloat.random(in: 0..<size.width, using: &random),
                        y: CGFloat.random(in: 0..<size.height, using: &random))
            }
            let node = SKSpriteNode(texture: art.sparkles[tint][rest])
            node.setScale(pixel)
            layer.addChild(node)
            stars.append(Star(node: node, tint: tint, rest: rest, peak: peak, spots: spots, level: rest))
        }
        layOut([])
    }

    /// Puts each star on its first spot clear of the icons, on the art grid.
    func layOut(_ obstacles: [CGRect]) {
        let areas = obstacles.map { $0.insetBy(dx: -Tuning.margin, dy: -Tuning.margin) }
        for star in stars {
            guard let spot = star.spots.first(where: { spot in !areas.contains { $0.contains(spot) } }) else {
                star.node.isHidden = true
                continue
            }
            star.node.isHidden = false
            star.node.position = CGPoint(x: (floor(spot.x / pixel) + 0.5) * pixel,
                                         y: (floor(spot.y / pixel) + 0.5) * pixel)
        }
    }

    /// Steps each flare along; never asks for the full frame rate.
    func update(time: CGFloat) {
        for index in stars.indices {
            var star = stars[index]
            guard let start = star.nextFlare else {
                stars[index].nextFlare = time + CGFloat.random(in: 0...Tuning.flareGap.upperBound)
                continue
            }
            let elapsed = time - start
            var level = star.rest
            if elapsed >= Tuning.flareLength {
                // Over, or missed while the desktop was hidden: the next one.
                star.nextFlare = time + CGFloat.random(in: Tuning.flareGap)
            } else if elapsed >= 0 {
                let rise = sin(elapsed / Tuning.flareLength * .pi)
                level = star.rest + Int((rise * CGFloat(star.peak - star.rest)).rounded())
            }
            if level != star.level {
                star.level = level
                star.node.texture = art.sparkles[star.tint][level]
            }
            stars[index] = star
        }
    }
}

/// Now and then a shooting star crosses the upper sky at 45°, its head
/// stepping along the art grid, and fades out.
final class ShootingStars {
    enum Tuning {
        /// Seconds between two shooting stars.
        static let gap: ClosedRange<CGFloat> = 7...16
        /// Speed along its path, in points per second.
        static let speed: CGFloat = 760
        /// How long one lasts, in seconds; it fades over the last third.
        static let life: CGFloat = 0.9
    }

    private let node = SKSpriteNode()
    private var size: CGSize = .zero
    private var pixel: CGFloat = 4
    private var start: CGPoint = .zero
    /// +1 heading down to the right, -1 down to the left.
    private var heading: CGFloat = 1
    private var launch: CGFloat?
    private var next: CGFloat?

    func build(in parent: SKNode, size: CGSize, art: SpaceArt, pixel: CGFloat, zPosition: CGFloat) {
        self.size = size
        self.pixel = pixel
        node.texture = art.shootingStar
        node.size = art.shootingStar.size()
        node.setScale(pixel)
        node.zPosition = zPosition
        node.isHidden = true
        parent.addChild(node)
    }

    /// - Returns: whether one is in flight, so it moves at the full frame rate.
    func update(time: CGFloat) -> Bool {
        guard let next else {
            self.next = time + CGFloat.random(in: Tuning.gap)
            return false
        }
        if launch == nil, time >= next {
            launch = time
            heading = Bool.random() ? 1 : -1
            start = CGPoint(x: CGFloat.random(in: size.width * 0.15...size.width * 0.85),
                            y: CGFloat.random(in: size.height * 0.55...size.height * 0.95))
            node.xScale = -heading * pixel
            node.isHidden = false
        }
        guard let launch else { return false }
        let age = time - launch
        guard age < Tuning.life else {
            self.launch = nil
            self.next = time + CGFloat.random(in: Tuning.gap)
            node.isHidden = true
            return false
        }
        // Equal steps on both axes, so the head moves along the grid's diagonal.
        let travelled = floor(age * Tuning.speed / sqrt(2) / pixel) * pixel
        node.position = CGPoint(x: (floor(start.x / pixel) + 0.5) * pixel + heading * travelled,
                                y: (floor(start.y / pixel) + 0.5) * pixel - travelled)
        node.alpha = min(1, (Tuning.life - age) / (Tuning.life / 3))
        return true
    }
}
