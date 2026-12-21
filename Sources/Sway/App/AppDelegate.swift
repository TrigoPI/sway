import AppKit
import SwayEngine

/// Owns one desktop-level window per screen and the menu bar item; what they
/// show comes from the `AppModel`.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var windows: [DesktopWindow] = []
    private var statusItem: NSStatusItem!
    private let iconTracker = DesktopIconTracker()
    private var iconFrames: [CGRect] = []
    private var model: AppModel!
    private var themeItem: NSMenuItem!
    private var weatherItem: NSMenuItem!
    private var iconAreasItem: NSMenuItem!
    private var swayWindow: SwayWindowController!

    private var weather: WeatherController { model.weather }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = AppModel()
        swayWindow = SwayWindowController(model: model)
        setUpStatusItem()
        model.onAestheticChange = { [weak self] in self?.rebuildWindows() }
        model.onIconAreasChange = { [weak self] in
            guard let self else { return }
            iconAreasItem.state = model.showsIconAreas ? .on : .off
            windows.forEach { $0.scene?.showsObstacles = self.model.showsIconAreas }
        }
        model.onWeatherChange = { [weak self] in
            guard let self else { return }
            for window in windows {
                if let theme = window.scene?.theme { weather.configure(theme) }
                window.setSunCoordinate(weather.givenCoordinate)
            }
        }
        model.onLocationDenied = { [weak self] in
            // Once the alert asking for permission has gone.
            DispatchQueue.main.async { self?.model.askForLocation() }
        }
        rebuildWindows()

        iconTracker.onChange = { [weak self] frames in
            guard let self else { return }
            iconFrames = frames
            windows.forEach { $0.updateIcons(frames) }
        }
        iconTracker.start()

        if SwayWindowController.isFirstLaunch {
            swayWindow.show(.gallery)
        }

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
        let aesthetic = model.aesthetic
        weather.isActive = aesthetic == .native(.meadow)
        weatherItem.isHidden = aesthetic != .native(.meadow)
        windows = NSScreen.screens.map { screen in
            let content: DesktopWindow.Content
            switch aesthetic {
            case .native(let kind):
                let theme = kind.makeTheme()
                weather.configure(theme)
                content = .native(theme)
            case .web(let theme):
                content = .web(page: theme.page, clock: SunClock(coordinate: weather.givenCoordinate))
            }
            let window = DesktopWindow(screen: screen, content: content)
            window.updateIcons(iconFrames)
            window.scene?.showsObstacles = model.showsIconAreas
            window.orderFront(nil)
            return window
        }
    }

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Sway")

        let menu = NSMenu()

        let open = NSMenuItem(title: "Open Sway…", action: #selector(openSwayWindow(_:)), keyEquivalent: ",")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())

        let themeMenu = NSMenu()
        themeMenu.delegate = self
        themeItem = NSMenuItem(title: "Aesthetic", action: nil, keyEquivalent: "")
        themeItem.submenu = themeMenu
        menu.addItem(themeItem)

        let weatherMenu = NSMenu()
        weatherMenu.delegate = self
        weatherItem = NSMenuItem(title: "Weather", action: nil, keyEquivalent: "")
        weatherItem.submenu = weatherMenu
        menu.addItem(weatherItem)

        iconAreasItem = NSMenuItem(title: "Show Icon Areas", action: #selector(toggleIconAreas(_:)), keyEquivalent: "")
        iconAreasItem.target = self
        menu.addItem(iconAreasItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Sway", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc private func openSwayWindow(_ sender: NSMenuItem) {
        swayWindow.show()
    }

    /// Sway opened again from the Finder (or Spotlight) while it runs: it has
    /// no Dock icon, so this is how the user asks for its window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        swayWindow.show()
        return false
    }

    // MARK: - Aesthetic menu

    /// The native themes, then the web themes found in the themes folder
    /// (looked for again each time the menu opens), then what manages them.
    private func updateThemeMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        for kind in ThemeKind.allCases {
            let item = NSMenuItem(title: kind.title, action: #selector(pickNativeTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = kind.rawValue
            item.state = model.aesthetic == .native(kind) ? .on : .off
            menu.addItem(item)
        }

        model.refreshWebThemes()
        if !model.webThemes.isEmpty {
            menu.addItem(.separator())
        }
        for theme in model.webThemes {
            let item = NSMenuItem(title: theme.name, action: #selector(pickWebTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = theme.id
            item.toolTip = theme.author.map { "By \($0)" }
            item.state = model.isShown(theme) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        for (title, action) in [
            ("Import Theme…", #selector(importTheme(_:))),
            ("Open Themes Folder…", #selector(openThemesFolder(_:))),
            ("Reload Themes", #selector(reloadThemes(_:))),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
    }

    @objc private func pickNativeTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let kind = ThemeKind(rawValue: raw) else { return }
        model.show(.native(kind))
    }

    @objc private func pickWebTheme(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let theme = WebThemeLibrary.theme(id: id) else { return }
        model.show(.web(theme))
    }

    @objc private func importTheme(_ sender: NSMenuItem) {
        model.importTheme()
    }

    /// A `.sway` file opened from the Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            model.install(from: url, confirm: true)
        }
    }

    @objc private func openThemesFolder(_ sender: NSMenuItem) {
        model.openThemesFolder()
    }

    /// Loads the web theme shown again, after its files changed.
    @objc private func reloadThemes(_ sender: NSMenuItem) {
        model.reloadThemes()
    }

    // MARK: - Weather menu

    /// The Weather submenu is laid out again each time it opens, so it shows
    /// what is known now.
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === themeItem.submenu {
            updateThemeMenu(menu)
            return
        }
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
        model.askForLocation()
    }

    @objc private func useMyLocation(_ sender: NSMenuItem) {
        model.useMyLocation()
    }

    @objc private func pickWeather(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let condition = Weather.Condition(rawValue: raw) {
            model.setWeather(.forced(condition))
        } else {
            model.setWeather(.auto)
        }
    }

    @objc private func toggleIconAreas(_ sender: NSMenuItem) {
        model.showsIconAreas.toggle()
    }
}
