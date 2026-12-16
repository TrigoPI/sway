import AppKit
import SpriteKit

/// The Meadow theme's shooting stars: on a clear night, now and then a
/// streak darts down across the top of the sky and fades. How often follows
/// `welcome`, which the theme sets from the stars that are out and the
/// cloud: none by day or under cloud.
///
/// A streak is one sprite, its tail drawn once on the art grid on the
/// slope it flies along, added to the sky so it glows. It is the one thing
/// here that asks for the full frame rate, for the under a second it lasts,
/// since it crosses the sky too fast to look smooth at the idle rate.
final class MeadowShootingStars {
    enum Tuning {
        static let seed: UInt64 = 0x5_7A25
        /// Seconds between two when they are most welcome.
        static let interval: ClosedRange<CGFloat> = 25...90
        /// Where one starts, in unit height.
        static let start: ClosedRange<CGFloat> = 0.8...0.95
        /// Its speed in points per second, and how long it lasts in seconds.
        static let speed: ClosedRange<CGFloat> = 520...720
        static let life: ClosedRange<CGFloat> = 0.5...0.8
        /// Seconds it takes to light, and to fade at its end.
        static let rise: CGFloat = 0.08
        static let fade: CGFloat = 0.3
        /// Its tail's length in art pixels across; it drops one row every two.
        static let length = 20
    }

    private let node = SKSpriteNode()
    private var size: CGSize = .zero
    private var velocity: CGVector = .zero
    private var age: CGFloat = 0
    private var life: CGFloat = 0
    private var out = false
    private var due: CGFloat = 0
    private var random = SeededRandom(seed: Tuning.seed ^ MeadowEvent.seed)
    /// How welcome they are, 0 (none) to 1.
    var welcome: CGFloat = 0

    func build(in parent: SKNode, size: CGSize, pixel: CGFloat, zPosition: CGFloat) {
        self.size = size
        let canvas = Self.drawStreak()
        node.texture = canvas.texture()
        node.texture?.filteringMode = .nearest
        node.size = CGSize(width: CGFloat(canvas.width) * pixel, height: CGFloat(canvas.height) * pixel)
        // Anchored at its head, which leads.
        node.anchorPoint = CGPoint(x: 1 - 0.5 / CGFloat(canvas.width), y: 0.5 / CGFloat(canvas.height))
        node.blendMode = .add
        node.zPosition = zPosition
        node.isHidden = true
        parent.addChild(node)
        out = false
        due = .random(in: 5...20, using: &random)
    }

    /// Sends one across now, welcome or not.
    func shoot() {
        let rightward = Bool.random(using: &random)
        let speed = CGFloat.random(in: Tuning.speed, using: &random)
        // Along the tail's slope: one row down for two across.
        let across = speed * 2 / sqrt(5), down = speed / sqrt(5)
        velocity = CGVector(dx: rightward ? across : -across, dy: -down)
        life = .random(in: Tuning.life, using: &random)
        let travel = across * life
        let x = rightward ? CGFloat.random(in: 0...max(size.width - travel, 1), using: &random)
                          : CGFloat.random(in: min(travel, size.width)...size.width, using: &random)
        node.position = CGPoint(x: x, y: .random(in: Tuning.start, using: &random) * size.height)
        node.xScale = rightward ? 1 : -1
        node.alpha = 0
        node.isHidden = false
        age = 0
        out = true
    }

    /// - Returns: whether one is crossing, which needs the full frame rate.
    func update(dt: CGFloat) -> Bool {
        guard out else {
            guard welcome > 0.02 else { return false }
            due -= dt * welcome
            if due <= 0 {
                due = .random(in: Tuning.interval, using: &random)
                shoot()
            }
            return out
        }
        age += dt
        if age >= life {
            out = false
            node.isHidden = true
            return false
        }
        node.position.x += velocity.dx * dt
        node.position.y += velocity.dy * dt
        node.alpha = min(age / Tuning.rise, 1) * min((life - age) / Tuning.fade, 1)
        return true
    }

    /// The streak heading down to the right, its head at the bottom right:
    /// white, then a pale blue tail growing dimmer (it is added to the sky,
    /// so dim reads as faint).
    private static func drawStreak() -> PixelCanvas {
        let length = Tuning.length
        var canvas = PixelCanvas(width: length + 1, height: length / 2 + 2)
        let tones = [Pixel(0xFFFFFF), Pixel(0xD8E4FF), Pixel(0x9AAED8), Pixel(0x5E6E96), Pixel(0x343C58)]
        for i in 0..<length {
            let x = length - i, y = i / 2
            let tone = tones[min(i * tones.count / length, tones.count - 1)]
            canvas.set(x, y, tone)
        }
        // A brighter head, two pixels tall.
        canvas.set(length, 1, tones[1])
        canvas.set(length - 1, 0, tones[0])
        return canvas
    }
}
