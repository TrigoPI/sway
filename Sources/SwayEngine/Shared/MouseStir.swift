import CoreGraphics

/// How much a moving mouse stirs what lies around it: it rises quickly
/// towards the mouse's speed and fades slowly once it slows, staying where
/// the mouse last was. Space bends its sky with it, Forest parts its leaves.
struct MouseStir {
    struct Tuning {
        /// Mouse speed, in points per second, that stirs the most.
        let fullSpeed: CGFloat
        /// How fast the stir grows towards the mouse's speed, and fades once it slows, per second.
        let rise: CGFloat
        let fade: CGFloat
    }

    let tuning: Tuning
    /// Where the mouse last was on this screen, in points.
    private(set) var center: CGPoint = .zero
    /// 0...1.
    private(set) var strength: CGFloat = 0
    private var lastMouse: CGPoint?

    init(_ tuning: Tuning) {
        self.tuning = tuning
    }

    /// - Parameter mouse: the pointer, or nil when it is on another screen.
    /// - Returns: whether `center` or `strength` changed, so the shader needs them again.
    mutating func update(mouse: CGPoint?, dt: CGFloat) -> Bool {
        var target: CGFloat = 0
        if let mouse {
            if let lastMouse {
                let speed = hypot(mouse.x - lastMouse.x, mouse.y - lastMouse.y) / dt
                target = min(speed / tuning.fullSpeed, 1)
            }
            center = mouse
        }
        lastMouse = mouse
        let next = target > strength
            ? strength + (target - strength) * min(dt * tuning.rise, 1)
            : max(target, strength - dt * tuning.fade)
        let changed = next != strength || (next > 0 && mouse != nil)
        strength = next < 0.005 ? 0 : next
        return changed
    }
}
