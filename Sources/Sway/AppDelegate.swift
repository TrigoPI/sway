import AppKit

/// Owns one desktop-level window per screen and the menu bar item.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windows: [DesktopWindow] = []
    private var statusItem: NSStatusItem!
    private let iconTracker = DesktopIconTracker()
    private var iconFrames: [CGRect] = []
    private var showsIconAreas = false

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
            let window = DesktopWindow(screen: screen)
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
        let toggle = NSMenuItem(title: "Show Icon Areas", action: #selector(toggleIconAreas(_:)), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Sway", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc private func toggleIconAreas(_ sender: NSMenuItem) {
        showsIconAreas.toggle()
        sender.state = showsIconAreas ? .on : .off
        windows.forEach { $0.scene.showsObstacles = showsIconAreas }
    }
}
