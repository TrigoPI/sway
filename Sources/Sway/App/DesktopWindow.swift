import AppKit
import SpriteKit
import SwayEngine

/// A borderless window that sits just above the system wallpaper and below the
/// Finder's desktop icons. It ignores the mouse so clicks still reach Finder.
/// It shows a native theme in a SpriteKit scene, or a web theme's page.
final class DesktopWindow: NSWindow {
    enum Content {
        case native(Theme)
        /// A web theme's page, and where its sun is worked out for.
        case web(page: URL, clock: SunClock)
    }

    /// The native theme's scene; nil for a web theme.
    let scene: WallpaperScene?
    private let skView: SKView?
    private let webView: WebWallpaperView?

    init(screen: NSScreen, content: Content) {
        let size = screen.frame.size
        switch content {
        case .native(let theme):
            scene = WallpaperScene(size: size, theme: theme)
            skView = SKView(frame: NSRect(origin: .zero, size: size))
            webView = nil
        case .web(let page, let clock):
            scene = nil
            skView = nil
            webView = WebWallpaperView(screen: screen, page: page, clock: clock)
        }

        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)

        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hasShadow = false
        isOpaque = true
        backgroundColor = .black
        setFrame(screen.frame, display: false)

        if let scene, let skView {
            skView.autoresizingMask = [.width, .height]
            skView.preferredFramesPerSecond = 60
            skView.ignoresSiblingOrder = true
            let screenFrame = screen.frame
            scene.pointer = { Self.mouseLocation(on: screenFrame) }
            skView.presentScene(scene)
            contentView = skView
        } else {
            contentView = webView
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(occlusionChanged),
            name: NSWindow.didChangeOcclusionStateNotification,
            object: self
        )
    }

    /// Set SWAY_IGNORE_OCCLUSION=1 to keep rendering while the desktop is
    /// hidden, so CPU use can be measured whatever is on screen.
    private static let ignoresOcclusion = ProcessInfo.processInfo.environment["SWAY_IGNORE_OCCLUSION"] == "1"

    /// Stop rendering when nothing of the desktop is visible (full-screen apps, etc.).
    @objc private func occlusionChanged() {
        guard !Self.ignoresOcclusion else { return }
        skView?.isPaused = !occlusionState.contains(.visible)
        webView?.setVisible(occlusionState.contains(.visible))
    }

    /// The mouse in the coordinates of the screen at `screenFrame` (global
    /// Cocoa coordinates), or nil when it is on another screen.
    private static func mouseLocation(on screenFrame: CGRect) -> CGPoint? {
        let global = NSEvent.mouseLocation
        guard screenFrame.contains(global) else { return nil }
        return CGPoint(x: global.x - screenFrame.minX, y: global.y - screenFrame.minY)
    }

    /// Hands the scene the icon frames that fall on this screen.
    /// - Parameter iconFrames: frames in global Cocoa coordinates.
    func updateIcons(_ iconFrames: [CGRect]) {
        let origin = frame.origin
        let icons = iconFrames
            .filter { $0.intersects(frame) }
            .map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
        scene?.obstacles = icons
        webView?.setIcons(icons)
    }

    /// Where a web theme's sun is worked out for, when the place changes.
    func setSunCoordinate(_ coordinate: SunClock.Coordinate?) {
        webView?.setSunCoordinate(coordinate)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
