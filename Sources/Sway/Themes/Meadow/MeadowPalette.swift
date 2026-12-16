import simd

/// The Meadow's colours for one moment of the day, keyed by the sun's
/// elevation: night, the blue hour, the glow of dawn and dusk, and day,
/// blended smoothly from one to the next.
///
/// The sky and the clouds take their colours from it; everything else (the
/// still layer, the crowns, the grass, the falling leaves) is greyed by
/// `desaturation`, then multiplied by `tint`: untouched by day.
struct MeadowPalette: Equatable {
    var skyTop: SIMD3<Float>
    var skyHorizon: SIMD3<Float>
    /// A cloud's shaded underside, its body and its sunlit top.
    var cloudShade: SIMD3<Float>
    var cloudLight: SIMD3<Float>
    var cloudHighlight: SIMD3<Float>
    /// What the rest of the scene is multiplied by.
    var tint: SIMD3<Float>
    /// A band of light low in the sky at dawn and dusk: its colour, and in
    /// `w` how strong it is.
    var glow: SIMD4<Float>
    /// How bright the stars are, 0 (none) to 1.
    var stars: Float
    /// How far the scene is greyed before the tint, 0 (not at all) to 1:
    /// at night colours fade, which a multiply alone cannot do.
    var desaturation: Float
    /// The colour of fog and haze, and how far the whole scene is hazed
    /// towards it, 0 (not at all, in clear weather) to 1: a grey day's low
    /// contrast. Set by `adjusted(for:)`.
    var mist: SIMD3<Float>
    var haze: Float = 0

    /// The palette at a given elevation of the sun, in degrees. At sunset
    /// the glow is a little warmer and pinker than at sunrise.
    static func at(elevation: Double, rising: Bool = false) -> MeadowPalette {
        let keys = Key.all
        let e = Float(elevation)
        guard e > keys[0].elevation else { return keys[0].palette(rising: rising) }
        guard let upper = keys.firstIndex(where: { $0.elevation >= e }) else {
            return keys[keys.count - 1].palette(rising: rising)
        }
        let low = keys[upper - 1], high = keys[upper]
        let t = (e - low.elevation) / (high.elevation - low.elevation)
        let s = t * t * (3 - 2 * t)
        return low.palette(rising: rising).mixed(with: high.palette(rising: rising), by: s)
    }

    static func at(_ sun: SunClock.Sun) -> MeadowPalette {
        at(elevation: sun.elevation, rising: sun.isRising)
    }

    /// The day's own colours: the scene as it is drawn.
    static let day = Key.all[Key.all.count - 1].palette(rising: false)

    func mixed(with other: MeadowPalette, by t: Float) -> MeadowPalette {
        MeadowPalette(
            skyTop: simd_mix(skyTop, other.skyTop, SIMD3(repeating: t)),
            skyHorizon: simd_mix(skyHorizon, other.skyHorizon, SIMD3(repeating: t)),
            cloudShade: simd_mix(cloudShade, other.cloudShade, SIMD3(repeating: t)),
            cloudLight: simd_mix(cloudLight, other.cloudLight, SIMD3(repeating: t)),
            cloudHighlight: simd_mix(cloudHighlight, other.cloudHighlight, SIMD3(repeating: t)),
            tint: simd_mix(tint, other.tint, SIMD3(repeating: t)),
            glow: simd_mix(glow, other.glow, SIMD4(repeating: t)),
            stars: stars + (other.stars - stars) * t,
            desaturation: desaturation + (other.desaturation - desaturation) * t,
            mist: simd_mix(mist, other.mist, SIMD3(repeating: t)),
            haze: haze + (other.haze - haze) * t
        )
    }

    /// How many fireflies are out and how bright, 0 (none, by day) to 1:
    /// they come out with the first stars, ahead of them.
    var fireflies: Float {
        min(stars * 1.6, 1)
    }

    /// What the sprites (the grass, the falling leaves) are multiplied by:
    /// a multiply cannot grey them, so this is the one that turns the lawn's
    /// green into what `desaturation` and `tint` make of it; near enough for
    /// the other greens. Never above 1.
    var spriteTint: SIMD3<Float> {
        let green = SIMD3<Float>(0x63, 0xBC, 0x3E) / 255
        let luma = simd_dot(green, SIMD3(0.30, 0.59, 0.11))
        let shaded = simd_mix(green, SIMD3(repeating: luma), SIMD3(repeating: desaturation)) * tint
        return simd_min(shaded / green, SIMD3(repeating: 1))
    }

