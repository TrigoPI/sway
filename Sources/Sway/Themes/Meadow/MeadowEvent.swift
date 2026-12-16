import Foundation

/// The Meadow's small events, which come at random when the light and the
/// weather allow. `SWAY_MEADOW_EVENT=<name>` starts one at launch, to see
/// it without waiting.
enum MeadowEvent: String {
    case birds, butterflies, shootingStar, rainbow

    /// Mixed into the events' seeds: the launch's time, so each launch
    /// draws its own, or 0 while `SWAY_TIME` fixes the clock, so a check
    /// sees the same each time.
    static let seed: UInt64 = ProcessInfo.processInfo.environment["SWAY_TIME"] != nil
        ? 0 : UInt64(Date().timeIntervalSince1970)

    /// The one `SWAY_MEADOW_EVENT` names, if any.
    static let launch = ProcessInfo.processInfo.environment["SWAY_MEADOW_EVENT"].flatMap(MeadowEvent.init(rawValue:))
}
