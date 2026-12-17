import simd

/// The Ocean's light for one moment of the day, keyed by the sun's
/// elevation: night under the moon, the blue hour, the warm low sun of dawn
/// and dusk, and day, blended smoothly from one to the next.
///
/// The water's three colours (top, middle, depths) and its rays of light
/// come from it; the fish, whose colours are baked into their textures, are
/// multiplied by `tint`: untouched by day.
struct OceanPalette: Equatable {
    /// The water near the top of the screen, half way down, and in the depths.
    var shallow: SIMD3<Float>
    var middle: SIMD3<Float>
    var deep: SIMD3<Float>
    /// The rays of light slanting down from the surface: their colour, and
    /// in `w` how strong they are (0 none).
    var rays: SIMD4<Float>
    /// What the fish are multiplied by.
    var tint: SIMD3<Float>
    /// 0 by day … 1 at night: how much of the night's life is out.
    var night: Float

    /// The palette at a given elevation of the sun, in degrees.
    static func at(elevation: Double) -> OceanPalette {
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

    /// The day's own colours: the water as `OceanTheme.water(atHeight:)`
    /// gives it, which the far fish's fog is baked towards.
    static let day = Key.all[Key.all.count - 1].palette

    func mixed(with other: OceanPalette, by t: Float) -> OceanPalette {
        OceanPalette(
            shallow: simd_mix(shallow, other.shallow, SIMD3(repeating: t)),
            middle: simd_mix(middle, other.middle, SIMD3(repeating: t)),
            deep: simd_mix(deep, other.deep, SIMD3(repeating: t)),
            rays: simd_mix(rays, other.rays, SIMD4(repeating: t)),
            tint: simd_mix(tint, other.tint, SIMD3(repeating: t)),
            night: night + (other.night - night) * t
        )
    }

    /// Whether `other` differs from it by more than `threshold` in any channel.
    func differs(from other: OceanPalette, by threshold: Float) -> Bool {
        let channels: [Float] = [
            simd_reduce_max(simd_abs(shallow - other.shallow)),
            simd_reduce_max(simd_abs(middle - other.middle)),
            simd_reduce_max(simd_abs(deep - other.deep)),
            simd_reduce_max(simd_abs(rays - other.rays)),
            simd_reduce_max(simd_abs(tint - other.tint)),
            abs(night - other.night),
        ]
        return channels.contains { $0 > threshold }
    }

    private struct Key {
        let elevation: Float
        let palette: OceanPalette

        /// From the lowest elevation up.
        static let all: [Key] = [
            // Night: moonlit navy water, still lighter near the top, and a
            // faint shaft of moonlight.
            Key(elevation: -12, palette: OceanPalette(
                shallow: SIMD3(0.065, 0.15, 0.27), middle: SIMD3(0.032, 0.08, 0.17),
                deep: SIMD3(0.012, 0.032, 0.08),
                rays: SIMD4(0.45, 0.58, 0.80, 0.30),
                tint: SIMD3(0.32, 0.40, 0.58), night: 1)),
            // The blue hour.
            Key(elevation: -5, palette: OceanPalette(
                shallow: SIMD3(0.09, 0.22, 0.35), middle: SIMD3(0.045, 0.12, 0.23),
                deep: SIMD3(0.017, 0.045, 0.11),
                rays: SIMD4(0.50, 0.62, 0.85, 0.15),
                tint: SIMD3(0.52, 0.60, 0.78), night: 0.8)),
            // The low sun of dawn and dusk: warmer, rays golden.
            Key(elevation: 3, palette: OceanPalette(
                shallow: SIMD3(0.20, 0.36, 0.42), middle: SIMD3(0.07, 0.18, 0.30),
                deep: SIMD3(0.02, 0.06, 0.14),
                rays: SIMD4(1.00, 0.80, 0.52, 0.65),
                tint: SIMD3(0.92, 0.84, 0.76), night: 0.1)),
            // Day: the water as drawn.
            Key(elevation: 18, palette: OceanPalette(
                shallow: SIMD3(0.13, 0.42, 0.52), middle: SIMD3(0.05, 0.22, 0.36),
                deep: SIMD3(0.02, 0.07, 0.15),
                rays: SIMD4(0.72, 0.95, 1.00, 1),
                tint: SIMD3(1, 1, 1), night: 0)),
        ]
    }
}
