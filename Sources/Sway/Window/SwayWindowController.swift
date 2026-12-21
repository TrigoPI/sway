import AppKit
import SwiftUI

/// The Sway window: the gallery of themes and the settings, in SwiftUI.
/// Opened from the menu (Open Sway…), when the app is opened again from the
/// Finder, and at the very first launch. One window, kept while the app
/// runs; its content is dropped when it closes, so nothing in it (previews,
/// live themes) runs or stays in memory behind it.
final class SwayWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let navigation = SwayNavigation()
    private var window: NSWindow?

    private static let introducedKey = "swayWindowIntroduced"

    init(model: AppModel) {
        self.model = model
    }

    /// Whether the window has never been shown on this Mac, so it is shown
    /// at launch once.
    static var isFirstLaunch: Bool {
        !UserDefaults.standard.bool(forKey: introducedKey)
    }

    /// Shows the window, in front, at `section` (or where it was).
    func show(_ section: SwaySection? = nil) {
        UserDefaults.standard.set(true, forKey: Self.introducedKey)
        if let section { navigation.section = section }
        let window = window ?? makeWindow()
        self.window = window
        if window.contentViewController == nil {
            let weather = model.weather
            let previews = ThemePreviews { weather.configure($0) }
            let content = NSHostingController(
                rootView: SwayWindowView(model: model, navigation: navigation)
                    .environmentObject(model)
                    .environmentObject(previews)
            )
            // The window keeps the size it has (or was given), not the
            // content's smallest.
            content.sizingOptions = []
            let frame = window.frame
            window.contentViewController = content
            window.setFrame(frame, display: false)
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Sway"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 780, height: 520)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("SwayWindow")
        return window
    }

    func windowWillClose(_ notification: Notification) {
        // Frees the previews; the next show builds the content again.
        window?.contentViewController = nil
    }
}

/// Where the window is, so the app can open it at a section.
final class SwayNavigation: ObservableObject {
    @Published var section: SwaySection = .gallery
}

enum SwaySection: String, CaseIterable, Identifiable {
    case gallery
    case webThemes
    case weather
    case general
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gallery: "Gallery"
        case .webThemes: "Web Themes"
        case .weather: "Weather"
        case .general: "General"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .gallery: "square.grid.2x2"
        case .webThemes: "globe"
        case .weather: "cloud.sun"
        case .general: "gearshape"
        case .about: "info.circle"
        }
    }
}
