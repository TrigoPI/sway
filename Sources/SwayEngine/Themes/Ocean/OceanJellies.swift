import SpriteKit
import simd

/// Glowing jellyfish, out only at night: a few drifting on the layers of
/// depth, each bell pulsing (four frames, contracting then relaxing) and
/// thrust upwards by every contraction, sinking a little in between, with
/// a dim halo of light around it. A moving mouse pushes them gently.
///
/// Drawn like the fish: art drawn once at one texel per art pixel (a bell,
/// its rim, oral arms and tentacles waving with the pulse), scaled up with
/// `.nearest`, on device pixels; but with additive blending and never
/// tinted, so they glow in the dark water. The halo is drawn into the same
/// images, so each jelly is one sprite. They fade in with `night` and,
/// by day, are hidden and not moved at all. They never ask for the full
/// frame rate.
final class OceanJellies {
    private struct Look {
        /// The bell's width and height, and the tentacles' length, in art pixels.
        let width: Int, height: Int, tentacles: Int
    }

    private struct Layer {
        let layer: CGFloat
        /// How bright, as a share; and how fast they move.
        let brightness: CGFloat
        let pace: Float
        let look: Int
    }

    private struct Palette {
        let edge: UInt32, bell: UInt32, arms: UInt32, rim: UInt32, tentacle: UInt32, halo: UInt32
    }

    enum Tuning {
        /// Seconds of one pulse.
        static let period: ClosedRange<Float> = 2.6...4.2
        /// The upward thrust of a contraction, points per second, how fast
        /// it wears off, and how fast a jelly sinks between pulses.
        static let thrust: Float = 42
        static let thrustFade: Float = 1.4
        static let sink: Float = 6
        /// Sideways drift, points per second.
        static let drift: ClosedRange<Float> = 2...8
        /// How far a moving mouse pushes, in points, how much of its speed
        /// it gives, and how fast that wears off, per second.
        static let mouseRadius: Float = 150
        static let mouseShare: Float = 0.25
        static let pushFade: Float = 0.8
    }

    private static let looks = [
        Look(width: 7, height: 4, tentacles: 9),
        Look(width: 11, height: 6, tentacles: 14),
    ]
    /// Back to front: a far small one, a small and a large one among the
    /// schools, then the nearest.
    private static let layers = [
        Layer(layer: 0.3, brightness: 0.55, pace: 0.6, look: 0),
        Layer(layer: 2.2, brightness: 0.75, pace: 0.8, look: 0),
        Layer(layer: 2.2, brightness: 0.8, pace: 0.8, look: 1),
        Layer(layer: 4.4, brightness: 1, pace: 1, look: 1),
    ]
    private static let palettes = [
        Palette(edge: 0x3A8CB0, bell: 0x173A54, arms: 0x7CD8F0, rim: 0x9CF0FF, tentacle: 0x2A6A8C, halo: 0x061420),
        Palette(edge: 0xA04880, bell: 0x40203C, arms: 0xE890C8, rim: 0xFFB0E0, tentacle: 0x7A3C6C, halo: 0x180818),
        Palette(edge: 0x6A50B0, bell: 0x282250, arms: 0xB0A0F0, rim: 0xD0C8FF, tentacle: 0x54449A, halo: 0x0E0A20),
    ]
    static let frames = 4

    private struct Jelly {
        let node: SKSpriteNode
        /// Per frame.
        let textures: [SKTexture]
        let layer: Layer
        var position: SIMD2<Float>
        let period: Float
        var phase: Float
        let drift: Float
        var rise: Float = 0
        var push: SIMD2<Float> = .zero
        var drawn = SIMD2<Int32>(Int32.min, Int32.min)
        var frame = -1
    }

    private let size: CGSize
    private let pixel: CGFloat
    private var jellies: [Jelly] = []
    private var random = SeededRandom(seed: UInt64(Date().timeIntervalSince1970) ^ 0x7E11_1F15)
    private var night: Float = 0
    private var lastMouse: CGPoint?

