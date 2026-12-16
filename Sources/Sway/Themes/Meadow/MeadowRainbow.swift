import CoreGraphics

/// When the Meadow shows a rainbow: as a shower ends while the sun is low
/// enough and not hidden, now and then, it rises over a few seconds, holds
/// a few minutes and fades. It stands opposite the sun. The shader draws
/// it, behind the clouds, from where and how strong `update` says.
struct MeadowRainbow {
    enum Tuning {
        /// Rain this heavy counts as a shower; under `dry` it is over.
        static let shower: Float = 0.15
        static let dry: Float = 0.03
        /// Seconds after a shower that a rainbow may still come.
        static let afterwards: Double = 600
        /// Chance that a shower ending leaves one.
        static let odds = 0.75
        /// The sun's elevation it needs, in degrees: up, and not too high.
        static let sun: ClosedRange<Double> = 2...45
        /// More cloud than this hides the sun.
        static let cover: Float = 0.85
        /// Seconds to rise, to hold and to fade.
        static let rise: Double = 20
        static let hold: ClosedRange<Double> = 120...300
        static let fade: Double = 50
    }

    private enum Phase { case none, rising, holding(until: Double), fading }

    private var phase = Phase.none
    /// When the last shower was seen, in scene time.
    private var lastShower: Double?
    /// 0 none to 1 at its brightest.
    private(set) var strength: Double = 0
    private var random = SeededRandom(seed: 0x4A1_7B0 ^ MeadowEvent.seed)

    /// Shows one now, whatever the weather.
    mutating func appear() {
        phase = .rising
    }

    /// Follows the weather and the sun.
    mutating func update(dt: Double, time: Double, rain: Float, cover: Float, sunElevation: Double) {
        if rain > Tuning.shower { lastShower = time }
        let sunOut = Tuning.sun.contains(sunElevation) && cover < Tuning.cover
        switch phase {
        case .none:
            if let shower = lastShower, rain < Tuning.dry, sunOut, time - shower < Tuning.afterwards {
                lastShower = nil
                if Double.random(in: 0..<1, using: &random) < Tuning.odds { phase = .rising }
            }
        case .rising:
            strength = min(strength + dt / Tuning.rise, 1)
            if strength >= 1 { phase = .holding(until: time + .random(in: Tuning.hold, using: &random)) }
        case .holding(let until):
            if time >= until { phase = .fading }
        case .fading:
            strength = max(strength - dt / Tuning.fade, 0)
            if strength <= 0 { phase = .none }
        }
        // Rain coming back, or the sun going in or down, fades it.
        if case .none = phase { return }
        if case .fading = phase { return }
        if !sunOut || rain > Tuning.shower { phase = .fading }
    }
}
