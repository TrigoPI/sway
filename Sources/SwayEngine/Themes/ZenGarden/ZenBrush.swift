import CoreGraphics
import simd

/// The mouse as a hand brushing through the zen garden's plants: it pushes
/// what it passes, along its way and out of it, the harder the faster it
/// goes, and nothing once it stops.
struct ZenBrush {
    enum Tuning {
        /// Mouse speed, in points per second, that pushes the hardest.
        static let fullSpeed: Float = 700
        /// How much of the push goes along the mouse's way, and out of it.
        static let along: Float = 0.65
        static let aside: Float = 0.6
    }

    private var from = SIMD2<Float>()
    private var to = SIMD2<Float>()
    private var heading = SIMD2<Float>()
    private var last: SIMD2<Float>?
    /// 0…1; nothing is pushed at 0.
    private(set) var strength: Float = 0

    mutating func update(mouse: CGPoint?, dt: CGFloat) {
        strength = 0
        let now = mouse.map { SIMD2(Float($0.x), Float($0.y)) }
        defer { last = now }
        guard let now, let last, now != last, dt > 0 else { return }
        let way = simd_length(now - last)
        from = last
        to = now
        heading = (now - last) / way
        strength = min(way / Float(dt) / Tuning.fullSpeed, 1)
    }

    /// Whether it passes within `radius` of a place, both in points.
    func reaches(_ p: SIMD2<Float>, radius: Float) -> Bool {
        strength > 0 && simd_distance_squared(p, nearest(to: p)) < radius * radius
    }

    /// The push on a place, of length about 1 at most, fading to nothing at `radius`.
    func push(at p: SIMD2<Float>, radius: Float) -> SIMD2<Float> {
        guard strength > 0 else { return .zero }
        let away = p - nearest(to: p)
        let distance = simd_length(away)
        guard distance < radius else { return .zero }
        let fall = 1 - distance / radius
        let out = distance > 0.01 ? away / distance * min(distance / (radius * 0.2), 1) : .zero
        return (heading * Tuning.along + out * Tuning.aside) * strength * fall * (2 - fall)
    }

    /// The nearest place on the mouse's way since the last frame, so a
    /// fast one skips nothing.
    private func nearest(to p: SIMD2<Float>) -> SIMD2<Float> {
        let way = to - from
        let t = simd_dot(p - from, way) / max(simd_length_squared(way), 0.001)
        return from + way * min(max(t, 0), 1)
    }
}
