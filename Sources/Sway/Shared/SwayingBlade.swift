import SpriteKit

/// One upright sprite turning about its foot, as the pond's reeds and tufts
/// and the forest's glowing plants do: a breeze on a fixed curve of time,
/// cheap enough for the idle frame rate, and a damped spring the mouse sets
/// off, the only thing that asks for the full rate.
///
/// `update` turns the node; `sway` only gives the angle, for a blade drawn
/// another way (the forest bends its plants by swapping pixel-art frames).
struct SwayingBlade {
    /// How a kind of blade sways.
    struct Tuning {
        /// Breeze: amplitude in radians, and its two periods in seconds.
        let breeze: CGFloat
        let breezePeriods: (CGFloat, CGFloat)
        let stiffness: CGFloat
        let damping: CGFloat
        let maximumBend: CGFloat
        /// Bend speed, in radians per second, above which a blade asks for the full rate.
        let moving: CGFloat
        /// The mouse's reach around a blade's middle, and its strength.
        let mouseRadius: CGFloat
        let mouseStrength: CGFloat
    }

    let node: SKSpriteNode
    let base: CGPoint
    let height: CGFloat
    let lean: CGFloat
    let phase: CGFloat
    var bend: CGFloat = 0
    var speed: CGFloat = 0
    /// The angle last written to the node.
    var drawn: CGFloat

    init(node: SKSpriteNode, base: CGPoint, height: CGFloat, lean: CGFloat, phase: CGFloat) {
        self.node = node
        self.base = base
        self.height = height
        self.lean = lean
        self.phase = phase
        drawn = lean
    }

    /// Steps the spring and the breeze without touching the node.
    /// - Parameter mouse: the pointer in screen points.
    /// - Returns: the blade's angle, and whether it moves fast enough to need the full frame rate.
    mutating func sway(dt: CGFloat, time: CGFloat, mouse: CGPoint?, tuning: Tuning) -> (angle: CGFloat, isActive: Bool) {
        var isActive = false
        var push: CGFloat = 0
        if let mouse {
            let angle = lean + bend
            let middle = CGPoint(x: base.x - sin(angle) * height / 2,
                                 y: base.y + cos(angle) * height / 2)
            // Only the sideways push bends a blade; a push to the right tilts it clockwise.
            push = -repulsion(from: mouse, at: middle, radius: tuning.mouseRadius,
                              strength: tuning.mouseStrength).dx
        }
        // A blade at rest skips the spring.
        if push != 0 || bend != 0 || speed != 0 {
            let accel = -tuning.stiffness * bend - tuning.damping * speed + push
            speed += accel * dt
            bend = max(-tuning.maximumBend, min(tuning.maximumBend, bend + speed * dt))
            if abs(speed) > tuning.moving {
                isActive = true
            } else if push == 0, abs(bend) < 0.002 {
                bend = 0
                speed = 0
            }
        }
        let (slow, quick) = tuning.breezePeriods
        let breeze = tuning.breeze * (sin(2 * .pi * time / slow + base.x * 0.01 + phase)
                                      + 0.4 * sin(2 * .pi * time / quick + phase * 2))
        return (lean + bend + breeze, isActive)
    }

    /// Steps the blade and turns its node.
    /// - Parameter mouse: the pointer in screen points.
    /// - Returns: whether the blade moves fast enough to need the full frame rate.
    mutating func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, tuning: Tuning) -> Bool {
        let (angle, isActive) = sway(dt: dt, time: time, mouse: mouse, tuning: tuning)
        // Skip a write the tip would not show.
        if abs(angle - drawn) * height >= 0.5 {
            node.zRotation = angle
            drawn = angle
        }
        return isActive
    }
}