    /// - Parameter fishZ: the farthest school's z; a jelly sits at `fishZ + layer`.
    init(parent: SKNode, size: CGSize, pixel: CGFloat, fishZ: CGFloat) {
        self.size = size
        self.pixel = pixel
        var images: [String: CGImage] = [:]
        for (l, look) in Self.looks.enumerated() {
            for (p, palette) in Self.palettes.enumerated() {
                for f in 0..<Self.frames {
                    images["jelly-\(l)-\(p)-\(f)"] = Self.image(look: look, palette: palette, frame: f)
                }
            }
        }
        let atlas = Bitmap.atlas(images, filtering: .nearest)
        jellies = Self.layers.map { layer in
            let p = Int.random(in: 0..<Self.palettes.count, using: &random)
            let textures = (0..<Self.frames).map { atlas["jelly-\(layer.look)-\(p)-\($0)"]! }
            let node = SKSpriteNode(texture: textures[0])
            node.size = CGSize(width: textures[0].size().width * pixel, height: textures[0].size().height * pixel)
            node.blendMode = .add
            node.zPosition = fishZ + layer.layer
            node.isHidden = true
            parent.addChild(node)
            return Jelly(node: node, textures: textures, layer: layer,
                         position: SIMD2(Float.random(in: 0...Float(size.width), using: &random),
                                         Float.random(in: 0.1...0.85, using: &random) * Float(size.height)),
                         period: Float.random(in: Tuning.period, using: &random),
                         phase: Float.random(in: 0..<1, using: &random),
                         drift: Float.random(in: Tuning.drift, using: &random)
                             * (Bool.random(using: &random) ? 1 : -1) * layer.pace)
        }
    }

    /// How much of the night it is (0 by day … 1): their brightness.
    func setNight(_ night: Float) {
        self.night = night
        for jelly in jellies {
            jelly.node.isHidden = night == 0
            jelly.node.alpha = CGFloat(night) * jelly.layer.brightness
        }
    }

    /// Pulses and moves them, and draws them on device pixels; nothing by day.
    /// - Parameter mouse: the pointer, or nil when it is on another screen.
    func update(dt: CGFloat, mouse: CGPoint?, scale: Float) {
        guard dt > 0 else { return }
        let dt = Float(min(dt, 0.1))
        var mouseVelocity = SIMD2<Float>.zero
        if let mouse, let lastMouse {
            mouseVelocity = SIMD2(Float(mouse.x - lastMouse.x), Float(mouse.y - lastMouse.y)) / dt
        }
        lastMouse = mouse
        guard night > 0 else { return }
        let center = mouse.map { SIMD2(Float($0.x), Float($0.y)) }
        let stirring = simd_length_squared(mouseVelocity) > 100
        let fade = exp(-Tuning.pushFade * dt)
        let width = Float(size.width), height = Float(size.height)
        for i in jellies.indices {
            var j = jellies[i]
            let before = j.phase
            j.phase += dt / j.period
            if j.phase >= 1 { j.phase -= 1 }
            // Each contraction starts a thrust that wears off.
            if j.phase < before { j.rise = Tuning.thrust * j.layer.pace }
            j.rise *= exp(-Tuning.thrustFade * dt)
            if stirring, let center {
                let d = j.position - center
                let near = max(1 - simd_length(d) / Tuning.mouseRadius, 0)
                if near > 0 {
                    let target = mouseVelocity * Tuning.mouseShare * near * j.layer.pace
                    j.push += (target - j.push) * min(dt * 4, 1) * near
                }
            }
            j.push *= fade
            j.position.x += (j.drift + j.push.x) * dt
            j.position.y += (j.rise - Tuning.sink * j.layer.pace + j.push.y) * dt
            // Out of sight above, back in from below; around sideways.
            let margin = Float(j.node.size.height)
            if j.position.y > height + margin {
                j.position.y = -margin
                j.position.x = Float.random(in: 0...width, using: &random)
            }
            if j.position.y < -margin * 1.5 { j.position.y = -margin }
            if j.position.x > width + margin { j.position.x -= width + 2 * margin }
            if j.position.x < -margin { j.position.x += width + 2 * margin }

            // Contracting quickly, relaxing slowly.
            let frame = j.phase < 0.1 ? 1 : j.phase < 0.25 ? 2 : j.phase < 0.5 ? 3 : 0
            if frame != j.frame {
                j.frame = frame
                j.node.texture = j.textures[frame]
            }
            let cell = SIMD2<Int32>((j.position * scale).rounded(.toNearestOrEven))
            if cell != j.drawn {
                j.drawn = cell
                j.node.position = CGPoint(x: CGFloat(Float(cell.x) / scale), y: CGFloat(Float(cell.y) / scale))
            }
            jellies[i] = j
        }
    }

