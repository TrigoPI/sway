import AppKit
import SpriteKit
import simd

/// Bubbles rising from the bottom of the Ocean, on the kelp's three layers of
/// depth: trains of them puffing from vents on the floor now and then, and
/// lone ones from anywhere. A bubble rises faster the bigger it is, wobbles
/// from side to side, grows a size as it nears the surface, and is carried
/// along by a moving mouse.
///
/// Drawn like the fish: art drawn once (a ring with a glint, per size and
/// layer, faded towards the water on farther layers) scaled up with
/// `.nearest`, each bubble on a device pixel so it glides instead of
/// stepping by art pixels; a sprite is only written when its device pixel or
/// size changes. Bubbles never ask for the full frame rate: they rise at
/// whatever rate the scene runs.
final class OceanBubbles {
    struct Layer {
        /// Its depth among the schools' layers (0 the farthest school).
        let layer: CGFloat
        /// 0 in front … 1 lost in the water.
        let fog: Double
        /// How fast its bubbles rise, and how hard the mouse carries them, as shares.
        let speed: Float
        let mouse: Float
        /// Vents on its floor.
        let vents: Int
    }

    enum Tuning {
        /// Back to front, each just in front of a kelp layer.
        static let layers: [Layer] = [
            Layer(layer: -0.4, fog: 0.5, speed: 0.6, mouse: 0.35, vents: 2),
            Layer(layer: 2.85, fog: 0.2, speed: 0.85, mouse: 0.7, vents: 1),
            Layer(layer: 4.85, fog: 0, speed: 1, mouse: 1, vents: 1),
        ]
        /// Sizes, as radii in art pixels: 0 is a single pixel.
        static let sizes = 4
        /// The most bubbles in the water at once.
        static let maximum = 90
        /// Rise speed, points per second: a single pixel, and more per size.
        static let rise: Float = 34
        static let risePerSize: Float = 16
        /// A vent's train: how many bubbles, seconds between two, and the
        /// pause before the next train.
        static let train: ClosedRange<Int> = 4...10
        static let trainGap: ClosedRange<Float> = 0.12...0.3
        static let ventPause: ClosedRange<Float> = 5...14
        /// Lone bubbles, per second over the whole screen.
        static let loneRate: Float = 0.6
        /// How far a moving mouse carries bubbles, in points, how much of
        /// its speed it gives them, and how fast that wears off, per second.
        static let mouseRadius: Float = 130
        static let mouseShare: Float = 0.5
        static let pushFade: Float = 2.5
    }

    private struct Bubble {
        var x: Float, y: Float
        var size: Int
        let layer: Int
        let speed: Float
        let wobble: Float, frequency: Float, phase: Float
        /// The mouse's push, points per second, wearing off.
        var push: SIMD2<Float> = .zero
        var drawn = SIMD2<Int32>(Int32.min, Int32.min)
        var drawnSize = -1
        let sprite: SKSpriteNode
    }

    private struct Vent {
        let x: Float
        let layer: Int
        var next: Float
        var left = 0
    }

    private let size: CGSize
    private let pixel: CGFloat
    /// The farthest school's z; a bubble's follows its layer.
    private let fishZ: CGFloat
    private var random = SeededRandom(seed: UInt64(Date().timeIntervalSince1970) ^ 0xB0B_B1E5)
    /// Per layer, per size.
    private let textures: [[SKTexture]]
    private var bubbles: [Bubble] = []
    private var idle: [SKSpriteNode] = []
    private var vents: [Vent] = []
    private var time: Float = 0
    private var nextLone: Float = 0
    private var lastMouse: CGPoint?
    private var tint: NSColor?

