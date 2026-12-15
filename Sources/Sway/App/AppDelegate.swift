import AppKit

/// Owns one desktop-level window per screen and the menu bar item.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windows: [DesktopWindow] = []
    private var statusItem: NSStatusItem!
    private let iconTracker = DesktopIconTracker()
    private var iconFrames: [CGRect] = []
    private var showsIconAreas = false
    private var themeKind = ThemeKind.saved
    private var themeItems: [NSMenuItem] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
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

    @objc private func screensChanged() {
        rebuildWindows()
    }

    private func rebuildWindows() {
        windows.forEach { $0.close() }
        windows = NSScreen.screens.map { screen in
            let window = DesktopWindow(screen: screen, theme: themeKind.makeTheme())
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

    @objc private func toggleIconAreas(_ sender: NSMenuItem) {
        showsIconAreas.toggle()
        sender.state = showsIconAreas ? .on : .off
        windows.forEach { $0.scene.showsObstacles = showsIconAreas }
    }
}
