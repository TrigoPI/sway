import Foundation

/// Carries the settings over from the bundle identifier Sway had up to 0.15,
/// which `UserDefaults` files them under.
enum SettingsMigration {
    private static let oldIdentifier = "local.sway.Sway"
    private static let doneKey = "settingsMigrated"

    /// Copies the old settings once, never over one already set. Call it
    /// before anything reads a setting. The old ones are left where they are.
    static func run() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        for (key, value) in defaults.persistentDomain(forName: oldIdentifier) ?? [:]
        where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: doneKey)
    }
}
