import AppKit
import SpriteKit

/// A borderless window that sits just above the system wallpaper and below the
/// Finder's desktop icons. It ignores the mouse so clicks still reach Finder.
final class DesktopWindow: NSWindow {
    let scene: WallpaperScene
    private let skView: SKView

    init(screen: NSScreen, theme: Theme) {
        scene = WallpaperScene(size: screen.frame.size, screenFrame: screen.frame, theme: theme)
        skView = SKView(frame: NSRect(origin: .zero, size: screen.frame.size))

        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)

        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hasShadow = false
        isOpaque = true
        backgroundColor = .black
        setFrame(screen.frame, display: false)

        skView.autoresizingMask = [.width, .height]
        skView.preferredFramesPerSecond = 60
        skView.ignoresSiblingOrder = true
        skView.presentScene(scene)
        contentView = skView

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
        skView.isPaused = !occlusionState.contains(.visible)
    }

    /// Hands the scene the icon frames that fall on this screen.
    /// - Parameter iconFrames: frames in global Cocoa coordinates.
    func updateIcons(_ iconFrames: [CGRect]) {
        let origin = frame.origin
        scene.obstacles = iconFrames
            .filter { $0.intersects(frame) }
            .map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
