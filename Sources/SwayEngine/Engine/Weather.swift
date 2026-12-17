import Foundation

/// The weather outside, as a theme that follows it wants it: what kind it is
/// and a few amounts, each 0…1. A plain value: whoever knows the weather
/// (a forced choice, a forecast) makes one and hands it to the theme.
///
/// `init(wmoCode:windSpeed:cloudCover:)` reads a forecast's numbers (the WMO
/// weather code Open-Meteo gives as `weather_code`); `init(_:)` gives a
/// typical weather of a kind, for a forced choice. `SWAY_WEATHER` forces one
/// at launch (`Override`), for checking how each looks.
package struct Weather: Equatable {
    package enum Condition: String, CaseIterable {
        case clear
        case partlyCloudy
        case overcast
        case fog
        case drizzle
        case rain
        case snow
        case thunderstorm

        package var title: String {
            switch self {
            case .clear: "Clear"
            case .partlyCloudy: "Partly Cloudy"
            case .overcast: "Overcast"
            case .fog: "Fog"
            case .drizzle: "Drizzle"
            case .rain: "Rain"
            case .snow: "Snow"
            case .thunderstorm: "Thunderstorm"
            }
        }

        /// Whether rain or snow falls.
        var isWet: Bool {
            switch self {
            case .drizzle, .rain, .snow, .thunderstorm: true
            default: false
            }
        }
    }

    enum Tuning {
        /// The wind speed, in km/h, that counts as a storm (`wind` 1).
        static let stormWind: Double = 50
        /// A precipitation rate, in mm/h, that counts as a downpour.
        static let downpour: Double = 8
        /// A rain or drizzle code whose rate stays under this (mm/h) while
        /// the clouds cover less than `traceCover` reads as a dry sky: a
        /// passing shower's trace, not rain anyone would see.
        static let trace: Double = 0.2
        static let traceCover: Double = 0.8
    }

    package var condition: Condition
    /// 0 for still air, 1 for a storm.
    var wind: Double
    /// How hard it rains or snows: 0 for none (or the lightest), 1 for a downpour.
    var precipitation: Double
    /// How much of the sky the clouds cover.
    var cloudCover: Double

    init(condition: Condition, wind: Double, precipitation: Double, cloudCover: Double) {
        self.condition = condition
        self.wind = Self.unit(wind)
        self.precipitation = condition.isWet ? Self.unit(precipitation) : 0
        self.cloudCover = Self.unit(cloudCover)
    }

    /// A typical weather of a kind; `intensity` (0…1) sets how hard it rains
    /// or snows, or how cloudy a dry sky is.
    package init(_ condition: Condition, intensity: Double? = nil) {
        let typical = Self.typical[condition]!
        self = typical
        if let intensity {
            if condition.isWet {
                precipitation = Self.unit(intensity)
            } else if condition != .fog {
                cloudCover = Self.unit(intensity)
            }
        }
    }

    package static let clear = Weather(.clear)

    private static let typical: [Condition: Weather] = [
        .clear: Weather(condition: .clear, wind: 0.35, precipitation: 0, cloudCover: 0.1),
        .partlyCloudy: Weather(condition: .partlyCloudy, wind: 0.4, precipitation: 0, cloudCover: 0.5),
        .overcast: Weather(condition: .overcast, wind: 0.45, precipitation: 0, cloudCover: 1),
        .fog: Weather(condition: .fog, wind: 0.1, precipitation: 0, cloudCover: 0.8),
        .drizzle: Weather(condition: .drizzle, wind: 0.35, precipitation: 0.5, cloudCover: 0.95),
        .rain: Weather(condition: .rain, wind: 0.5, precipitation: 0.65, cloudCover: 1),
        .snow: Weather(condition: .snow, wind: 0.25, precipitation: 0.6, cloudCover: 0.95),
        .thunderstorm: Weather(condition: .thunderstorm, wind: 0.85, precipitation: 0.9, cloudCover: 1),
    ]

    // MARK: - From a forecast

    /// The weather a forecast describes.
    /// - Parameters:
    ///   - wmoCode: the WMO weather code (Open-Meteo's `weather_code`).
    ///   - windSpeed: in km/h, at 10 m.
    ///   - cloudCover: in percent.
    ///   - precipitationRate: in mm/h, if known: a heavier rate than the code
    ///     says raises `precipitation`; a mere trace under a broken sky
    ///     reads as dry (`Tuning.trace`).
    package init(wmoCode: Int, windSpeed: Double, cloudCover: Double, precipitationRate: Double? = nil) {
        var (condition, intensity) = Self.condition(wmoCode: wmoCode)
        var cover = Self.unit(cloudCover / 100)
        if condition == .drizzle || condition == .rain, let rate = precipitationRate,
           rate < Tuning.trace, cover < Tuning.traceCover {
            (condition, intensity) = (cover < 0.3 ? .clear : .partlyCloudy, 0)
        }
        // The code wins over a cover that disagrees with it.
        switch condition {
        case .clear: cover = min(cover, 0.3)
        case .partlyCloudy: cover = min(max(cover, 0.3), 0.8)
        case .overcast: cover = max(cover, 0.85)
        case .fog: cover = max(cover, 0.6)
        case .drizzle, .snow: cover = max(cover, 0.85)
        case .rain, .thunderstorm: cover = max(cover, 0.9)
        }
        var amount = intensity
        if let rate = precipitationRate, condition.isWet {
            amount = max(amount, Self.unit(rate / Tuning.downpour))
        }
        self.init(condition: condition, wind: windSpeed / Tuning.stormWind, precipitation: amount,
                  cloudCover: cover)
    }

    /// The kind of weather a WMO code names, and how hard it rains or snows.
    /// An unknown code reads as clear.
    static func condition(wmoCode code: Int) -> (Condition, Double) {
        switch code {
        case 0: (.clear, 0)
        case 1: (.partlyCloudy, 0)
        case 2: (.partlyCloudy, 0)
        case 3: (.overcast, 0)
        case 45, 48: (.fog, 0)
        // Drizzle: light, moderate, dense; freezing, light and dense.
        case 51: (.drizzle, 0.3)
        case 53: (.drizzle, 0.6)
        case 55: (.drizzle, 0.9)
        case 56: (.drizzle, 0.4)
        case 57: (.drizzle, 0.85)
        // Rain: slight, moderate, heavy; freezing; showers.
        case 61: (.rain, 0.35)
        case 63: (.rain, 0.65)
        case 65: (.rain, 1)
        case 66: (.rain, 0.4)
        case 67: (.rain, 0.9)
        case 80: (.rain, 0.4)
        case 81: (.rain, 0.7)
        case 82: (.rain, 1)
        // Snow: slight, moderate, heavy, grains; showers.
        case 71: (.snow, 0.35)
        case 73: (.snow, 0.65)
        case 75: (.snow, 1)
        case 77: (.snow, 0.3)
        case 85: (.snow, 0.45)
        case 86: (.snow, 0.9)
        // A thunderstorm, then with slight and heavy hail.
        case 95: (.thunderstorm, 0.7)
        case 96: (.thunderstorm, 0.85)
        case 99: (.thunderstorm, 1)
        default: (.clear, 0)
        }
    }

    private static func unit(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }

    // MARK: - Testing the weather

    /// `SWAY_WEATHER`, read once at launch: a condition's name, then
    /// optionally its intensity and the wind, 0…1 (`SWAY_WEATHER=rain`,
    /// `SWAY_WEATHER=rain:0.8`, `SWAY_WEATHER=snow:0.5:0.9`). Names are
    /// matched ignoring case, dashes and underscores (`partly-cloudy`).
    package enum Override {
        package static let launch: Weather? = parse(ProcessInfo.processInfo.environment["SWAY_WEATHER"])

        static func parse(_ text: String?) -> Weather? {
            guard let text else { return nil }
            let parts = text.split(separator: ":").map { String($0) }
            guard let first = parts.first else { return nil }
            let key = { (name: String) in name.lowercased().filter { $0 != "-" && $0 != "_" && $0 != " " } }
            guard let condition = Condition.allCases.first(where: { key($0.rawValue) == key(first) }) else {
                return nil
            }
            var weather = Weather(condition, intensity: parts.count > 1 ? Double(parts[1]) : nil)
            if parts.count > 2, let wind = Double(parts[2]) { weather.wind = unit(wind) }
            return weather
        }
    }
}
