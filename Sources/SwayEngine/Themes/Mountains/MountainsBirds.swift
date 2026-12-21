import AppKit
import SpriteKit

/// The Mountains' birds: by day, now and then a small flock crosses the sky
/// above the peaks, each bird a dark silhouette flapping by swapping
/// textures and gliding between beats. How often follows `welcome`, which
/// the theme sets from the light: none at night.
///
/// They move slowly enough to look smooth at the idle frame rate, so they
/// never ask for the full one.
final class MountainsBirds {
    enum Tuning {
        static let seed: UInt64 = 0xB1_4D5
        /// Seconds between two flocks when they are welcome.
        static let interval: ClosedRange<CGFloat> = 50...150
        /// How many in a flock.
        static let count: ClosedRange<Int> = 3...7
        /// Where a flock flies, in unit height: above the peaks.
        static let height: ClosedRange<CGFloat> = 0.70...0.86
        /// Its speed, in points per second.
        static let speed: ClosedRange<CGFloat> = 32...55
        /// A bird's wingspan, in points, before its depth scales it.
        static let wingspan: CGFloat = 18
        /// Seconds per wing beat; a bird glides for a while between bursts.
        static let beat: CGFloat = 0.45
        /// How many frames a beat is drawn in.
        static let frames = 6
    }

    private struct Bird {
        let sprite: SKSpriteNode
        /// Its place in the flock, in points from the flock's centre.
        var offset: CGPoint
        /// Where it is in its wing beat, in beats.
        var phase: CGFloat
        /// Beats left in this burst of flapping; gliding while 0.
        var flapping: CGFloat
        var frame = -1
    }

    private let node = SKNode()
    private var size: CGSize = .zero
    private var textures: [SKTexture] = []
    private var flock: [Bird] = []
    private var center: CGPoint = .zero
    private var velocity: CGFloat = 0
    private var due: CGFloat = 0
    private var random = SeededRandom(seed: Tuning.seed ^ MountainsTheme.eventSeed)
    /// How welcome they are, 0 (none) to 1.
    var welcome: CGFloat = 0

    func build(in parent: SKNode, size: CGSize, zPosition: CGFloat) {
        self.size = size
        textures = (0..<Tuning.frames).map { Self.drawBird(beat: CGFloat($0) / CGFloat(Tuning.frames)) }
        node.zPosition = zPosition
        parent.addChild(node)
        due = .random(in: 20...60, using: &random)
    }

    /// Their colour: a dark silhouette against the sky.
    func setTint(_ color: NSColor) {
        for bird in flock { bird.sprite.color = color }
        tint = color
    }
    private var tint = NSColor.black

    /// Sends a flock across now, welcome or not.
    func fly() {
        for bird in flock { bird.sprite.removeFromParent() }
        let rightward = Bool.random(using: &random)
        velocity = CGFloat.random(in: Tuning.speed, using: &random) * (rightward ? 1 : -1)
        let count = Int.random(in: Tuning.count, using: &random)
        let depth = CGFloat.random(in: 0.65...1, using: &random)
        center = CGPoint(x: rightward ? -80 : size.width + 80,
                         y: size.height * CGFloat.random(in: Tuning.height, using: &random))
        flock = (0..<count).map { index in
            let sprite = SKSpriteNode(texture: textures[0])
            let scale = depth * CGFloat.random(in: 0.85...1.1, using: &random)
            sprite.size = CGSize(width: Tuning.wingspan * scale, height: Tuning.wingspan * 0.6 * scale)
            sprite.color = tint
            sprite.colorBlendFactor = 1
            node.addChild(sprite)
            // A loose V, the leader in front.
            let rank = CGFloat((index + 1) / 2)
            let side: CGFloat = index % 2 == 0 ? 1 : -1
            let offset = CGPoint(x: -rank * 22 * (rightward ? 1 : -1) + .random(in: -6...6, using: &random),
                                 y: side * rank * 9 + .random(in: -4...4, using: &random))
            return Bird(sprite: sprite, offset: offset, phase: .random(in: 0...1, using: &random),
                        flapping: .random(in: 1...4, using: &random))
        }
    }

    func update(dt: CGFloat) {
        if flock.isEmpty {
            guard welcome > 0 else { return }
            due -= dt * welcome
            guard due <= 0 else { return }
            due = .random(in: Tuning.interval, using: &random)
            fly()
            return
        }
        center.x += velocity * dt
        // The flock rises and falls a little as it goes.
        let swell = sin(center.x / 90) * 6
        var gone = true
        for index in flock.indices {
            var bird = flock[index]
            if bird.flapping > 0 {
                let step = dt / Tuning.beat
                bird.phase = (bird.phase + step).truncatingRemainder(dividingBy: 1)
                bird.flapping -= step
            } else if CGFloat.random(in: 0...1, using: &random) < dt * 0.5 {
                bird.flapping = .random(in: 2...5, using: &random)
            } else {
                // Gliding: wings held level.
                bird.phase = 0.25
            }
            let frame = Int(bird.phase * CGFloat(Tuning.frames)) % Tuning.frames
            if frame != bird.frame {
                bird.frame = frame
                bird.sprite.texture = textures[frame]
            }
            let x = center.x + bird.offset.x
            bird.sprite.position = CGPoint(x: x, y: center.y + bird.offset.y + swell)
            if velocity > 0 ? x < size.width + 40 : x > -40 { gone = false }
            flock[index] = bird
        }
        if gone {
            for bird in flock { bird.sprite.removeFromParent() }
            flock = []
        }
    }

    /// A bird seen from afar at one moment of its beat (0 … 1): two wings
    /// curving from its body, raised then lowered, drawn white for the
    /// sprite's colour to tint.
    private static func drawBird(beat: CGFloat) -> SKTexture {
        let scale: CGFloat = 3
        let width = Tuning.wingspan, height = Tuning.wingspan * 0.6
        let context = Bitmap.context(width: width * scale, height: height * scale)
        context.scaleBy(x: scale, y: scale)
        let lift = cos(beat * 2 * .pi)
        let body = CGPoint(x: width / 2, y: height * 0.45)
        let tipY = body.y + lift * height * 0.42
        let elbowY = body.y + lift * height * 0.2 + height * 0.12
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 1, y: tipY))
        path.addQuadCurve(to: body, control: CGPoint(x: width * 0.3, y: elbowY))
        path.addQuadCurve(to: CGPoint(x: width - 1, y: tipY), control: CGPoint(x: width * 0.7, y: elbowY))
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(1.4)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(path)
        context.strokePath()
        context.fillEllipse(in: CGRect(x: body.x - 1.1, y: body.y - 1.4, width: 2.2, height: 2.2))
        return Bitmap.texture(context, filtering: .linear)
    }
}
