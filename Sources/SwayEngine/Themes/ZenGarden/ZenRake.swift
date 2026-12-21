import AppKit
import SpriteKit

/// The groove the mouse rakes through the zen garden's sand: a band of
/// furrows along its path that fills in slowly.
///
/// The path is kept in a coarse texture (`texel` points a texel): in red
/// how near a texel lies to the path, falling from 1 on it to 0 at
/// `halfWidth`, so the shader draws the rake's tines as lines of equal
/// nearness; in green how fresh it is, fading over `life`. The CPU stamps
/// the segment the mouse travelled each frame and uploads the texture only
/// when it changed; the fade is written a few times a second, at the idle
/// frame rate.
final class ZenRake {
    enum Tuning {
        /// Points a texel.
        static let texel: CGFloat = 4
        /// Half the rake's width, in points. Must match `RAKE_WIDTH`.
        static let halfWidth: CGFloat = 20
        /// Seconds a groove takes to fill in.
        static let life: CGFloat = 45
        /// Seconds between two writes of the fade.
        static let fadeInterval: CGFloat = 0.25
        /// The mouse must travel this far, in points, to rake a step.
        static let step: CGFloat = 2
        /// A groove fresher than this is raked over, not wiped, by a new one.
        static let keep: Float = 0.5
    }

    let texture = SKUniform(name: "u_rake", texture: nil)
    /// The texture's size in points and in texels, for the shader.
    private(set) var extent = CGSize.zero
    private(set) var texels = CGSize.zero

    private var columns = 0
    private var rows = 0
    private var nearness: [Float] = []
    private var freshness: [Float] = []
    private var bytes: [UInt8] = []
    /// Texels that may still be fresh: the only ones the fade visits.
    private var live: (minX: Int, minY: Int, maxX: Int, maxY: Int)?
    private var last: CGPoint?
    private var sinceFade: CGFloat = 0
    private var changed = false

    func build(size: CGSize) {
        columns = max(Int((size.width / Tuning.texel).rounded(.up)) + 1, 1)
        rows = max(Int((size.height / Tuning.texel).rounded(.up)) + 1, 1)
        nearness = Array(repeating: 0, count: columns * rows)
        freshness = nearness
        bytes = Array(repeating: 0, count: columns * rows * 4)
        for i in 0..<(columns * rows) { bytes[i * 4 + 3] = 255 }
        texels = CGSize(width: columns, height: rows)
        extent = CGSize(width: CGFloat(columns) * Tuning.texel, height: CGFloat(rows) * Tuning.texel)
        upload()
    }

    /// Rakes along the mouse's path and fades the grooves; returns whether
    /// the mouse raked this frame.
    func update(dt: CGFloat, mouse: CGPoint?) -> Bool {
        var raked = false
        if let mouse {
            if let last {
                if hypot(mouse.x - last.x, mouse.y - last.y) >= Tuning.step {
                    stamp(from: last, to: mouse)
                    self.last = mouse
                    raked = true
                }
            } else {
                last = mouse
            }
        } else {
            last = nil
        }
        sinceFade += dt
        if sinceFade >= Tuning.fadeInterval {
            fade(by: Float(sinceFade / Tuning.life))
            sinceFade = 0
        }
        if changed { upload() }
        return raked
    }

    private func stamp(from a: CGPoint, to b: CGPoint) {
        let reach = Tuning.halfWidth
        let minX = max(Int(((min(a.x, b.x) - reach) / Tuning.texel).rounded(.down)), 0)
        let maxX = min(Int(((max(a.x, b.x) + reach) / Tuning.texel).rounded(.up)), columns - 1)
        let minY = max(Int(((min(a.y, b.y) - reach) / Tuning.texel).rounded(.down)), 0)
        let maxY = min(Int(((max(a.y, b.y) + reach) / Tuning.texel).rounded(.up)), rows - 1)
        guard minX <= maxX, minY <= maxY else { return }
        let ab = CGVector(dx: b.x - a.x, dy: b.y - a.y)
        let lengthSquared = max(ab.dx * ab.dx + ab.dy * ab.dy, 0.0001)
        for row in minY...maxY {
            // A texel's value stands for its centre; the shader samples it there.
            let y = (CGFloat(row) + 0.5) * Tuning.texel
            for column in minX...maxX {
                let x = (CGFloat(column) + 0.5) * Tuning.texel
                let t = min(max(((x - a.x) * ab.dx + (y - a.y) * ab.dy) / lengthSquared, 0), 1)
                let distance = hypot(x - (a.x + ab.dx * t), y - (a.y + ab.dy * t))
                let v = Float(1 - distance / reach)
                guard v > 0 else { continue }
                let i = row * columns + column
                // A fresh groove is raked over; an old one is wiped by the new.
                nearness[i] = freshness[i] >= Tuning.keep ? max(nearness[i], v) : v
                freshness[i] = 1
                write(i)
            }
        }
        if let l = live {
            live = (min(l.minX, minX), min(l.minY, minY), max(l.maxX, maxX), max(l.maxY, maxY))
        } else {
            live = (minX, minY, maxX, maxY)
        }
        changed = true
    }

    private func fade(by amount: Float) {
        guard let l = live else { return }
        var any = false
        for row in l.minY...l.maxY {
            for column in l.minX...l.maxX {
                let i = row * columns + column
                guard freshness[i] > 0 else { continue }
                freshness[i] = max(freshness[i] - amount, 0)
                if freshness[i] == 0 { nearness[i] = 0 }
                any = true
                write(i)
            }
        }
        if !any { live = nil }
        changed = true
    }

    private func write(_ i: Int) {
        bytes[i * 4] = UInt8((nearness[i] * 255).rounded())
        // Ease the fade, so a groove lingers and then fills in.
        let f = freshness[i]
        bytes[i * 4 + 1] = UInt8((f * f * (3 - 2 * f) * 255).rounded())
    }

    private func upload() {
        let made = SKTexture(data: Data(bytes), size: texels)
        made.filteringMode = .linear
        texture.textureValue = made
        changed = false
    }
}
