import AppKit
import SpriteKit

/// The animated wallpaper for one screen. It runs the frame loop, tracks the
/// mouse and the icon areas, and adapts the frame rate; what is drawn comes
/// from its `Theme`.
///
/// Scene coordinates match the window: origin at the bottom-left of the
/// screen, in points.
final class WallpaperScene: SKScene {
    /// The screen's frame in global Cocoa coordinates.
    let screenFrame: CGRect
    let theme: Theme

    /// Areas the theme keeps away from, in scene coordinates.
    var obstacles: [CGRect] = [] {
        didSet {
            obstaclesChanged = true
            updateObstacleOverlay()
        }
    }

    /// Draws an outline around each obstacle, to check icon alignment.
    var showsObstacles = false {
        didSet { updateObstacleOverlay() }
    }

    private let obstacleOverlay = SKNode()

    private enum Tuning {
        /// Frame rates while something reacts, and while things only drift.
        static let activeFramesPerSecond = 60
        static let idleFramesPerSecond = 20
        /// How long to stay at the active rate after the last movement.
        static let activeHold: TimeInterval = 0.5
    }

    private var lastUpdate: TimeInterval?
    private var lastMouse: CGPoint?
    private var obstaclesChanged = false
    private var lastActivity: TimeInterval = 0

    init(size: CGSize, screenFrame: CGRect, theme: Theme) {
        self.screenFrame = screenFrame
        self.theme = theme
        super.init(size: size)
        scaleMode = .resizeFill
        anchorPoint = .zero
        backgroundColor = theme.backgroundColor
        theme.build(in: self)
        obstacleOverlay.zPosition = 10
        addChild(obstacleOverlay)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func update(_ currentTime: TimeInterval) {
        let dt = CGFloat(min(currentTime - (lastUpdate ?? currentTime), 1.0 / 15))
        lastUpdate = currentTime
        guard dt > 0 else { return }

        let mouse = mouseLocationInScene()
        var isActive = mouse != lastMouse || obstaclesChanged
        lastMouse = mouse
        obstaclesChanged = false

        if theme.update(dt: dt, time: CGFloat(currentTime), mouse: mouse, obstacles: obstacles) {
            isActive = true
        }
        adjustFrameRate(isActive: isActive, at: currentTime)
    }

    /// Runs at full rate while the mouse moves or the theme is disturbed, and
    /// drops to a low rate once only the slow drift is left.
    private func adjustFrameRate(isActive: Bool, at time: TimeInterval) {
        if isActive { lastActivity = time }
        let rate = time - lastActivity < Tuning.activeHold
            ? Tuning.activeFramesPerSecond
            : Tuning.idleFramesPerSecond
        if let view, view.preferredFramesPerSecond != rate {
            view.preferredFramesPerSecond = rate
        }
    }

    private func updateObstacleOverlay() {
        obstacleOverlay.removeAllChildren()
        guard showsObstacles else { return }
        for rect in obstacles {
            let outline = SKShapeNode(rect: rect, cornerRadius: 6)
            outline.strokeColor = .systemPink
            outline.lineWidth = 1.5
            outline.fillColor = .clear
            obstacleOverlay.addChild(outline)
        }
    }

    /// The pointer position in this scene, or nil when it is on another screen.
    private func mouseLocationInScene() -> CGPoint? {
        let global = NSEvent.mouseLocation
        guard screenFrame.contains(global) else { return nil }
        return CGPoint(x: global.x - screenFrame.minX, y: global.y - screenFrame.minY)
    }
}
