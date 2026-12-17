import AppKit
import AVFoundation
import os
import ServiceManagement
import SwayEngine

/// SwayCam, in the menu bar: it films you, cuts you out over a Sway theme
/// and feeds that to the Sway Camera, which calls can pick.
///
/// It films only while an app uses the Sway Camera or the preview window is
/// open; the rest of the time the camera is off and nothing runs.
final class CamAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let cameraMenu = NSMenu(title: "Camera")
    private let loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleOpenAtLogin(_:)), keyEquivalent: "")
    private var themeItems: [NSMenuItem] = []
    private var qualityItems: [NSMenuItem] = []
    private var window: NSWindow?
    private let display = CALayer()

    private let pipeline = CameraPipeline()
    private let camera = VirtualCamera()
    private let installer = ExtensionInstaller()
    private var themeKind = CamAppDelegate.savedTheme
    private lazy var renderer = ThemeRenderer(theme: themeKind.makeTheme())
    private lazy var compositor = Compositor(commandQueue: renderer.commandQueue)
    private var showsPersonAreas = false

    private var filming = false
    private var cameraAllowed = false
    private var statsLine: String?

    /// The person's motion, smoothed, and when it was last seen.
    private var pointer: CGPoint?
    private var lastMotion: TimeInterval = 0
    private var stats = Stats()

    /// Each second's stats while filming: `log stream --predicate 'subsystem == "io.github.trigopi.sway.cam"'`.
    private static let log = Logger(subsystem: "io.github.trigopi.sway.cam", category: "stats")

    private enum Tuning {
        /// How much of the gap to the new motion the pointer closes each frame.
        static let smoothing: CGFloat = 0.5
        /// How long the pointer stays after the person stops moving.
        static let hold: TimeInterval = 0.3
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        pipeline.quality = Self.savedQuality
        setUpStatusItem()
        pipeline.onFrame = { [weak self] frame, done in
            self?.draw(frame)
            done()
        }
        camera.onInUseChange = { [weak self] _ in self?.update() }
        installer.onChange = { [weak self] state in
            if state == .needsApproval { self?.askForApproval() }
            self?.updateStatus()
        }
        installer.install()

        // Asked now, not when a call starts.
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                self.cameraAllowed = granted
                if !granted {
                    self.alert("SwayCam has no access to the camera. Allow it in System Settings › Privacy & Security › Camera.")
                }
                self.update()
            }
        }
    }

    // MARK: - Filming on demand

    /// Films while an app uses the Sway Camera or the preview is open, and
    /// feeds the camera only while an app uses it.
    private func update() {
        let wanted = cameraAllowed && (camera.inUse || window?.isVisible == true)
        if wanted && !filming {
            guard let device = Self.savedDevice ?? CameraPipeline.devices.first else {
                updateStatus()
                return
            }
            do {
                try pipeline.start(device: device)
                filming = true
                stats = Stats()
            } catch {
                alert("The camera could not start: \(error.localizedDescription)")
            }
        } else if !wanted && filming {
            pipeline.stop()
            filming = false
            pointer = nil
            statsLine = nil
            display.contents = nil
        }
        if camera.inUse && filming {
            camera.startSink()
        } else {
            camera.stopSink()
        }
        updateStatus()
    }

    // MARK: - Frames

    private func draw(_ frame: CameraPipeline.Frame) {
        guard filming else { return }
        let now = CACurrentMediaTime()
        let mapping = SceneMapping(frameSize: CGSize(
            width: CVPixelBufferGetWidth(frame.camera), height: CVPixelBufferGetHeight(frame.camera)
        ))
        followMotion(frame.motion.map(mapping.point), at: now)
        renderer.personAreas = frame.silhouette.map(mapping.rect)

        let renderStart = CACurrentMediaTime()
        let background = renderer.render(at: now)
        let composeStart = CACurrentMediaTime()
        guard let output = compositor.compose(camera: frame.camera, mask: frame.mask, background: background,
                                              personOpacity: showsPersonAreas ? 0.4 : 1) else { return }
        let end = CACurrentMediaTime()

        if camera.inUse { camera.send(output) }
        if window?.isVisible == true {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            display.contents = CVPixelBufferGetIOSurface(output)?.takeUnretainedValue()
            CATransaction.commit()
        }

        stats.add(segmentation: frame.segmentationTime, render: composeStart - renderStart,
                  composite: end - composeStart)
        if let line = stats.report(at: end) {
            statsLine = line
            Self.log.info("\(self.camera.inUse ? "call" : "preview", privacy: .public): \(line, privacy: .public)")
            updateStatus()
        }
    }

    /// Hands the theme the person's motion as its pointer, in scene points.
    private func followMotion(_ target: CGPoint?, at time: TimeInterval) {
        if let target {
            if let current = pointer {
                pointer = CGPoint(x: current.x + (target.x - current.x) * Tuning.smoothing,
                                  y: current.y + (target.y - current.y) * Tuning.smoothing)
            } else {
                pointer = target
            }
            lastMotion = time
        } else if time - lastMotion > Tuning.hold {
            pointer = nil
        }
        renderer.pointer = pointer
    }

    // MARK: - Status

    private func updateStatus() {
        let state: String
        switch installer.state {
        case .idle, .installing: state = "Installing the Sway Camera…"
        case .needsApproval: state = "Allow the Sway Camera in System Settings"
        case .failed(let message): state = message
        case .installed:
            if !cameraAllowed {
                state = "No access to the camera"
            } else if camera.inUse {
                state = "Sway Camera in use"
            } else if !camera.isInstalled {
                state = "Waiting for the Sway Camera…"
            } else {
                state = "Sway Camera ready, not in use"
            }
        }
        statusLine.title = state
        let title = ["SwayCam", themeKind.title, filming ? statsLine : nil].compactMap { $0 }.joined(separator: " — ")
        window?.title = title
        statusItem.button?.toolTip = filming ? "\(state) — \(statsLine ?? "")" : state
        statusItem.button?.appearsDisabled = !camera.inUse
    }

    private func askForApproval() {
        let alert = NSAlert()
        alert.messageText = "Allow the Sway Camera"
        alert.informativeText = "macOS asks you to allow SwayCam's camera once: in System Settings › General › Login Items & Extensions › Camera Extensions, turn on SwayCam."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func alert(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "SwayCam"
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }

    // MARK: - Preview window

    @objc private func showPreview(_ sender: Any?) {
        if window == nil { window = makeWindow() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        update()
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { self.update() }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentAspectRatio = NSSize(width: 16, height: 9)
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        display.contentsGravity = .resizeAspect
        // The camera's frame is not mirrored; a preview of oneself is.
        display.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        display.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        display.frame = view.bounds
        view.layer?.addSublayer(display)
        window.contentView = view
        window.center()
        return window
    }

    // MARK: - Menu

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "camera.aperture", accessibilityDescription: "SwayCam")

        let menu = NSMenu()
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())

        let themeMenu = NSMenu(title: "Theme")
        themeItems = ThemeKind.allCases.map { kind in
            let item = NSMenuItem(title: kind.title, action: #selector(pickTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = kind.rawValue
            item.state = kind == themeKind ? .on : .off
            themeMenu.addItem(item)
            return item
        }
        menu.addItem(submenu: themeMenu, title: "Theme")

        cameraMenu.delegate = self
        menu.addItem(submenu: cameraMenu, title: "Camera")

        let qualityMenu = NSMenu(title: "Cut-Out")
        qualityItems = CameraPipeline.Quality.allCases.map { quality in
            let item = NSMenuItem(title: quality.title, action: #selector(pickQuality(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = quality.rawValue
            item.state = quality == pipeline.quality ? .on : .off
            qualityMenu.addItem(item)
            return item
        }
        menu.addItem(submenu: qualityMenu, title: "Cut-Out")

        let preview = NSMenuItem(title: "Show Preview", action: #selector(showPreview(_:)), keyEquivalent: "")
        preview.target = self
        menu.addItem(preview)
        let areas = NSMenuItem(title: "Show Person Areas", action: #selector(togglePersonAreas(_:)), keyEquivalent: "")
        areas.target = self
        menu.addItem(areas)

        menu.addItem(.separator())
        loginItem.target = self
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(loginItem)
        menu.addItem(NSMenuItem(title: "Quit SwayCam", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        updateStatus()
    }

    /// The cameras change as they are plugged in: listed afresh each time.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === cameraMenu else { return }
        menu.removeAllItems()
        let current = Self.savedDevice ?? CameraPipeline.devices.first
        for device in CameraPipeline.devices {
            let item = NSMenuItem(title: device.localizedName, action: #selector(pickCamera(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device.uniqueID
            item.state = device.uniqueID == current?.uniqueID ? .on : .off
            menu.addItem(item)
        }
    }

    @objc private func pickTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let kind = ThemeKind(rawValue: raw) else { return }
        themeKind = kind
        Self.savedTheme = kind
        themeItems.forEach { $0.state = $0 === sender ? .on : .off }
        renderer.setTheme(kind.makeTheme())
        updateStatus()
    }

    @objc private func pickQuality(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let quality = CameraPipeline.Quality(rawValue: raw) else { return }
        pipeline.quality = quality
        UserDefaults.standard.set(raw, forKey: "camQuality")
        qualityItems.forEach { $0.state = $0 === sender ? .on : .off }
    }

    /// Outlines the person areas and lets the theme show through the person.
    @objc private func togglePersonAreas(_ sender: NSMenuItem) {
        showsPersonAreas.toggle()
        renderer.showsPersonAreas = showsPersonAreas
        sender.state = showsPersonAreas ? .on : .off
    }

    @objc private func pickCamera(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let device = CameraPipeline.devices.first(where: { $0.uniqueID == id }) else { return }
        UserDefaults.standard.set(id, forKey: "camDevice")
        if filming {
            try? pipeline.start(device: device)
        }
    }

    @objc private func toggleOpenAtLogin(_ sender: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            alert("SwayCam could not change whether it opens at login: \(error.localizedDescription)")
        }
        sender.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    /// Kept apart from the wallpaper's own choice.
    private static var savedTheme: ThemeKind {
        get { UserDefaults.standard.string(forKey: "camTheme").flatMap(ThemeKind.init) ?? .ocean }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "camTheme") }
    }

    /// `SWAY_CAM_QUALITY=fast|balanced` overrides the menu's choice, to measure.
    private static var savedQuality: CameraPipeline.Quality {
        let raw = ProcessInfo.processInfo.environment["SWAY_CAM_QUALITY"]
            ?? UserDefaults.standard.string(forKey: "camQuality")
        return raw.flatMap(CameraPipeline.Quality.init) ?? .fast
    }

    /// The camera picked in the menu, while it is plugged in.
    private static var savedDevice: AVCaptureDevice? {
        let id = UserDefaults.standard.string(forKey: "camDevice")
        return CameraPipeline.devices.first { $0.uniqueID == id }
    }
}

/// From the camera's image, 0…1 from its top-left, to the scene's points,
/// from the bottom-left: through the part of the camera's image that fills
/// the Sway Camera's frame, then the part of the scene that does.
private struct SceneMapping {
    let cameraCrop: CGRect
    let cameraSize: CGSize
    let sceneCrop: CGRect

    init(frameSize: CGSize) {
        cameraSize = frameSize
        cameraCrop = Compositor.crop(of: frameSize, toFill: Compositor.outputSize)
        let scale = CGFloat(ThemeRenderer.scale)
        sceneCrop = Compositor.crop(
            of: CGSize(width: ThemeRenderer.sceneSize.width * scale, height: ThemeRenderer.sceneSize.height * scale),
            toFill: Compositor.outputSize
        )
    }

    func point(_ p: CGPoint) -> CGPoint {
        let scale = CGFloat(ThemeRenderer.scale)
        let u = (p.x * cameraSize.width - cameraCrop.minX) / cameraCrop.width
        let v = (p.y * cameraSize.height - cameraCrop.minY) / cameraCrop.height
        return CGPoint(x: (sceneCrop.minX + u * sceneCrop.width) / scale,
                       y: (sceneCrop.minY + (1 - v) * sceneCrop.height) / scale)
    }

    func rect(_ r: CGRect) -> CGRect {
        let a = point(CGPoint(x: r.minX, y: r.minY))
        let b = point(CGPoint(x: r.maxX, y: r.maxY))
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
}

private extension NSMenu {
    func addItem(submenu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        addItem(item)
    }
}

/// Average time of each step and the process's CPU, once a second.
private struct Stats {
    private var frames = 0
    private var segmentation: TimeInterval = 0
    private var render: TimeInterval = 0
    private var composite: TimeInterval = 0
    private var since: TimeInterval = CACurrentMediaTime()
    private var cpuSince = Stats.cpuTime()

    mutating func add(segmentation: TimeInterval, render: TimeInterval, composite: TimeInterval) {
        frames += 1
        self.segmentation += segmentation
        self.render += render
        self.composite += composite
    }

    mutating func report(at time: TimeInterval) -> String? {
        let elapsed = time - since
        guard elapsed >= 1, frames > 0 else { return nil }
        let cpu = Stats.cpuTime()
        let n = Double(frames)
        let line = String(
            format: "%.0f fps · segment %.1f ms · render %.1f ms · composite %.1f ms · CPU %.0f%%",
            n / elapsed, segmentation / n * 1000, render / n * 1000, composite / n * 1000,
            (cpu - cpuSince) / elapsed * 100
        )
        self = Stats()
        since = time
        cpuSince = cpu
        return line
    }

    /// User and system time this process has used, in seconds.
    private static func cpuTime() -> TimeInterval {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> TimeInterval { TimeInterval(t.tv_sec) + TimeInterval(t.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}