    /// - Parameters:
    ///   - fishZ: the farthest school's z; a layer sits at `fishZ + layer`.
    ///   - water: the water's colour at a height (share of the screen's), for the fog.
    init(parent: SKNode, size: CGSize, pixel: CGFloat, fishZ: CGFloat,
         water: (CGFloat) -> (r: Double, g: Double, b: Double)) {
        self.size = size
        self.pixel = pixel
        self.fishZ = fishZ
        var images: [String: CGImage] = [:]
        for (l, layer) in Tuning.layers.enumerated() {
            for s in 0..<Tuning.sizes {
                images["bubble-\(l)-\(s)"] = Self.image(radius: s, fog: layer.fog, water: water(0.4))
            }
        }
        let atlas = Bitmap.atlas(images, filtering: .nearest)
        textures = Tuning.layers.indices.map { l in (0..<Tuning.sizes).map { atlas["bubble-\(l)-\($0)"]! } }
        idle = (0..<Tuning.maximum).map { _ in
            let sprite = SKSpriteNode(texture: textures[0][0])
            sprite.isHidden = true
            parent.addChild(sprite)
            return sprite
        }
        for (l, layer) in Tuning.layers.enumerated() {
            for _ in 0..<layer.vents {
                vents.append(Vent(x: Float.random(in: 0.04...0.96, using: &random) * Float(size.width),
                                  layer: l, next: Float.random(in: 0...6, using: &random)))
            }
        }
        nextLone = 1 / Tuning.loneRate
    }

    /// Multiplies every bubble's colours by `tint`, for the time of day.
    func setTint(_ tint: NSColor) {
        self.tint = tint
        for bubble in bubbles { apply(tint, to: bubble.sprite) }
        for sprite in idle { apply(tint, to: sprite) }
    }

    private func apply(_ tint: NSColor, to sprite: SKSpriteNode) {
        sprite.color = tint
        sprite.colorBlendFactor = 1
    }

    /// Releases bubbles, moves them up and draws them on device pixels.
    /// - Parameter mouse: the pointer, or nil when it is on another screen.
    func update(dt: CGFloat, mouse: CGPoint?, scale: Float) {
        guard dt > 0 else { return }
        let dt = Float(min(dt, 0.1))
        time += dt
        var mouseVelocity = SIMD2<Float>.zero
        if let mouse, let lastMouse {
            mouseVelocity = SIMD2(Float(mouse.x - lastMouse.x), Float(mouse.y - lastMouse.y)) / dt
        }
        lastMouse = mouse
        release()

        let fade = exp(-Tuning.pushFade * dt)
        let center = mouse.map { SIMD2(Float($0.x), Float($0.y)) }
        let stirring = simd_length_squared(mouseVelocity) > 100
        var index = 0
        while index < bubbles.count {
            var b = bubbles[index]
            let layer = Tuning.layers[b.layer]
            if stirring, let center {
                let d = SIMD2(b.x, b.y) - center
                let near = max(1 - simd_length(d) / Tuning.mouseRadius, 0)
                if near > 0 {
                    // Carried along the mouse's way and a little aside.
                    let aside = d / max(simd_length(d), 1) * simd_length(mouseVelocity) * 0.15
                    let target = (mouseVelocity * Tuning.mouseShare + aside) * near * layer.mouse
                    b.push += (target - b.push) * min(dt * 8, 1) * near
                }
            }
            b.push *= fade
            b.x += b.push.x * dt
            b.y += (b.speed + b.push.y) * dt
            // Bubbles swell as they rise, the water pressing less on them.
            if b.size < Tuning.sizes - 1 && b.y > Float(size.height) * (0.45 + 0.25 * Float(b.size)) && b.size > 0 {
                b.size += 1
            }
            let radius = Float(b.size) * Float(pixel) + Float(pixel)
            if b.y - radius > Float(size.height) || b.x < -40 || b.x > Float(size.width) + 40 {
                b.sprite.isHidden = true
                idle.append(b.sprite)
                bubbles.swapAt(index, bubbles.count - 1)
                bubbles.removeLast()
                continue
            }
            let x = b.x + b.wobble * sin(time * b.frequency + b.phase)
            let cell = SIMD2<Int32>((SIMD2(x, b.y) * scale).rounded(.toNearestOrEven))
            if cell != b.drawn {
                b.drawn = cell
                b.sprite.position = CGPoint(x: CGFloat(Float(cell.x) / scale), y: CGFloat(Float(cell.y) / scale))
            }
            if b.size != b.drawnSize {
                b.drawnSize = b.size
                let texture = textures[b.layer][b.size]
                b.sprite.texture = texture
                b.sprite.size = CGSize(width: texture.size().width * pixel, height: texture.size().height * pixel)
            }
            bubbles[index] = b
            index += 1
        }
    }

