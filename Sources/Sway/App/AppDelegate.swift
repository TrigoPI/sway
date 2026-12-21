import AppKit
import SwayEngine
import UniformTypeIdentifiers

/// Owns one desktop-level window per screen and the menu bar item.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var windows: [DesktopWindow] = []
    private var statusItem: NSStatusItem!
    private let iconTracker = DesktopIconTracker()
    private var iconFrames: [CGRect] = []
    private var showsIconAreas = false
    /// Read once the bundled web themes are installed, so one saved is found.
    private var aesthetic = Aesthetic.native(.dots)
    private var themeItem: NSMenuItem!
    private let weather = WeatherController()
    private var weatherItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        WebThemeLibrary.installTemplates()
        aesthetic = .saved
        setUpStatusItem()
        weather.onChange = { [weak self] in
            guard let self else { return }
            for window in windows {
                if let theme = window.scene?.theme { weather.configure(theme) }
                window.setSunCoordinate(weather.givenCoordinate)
            }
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
            window.scene?.showsObstacles = showsIconAreas
            window.orderFront(nil)
            return window
        }
    }

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Sway")

        let menu = NSMenu()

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

        let toggle = NSMenuItem(title: "Show Icon Areas", action: #selector(toggleIconAreas(_:)), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Sway", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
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
            item.state = aesthetic == .native(kind) ? .on : .off
            menu.addItem(item)
        }

        let webThemes = WebThemeLibrary.themes()
        if !webThemes.isEmpty {
            menu.addItem(.separator())
        }
        for theme in webThemes {
            let item = NSMenuItem(title: theme.name, action: #selector(pickWebTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = theme.id
            item.toolTip = theme.author.map { "By \($0)" }
            if case .web(let current) = aesthetic, current.page == theme.page {
                item.state = .on
            }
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
        show(.native(kind))
    }

    @objc private func pickWebTheme(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let theme = WebThemeLibrary.theme(id: id) else { return }
        show(.web(theme))
    }

    private func show(_ new: Aesthetic) {
        guard new != aesthetic else { return }
        aesthetic = new
        Aesthetic.saved = new
        rebuildWindows()
    }

    // MARK: - Installing web themes

    /// Picks a theme's folder or `.sway` file and installs it.
    @objc private func importTheme(_ sender: NSMenuItem) {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.title = "Import Theme"
        panel.message = "Choose a theme’s folder (with an index.html) or a .sway file."
        panel.prompt = "Import"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.folder, WebThemeInstaller.fileType, .zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        install(from: url, confirm: false)
    }

    /// A `.sway` file opened from the Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            install(from: url, confirm: true)
        }
    }

    /// Installs the theme at `url` and shows it. A theme is code, run
    /// offline in its own folder: one opened from the Finder is installed
    /// only once the user agrees.
    private func install(from url: URL, confirm: Bool) {
        NSApp.activate()
        let candidate: WebThemeInstaller.Candidate
        do {
            candidate = try WebThemeInstaller.prepare(url)
        } catch {
            alert("“\(url.lastPathComponent)” is not a Sway theme.", error.localizedDescription)
            return
        }

        var question: String?
        if candidate.replacesExisting {
            question = "A theme called “\(candidate.id)” is installed already. Replace it with this one?"
        } else if confirm {
            question = "Install the theme “\(candidate.name)”? A theme is a web page: it runs offline and reads only its own files."
        }
        if let question {
            let ask = NSAlert()
            ask.messageText = question
            ask.addButton(withTitle: candidate.replacesExisting ? "Replace" : "Install")
            ask.addButton(withTitle: "Cancel")
            guard ask.runModal() == .alertFirstButtonReturn else {
                candidate.discard()
                return
            }
        }

        do {
            let theme = try WebThemeInstaller.install(candidate)
            // Show it even when it replaced the theme on screen.
            aesthetic = .native(ThemeKind.saved)
            show(.web(theme))
        } catch {
            alert("“\(candidate.name)” could not be installed.", error.localizedDescription)
        }
    }

    private func alert(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }

    @objc private func openThemesFolder(_ sender: NSMenuItem) {
        WebThemeLibrary.ensureFolder()
        NSWorkspace.shared.open(WebThemeLibrary.folder)
    }

    /// Loads the web theme shown again, after its files changed.
    @objc private func reloadThemes(_ sender: NSMenuItem) {
        guard case .web(let theme) = aesthetic else { return }
        if theme.page == WebWallpaperView.pageOverride?.standardizedFileURL {
            rebuildWindows()
        } else if let fresh = WebThemeLibrary.theme(id: theme.id) {
            aesthetic = .web(fresh)
            rebuildWindows()
        } else {
            show(.native(ThemeKind.saved))
        }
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
        windows.forEach { $0.scene?.showsObstacles = showsIconAreas }
    }
}
