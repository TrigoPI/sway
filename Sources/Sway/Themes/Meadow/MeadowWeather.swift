import simd

/// How the weather shows on the Meadow, as amounts that blend: a `Weather`
/// is a kind plus a few numbers, this is what the scene draws from it, so
/// one weather can fade into the next.
///
/// The theme eases the shown one towards the one it is given; the palette
/// is then `adjusted(for:)` it, and the clouds, the rain, the snow and the
/// fog read their amounts from it.
struct MeadowWeather: Equatable {
    /// How much of the sky the clouds cover.
    var cover: Float = 0
    /// How hard it rains, and how fine the rain is (1 a drizzle).
    var rain: Float = 0
    var drizzle: Float = 0
    /// How hard it snows.
    var snow: Float = 0
    /// How thick the fog is.
    var fog: Float = 0
    /// The wind's strength, 0 calm to 1 a storm.
    var wind: Float = 0.35
    /// How much of a thunderstorm it is: darker clouds, and lightning.
    var thunder: Float = 0

    enum Tuning {
        /// The lightest rain or snow drawn while it rains or snows at all.
        static let lightest: Float = 0.2
    }

    init() {}

    init(_ weather: Weather) {
        cover = Float(weather.cloudCover)
        wind = Float(weather.wind)
        let amount = max(Float(weather.precipitation), Tuning.lightest)
        switch weather.condition {
        case .clear, .partlyCloudy, .overcast:
            break
        case .fog:
            fog = 1
        case .drizzle:
            rain = amount
            drizzle = 1
        case .rain:
            rain = amount
        case .thunderstorm:
            rain = amount
            thunder = amount
        case .snow:
            snow = amount
        }
    }

