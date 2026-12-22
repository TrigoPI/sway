import AppKit

/// Polls Finder for the position of every icon on the desktop.
///
/// Uses Apple Events, so the first poll triggers macOS's Automation prompt
/// ("Sway wants to control Finder"). If access is denied, no icons are reported.
final class DesktopIconTracker {
    /// Called on the main thread with each icon's frame in global Cocoa
    /// coordinates (origin at the bottom-left of the primary screen).
    var onChange: (([CGRect]) -> Void)?

    private let queue = DispatchQueue(label: "io.github.trigopi.sway.icon-tracker")
    private var timer: DispatchSourceTimer?
    private var lastFrames: [CGRect] = []
    private var reportedError = false

    /// Room under each icon for its name.
    private let labelHeight: CGFloat = 32

    private let script = NSAppleScript(source: """
        tell application "Finder"
            set iconPositions to desktop position of every item of desktop
            set iconSize to icon size of icon view options of window of desktop
            return {iconPositions, iconSize}
        end tell
        """)!

    func start(interval: TimeInterval = 0.4) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: interval)
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func poll() {
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            if !reportedError {
                reportedError = true
                NSLog("Sway: could not read desktop icons from Finder: \(error)")
            }
            return
        }

        let frames = Self.frames(from: result, labelHeight: labelHeight)
        guard frames != lastFrames else { return }
        lastFrames = frames
        DispatchQueue.main.async { [weak self] in self?.onChange?(frames) }
    }

    /// Finder reports each icon's centre in points, with the origin at the
    /// top-left of the primary screen; convert to Cocoa's bottom-left origin.
    private static func frames(from result: NSAppleEventDescriptor, labelHeight: CGFloat) -> [CGRect] {
        guard result.numberOfItems == 2,
              let positions = result.atIndex(1),
              let sizeDescriptor = result.atIndex(2) else { return [] }

        let iconSize = CGFloat(max(sizeDescriptor.int32Value, 16))
        let primaryHeight = DispatchQueue.main.sync { NSScreen.screens.first?.frame.height ?? 0 }

        var frames: [CGRect] = []
        guard positions.numberOfItems > 0 else { return frames }
        for index in 1...positions.numberOfItems {
            guard let point = positions.atIndex(index), point.numberOfItems == 2,
                  let x = point.atIndex(1)?.int32Value,
                  let y = point.atIndex(2)?.int32Value else { continue }

            let centerX = CGFloat(x)
            let centerY = primaryHeight - CGFloat(y)
            frames.append(CGRect(
                x: centerX - iconSize / 2,
                y: centerY - iconSize / 2 - labelHeight,
                width: iconSize,
                height: iconSize + labelHeight
            ))
        }
        return frames
    }
}
