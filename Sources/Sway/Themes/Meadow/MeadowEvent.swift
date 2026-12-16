import Foundation

/// The Meadow's small events, which come at random when the light and the
/// weather allow. `SWAY_MEADOW_EVENT=<name>` starts one at launch, to see
/// it without waiting.
enum MeadowEvent: String {
    case birds, butterflies, shootingStar, rainbow

    /// The one `SWAY_MEADOW_EVENT` names, if any.
    static let launch = ProcessInfo.processInfo.environment["SWAY_MEADOW_EVENT"].flatMap(MeadowEvent.init(rawValue:))
}
