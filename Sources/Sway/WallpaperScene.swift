import AppKit
import SpriteKit

/// The animated wallpaper for one screen: a field of dots that sway gently,
/// get pushed away by the mouse pointer and flow around obstacles.
///
/// Scene coordinates match the window: origin at the bottom-left of the
/// screen, in points.
final class WallpaperScene: SKScene {
    /// The screen's frame in global Cocoa coordinates.
    let screenFrame: CGRect

    /// Areas the dots keep away from, in scene coordinates.
    var obstacles: [CGRect] = [] {
        didSet {
            obstaclesChanged = true
            updateObstacleOverlay()
        }
    }

    /// Draws an outline around each obstacle, to check icon alignment.
    var showsObstacles = false {
        didSet { updateObstacleOverlay() }
    }

    private let obstacleOverlay = SKNode()

    private struct Particle {
        let home: CGPoint
        var position: CGPoint
        var velocity: CGVector
        let node: SKSpriteNode
        /// What was last written to the node, to skip writes that would not show.
        var drawnPosition: CGPoint
        var drawnExcitement: CGFloat
    }

    private enum Tuning {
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
        /// Frame rates while something reacts, and while the dots only drift.
        static let activeFramesPerSecond = 60
        static let idleFramesPerSecond = 20
        /// How long to stay at the active rate after the last movement.
        static let activeHold: TimeInterval = 0.5
        /// Dot speed, in points per second, above which the scene counts as active.
        /// Drifting dots stay under ~10; dots pushed by the mouse move at hundreds.
        static let activeSpeed: CGFloat = 20
    }

    private var particles: [Particle] = []
    private var lastUpdate: TimeInterval?
    private var lastMouse: CGPoint?
    private var obstaclesChanged = false
    private var lastActivity: TimeInterval = 0

    init(size: CGSize, screenFrame: CGRect) {
        self.screenFrame = screenFrame
        super.init(size: size)
        scaleMode = .resizeFill
        anchorPoint = .zero
        backgroundColor = NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.09, alpha: 1)
        buildParticles()
        obstacleOverlay.zPosition = 10
        addChild(obstacleOverlay)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func buildParticles() {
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
                addChild(node)
                particles.append(Particle(
                    home: home, position: home, velocity: .zero, node: node,
                    drawnPosition: home, drawnExcitement: 0
                ))
            }
        }
    }

    override func update(_ currentTime: TimeInterval) {
        let dt = CGFloat(min(currentTime - (lastUpdate ?? currentTime), 1.0 / 15))
        lastUpdate = currentTime
        guard dt > 0 else { return }

        let mouse = mouseLocationInScene()
        var isActive = mouse != lastMouse || obstaclesChanged
        lastMouse = mouse
        obstaclesChanged = false
        let time = CGFloat(currentTime)
        let decay = exp(-Tuning.damping * dt)
        // Each obstacle pushes from its centre with a force that fades to zero at
        // its edge, so dots can settle next to it without jittering.
        let obstacleFields = obstacles.map { rect in
            let expanded = rect.insetBy(dx: -Tuning.obstacleMargin, dy: -Tuning.obstacleMargin)
            return (center: CGPoint(x: rect.midX, y: rect.midY),
                    radius: max(expanded.width, expanded.height) * 0.75)
        }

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
                force += Self.repulsion(
                    from: mouse, at: particle.position,
                    radius: Tuning.mouseRadius, strength: Tuning.mouseStrength
                )
            }

            for field in obstacleFields
            where abs(particle.position.x - field.center.x) < field.radius
                && abs(particle.position.y - field.center.y) < field.radius {
                force += Self.repulsion(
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

        adjustFrameRate(isActive: isActive, at: currentTime)
    }

    /// Runs at full rate while the mouse moves or dots are disturbed, and drops
    /// to a low rate once only the slow drift is left.
    private func adjustFrameRate(isActive: Bool, at time: TimeInterval) {
        if isActive { lastActivity = time }
        let rate = time - lastActivity < Tuning.activeHold
            ? Tuning.activeFramesPerSecond
            : Tuning.idleFramesPerSecond
        if let view, view.preferredFramesPerSecond != rate {
            view.preferredFramesPerSecond = rate
        }
    }

    private func updateObstacleOverlay() {
        obstacleOverlay.removeAllChildren()
        guard showsObstacles else { return }
        for rect in obstacles {
            let outline = SKShapeNode(rect: rect, cornerRadius: 6)
            outline.strokeColor = .systemPink
            outline.lineWidth = 1.5
            outline.fillColor = .clear
            obstacleOverlay.addChild(outline)
        }
    }

    /// The pointer position in this scene, or nil when it is on another screen.
    private func mouseLocationInScene() -> CGPoint? {
        let global = NSEvent.mouseLocation
        guard screenFrame.contains(global) else { return nil }
        return CGPoint(x: global.x - screenFrame.minX, y: global.y - screenFrame.minY)
    }

    /// A push away from `source` that fades out at `radius`.
    private static func repulsion(from source: CGPoint, at point: CGPoint, radius: CGFloat, strength: CGFloat) -> CGVector {
        let dx = point.x - source.x
        let dy = point.y - source.y
        let distance = max(hypot(dx, dy), 0.001)
        guard distance < radius else { return .zero }
        let falloff = 1 - distance / radius
        let magnitude = strength * falloff * falloff
        return CGVector(dx: dx / distance * magnitude, dy: dy / distance * magnitude)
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

private func += (lhs: inout CGVector, rhs: CGVector) {
    lhs.dx += rhs.dx
    lhs.dy += rhs.dy
}
