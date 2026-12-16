import Foundation
import simd

/// The sun by day and the moon by night in the Meadow's sky: where it stands
/// on its arc and how it looks. The backdrop's shader draws it, on the art
/// grid, over the sky and behind the clouds and the trees.
///
/// Each crosses the sky from left to right: it comes up from behind the
/// trees, is highest halfway through the day (or the night) and goes down
/// behind them again. The sun warms near the horizon; the moon shows its
/// phase.
struct MeadowOrb: Equatable {
    enum Tuning {
        /// The arc, in unit width and height: from `left` to `right`, from its
        /// foot (behind the trees) to its top.
        static let left: Float = 0.08
        static let right: Float = 0.92
        static let foot: Float = 0.36
        static let top: Float = 0.86
        /// Radii, in art pixels.
        static let sunRadius: Float = 6.5
        static let moonRadius: Float = 6.5
        /// The sun high up and near the horizon; the sun is wholly the
        /// high one from `warmUntil` degrees up.
        static let sunHigh: UInt32 = 0xFFEFA8
        static let sunLow: UInt32 = 0xFF9A50
        static let warmUntil: Float = 20
        static let moon: UInt32 = 0xF2EACB
        /// How strongly each lights the sky around it; the moon's by how
        /// much of it is lit.
        static let sunHalo: Float = 0.4
        static let moonHalo: Float = 0.3
    }

    /// The centre, in whole art pixels; the radius; 0 for the sun, 1 for the moon.
    var disc: SIMD4<Float>
    /// The lit part, as the shader wants it: the cosine of the phase angle
    /// (1 new, -1 full) and the side the light comes from (1 right, -1 left).
    var phase: SIMD2<Float>
    var color: SIMD3<Float>
    /// The colour of the light around it and, in `w`, how strong it is.
    var halo: SIMD4<Float>

    /// The sun while it is up, otherwise the moon, on a grid of
    /// `columns` × `rows` art pixels.
    static func at(_ sun: SunClock.Sun, date: Date, columns: Int, rows: Int) -> MeadowOrb {
        if let progress = sun.dayProgress {
            let warmth = min(max(Float(sun.elevation) / Tuning.warmUntil, 0), 1)
            let w = warmth * warmth * (3 - 2 * warmth)
            let color = simd_mix(rgb(Tuning.sunLow), rgb(Tuning.sunHigh), SIMD3(repeating: w))
            return MeadowOrb(
                disc: disc(place(progress, columns: columns, rows: rows), radius: Tuning.sunRadius, kind: 0),
                phase: SIMD2(-1, 1), color: color,
                halo: SIMD4(color, Tuning.sunHalo)
            )
        }
        let phase = SunClock.moonPhase(at: date)
        let angle = Float(phase * 2 * .pi)
        let lit = (1 - cos(angle)) / 2
        let color = rgb(Tuning.moon)
        return MeadowOrb(
            disc: disc(place(sun.nightProgress ?? 0, columns: columns, rows: rows), radius: Tuning.moonRadius, kind: 1),
            phase: SIMD2(cos(angle), phase < 0.5 ? 1 : -1), color: color,
            halo: SIMD4(color, Tuning.moonHalo * lit)
        )
    }

    /// The largest change in a colour channel or a strength, 0…1; any move
    /// across the grid counts in full.
    func distance(to other: MeadowOrb) -> Float {
        if disc != other.disc { return 1 }
        return max(abs(phase - other.phase).max(), abs(color - other.color).max(), abs(halo - other.halo).max())
    }

    /// Where on the arc it stands, `progress` from rising (0) to setting (1),
    /// snapped to whole art pixels.
    private static func place(_ progress: Double, columns: Int, rows: Int) -> SIMD2<Float> {
        let p = Float(min(max(progress, 0), 1))
        let x = Float(columns) * (Tuning.left + (Tuning.right - Tuning.left) * p)
        // Up fast from behind the trees, slowly over the top.
        let height = sin(p * .pi).squareRoot()
        let y = Float(rows) * (Tuning.foot + (Tuning.top - Tuning.foot) * height)
        return SIMD2(x.rounded(), y.rounded())
    }

    private static func disc(_ centre: SIMD2<Float>, radius: Float, kind: Float) -> SIMD4<Float> {
        SIMD4(centre.x, centre.y, radius, kind)
    }

    private static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float(hex >> 16 & 0xFF), Float(hex >> 8 & 0xFF), Float(hex & 0xFF)) / 255
    }
}
