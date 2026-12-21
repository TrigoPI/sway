import AppKit
import SwayEngine

/// Knows the weather the Meadow theme shows and where it is, and hands both
/// to every Meadow theme: the weather picked in the menu (Auto or a forced
/// one), and the coordinate the sun is worked out for.
///
/// `SWAY_WEATHER` wins over both choices, for checking how each weather looks.
/// While the Meadow theme shows Auto, the real weather is looked up on
/// Open-Meteo every `Tuning.refresh`, on wake, and when the coordinate
/// changes; nothing is looked up otherwise. Used on the main thread only.
final class WeatherController {
    enum Tuning {
        /// How often the weather is looked up.
        static let refresh: TimeInterval = 20 * 60
        /// The waits before trying again after a failure, then the last one
        /// over and over.
        static let retries: [TimeInterval] = [5 * 60, 10 * 60, 20 * 60]
        /// How long after waking to look, once the network is back.
        static let afterWake: TimeInterval = 10
    }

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
    /// How warm it is, in degrees Celsius, once known.
    private(set) var temperature: Double?

    /// The coordinate (rounded) last looked up.
    private var attemptedAt: SunClock.Coordinate?
    /// When to look up the weather next; nil for at once.
    private var nextLookUp: Date?
    private var failures = 0
    private var isLookingUp = false
    private var timer: Timer?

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
            schedule()
            onChange?()
        }
        updateCoordinate()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    /// The weather to show.
    var weather: Weather {
        if let launch = Weather.Override.launch { return launch }
        switch choice {
        case .forced(let condition): return Weather(condition)
        case .auto: return observed ?? .clear
        }
    }

    /// Where a theme that follows the sun without the weather (the Ocean,
    /// the Mountains, web themes) sees it: only a place already given, so it never asks
    /// Location Services and fetches nothing.
    var givenCoordinate: SunClock.Coordinate? {
        Self.launchCoordinate ?? place?.coordinate
    }

    /// Hands a theme the weather and the coordinate, if it follows them.
    /// Call it before the theme is built, so they show at once.
    func configure(_ theme: Theme) {
        if let ocean = theme as? OceanTheme {
            ocean.clock.coordinate = givenCoordinate
        }
        if let mountains = theme as? MountainsTheme {
            mountains.clock.coordinate = givenCoordinate
        }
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

    /// The line under Auto: where the weather is for, and how warm it is.
    var autoDetail: String? {
        guard let placeName else { return nil }
        guard let temperature, observed != nil else { return placeName }
        let formatter = MeasurementFormatter()
        formatter.numberFormatter.maximumFractionDigits = 0
        return placeName + " · " + formatter.string(from: Measurement(value: temperature, unit: UnitTemperature.celsius))
    }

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
    /// `SWAY_LOCATION` says where (a fresh fix is not asked again), then
    /// looks up the weather when due.
    private func refresh() {
        updateCoordinate()
        if wantsLocation, Self.launchCoordinate == nil, place == nil {
            location.request()
        } else {
            location.cancel()
        }
        schedule()
    }

    // MARK: - The weather

    /// Looks the weather up now if it is due, or sets a timer for when it
    /// is; stops the timer when the weather is not wanted.
    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard wantsLocation, let coordinate, !isLookingUp else { return }
        // A new place is looked up at once.
        if OpenMeteo.coarse(coordinate) != attemptedAt {
            nextLookUp = nil
            failures = 0
        }
        let wait = nextLookUp.map { $0.timeIntervalSinceNow } ?? 0
        guard wait > 0 else {
            lookUp(at: coordinate)
            return
        }
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in self?.refresh() }
        timer.tolerance = min(wait * 0.1, 60)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func lookUp(at coordinate: SunClock.Coordinate) {
        isLookingUp = true
        let target = OpenMeteo.coarse(coordinate)
        attemptedAt = target
        OpenMeteo.forecast(at: target) { [weak self] result in
            guard let self else { return }
            isLookingUp = false
            switch result {
            case .success(let forecast):
                failures = 0
                nextLookUp = Date().addingTimeInterval(Tuning.refresh)
                // A coordinate that changed meanwhile is looked up next.
                if let now = self.coordinate, OpenMeteo.coarse(now) == target {
                    observed = forecast.weather
                    temperature = forecast.temperature
                    onChange?()
                }
            case .failure(let error):
                NSLog("Sway: no weather: %@", error.localizedDescription)
                // The last weather stays.
                nextLookUp = Date().addingTimeInterval(Tuning.retries[min(failures, Tuning.retries.count - 1)])
                failures += 1
            }
            schedule()
        }
    }

    @objc private func didWake() {
        failures = 0
        nextLookUp = Date().addingTimeInterval(Tuning.afterWake)
        schedule()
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
