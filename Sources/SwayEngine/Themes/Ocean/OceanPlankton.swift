import SpriteKit
import simd

/// Bioluminescent plankton, out only at night: whatever stirs the water
/// lights it up. A moving mouse and a passing predator leave a trail of blue
/// sparks that flare, drift with the water they were stirred in and fade.
///
/// Drawn like the bubbles: art drawn once (a dot, and a small cross for the
/// brighter sparks) scaled up with `.nearest`, each spark on a device pixel,
/// from a fixed pool of sprites, each in the scene only while lit, so
/// none costs anything at rest; additive and untinted, as bright as
/// `night`. A sprite is only written when its device pixel moves or its
/// light changes enough to show. Sparks never ask for the full frame rate:
/// what stirs them already keeps it, and they fade at whatever rate the
/// scene runs.
final class OceanPlankton {
    enum Tuning {
        /// The most sparks alive at once.
        static let maximum = 120
        /// Points travelled per spark, behind the mouse and a predator.
        static let mouseSpacing: Float = 7
        static let predatorSpacing: Float = 9
        /// How far around the path sparks are scattered, in points; around a
        /// predator, as a share of its length.
        static let mouseSpread: Float = 16
        static let predatorSpread: Float = 0.3
        /// The fewest points per second the mouse must move to stir them.
        static let stirSpeed: Float = 40
        /// Seconds a spark lives, and how long it takes to flare.
        static let life: ClosedRange<Float> = 1.0...2.2
        static let flare: Float = 0.08
        /// How much of what stirred it a spark is carried by, and how fast
        /// that wears off, per second.
        static let carry: Float = 0.12
        static let drag: Float = 2.5
        /// Share of sparks drawn as a brighter cross.
        static let bright: Float = 0.2
        /// The least change of light worth writing.
        static let alphaStep: CGFloat = 0.03
    }

    private struct Spark {
        var position: SIMD2<Float> = .zero
        var velocity: SIMD2<Float> = .zero
        var age: Float = 0
        var life: Float = 1
        var drawn = SIMD2<Int32>(Int32.min, Int32.min)
        var alpha: CGFloat = 0
    }

    private let sprites: [SKSpriteNode]
    private weak var parent: SKNode?
    private let dot: SKTexture
    private let cross: SKTexture
    private let pixel: CGFloat
    private let fishZ: CGFloat
    private var sparks: [Spark]
    /// Indices of the sparks alive, and of the sprites free.
    private var alive: [Int] = []
    private var free: [Int]
    private var random = SeededRandom(seed: UInt64(Date().timeIntervalSince1970) ^ 0x91A_4C70)
    private var night: Float = 0
    private var lastMouse: SIMD2<Float>?
    private var lastPredator: SIMD2<Float>?
    /// Points travelled towards the next spark.
    private var mouseTravel: Float = 0
    private var predatorTravel: Float = 0

    /// - Parameter fishZ: the farthest school's z; the mouse's sparks lie in
    ///   front of everything, a predator's at its own depth.
    init(parent: SKNode, pixel: CGFloat, fishZ: CGFloat) {
        self.pixel = pixel
        self.fishZ = fishZ
        self.parent = parent
        var images: [String: CGImage] = [:]
        var dotCanvas = PixelCanvas(width: 1, height: 1)
        dotCanvas.set(0, 0, Pixel(0x4CC4F0))
        images["plankton-dot"] = dotCanvas.image()
        var crossCanvas = PixelCanvas(width: 3, height: 3)
        let arm = Pixel(0x1E6E9C), core = Pixel(0xA8F4FF)
        for (x, y) in [(1, 0), (0, 1), (2, 1), (1, 2)] { crossCanvas.set(x, y, arm) }
        crossCanvas.set(1, 1, core)
        images["plankton-cross"] = crossCanvas.image()
        let atlas = Bitmap.atlas(images, filtering: .nearest)
        dot = atlas["plankton-dot"]!
        cross = atlas["plankton-cross"]!
        sprites = (0..<Tuning.maximum).map { _ in
            let sprite = SKSpriteNode(texture: nil)
            sprite.blendMode = .add
            return sprite
        }
        sparks = Array(repeating: Spark(), count: Tuning.maximum)
        free = Array((0..<Tuning.maximum).reversed())
    }

    /// How much of the night it is (0 by day … 1): how bright the sparks are;
    /// by day none are stirred.
    func setNight(_ night: Float) {
        self.night = night
        for i in alive { sparks[i].alpha = -1 }
    }

