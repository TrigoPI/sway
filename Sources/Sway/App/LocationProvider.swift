import CoreLocation
import SwayEngine

/// The Mac's approximate location, from Location Services: one fix to
/// about a kilometre, asked for again only once it is old. Nothing is asked
/// (not even permission) until `request()` is called. Used on the main
/// thread only; the manager calls back there.
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    enum Status {
        /// Not asked yet.
        case idle
        case locating
        case located
        /// The user said no, or the Mac does not allow it.
        case denied
        /// Allowed, but no fix came.
        case failed
    }

    enum Tuning {
        /// How old a fix may get before it is asked for again.
        static let maxAge: TimeInterval = 3 * 3600
    }

    /// Called when `coordinate` or `status` changes.
    var onChange: (() -> Void)?

    private(set) var coordinate: SunClock.Coordinate?
    private(set) var status = Status.idle

    private var manager: CLLocationManager?
    private var fixDate: Date?
    /// Whether a fix is wanted once permission comes.
    private var wantsFix = false

    /// Asks for a fix unless a fresh one is known; the first time, asks the
    /// user for permission.
    func request() {
        if let fixDate, Date().timeIntervalSince(fixDate) < Tuning.maxAge { return }
        guard status != .locating else { return }
        wantsFix = true
        if let manager {
            locationManagerDidChangeAuthorization(manager)
        } else {
            // Its first authorization callback asks for the fix.
            let manager = CLLocationManager()
            manager.desiredAccuracy = kCLLocationAccuracyKilometer
            manager.delegate = self
            self.manager = manager
        }
    }

    /// Forgets a fix wanted but not asked for yet, so none is asked for
    /// when permission comes later.
    func cancel() {
        wantsFix = false
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .notDetermined:
            if wantsFix { manager.requestWhenInUseAuthorization() }
        case .denied, .restricted:
            set(status: .denied)
        default:
            guard wantsFix else { return }
            wantsFix = false
            set(status: .locating)
            manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        fixDate = Date()
        coordinate = SunClock.Coordinate(latitude: location.coordinate.latitude,
                                         longitude: location.coordinate.longitude)
        status = .located
        onChange?()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .denied {
            set(status: .denied)
        } else {
            NSLog("Sway: no location: %@", error.localizedDescription)
            // Keeps an older fix if there is one.
            set(status: coordinate == nil ? .failed : .located)
        }
    }

    private func set(status: Status) {
        guard status != self.status else { return }
        self.status = status
        onChange?()
    }
}
