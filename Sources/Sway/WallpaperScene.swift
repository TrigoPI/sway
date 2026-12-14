import AppKit
import SpriteKit

/// The animated wallpaper for one screen. Scene coordinates match the window:
/// origin at the bottom-left of the screen, in points.
final class WallpaperScene: SKScene {
    /// The screen's frame in global Cocoa coordinates.
    let screenFrame: CGRect

    init(size: CGSize, screenFrame: CGRect) {
        self.screenFrame = screenFrame
        super.init(size: size)
        scaleMode = .resizeFill
        anchorPoint = .zero
        backgroundColor = NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.09, alpha: 1)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}
