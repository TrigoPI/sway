import AppKit
import CoreLocation
import ServiceManagement
import SwiftUI

/// Opening at login, what Sway is allowed to do, and the icon areas.
struct GeneralSettingsView: View {
    @ObservedObject var model: AppModel
    @State private var opensAtLogin = LoginItem.isEnabled
    @State private var loginNeedsApproval = LoginItem.needsApproval
    @State private var loginFailure: String?
    @State private var finder = Permissions.finder
    @State private var location = Permissions.location

    var body: some View {
        SectionPage(title: "General") {
            SettingsGroup {
                SettingsRow(
                    symbol: "power",
                    tint: .green,
                    title: "Open Sway at login",
                    detail: loginFailure ?? (loginNeedsApproval ? "Allow Sway in System Settings › General › Login Items." : "Your wallpaper is back as soon as you log in."),
                    showsDivider: false
                ) {
                    if loginNeedsApproval {
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    Toggle("", isOn: loginBinding)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }

            SettingsGroup(
                title: "Permissions",
                footer: "Location is asked only while the Meadow shows the real weather; typing a city in Weather does without it."
            ) {
                SettingsRow(symbol: "folder", tint: .blue, title: "Finder", detail: "Your icons’ places, so the themes flow around them.") {
                    PermissionBadge(state: finder)
                    if finder != .allowed {
                        Button("Open Settings") { Permissions.openAutomationSettings() }
                    }
                }
                SettingsRow(symbol: "location", tint: .indigo, title: "Location", detail: "The Meadow’s real weather, sunrise and sunset.", showsDivider: false) {
                    PermissionBadge(state: location)
                    if location == .denied {
                        Button("Open Settings") { Permissions.openLocationSettings() }
                    }
                }
            }

            SettingsGroup(
                title: "Advanced",
                footer: "Outlines the areas the native themes keep clear around your icons, to check they line up."
            ) {
                SettingsRow(symbol: "rectangle.dashed", tint: .pink, title: "Show icon areas", showsDivider: false) {
                    Toggle("", isOn: $model.showsIconAreas)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .onAppear(perform: refresh)
    }

    private var loginBinding: Binding<Bool> {
        Binding(
            get: { opensAtLogin },
            set: { wanted in
                loginFailure = LoginItem.set(wanted)
                refresh()
            }
        )
    }

    /// Reads again what may have changed in System Settings meanwhile.
    private func refresh() {
        opensAtLogin = LoginItem.isEnabled
        loginNeedsApproval = LoginItem.needsApproval
        finder = Permissions.finder
        location = Permissions.location
    }
}

/// Sway as a login item (`SMAppService.mainApp`).
enum LoginItem {
    static var isEnabled: Bool {
        let status = SMAppService.mainApp.status
        return status == .enabled || status == .requiresApproval
    }

    static var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    /// Registers or unregisters Sway.
    /// - Returns: what went wrong, to show, or nil.
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            NSLog("Sway: login item: %@", error.localizedDescription)
            return "This didn’t work: \(error.localizedDescription)"
        }
    }
}

/// What Sway is allowed to do, read without ever asking the user.
enum Permissions {
    enum State: Equatable {
        case allowed
        case denied
        /// Not asked yet: macOS asks the first time it is needed.
        case notAsked
        case unknown

        var label: String {
            switch self {
            case .allowed: "Allowed"
            case .denied: "Not allowed"
            case .notAsked: "Not asked yet"
            case .unknown: "Unknown"
            }
        }

        var color: Color {
            switch self {
            case .allowed: .green
            case .denied: .red
            case .notAsked, .unknown: .secondary
            }
        }
    }

    /// Whether Sway may ask Finder where the icons are (Automation).
    static var finder: State {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        guard let address = target.aeDesc else { return .unknown }
        let status = AEDeterminePermissionToAutomateTarget(address, typeWildCard, typeWildCard, false)
        switch Int(status) {
        case Int(noErr): return .allowed
        case -1743: return .denied // errAEEventNotPermitted
        case -1744: return .notAsked // errAEEventWouldRequireUserConsent
        default: return .unknown // Finder not running, for one
        }
    }

    static var location: State {
        switch CLLocationManager().authorizationStatus {
        case .authorized, .authorizedAlways: .allowed
        case .denied, .restricted: .denied
        case .notDetermined: .notAsked
        @unknown default: .unknown
        }
    }

    static func openAutomationSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
    }

    static func openLocationSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
    }

    private static func open(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}

/// A permission's state, as a small coloured label.
private struct PermissionBadge: View {
    let state: Permissions.State

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(state.color).frame(width: 7, height: 7)
            Text(state.label)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
