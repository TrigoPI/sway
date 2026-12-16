import CoreGraphics

/// The wind over the meadow: a steady lean, gusts that sweep across the
/// screen in its direction so neighbouring grass bends together like a
/// field, and a flutter on top. One value drives it all, `strength`, so the
/// weather can turn it from a calm day (0) to a storm (1): the stronger it
/// blows, the further the grass leans and the more often gusts come.
struct MeadowWind {
    enum Tuning {
        /// The lean, in radians, at a calm and at a storm.
        static let steady: (calm: CGFloat, storm: CGFloat) = (0.03, 0.32)
        /// A gust's crest, in radians, on top of the steady lean.
        static let gust: (calm: CGFloat, storm: CGFloat) = (0.07, 0.5)
        /// Seconds between two gusts at one spot.
        static let gustPeriod: (calm: CGFloat, storm: CGFloat) = (9, 2.2)
        /// The distance between two gusts, in points.
        static let gustLength: CGFloat = 1100
        /// The flutter's amplitude, in radians, and its two periods in seconds.
        static let flutter: (calm: CGFloat, storm: CGFloat) = (0.03, 0.08)
        static let flutterPeriods: (CGFloat, CGFloat) = (3.1, 1.3)
    }

    /// 0 for a calm day, 1 for a storm.
    var strength: CGFloat = 0.35
    /// 1 when it blows to the right, -1 to the left.
    var direction: CGFloat = 1
    /// How far the gusts have travelled, in gusts. Advanced by `advance`, so
    /// changing `strength` changes their pace without a jump.
    private(set) var phase: CGFloat = 0

    private func mix(_ range: (calm: CGFloat, storm: CGFloat)) -> CGFloat {
        let s = min(max(strength, 0), 1)
        return range.calm + (range.storm - range.calm) * s
    }

    var flutter: CGFloat { mix(Tuning.flutter) }

    mutating func advance(dt: CGFloat) {
        phase += dt / mix(Tuning.gustPeriod)
    }

    /// How hard a gust blows at `x` right now, 0 between gusts to 1 at the
    /// crest of the strongest.
    func gust(at x: CGFloat) -> CGFloat {
        // Gusts travel the way the wind blows; a slower, longer wave makes
        // some stronger than others.
        let along = phase - direction * x / Tuning.gustLength
        let crest = 0.5 + 0.5 * sin(2 * .pi * along)
        let swell = 0.55 + 0.45 * sin(2 * .pi * (along * 0.37 + 0.2))
        return crest * crest * crest * swell
    }

    /// The angle the wind gives a blade standing at `x`, in radians, in the
    /// sense of `zRotation`: negative leans it to the right.
    func lean(at x: CGFloat) -> CGFloat {
        -direction * (mix(Tuning.steady) + mix(Tuning.gust) * gust(at: x))
    }
}
