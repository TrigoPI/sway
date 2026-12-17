import AppKit
import SpriteKit

/// A field of dots that sway gently, get pushed away by the mouse pointer and
/// flow around obstacles.
final class DotsTheme: Theme {
    let backgroundColor = NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.09, alpha: 1)

    private struct Particle {
        let home: CGPoint
        var position: CGPoint
        var velocity: CGVector
        let node: SKSpriteNode
        /// What was last written to the node, to skip writes that would not show.
        var drawnPosition: CGPoint
        var drawnExcitement: CGFloat
    }

    enum Tuning {
        static let spacing: CGFloat = 22
        static let dotSize: CGFloat = 3
        static let spring: CGFloat = 14
        static let damping: CGFloat = 5
        static let mouseRadius: CGFloat = 150
        static let mouseStrength: CGFloat = 4200
        static let obstacleMargin: CGFloat = 26
        static let obstacleStrength: CGFloat = 3000
        static let swayAmplitude: CGFloat = 5
        /// Smallest move worth sending to SpriteKit: half a pixel on Retina.
        static let minimumMove: CGFloat = 0.25
        static let minimumExcitementChange: CGFloat = 0.02
        /// Dot speed, in points per second, above which the scene counts as active.
        /// Drifting dots stay under ~10; dots pushed by the mouse move at hundreds.
        static let activeSpeed: CGFloat = 20
    }

    private var particles: [Particle] = []

    func build(in scene: SKScene) {
        let size = scene.size
        let texture = Self.dotTexture()
        let columns = Int(size.width / Tuning.spacing) + 1
        let rows = Int(size.height / Tuning.spacing) + 1

        for row in 0..<rows {
            for column in 0..<columns {
                let home = CGPoint(
                    x: (CGFloat(column) + 0.5) * Tuning.spacing,
                    y: (CGFloat(row) + 0.5) * Tuning.spacing
                )
                let node = SKSpriteNode(texture: texture)
                node.size = CGSize(width: Tuning.dotSize, height: Tuning.dotSize)
                node.position = home
                node.color = Self.color(at: home, in: size)
                node.colorBlendFactor = 1
                node.alpha = 0.3
                scene.addChild(node)
                particles.append(Particle(
                    home: home, position: home, velocity: .zero, node: node,
                    drawnPosition: home, drawnExcitement: 0
                ))
            }
        }
    }

    private var personAreas: [CGRect] = []

    func setPersonAreas(_ areas: [CGRect]) {
        personAreas = areas
    }

    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        var isActive = false
        let decay = exp(-Tuning.damping * dt)
        let fields = (personAreas.isEmpty ? obstacles : obstacles + personAreas).map { ObstacleField(rect: $0, margin: Tuning.obstacleMargin) }

        for index in particles.indices {
            var particle = particles[index]
            let home = particle.home

            // Where the dot would rest right now: its home, drifting in a slow wind.
            let target = CGPoint(
                x: home.x + sin(time * 0.6 + home.x * 0.008 + home.y * 0.004) * Tuning.swayAmplitude,
                y: home.y + cos(time * 0.5 + home.y * 0.01) * Tuning.swayAmplitude * 0.7
            )
            var force = CGVector(
                dx: (target.x - particle.position.x) * Tuning.spring,
                dy: (target.y - particle.position.y) * Tuning.spring
            )

            if let mouse {
                force += repulsion(
                    from: mouse, at: particle.position,
                    radius: Tuning.mouseRadius, strength: Tuning.mouseStrength
                )
            }

            for field in fields where field.mayReach(particle.position) {
                force += repulsion(
                    from: field.center, at: particle.position,
                    radius: field.radius, strength: Tuning.obstacleStrength
                )
            }

            particle.velocity = CGVector(
                dx: (particle.velocity.dx + force.dx * dt) * decay,
                dy: (particle.velocity.dy + force.dy * dt) * decay
            )
            particle.position.x += particle.velocity.dx * dt
            particle.position.y += particle.velocity.dy * dt

            // Disturbed dots glow and grow a little.
            let displacement = hypot(particle.position.x - target.x, particle.position.y - target.y)
            // Ignore the slight lag behind the drifting target, so resting dots read as calm.
            let excitement = displacement < 1 ? 0 : min(displacement / 40, 1)
            // Dots held aside by an icon stay displaced; only fast motion counts.
            if hypot(particle.velocity.dx, particle.velocity.dy) > Tuning.activeSpeed {
                isActive = true
            }
            if abs(particle.position.x - particle.drawnPosition.x) >= Tuning.minimumMove
                || abs(particle.position.y - particle.drawnPosition.y) >= Tuning.minimumMove {
                particle.node.position = particle.position
                particle.drawnPosition = particle.position
            }
            if abs(excitement - particle.drawnExcitement) >= Tuning.minimumExcitementChange
                || (excitement == 0 && particle.drawnExcitement != 0) {
                particle.node.alpha = 0.25 + excitement * 0.75
                particle.node.setScale(1 + excitement * 1.2)
                particle.drawnExcitement = excitement
            }

            particles[index] = particle
        }
        return isActive
    }

    /// Teal on the left fading to violet on the right.
    private static func color(at point: CGPoint, in size: CGSize) -> NSColor {
        let t = point.x / max(size.width, 1)
        return NSColor(calibratedHue: 0.5 + t * 0.28, saturation: 0.55, brightness: 1, alpha: 1)
    }

    private static func dotTexture() -> SKTexture {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        return SKTexture(image: image)
    }
}
