import Foundation

/// Where the sun stands at a given moment, for a theme that follows the
/// time of day.
///
/// With a `coordinate`, the sun is the real one there (NOAA's approximation:
/// declination and equation of time, good to a fraction of a degree). Without
/// one it is a stand-in that rises and sets at fixed local times
/// (`Tuning.sunrise`, `Tuning.sunset`), so the day still looks right
/// wherever the Mac is.
///
/// The clock it reads is the wall clock, unless `SWAY_TIME` forces a time of
/// day (`SWAY_TIME=21:30`) or `SWAY_TIME_SPEED` runs it faster
/// (`SWAY_TIME_SPEED=600`), for checking how the day looks.
package struct SunClock {
    package struct Coordinate: Equatable {
        /// Degrees, north positive.
        package var latitude: Double
        /// Degrees, east positive.
        package var longitude: Double

        package init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    package struct Sun: Equatable {
        /// Degrees above the horizon; negative below it.
        package var elevation: Double
        /// From sunrise (0) to sunset (1) while the sun is up, nil otherwise.
        package var dayProgress: Double?
        /// From sunset (0) to the next sunrise (1) while it is down, nil otherwise.
        package var nightProgress: Double?
        /// Whether the sun is on its way up (from its lowest to its highest).
        package var isRising: Bool
    }

    enum Tuning {
        /// The stand-in sun's sunrise and sunset, in hours of local time.
        static let sunrise = 7.0
        static let sunset = 19.5
        /// Its elevation at its highest and lowest, in degrees.
        static let noonElevation = 55.0
        static let midnightElevation = -25.0
        /// The elevation of sunrise and sunset proper: the sun's upper edge
        /// on the horizon, refraction included.
        static let horizon = -0.833
    }

    /// Where the sun is worked out for; nil for the stand-in sun.
    package var coordinate: Coordinate?
    var calendar: Calendar = .current

    package init(coordinate: Coordinate? = nil) {
        self.coordinate = coordinate
    }

    /// What the clock reads now: the wall clock, or the time `SWAY_TIME`
    /// and `SWAY_TIME_SPEED` set.
    package func now() -> Date { Override.launch.date(from: Date(), calendar: calendar) }

    package func sun(at date: Date) -> Sun {
        if let coordinate {
            return Self.realSun(at: date, coordinate: coordinate)
        }
        return syntheticSun(at: date)
    }

    // MARK: - The moon

    enum Moon {
        /// A new moon: 6 January 2000, 18:14 UTC.
        static let newMoon = Date(timeIntervalSince1970: 947_182_440)
        /// The mean synodic month, in days.
        static let month = 29.530588853
    }

    /// The moon's phase at `date`: 0 at new moon, 0.5 full, waxing below 0.5,
    /// waning above. The mean month from a known new moon: within a day of
    /// the real phase, plenty for a picture.
    package static func moonPhase(at date: Date) -> Double {
        let days = date.timeIntervalSince(Moon.newMoon) / 86400
        let phase = (days / Moon.month).truncatingRemainder(dividingBy: 1)
        return phase < 0 ? phase + 1 : phase
    }

    // MARK: - The stand-in sun

    /// The sun as `cos` of an hour angle, offset so it peaks at
    /// `noonElevation` and bottoms at `midnightElevation`; the hour angle
    /// runs at one pace by day and another by night, so it crosses the
    /// horizon at exactly `sunrise` and `sunset`.
    private func syntheticSun(at date: Date) -> Sun {
        let parts = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let hours = Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60
            + (Double(parts.second ?? 0) + Double(parts.nanosecond ?? 0) / 1e9) / 3600

        let amplitude = (Tuning.noonElevation - Tuning.midnightElevation) / 2
        let offset = (Tuning.noonElevation + Tuning.midnightElevation) / 2
        // The hour angle (radians from noon) where the elevation is the horizon's.
        let rise = acos((Tuning.horizon - offset) / amplitude)
        let dayLength = Tuning.sunset - Tuning.sunrise
        let nightLength = 24 - dayLength

        let angle: Double
        var sun = Sun(elevation: 0, dayProgress: nil, nightProgress: nil, isRising: false)
        let sinceRise = (hours - Tuning.sunrise + 24).truncatingRemainder(dividingBy: 24)
        if sinceRise < dayLength {
            let progress = sinceRise / dayLength
            angle = -rise + 2 * rise * progress
            sun.dayProgress = progress
            sun.isRising = progress < 0.5
        } else {
            let progress = (sinceRise - dayLength) / nightLength
            angle = rise + (2 * .pi - 2 * rise) * progress
            sun.nightProgress = progress
            sun.isRising = progress >= 0.5
        }
        sun.elevation = offset + amplitude * cos(angle)
        return sun
    }

    // MARK: - The real sun

    /// NOAA's solar position: https://gml.noaa.gov/grad/solcalc/calcdetails.html
    private static func realSun(at date: Date, coordinate: Coordinate) -> Sun {
        let latitude = coordinate.latitude * .pi / 180
        let (declination, equationOfTime) = solarDeclinationAndEquationOfTime(at: date)

        // True solar time, in minutes from UTC midnight.
        let utcMinutes = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86400) / 60
        let solarMinutes = utcMinutes + equationOfTime + 4 * coordinate.longitude
        let hourAngle = (solarMinutes / 4 - 180) * .pi / 180

        let sinElevation = sin(latitude) * sin(declination)
            + cos(latitude) * cos(declination) * cos(hourAngle)
        var sun = Sun(elevation: asin(min(max(sinElevation, -1), 1)) * 180 / .pi,
                      dayProgress: nil, nightProgress: nil, isRising: false)

        // The hour angle of sunrise and sunset, from noon.
        let cosRise = (sin(Tuning.horizon * .pi / 180) - sin(latitude) * sin(declination))
            / (cos(latitude) * cos(declination))
        // Hours from local solar noon, -12..<12.
        var fromNoon = (solarMinutes / 60 - 12).truncatingRemainder(dividingBy: 24)
        if fromNoon < -12 { fromNoon += 24 }
        if fromNoon >= 12 { fromNoon -= 24 }
        sun.isRising = fromNoon < 0

        if cosRise <= -1 {
            // The midnight sun: a day running from one solar midnight to the next.
            sun.dayProgress = (fromNoon + 12) / 24
        } else if cosRise >= 1 {
            // The polar night.
            sun.nightProgress = fromNoon < 0 ? (fromNoon + 24) / 24 : fromNoon / 24
        } else {
            let halfDay = acos(cosRise) * 12 / .pi
            if abs(fromNoon) < halfDay {
                sun.dayProgress = (fromNoon + halfDay) / (2 * halfDay)
            } else {
                let sinceSet = fromNoon >= halfDay ? fromNoon - halfDay : fromNoon + 24 - halfDay
                sun.nightProgress = sinceSet / (24 - 2 * halfDay)
            }
        }
        return sun
    }

    /// The sun's declination (radians) and the equation of time (minutes).
    private static func solarDeclinationAndEquationOfTime(at date: Date) -> (Double, Double) {
        let julianDay = date.timeIntervalSince1970 / 86400 + 2_440_587.5
        let t = (julianDay - 2_451_545) / 36525
        let degrees = Double.pi / 180

        let meanLongitude = (280.46646 + t * (36000.76983 + t * 0.0003032))
            .truncatingRemainder(dividingBy: 360)
        let meanAnomaly = 357.52911 + t * (35999.05029 - 0.0001537 * t)
        let eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let m = meanAnomaly * degrees
        let center = sin(m) * (1.914602 - t * (0.004817 + 0.000014 * t))
            + sin(2 * m) * (0.019993 - 0.000101 * t) + sin(3 * m) * 0.000289
        let trueLongitude = meanLongitude + center
        let omega = 125.04 - 1934.136 * t
        let apparentLongitude = trueLongitude - 0.00569 - 0.00478 * sin(omega * degrees)
        let meanObliquity = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let obliquity = meanObliquity + 0.00256 * cos(omega * degrees)

        let declination = asin(sin(obliquity * degrees) * sin(apparentLongitude * degrees))

        let y = pow(tan(obliquity * degrees / 2), 2)
        let l = meanLongitude * degrees
        let equation = y * sin(2 * l) - 2 * eccentricity * sin(m)
            + 4 * eccentricity * y * sin(m) * cos(2 * l)
            - 0.5 * y * y * sin(4 * l) - 1.25 * eccentricity * eccentricity * sin(2 * m)
        return (declination, 4 * equation / degrees)
    }

    // MARK: - Testing the day

    /// `SWAY_TIME` and `SWAY_TIME_SPEED`, read once at launch.
    struct Override {
        /// Seconds into the local day to show, held still.
        var timeOfDay: Double?
        /// How many times faster than real time the clock runs, from launch.
        var speed: Double?
        let start = Date()

        static let launch = Override(environment: ProcessInfo.processInfo.environment)

        init(environment: [String: String]) {
            if let text = environment["SWAY_TIME"] {
                let parts = text.split(separator: ":").compactMap { Double($0) }
                if (1...3).contains(parts.count), parts.allSatisfy({ $0 >= 0 }) {
                    timeOfDay = parts.enumerated().reduce(0) { $0 + $1.element * pow(60, Double(2 - $1.offset)) }
                        .truncatingRemainder(dividingBy: 86400)
                }
            }
            if let text = environment["SWAY_TIME_SPEED"], let value = Double(text), value > 0 {
                speed = value
            }
        }

        func date(from now: Date, calendar: Calendar) -> Date {
            guard timeOfDay != nil || speed != nil else { return now }
            // From that time today, or from launch; held still, or running
            // `speed` times faster.
            let base = timeOfDay.map { calendar.startOfDay(for: start).addingTimeInterval($0) } ?? start
            let pace = speed ?? (timeOfDay == nil ? 1 : 0)
            return base.addingTimeInterval(now.timeIntervalSince(start) * pace)
        }
    }
}