    /// The largest change in any channel between two palettes, 0…1.
    func distance(to other: MeadowPalette) -> Float {
        let channels: [SIMD3<Float>] = [skyTop - other.skyTop, skyHorizon - other.skyHorizon,
                                        cloudShade - other.cloudShade, cloudLight - other.cloudLight,
                                        cloudHighlight - other.cloudHighlight, tint - other.tint,
                                        mist - other.mist,
                                        SIMD3(glow.x, glow.y, glow.z) * glow.w
                                            - SIMD3(other.glow.x, other.glow.y, other.glow.z) * other.glow.w]
        let levels = [abs(stars - other.stars), abs(desaturation - other.desaturation), abs(haze - other.haze)]
        return (channels.map { abs($0).max() } + levels).max() ?? 0
    }

    // MARK: - The moments of the day

    /// One moment's colours, at an elevation of the sun; dawn and dusk differ
    /// only in their glow and tint, warmer and pinker at dusk.
    private struct Key {
        let elevation: Float
        let skyTop: UInt32, skyHorizon: UInt32
        let cloudShade: UInt32, cloudLight: UInt32, cloudHighlight: UInt32
        let tint: SIMD3<Float>
        let glow: UInt32, glowStrength: Float
        let stars: Float, desaturation: Float
        /// At dusk, in place of `tint` and `glow`.
        var duskTint: SIMD3<Float>?
        var duskGlow: UInt32?

        func palette(rising: Bool) -> MeadowPalette {
            let glowColor = Self.rgb(rising ? glow : duskGlow ?? glow)
            return MeadowPalette(
                skyTop: Self.rgb(skyTop), skyHorizon: Self.rgb(skyHorizon),
                cloudShade: Self.rgb(cloudShade), cloudLight: Self.rgb(cloudLight),
                cloudHighlight: Self.rgb(cloudHighlight),
                tint: rising ? tint : duskTint ?? tint,
                glow: SIMD4(glowColor, glowStrength),
                stars: stars, desaturation: desaturation,
                mist: simd_mix(Self.rgb(skyHorizon), Self.rgb(cloudLight), SIMD3(repeating: 0.5))
            )
        }

        static func rgb(_ hex: UInt32) -> SIMD3<Float> {
            SIMD3(Float(hex >> 16 & 0xFF), Float(hex >> 8 & 0xFF), Float(hex & 0xFF)) / 255
        }

        static let all: [Key] = [
            // Night.
            Key(elevation: -12,
                skyTop: 0x0A1230, skyHorizon: 0x1B2850,
                cloudShade: 0x0C1229, cloudLight: 0x131A36, cloudHighlight: 0x26325A,
                tint: SIMD3(0.22, 0.27, 0.50),
                glow: 0x2A3A6A, glowStrength: 0,
                stars: 1, desaturation: 0.55),
            // The blue hour.
            Key(elevation: -6,
                skyTop: 0x1A2A62, skyHorizon: 0x4A5490,
                cloudShade: 0x262E5A, cloudLight: 0x3A4272, cloudHighlight: 0x545A88,
                tint: SIMD3(0.36, 0.38, 0.60),
                glow: 0xB06A8A, glowStrength: 0.35,
                stars: 0.4, desaturation: 0.4),
            // The sun just under the horizon: the sky lights up low down.
            Key(elevation: -2,
                skyTop: 0x34508E, skyHorizon: 0xC88CA0,
                cloudShade: 0x6C5E8A, cloudLight: 0xD49A9C, cloudHighlight: 0xF6C29A,
                tint: SIMD3(0.62, 0.52, 0.62),
                glow: 0xF0A070, glowStrength: 0.75,
                stars: 0, desaturation: 0.15,
                duskTint: SIMD3(0.70, 0.50, 0.56), duskGlow: 0xF2885E),
            // The golden hour.
            Key(elevation: 4,
                skyTop: 0x4F84C4, skyHorizon: 0xF0C490,
                cloudShade: 0xB4A0B4, cloudLight: 0xF6D2B0, cloudHighlight: 0xFFE2A6,
                tint: SIMD3(1.0, 0.84, 0.70),
                glow: 0xFFB070, glowStrength: 0.55,
                stars: 0, desaturation: 0,
                duskTint: SIMD3(1.0, 0.78, 0.62), duskGlow: 0xFF9A5E),
            // Day.
            Key(elevation: 12,
                skyTop: 0x3B8FD4, skyHorizon: 0x8BCFEB,
                cloudShade: 0xA9D4EE, cloudLight: 0xEEF2EA, cloudHighlight: 0xFFF4D4,
                tint: SIMD3(1, 1, 1),
                glow: 0xFFC080, glowStrength: 0,
                stars: 0, desaturation: 0),
        ]
    }
}