    // MARK: - Art

    /// One frame of a jelly: its halo, then the bell (narrower and taller as
    /// it contracts), its bright rim, oral arms down the middle and tentacles
    /// from the rim, waving and drawn in as the bell contracts, added onto
    /// the halo's light. All frames share a size, the bell near the top.
    private static func image(look: Look, palette: Palette, frame: Int) -> CGImage {
        let squeeze = [0.0, 0.18, 0.3, 0.14][frame]
        let body = look.height + 3 + look.tentacles
        // The halo centres on the bell at rest, so it stays put as it pulses.
        let radius = look.width / 2 + 4
        let haloCenterY = Double(body - 1) - Double(look.height) / 2
        let top = Int((haloCenterY + Double(radius) / 1.15).rounded(.up))
        let width = radius * 2 + 1, height = max(body, top + 1)
        var canvas = PixelCanvas(width: width, height: height)
        drawHalo(into: &canvas, radius: radius, center: SIMD2(Double(radius), haloCenterY), palette: palette)
        // The jelly's light adds to the halo's, as two additive sprites would.
        func put(_ x: Int, _ y: Int, _ pixel: Pixel) {
            let under = canvas.pixel(x, y)
            var sum = pixel
            sum.r = UInt8(min(Int(pixel.r) + Int(under.r), 255))
            sum.g = UInt8(min(Int(pixel.g) + Int(under.g), 255))
            sum.b = UInt8(min(Int(pixel.b) + Int(under.b), 255))
            canvas.set(x, y, sum)
        }
        let middle = Double(width - 1) / 2
        let a = Double(look.width) / 2 * (1 - squeeze)
        let b = Double(look.height) * (1 + squeeze * 0.6)
        let rimY = body - 1 - Int(b.rounded())
        let edge = Pixel(palette.edge), bell = Pixel(palette.bell), arms = Pixel(palette.arms)
        let rim = Pixel(palette.rim), tentacle = Pixel(palette.tentacle)
        // The bell: an upper half-ellipse, its edge brighter than its inside.
        for y in rimY..<body {
            for x in 0..<width {
                let dx = (Double(x) - middle) / max(a, 1), dy = Double(y - rimY) / b
                let r = dx * dx + dy * dy
                guard r <= 1.0 else { continue }
                put(x, y, r > 0.55 ? edge : bell)
            }
        }
        // The rim along the bell's mouth.
        let half = Int(a.rounded())
        for x in Int(middle) - half...Int(middle.rounded(.up)) + half { put(x, rimY, rim) }
        // Oral arms: two frilled strands down the middle.
        let armLength = look.tentacles * 2 / 3
        for i in 1...armLength {
            let wave = Int((sin(Double(i) * 0.6 + Double(frame) * 1.2) * 0.8).rounded())
            put(Int(middle) + wave, rimY - i, arms)
            if i < armLength - 1 { put(Int(middle.rounded(.up)) + wave, rimY - i, arms) }
        }
        // Tentacles from the rim, waving, drawn in while it contracts.
        let strands = look.width >= 10 ? 5 : 3
        for s in 0..<strands {
            let t = Double(s) / Double(strands - 1) * 2 - 1
            let foot = middle + t * a * 0.9
            let length = Int(Double(look.tentacles) * (0.75 + 0.25 * abs(sin(Double(s) * 2.3))))
            for i in 1...length {
                let sway = sin(Double(i) * 0.45 + Double(frame) * 1.5 + Double(s)) * 0.9
                let inward = -t * squeeze * Double(i) * 0.25
                put(Int((foot + sway + inward).rounded()), rimY - i, tentacle)
            }
        }
        return canvas.image()
    }

    /// The halo: a dim blocky disc of light around the bell, two rings.
    private static func drawHalo(into canvas: inout PixelCanvas, radius: Int, center: SIMD2<Double>,
                                 palette: Palette) {
        let inner = Pixel(palette.halo)
        let outer = Pixel((palette.halo >> 1) & 0x7F7F7F)
        for y in 0..<canvas.height {
            for x in 0..<canvas.width {
                let dx = Double(x) - center.x, dy = (Double(y) - center.y) * 1.15
                let d = (dx * dx + dy * dy).squareRoot()
                if d <= Double(radius) * 0.62 { canvas.set(x, y, inner) } else if d <= Double(radius) { canvas.set(x, y, outer) }
            }
        }
    }
}
