import AppKit
import SpriteKit

/// The Mountains' shooting stars: at night, now and then a streak darts
/// down across the upper sky and fades. How often follows `welcome`, which
/// the theme sets from the stars that are out: none by day.
///
/// A streak is one sprite, its tail drawn once as a smooth gradient, added
/// to the sky so it glows. It is the one thing here that asks for the full
/// frame rate, for the under a second it lasts.
final class MountainsShootingStars {
    enum Tuning {
        static let seed: UInt64 = 0x5_7A26
        /// Seconds between two when they are most welcome.
        static let interval: ClosedRange<CGFloat> = 30...100
        /// Where one starts, in unit height.
        static let start: ClosedRange<CGFloat> = 0.72...0.94
        /// Its speed in points per second, and how long it lasts in seconds.
        static let speed: ClosedRange<CGFloat> = 600...850
        static let life: ClosedRange<CGFloat> = 0.5...0.8
        /// Seconds it takes to light, and to fade at its end.
        static let rise: CGFloat = 0.08
        static let fade: CGFloat = 0.3
        /// Its tail, in points.
        static let length: CGFloat = 130
        static let thickness: CGFloat = 3
        /// How steeply it falls, in radians below the horizontal.
        static let fall: ClosedRange<CGFloat> = 0.25...0.6
    }

    private let node = SKSpriteNode()
    private var size: CGSize = .zero
    private var velocity: CGVector = .zero
    private var age: CGFloat = 0
    private var life: CGFloat = 0
    private var out = false
    private var due: CGFloat = 0
    private var random = SeededRandom(seed: Tuning.seed ^ MountainsTheme.eventSeed)
    /// How welcome they are, 0 (none) to 1.
    var welcome: CGFloat = 0

    func build(in parent: SKNode, size: CGSize, zPosition: CGFloat) {
        self.size = size
        node.texture = Self.drawStreak()
        node.size = CGSize(width: Tuning.length, height: Tuning.thickness)
        // Anchored at its head, which leads.
        node.anchorPoint = CGPoint(x: 1 - Tuning.thickness / 2 / Tuning.length, y: 0.5)
        node.blendMode = .add
        node.zPosition = zPosition
        node.isHidden = true
        parent.addChild(node)
        due = .random(in: 10...30, using: &random)
    }

    /// Sends one across now, welcome or not.
    func shoot() {
        let rightward = Bool.random(using: &random)
        let speed = CGFloat.random(in: Tuning.speed, using: &random)
        let fall = CGFloat.random(in: Tuning.fall, using: &random)
        velocity = CGVector(dx: cos(fall) * speed * (rightward ? 1 : -1), dy: -sin(fall) * speed)
        node.position = CGPoint(x: size.width * .random(in: 0.15...0.85, using: &random),
                                y: size.height * .random(in: Tuning.start, using: &random))
        node.zRotation = atan2(velocity.dy, velocity.dx)
        node.alpha = 0
        node.isHidden = false
        age = 0
        life = .random(in: Tuning.life, using: &random)
        out = true
    }

    /// Moves the one out, or sends the next when due. Returns whether one is
    /// out, which needs the full frame rate.
    func update(dt: CGFloat) -> Bool {
        if !out {
            guard welcome > 0 else { return false }
            due -= dt * welcome
            guard due <= 0 else { return false }
            due = .random(in: Tuning.interval, using: &random)
            shoot()
        }
        age += dt
        guard age < life else {
            out = false
            node.isHidden = true
            return false
        }
        node.position.x += velocity.dx * dt
        node.position.y += velocity.dy * dt
        node.alpha = min(age / Tuning.rise, 1) * min((life - age) / Tuning.fade, 1)
        return true
    }

    /// A streak along x: a bright round head on the right, a tail fading to
    /// nothing on the left, tapering as it goes.
    private static func drawStreak() -> SKTexture {
        let scale: CGFloat = 3
        let width = Tuning.length, height = Tuning.thickness
        let context = Bitmap.context(width: width * scale, height: height * scale)
        context.scaleBy(x: scale, y: scale)
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 0, y: height / 2))
        tail.addLine(to: CGPoint(x: width - height / 2, y: height * 0.15))
        tail.addLine(to: CGPoint(x: width - height / 2, y: height * 0.85))
        tail.closeSubpath()
        context.saveGState()
        context.addPath(tail)
        context.clip()
        let colors = [NSColor(white: 1, alpha: 0).cgColor, NSColor(calibratedRed: 0.85, green: 0.9, blue: 1, alpha: 0.9).cgColor]
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: 0), options: [])
        context.restoreGState()
        context.setFillColor(NSColor.white.cgColor)
        context.fillEllipse(in: CGRect(x: width - height, y: 0, width: height, height: height))
        return Bitmap.texture(context, filtering: .linear)
    }
}