    /// Stirs sparks behind the mouse and the predator, and ages, moves and
    /// draws those alive.
    /// - Parameters:
    ///   - mouse: the pointer, or nil when it is on another screen.
    ///   - predator: the predator in the water, if any: where it is, its
    ///     velocity, its length and its depth among the layers.
    func update(dt: CGFloat, mouse: CGPoint?,
                predator: (position: SIMD2<Float>, velocity: SIMD2<Float>, length: Float, layer: CGFloat)?,
                scale: Float) {
        guard dt > 0 else { return }
        let dt = Float(min(dt, 0.1))
        let mousePoint = mouse.map { SIMD2(Float($0.x), Float($0.y)) }
        if night > 0 {
            if let mousePoint, let lastMouse {
                let travelled = simd_distance(mousePoint, lastMouse)
                if travelled / dt > Tuning.stirSpeed {
                    mouseTravel += travelled
                    let velocity = (mousePoint - lastMouse) / dt
                    while mouseTravel >= Tuning.mouseSpacing {
                        mouseTravel -= Tuning.mouseSpacing
                        // Spread along the stretch travelled since the last frame.
                        let along = simd_mix(lastMouse, mousePoint,
                                             SIMD2(repeating: Float.random(in: 0...1, using: &random)))
                        emit(at: along, spread: Tuning.mouseSpread, velocity: velocity,
                             z: fishZ + 6.9)
                    }
                }
            }
            if let predator {
                if let lastPredator { predatorTravel += simd_distance(predator.position, lastPredator) }
                let direction: Float = predator.velocity.x >= 0 ? 1 : -1
                // From its back half: the water churned behind it.
                let tail = predator.position - SIMD2(direction * predator.length * 0.3, 0)
                while predatorTravel >= Tuning.predatorSpacing {
                    predatorTravel -= Tuning.predatorSpacing
                    emit(at: tail, spread: predator.length * Tuning.predatorSpread,
                         velocity: predator.velocity, z: fishZ + predator.layer + 0.02)
                }
            }
        }
        lastMouse = mousePoint
        lastPredator = predator?.position
        if predator == nil { predatorTravel = 0 }
        if alive.isEmpty { return }

        let drag = exp(-Tuning.drag * dt)
        var i = 0
        while i < alive.count {
            let index = alive[i]
            var spark = sparks[index]
            spark.age += dt
            let sprite = sprites[index]
            if spark.age >= spark.life || night == 0 {
                sprite.removeFromParent()
                free.append(index)
                alive.swapAt(i, alive.count - 1)
                alive.removeLast()
                continue
            }
            spark.velocity *= drag
            spark.position += spark.velocity * dt
            let cell = SIMD2<Int32>((spark.position * scale).rounded(.toNearestOrEven))
            if cell != spark.drawn {
                spark.drawn = cell
                sprite.position = CGPoint(x: CGFloat(Float(cell.x) / scale), y: CGFloat(Float(cell.y) / scale))
            }
            // A quick flare, then a slow fade.
            let t = spark.age / spark.life
            let light = spark.age < Tuning.flare ? spark.age / Tuning.flare : pow(1 - t, 1.6)
            let alpha = CGFloat(light * night)
            if abs(alpha - spark.alpha) >= Tuning.alphaStep {
                spark.alpha = alpha
                sprite.alpha = alpha
            }
            sparks[index] = spark
            i += 1
        }
    }

    private func emit(at center: SIMD2<Float>, spread: Float, velocity: SIMD2<Float>, z: CGFloat) {
        guard let index = free.popLast() else { return }
        let angle = Float.random(in: 0..<(2 * .pi), using: &random)
        let distance = spread * Float.random(in: 0...1, using: &random).squareRoot()
        var spark = Spark()
        spark.position = center + SIMD2(cos(angle), sin(angle)) * distance
        spark.velocity = velocity * Tuning.carry
            + SIMD2(Float.random(in: -6...6, using: &random), Float.random(in: -4...8, using: &random))
        spark.life = Float.random(in: Tuning.life, using: &random)
        spark.alpha = -1
        sparks[index] = spark
        alive.append(index)
        let sprite = sprites[index]
        let texture = Float.random(in: 0...1, using: &random) < Tuning.bright ? cross : dot
        sprite.texture = texture
        sprite.size = CGSize(width: texture.size().width * pixel, height: texture.size().height * pixel)
        sprite.zPosition = z
        sprite.alpha = 0
        parent?.addChild(sprite)
    }
}
