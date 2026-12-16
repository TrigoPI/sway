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

    /// Called whenever `weather`, `coordinate` or what the menu shows changes.
    var onChange: (() -> Void)?
    /// Called the first time ever Location Services are refused, to ask
    /// the user for a city instead.
    var onLocationDenied: (() -> Void)?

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

    /// The city the user typed; wins over Location Services while set.
    var place: OpenMeteo.Place? = WeatherController.savedPlace {
        didSet {
            guard place != oldValue else { return }
            Self.savedPlace = place
            refresh()
            onChange?()
        }
    }

    private let location = LocationProvider()

    init() {
        location.onChange = { [weak self] in
            guard let self else { return }
            if location.status == .denied, wantsLocation { locationDenied() }
            updateCoordinate()
            onChange?()
        }
        updateCoordinate()
    }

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

    // MARK: - Where

    /// What the menu says the weather is for.
    var locationTitle: String {
        if let coordinate = Self.launchCoordinate {
            return String(format: "Location: %.2f, %.2f (SWAY_LOCATION)", coordinate.latitude, coordinate.longitude)
        }
        if let place { return "Location: \(place.name) (manual)" }
        switch location.status {
        case .idle: return "Location: Unknown"
        case .locating: return "Location: Locating…"
        case .located: return "Location: Current Location"
        case .denied: return "Location: Not Allowed"
        case .failed: return "Location: Unavailable"
        }
    }

    /// The line under Auto: where the weather is for.
    var autoDetail: String? { placeName }

    /// The place's name, for the line under Auto.
    private var placeName: String? {
        if Self.launchCoordinate != nil { return "SWAY_LOCATION" }
        if let place { return place.name }
        return location.coordinate != nil ? "Current Location" : nil
    }

    /// Whether the weather needs to know where it is: Auto, on screen.
    private var wantsLocation: Bool {
        isActive && choice == .auto && Weather.Override.launch == nil
    }

    private func updateCoordinate() {
        let new = Self.launchCoordinate ?? place?.coordinate ?? location.coordinate
        guard new != coordinate else { return }
        coordinate = new
    }

    /// Asks Location Services when the weather needs them and no city or
    /// `SWAY_LOCATION` says where.
    private func refresh() {
        updateCoordinate()
        if wantsLocation, Self.launchCoordinate == nil, place == nil {
            location.request()
        } else {
            location.cancel()
        }
    }

    private static let askedForPlaceKey = "weatherAskedForPlace"

    private func locationDenied() {
        guard place == nil, !UserDefaults.standard.bool(forKey: Self.askedForPlaceKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.askedForPlaceKey)
        onLocationDenied?()
    }

    private static let placeKey = "weatherPlace"

    /// The city typed last, kept across launches.
    private static var savedPlace: OpenMeteo.Place? {
        get {
            guard let saved = UserDefaults.standard.dictionary(forKey: placeKey),
                  let name = saved["name"] as? String,
                  let latitude = saved["latitude"] as? Double,
                  let longitude = saved["longitude"] as? Double else { return nil }
            return OpenMeteo.Place(name: name, coordinate: SunClock.Coordinate(latitude: latitude, longitude: longitude))
        }
        set {
            guard let newValue else {
                UserDefaults.standard.removeObject(forKey: placeKey)
                return
            }
            UserDefaults.standard.set([
                "name": newValue.name,
                "latitude": newValue.coordinate.latitude,
                "longitude": newValue.coordinate.longitude,
            ], forKey: placeKey)
        }
    }

    /// `SWAY_LOCATION=latitude,longitude`, read once at launch: forces where
    /// the weather is for, without Location Services.
    static let launchCoordinate: SunClock.Coordinate? = {
        guard let text = ProcessInfo.processInfo.environment["SWAY_LOCATION"] else { return nil }
        let parts = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 2, abs(parts[0]) <= 90, abs(parts[1]) <= 180 else { return nil }
        return SunClock.Coordinate(latitude: parts[0], longitude: parts[1])
    }()
}