    /// How grey the sky is: none with a few clouds, all of it overcast.
    var gloom: Float {
        let t = min(max((cover - 0.45) / 0.5, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Whether rain or snow is falling, or fog lies: whether the veil in
    /// front of the scene shows at all.
    var isVeiled: Bool { rain > 0.001 || snow > 0.001 || fog > 0.001 }

    /// One step from here towards `target`: every amount moves by at most `step`.
    func approaching(_ target: MeadowWeather, by step: Float) -> MeadowWeather {
        func toward(_ a: Float, _ b: Float) -> Float {
            abs(b - a) <= step ? b : a + (b > a ? step : -step)
        }
        var next = self
        next.cover = toward(cover, target.cover)
        next.rain = toward(rain, target.rain)
        // A drizzle's fineness snaps while no rain shows, so it fades in at its own.
        next.drizzle = rain < 0.01 ? target.drizzle : toward(drizzle, target.drizzle)
        next.snow = toward(snow, target.snow)
        next.fog = toward(fog, target.fog)
        next.wind = toward(wind, target.wind)
        next.thunder = toward(thunder, target.thunder)
        return next
    }
}

extension MeadowPalette {
    /// The palette under this weather: the sky greyer and the clouds heavier
    /// as they cover it, darker and cooler in rain, paler in snow and fog;
    /// the scene greyed and hazed, which lowers its contrast; the stars and
    /// the glow of dawn and dusk hidden behind the clouds.
    func adjusted(for weather: MeadowWeather) -> MeadowPalette {
        var p = self
        let gloom = weather.gloom
        let rain = min(weather.rain * 1.4, 1) * (1 - 0.4 * weather.drizzle)
        let snow = min(weather.snow * 1.5, 1)
        let fog = weather.fog
        // How bright the sky is now, against the day's: greys keep it.
        let level = min(max(Self.luma(skyHorizon) / Self.luma(MeadowPalette.day.skyHorizon), 0.12), 1)
        // At night a grey sky keeps more of its blue.
        let keep = 0.1 + 0.5 * (1 - level)

        func grey(_ dry: UInt32, _ wet: UInt32, _ snowy: UInt32) -> SIMD3<Float> {
            let c = simd_mix(simd_mix(Self.rgb(dry), Self.rgb(wet), SIMD3(repeating: rain)),
                             Self.rgb(snowy), SIMD3(repeating: snow * (1 - rain)))
            return c * level
        }
        func toward(_ c: SIMD3<Float>, _ target: SIMD3<Float>, _ amount: Float) -> SIMD3<Float> {
            simd_mix(c, simd_mix(target, c, SIMD3(repeating: keep)), SIMD3(repeating: amount))
        }

        // The sky and the clouds, grey under a cover.
        p.skyTop = toward(skyTop, grey(0x8E9AA8, 0x5E6A78, 0x929CAA), gloom)
        p.skyHorizon = toward(skyHorizon, grey(0xB8C2CA, 0x86929C, 0xACB4C0), gloom)
        p.cloudShade = toward(cloudShade, grey(0x8C96A4, 0x505A68, 0x9AA4B2), gloom)
        p.cloudLight = toward(cloudLight, grey(0xAEB8C4, 0x6A7482, 0xBCC4CE), gloom)
        p.cloudHighlight = toward(cloudHighlight, grey(0xC8D0D8, 0x848E9A, 0xD6DCE2), gloom)
        // A thunderstorm's clouds are heavier still: dark, slate blue, their
        // tops hardly lighter than their undersides.
        let storm = weather.thunder
        func stormy(_ c: SIMD3<Float>, _ amount: Float) -> SIMD3<Float> {
            c * simd_mix(SIMD3<Float>(repeating: 1), SIMD3(0.62, 0.64, 0.72) * (1 - 0.2 * amount),
                         SIMD3(repeating: storm))
        }
        p.skyTop = stormy(p.skyTop, 1)
        p.skyHorizon = stormy(p.skyHorizon, 0.6)
        p.cloudShade = stormy(p.cloudShade, 1)
        p.cloudLight = stormy(p.cloudLight, 0.7)
        p.cloudHighlight = stormy(p.cloudHighlight, 0.9)
        // Fog pales the sky, most of all low down.
        let misty = simd_mix(Self.rgb(0xC4CACC) * level, skyHorizon, SIMD3(repeating: keep))
        func fogged(_ c: SIMD3<Float>, _ amount: Float) -> SIMD3<Float> {
            simd_mix(c, misty, SIMD3(repeating: fog * amount))
        }
        p.skyTop = fogged(p.skyTop, 0.85)
        p.skyHorizon = fogged(p.skyHorizon, 0.95)
        // And blurs the clouds into it.
        p.cloudShade = fogged(p.cloudShade, 0.9)
        p.cloudLight = fogged(p.cloudLight, 0.9)
        p.cloudHighlight = fogged(p.cloudHighlight, 0.9)

        // The scene: darker and cooler as it greys, greyer still in fog and snow.
        let dim = 1 - 0.1 * gloom - 0.22 * rain - 0.04 * snow - 0.1 * storm
        let cool = simd_mix(SIMD3<Float>(1, 1, 1), SIMD3(0.92, 0.97, 1.05), SIMD3(repeating: max(gloom, fog)))
        p.tint = tint * cool * dim
        p.desaturation = min(desaturation + 0.3 * gloom + 0.1 * rain + 0.3 * fog + 0.15 * snow, 0.85)
        p.glow.w = glow.w * (1 - 0.85 * max(gloom, fog))
        p.stars = stars * (1 - gloom) * (1 - 0.8 * fog)

        // The colour of the fog and the haze: a pale grey, as light as the sky.
        p.mist = simd_mix(Self.rgb(0xC8CED2) * level, p.skyHorizon, SIMD3(repeating: 0.35 + 0.3 * (1 - level)))
        p.haze = min(0.1 * gloom + 0.06 * rain + 0.12 * fog + 0.08 * snow, 0.3)
        return p
    }

    private static func luma(_ c: SIMD3<Float>) -> Float {
        simd_dot(c, SIMD3(0.30, 0.59, 0.11))
    }

    private static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float(hex >> 16 & 0xFF), Float(hex >> 8 & 0xFF), Float(hex & 0xFF)) / 255
    }
}
