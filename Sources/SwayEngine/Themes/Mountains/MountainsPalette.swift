import simd

/// The Mountains' light for one moment of the day, keyed by the sun's
/// elevation: night under the moon and stars, the blue hour, the pink dusk
/// (and dawn) of the picture the theme comes from, and a clear day, blended
/// smoothly from one to the next.
struct MountainsPalette: Equatable {
    /// The sky at the top of the screen and at the horizon.
    var top: SIMD3<Float>
    var horizon: SIMD3<Float>
    /// The light around the sun or the moon, and in `w` how strong it is.
    var glow: SIMD4<Float>
    /// The farthest ridges, the middle ones and the nearest hills.
    var far: SIMD3<Float>
    var middle: SIMD3<Float>
    var near: SIMD3<Float>
    var mist: SIMD3<Float>
    /// How much the side facing the light lightens.
    var lit: Float
    /// 0 by day … 1 at night: how many stars show.
    var stars: Float

    /// The palette at a given elevation of the sun, in degrees.
    static func at(elevation: Double) -> MountainsPalette {
        let keys = Key.all
        let e = Float(elevation)
        guard e > keys[0].elevation else { return keys[0].palette }
        guard let upper = keys.firstIndex(where: { $0.elevation >= e }) else {
            return keys[keys.count - 1].palette
        }
        let low = keys[upper - 1], high = keys[upper]
        let t = (e - low.elevation) / (high.elevation - low.elevation)
        let s = t * t * (3 - 2 * t)
        return low.palette.mixed(with: high.palette, by: s)
    }

    /// The pink dusk: what the theme shows before it knows the time.
    static let dusk = Key.all[2].palette

    func mixed(with other: MountainsPalette, by t: Float) -> MountainsPalette {
        let t3 = SIMD3<Float>(repeating: t)
        return MountainsPalette(
            top: simd_mix(top, other.top, t3),
            horizon: simd_mix(horizon, other.horizon, t3),
            glow: simd_mix(glow, other.glow, SIMD4(repeating: t)),
            far: simd_mix(far, other.far, t3),
            middle: simd_mix(middle, other.middle, t3),
            near: simd_mix(near, other.near, t3),
            mist: simd_mix(mist, other.mist, t3),
            lit: lit + (other.lit - lit) * t,
            stars: stars + (other.stars - stars) * t
        )
    }

    /// Whether `other` differs from it by more than `threshold` in any channel.
    func differs(from other: MountainsPalette, by threshold: Float) -> Bool {
        let channels: [Float] = [
            simd_reduce_max(simd_abs(top - other.top)),
            simd_reduce_max(simd_abs(horizon - other.horizon)),
            simd_reduce_max(simd_abs(glow - other.glow)),
            simd_reduce_max(simd_abs(far - other.far)),
            simd_reduce_max(simd_abs(middle - other.middle)),
            simd_reduce_max(simd_abs(near - other.near)),
            simd_reduce_max(simd_abs(mist - other.mist)),
            abs(lit - other.lit),
            abs(stars - other.stars),
        ]
        return channels.contains { $0 > threshold }
    }

    private struct Key {
        let elevation: Float
        let palette: MountainsPalette

        /// From the lowest elevation up.
        static let all: [Key] = [
            // Night: navy ridges under a deep sky, pale mist, stars.
            Key(elevation: -12, palette: MountainsPalette(
                top: SIMD3(0.035, 0.05, 0.13), horizon: SIMD3(0.13, 0.15, 0.29),
                glow: SIMD4(0.55, 0.62, 0.85, 0.16),
                far: SIMD3(0.17, 0.18, 0.33), middle: SIMD3(0.10, 0.16, 0.30), near: SIMD3(0.025, 0.06, 0.15),
                mist: SIMD3(0.28, 0.34, 0.50), lit: 0.10, stars: 1)),
            // The blue hour: violet ridges, a rosy line along the horizon.
            Key(elevation: -5, palette: MountainsPalette(
                top: SIMD3(0.20, 0.24, 0.43), horizon: SIMD3(0.62, 0.47, 0.65),
                glow: SIMD4(0.92, 0.52, 0.72, 0.25),
                far: SIMD3(0.42, 0.37, 0.60), middle: SIMD3(0.25, 0.37, 0.60), near: SIMD3(0.04, 0.14, 0.33),
                mist: SIMD3(0.56, 0.64, 0.80), lit: 0.12, stars: 0.35)),
            // Dusk and dawn: the pink sky, lilac peaks, cyan mist.
            Key(elevation: 3, palette: MountainsPalette(
                top: SIMD3(0.62, 0.70, 0.80), horizon: SIMD3(0.93, 0.70, 0.82),
                glow: SIMD4(1.0, 0.62, 0.80, 0.55),
                far: SIMD3(0.68, 0.60, 0.84), middle: SIMD3(0.36, 0.62, 0.84), near: SIMD3(0.05, 0.25, 0.52),
                mist: SIMD3(0.80, 0.93, 0.98), lit: 0.22, stars: 0)),
            // Day: a clear blue sky, bluer ridges, white mist.
            Key(elevation: 25, palette: MountainsPalette(
                top: SIMD3(0.40, 0.60, 0.86), horizon: SIMD3(0.80, 0.88, 0.96),
                glow: SIMD4(1.0, 0.95, 0.86, 0.35),
                far: SIMD3(0.62, 0.70, 0.87), middle: SIMD3(0.38, 0.62, 0.85), near: SIMD3(0.07, 0.29, 0.55),
                mist: SIMD3(0.90, 0.96, 1.0), lit: 0.25, stars: 0)),
        ]
    }
}
