import AppKit
import SwayEngine

/// Owns one desktop-level window per screen and the menu bar item.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var windows: [DesktopWindow] = []
    private var statusItem: NSStatusItem!
    private let iconTracker = DesktopIconTracker()
    private var iconFrames: [CGRect] = []
    private var showsIconAreas = false
    private var themeKind = ThemeKind.saved
    private var themeItems: [NSMenuItem] = []
    private let weather = WeatherController()
    private var weatherItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
        weather.onChange = { [weak self] in
            guard let self else { return }
            windows.forEach { self.weather.configure($0.scene.theme) }
        }
        weather.onLocationDenied = { [weak self] in
            // Once the alert asking for permission has gone.
            DispatchQueue.main.async { self?.askForLocation() }
        }
        rebuildWindows()

        iconTracker.onChange = { [weak self] frames in
            guard let self else { return }
            iconFrames = frames
            windows.forEach { $0.updateIcons(frames) }
        }
        iconTracker.start()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    /// The screens' frames and scales the windows were built for.
    private var screenLayout: [String] = []

    private static var currentScreenLayout: [String] {
        NSScreen.screens.map { "\($0.frame) \($0.backingScaleFactor)" }
    }

    /// macOS also sends this when nothing a window depends on changed;
    /// rebuilding then would throw away the scene (or the web theme's page).
    @objc private func screensChanged() {
        guard Self.currentScreenLayout != screenLayout else { return }
        rebuildWindows()
    }

    private func rebuildWindows() {
        screenLayout = Self.currentScreenLayout
        windows.forEach { $0.close() }
        weather.isActive = themeKind == .meadow
        weatherItem.isHidden = themeKind != .meadow
        windows = NSScreen.screens.map { screen in
            let theme = themeKind.makeTheme()
            weather.configure(theme)
            let window = DesktopWindow(screen: screen, theme: theme)
            window.updateIcons(iconFrames)
            window.scene.showsObstacles = showsIconAreas
            window.orderFront(nil)
            return window
        }
    }

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Sway")

        let menu = NSMenu()

        let themeMenu = NSMenu()
        themeItems = ThemeKind.allCases.map { kind in
            let item = NSMenuItem(title: kind.title, action: #selector(pickTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = kind.rawValue
            item.state = kind == themeKind ? .on : .off
            themeMenu.addItem(item)
            return item
        }
        let themeItem = NSMenuItem(title: "Aesthetic", action: nil, keyEquivalent: "")
        themeItem.submenu = themeMenu
        menu.addItem(themeItem)

        let weatherMenu = NSMenu()
        weatherMenu.delegate = self
        weatherItem = NSMenuItem(title: "Weather", action: nil, keyEquivalent: "")
        weatherItem.submenu = weatherMenu
        menu.addItem(weatherItem)

        let toggle = NSMenuItem(title: "Show Icon Areas", action: #selector(toggleIconAreas(_:)), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Sway", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc private func pickTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let kind = ThemeKind(rawValue: raw),
              kind != themeKind else { return }
        themeKind = kind
        ThemeKind.saved = kind
        themeItems.forEach { $0.state = $0 === sender ? .on : .off }
        rebuildWindows()
    }

    // MARK: - Weather menu

    /// The Weather submenu is laid out again each time it opens, so it shows
    /// what is known now.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === weatherItem.submenu else { return }
        menu.removeAllItems()

        var autoTitle = "Auto"
        if Weather.Override.launch == nil, let observed = weather.observed {
            autoTitle += " — \(observed.condition.title)"
        }
        let auto = NSMenuItem(title: autoTitle, action: #selector(pickWeather(_:)), keyEquivalent: "")
        auto.target = self
        auto.state = weather.choice == .auto ? .on : .off
        menu.addItem(auto)
        if weather.choice == .auto, let detail = weather.autoDetail {
            let line = NSMenuItem(title: detail, action: nil, keyEquivalent: "")
            line.isEnabled = false
            line.indentationLevel = 1
            menu.addItem(line)
        }

        menu.addItem(.separator())
        for condition in Weather.Condition.allCases {
            let item = NSMenuItem(title: condition.title, action: #selector(pickWeather(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = condition.rawValue
            item.state = weather.choice == .forced(condition) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let location = NSMenuItem(title: weather.locationTitle, action: nil, keyEquivalent: "")
        location.isEnabled = false
        menu.addItem(location)
        let set = NSMenuItem(title: "Set Location…", action: #selector(setLocation(_:)), keyEquivalent: "")
        set.target = self
        menu.addItem(set)
        if weather.place != nil {
            let mine = NSMenuItem(title: "Use My Location", action: #selector(useMyLocation(_:)), keyEquivalent: "")
            mine.target = self
            menu.addItem(mine)
        }
    }

    @objc private func setLocation(_ sender: NSMenuItem) {
        askForLocation()
    }

    @objc private func useMyLocation(_ sender: NSMenuItem) {
        weather.place = nil
    }

    /// Asks the user for a city, and looks it up.
    private func askForLocation(message: String? = nil) {
        // A menu bar app is not active: bring the alert to the front.
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Set Location"
        alert.informativeText = message
            ?? "Type a city: the Meadow theme shows its weather, sunrise and sunset."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "City"
        field.stringValue = weather.place?.name ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "Set")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        OpenMeteo.findPlace(named: name) { [weak self] result in
            switch result {
            case .success(let place):
                self?.weather.place = place
            case .failure(OpenMeteo.Failure.notFound):
                self?.askForLocation(message: "No place called “\(name)” was found. Try another spelling, or a larger city nearby.")
            case .failure:
                self?.askForLocation(message: "“\(name)” could not be looked up. Check the connection and try again.")
            }
        }
    }

    @objc private func pickWeather(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let condition = Weather.Condition(rawValue: raw) {
            weather.choice = .forced(condition)
        } else {
            weather.choice = .auto
        }
    }

    @objc private func toggleIconAreas(_ sender: NSMenuItem) {
        showsIconAreas.toggle()
        sender.state = showsIconAreas ? .on : .off
        windows.forEach { $0.scene.showsObstacles = showsIconAreas }
    }
}
