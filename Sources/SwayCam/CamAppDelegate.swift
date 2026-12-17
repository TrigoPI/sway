import AppKit
import AVFoundation
import SwayEngine

/// A window showing the camera with the person cut out and a Sway theme
/// behind them, and the time each step takes.
final class CamAppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private let display = CALayer()
    private let pipeline = CameraPipeline()
    private var themeKind = CamAppDelegate.savedTheme
    private lazy var renderer = ThemeRenderer(theme: themeKind.makeTheme())
    private lazy var compositor = Compositor(commandQueue: renderer.commandQueue)
    private let camera = VirtualCamera()
    private let installer = ExtensionInstaller()
    private var themeItems: [NSMenuItem] = []
    private var cameraItems: [NSMenuItem] = []

    /// The person's motion, smoothed, and when it was last seen.
    private var pointer: CGPoint?
    private var lastMotion: TimeInterval = 0
    private var stats = Stats()

    private enum Tuning {
        /// How much of the gap to the new motion the pointer closes each frame.
        static let smoothing: CGFloat = 0.5
        /// How long the pointer stays after the person stops moving.
        static let hold: TimeInterval = 0.3
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMenu()
        setUpWindow()
        installer.onChange = { [weak self] state in
            if case .failed(let message) = state { self?.fail(message) }
        }
        installer.install()
        pipeline.onFrame = { [weak self] frame, done in
            self?.draw(frame)
            done()
        }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                if granted {
                    self.start(CameraPipeline.devices.first)
                } else {
                    self.fail("SwayCam has no access to the camera. Allow it in System Settings › Privacy & Security › Camera.")
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func start(_ device: AVCaptureDevice?) {
        guard let device else { return fail("No camera was found.") }
        do {
            try pipeline.start(device: device)
            cameraItems.forEach { $0.state = $0.representedObject as? String == device.uniqueID ? .on : .off }
        } catch {
            fail("The camera could not start: \(error.localizedDescription)")
        }
    }

    private func fail(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "SwayCam"
        alert.informativeText = message
        alert.runModal()
    }

    // MARK: - Frames

    private func draw(_ frame: CameraPipeline.Frame) {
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
                                              personOpacity: renderer.showsPersonAreas ? 0.4 : 1) else { return }
        let end = CACurrentMediaTime()

        camera.startSink()
        camera.send(output)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        display.contents = CVPixelBufferGetIOSurface(output)?.takeUnretainedValue()
        CATransaction.commit()

        stats.add(segmentation: frame.segmentationTime, render: composeStart - renderStart,
                  composite: end - composeStart)
        if let line = stats.report(at: end) {
            window.title = "SwayCam — \(themeKind.title) — \(line)"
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

    // MARK: - Window and menus

    private func setUpWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = "SwayCam"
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
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func setUpMenu() {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit SwayCam", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        main.addItem(submenu: appMenu, title: "SwayCam")

        let themeMenu = NSMenu(title: "Theme")
        themeItems = ThemeKind.allCases.enumerated().map { index, kind in
            let item = NSMenuItem(title: kind.title, action: #selector(pickTheme(_:)),
                                  keyEquivalent: index < 9 ? String(index + 1) : "")
            item.target = self
            item.representedObject = kind.rawValue
            item.state = kind == themeKind ? .on : .off
            themeMenu.addItem(item)
            return item
        }
        main.addItem(submenu: themeMenu, title: "Theme")

        let cameraMenu = NSMenu(title: "Camera")
        cameraItems = CameraPipeline.devices.map { device in
            let item = NSMenuItem(title: device.localizedName, action: #selector(pickCamera(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device.uniqueID
            cameraMenu.addItem(item)
            return item
        }
        main.addItem(submenu: cameraMenu, title: "Camera")

        let viewMenu = NSMenu(title: "View")
        let areas = NSMenuItem(title: "Show Person Areas", action: #selector(togglePersonAreas(_:)), keyEquivalent: "d")
        areas.target = self
        viewMenu.addItem(areas)
        main.addItem(submenu: viewMenu, title: "View")

        NSApp.mainMenu = main
    }

    @objc private func pickTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let kind = ThemeKind(rawValue: raw) else { return }
        themeKind = kind
        Self.savedTheme = kind
        themeItems.forEach { $0.state = $0 === sender ? .on : .off }
        renderer.setTheme(kind.makeTheme())
    }

    /// Outlines the person areas and lets the theme show through the person.
    @objc private func togglePersonAreas(_ sender: NSMenuItem) {
        renderer.showsPersonAreas.toggle()
        sender.state = renderer.showsPersonAreas ? .on : .off
    }

    @objc private func pickCamera(_ sender: NSMenuItem) {
        let id = sender.representedObject as? String
        start(CameraPipeline.devices.first { $0.uniqueID == id })
    }

    /// Kept apart from the wallpaper's own choice.
    private static var savedTheme: ThemeKind {
        get { UserDefaults.standard.string(forKey: "camTheme").flatMap(ThemeKind.init) ?? .ocean }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "camTheme") }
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