    /// Starts vents' trains, puffs their next bubble, and now and then a
    /// lone bubble from anywhere on the floor.
    private func release() {
        for v in vents.indices where time >= vents[v].next {
            if vents[v].left == 0 {
                vents[v].left = Int.random(in: Tuning.train, using: &random)
            }
            let size = Float.random(in: 0..<1, using: &random) < 0.35 ? 2 : Int.random(in: 0...1, using: &random)
            spawn(x: vents[v].x + Float.random(in: -3...3, using: &random), layer: vents[v].layer, size: size)
            vents[v].left -= 1
            vents[v].next = time + (vents[v].left > 0
                ? Float.random(in: Tuning.trainGap, using: &random)
                : Float.random(in: Tuning.ventPause, using: &random))
        }
        if time >= nextLone {
            spawn(x: Float.random(in: 0...Float(size.width), using: &random),
                  layer: Int.random(in: 0..<Tuning.layers.count, using: &random),
                  size: Int.random(in: 0...2, using: &random))
            nextLone = time + Float.random(in: 0.3...1.7, using: &random) / Tuning.loneRate
        }
    }

    private func spawn(x: Float, layer: Int, size: Int) {
        guard let sprite = idle.popLast() else { return }
        let speed = (Tuning.rise + Tuning.risePerSize * Float(size)) * Tuning.layers[layer].speed
            * Float.random(in: 0.85...1.15, using: &random)
        sprite.zPosition = fishZ + Tuning.layers[layer].layer
        sprite.isHidden = false
        if let tint { apply(tint, to: sprite) }
        bubbles.append(Bubble(x: x, y: -Float(pixel) * 4, size: size, layer: layer, speed: speed,
                              wobble: Float.random(in: 1.5...3.5, using: &random) * (1 + Float(size) * 0.4),
                              frequency: Float.random(in: 2.5...5, using: &random),
                              phase: Float.random(in: 0...(2 * .pi), using: &random),
                              sprite: sprite))
    }

    // MARK: - Art

    /// A bubble of a radius in art pixels: a pale ring, clear inside, a
    /// glint at its top left and a shade along its bottom right; a single
    /// pale pixel at radius 0.
    private static func image(radius: Int, fog: Double,
                              water: (r: Double, g: Double, b: Double)) -> CGImage {
        func faded(_ hex: UInt32) -> Pixel {
            func channel(_ shift: UInt32, _ target: Double) -> UInt32 {
                let value = Double(hex >> shift & 0xFF) / 255
                return UInt32(((value + (target - value) * fog) * 255).rounded())
            }
            return Pixel(channel(16, water.r) << 16 | channel(8, water.g) << 8 | channel(0, water.b))
        }
        let rim = faded(0x9ED4E6), glint = faded(0xF2FCFF), shade = faded(0x5E9CB8)
        let side = radius * 2 + 1
        var canvas = PixelCanvas(width: side, height: side)
        guard radius > 0 else {
            canvas.set(0, 0, rim)
            return canvas.image()
        }
        let r = Double(radius)
        for y in 0..<side {
            for x in 0..<side {
                let dx = Double(x - radius), dy = Double(y - radius)
                let distance = (dx * dx + dy * dy).squareRoot()
                guard distance <= r + 0.3, distance > r - 0.75 else { continue }
                canvas.set(x, y, dx + dy < -r * 0.6 ? rim : (dx - dy > r * 0.9 ? shade : rim))
            }
        }
        // The glint, inside the ring at the top left.
        canvas.set(radius - max(radius / 2, 1) + (radius == 1 ? 1 : 0), radius + max(radius / 2, 1), glint)
        if radius >= 3 { canvas.set(radius - radius / 2 - 1, radius + radius / 2 - 1, glint) }
        return canvas.image()
    }
}
