import AppKit

/// Knows the weather the Meadow theme shows and where it is, and hands both
/// to every Meadow theme: the weather picked in the menu (Auto or a forced
/// one), and the coordinate the sun is worked out for.
///
/// `SWAY_WEATHER` wins over both choices, for checking how each weather looks.
/// Used on the main thread only.
final class WeatherController {
    /// What the Weather menu picks: the real weather, or a forced one.
    enum Choice: Equatable {
        case auto
        case forced(Weather.Condition)

        private static let defaultsKey = "weather"

        /// The choice picked last, kept across launches.
        static var saved: Choice {
            get {
                let raw = UserDefaults.standard.string(forKey: defaultsKey)
                return raw.flatMap(Weather.Condition.init).map(Choice.forced) ?? .auto
            }
            set {
                switch newValue {
                case .auto: UserDefaults.standard.removeObject(forKey: defaultsKey)
                case .forced(let condition): UserDefaults.standard.set(condition.rawValue, forKey: defaultsKey)
                }
            }
        }
    }

    /// Called on the main thread whenever `weather` or `coordinate` changes.
    var onChange: (() -> Void)?

    /// Whether a Meadow theme is on screen; nothing is looked up otherwise.
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            refresh()
        }
    }

    var choice = Choice.saved {
        didSet {
            guard choice != oldValue else { return }
            Choice.saved = choice
            refresh()
            onChange?()
        }
    }

    /// The real weather, once known.
    private(set) var observed: Weather?

    /// Where the weather and the sun are worked out for; nil until known.
    private(set) var coordinate: SunClock.Coordinate?

    /// The weather to show.
    var weather: Weather {
        if let launch = Weather.Override.launch { return launch }
        switch choice {
        case .forced(let condition): return Weather(condition)
        case .auto: return observed ?? .clear
        }
    }

    /// Hands a theme the weather and the coordinate, if it follows them.
    /// Call it before the theme is built, so they show at once.
    func configure(_ theme: Theme) {
        guard let meadow = theme as? MeadowTheme else { return }
        meadow.weather = weather
        meadow.clock.coordinate = coordinate
    }

    /// Starts or stops looking things up, as `isActive` and `choice` want.
    private func refresh() {}
}
