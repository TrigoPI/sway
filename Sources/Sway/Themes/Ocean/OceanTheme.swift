import AppKit
import SpriteKit
import simd

/// The open sea in pixel art, seen from the side and from well under the
/// surface, which never shows: water darkening with depth in a few flat bands,
/// light shimmering in the shallower water at the top.
///
/// Everything is pixelated as a whole by a `PixelatedLayer`, as in the Pond,
/// so the water's shader runs once per art pixel and what swims in it stays
/// on the same grid.
///
/// The fish are boids (`BoidSchool`), stepped at a fixed `Tuning.stepRate`
/// whatever the frame rate, and drawn between their last two steps. A fish's
/// sprite is only written when its art pixel, its facing or its tilt changes,
/// so at the idle frame rate most frames write few nodes.
final class OceanTheme: Theme {
    let backgroundColor = NSColor(calibratedRed: 0.02, green: 0.07, blue: 0.15, alpha: 1)

    enum Tuning {
        /// Side of one art pixel, in points.
        static let pixel: CGFloat = 4
        /// How far past the screen edges the pixelated layer's render reaches,
        /// in points: more than anything inside it ever sticks out, so its
        /// frame never changes. A whole number of art pixels.
        static let bleed = CGSize(width: 220, height: 140)
        /// Simulation steps per second, whatever the frame rate.
        static let stepRate: CGFloat = 20
        /// The most steps one frame may catch up on; past that the school
        /// slows instead of the frame taking longer.
        static let maxStepsPerFrame = 3
        /// How many fish; `SWAY_OCEAN_BOIDS=n` overrides it, to measure.
        static let fishCount = ProcessInfo.processInfo.environment["SWAY_OCEAN_BOIDS"].flatMap(Int.init) ?? 160
        /// How far a moving mouse frightens fish, in points.
        static let mouseRadius: Float = 130
        /// How far beyond an icon area fish keep away, in points.
        static let iconMargin: CGFloat = 20
        /// A fish's tilt is drawn in steps of this many radians.
        static let tiltStep: Float = .pi / 18
        /// The most a fish tilts up or down, in radians.
        static let maxTilt: Float = .pi / 5
    }

    /// Drawing order inside the pixelated layer.
    private enum Layer {
        static let water: CGFloat = -1
        static let fish: CGFloat = 1
    }

    private let pixelated = PixelatedLayer(pixel: Tuning.pixel, bleed: Tuning.bleed)
    private let timeUniform = SKUniform(name: "u_t", float: 0)
    private var school: BoidSchool?
    private var fish: [SKSpriteNode] = []
    /// What each sprite last showed: its art pixel, facing and tilt step.
    private var drawn: [(cell: SIMD2<Int32>, facing: Int8, tilt: Int8)] = []
    /// Time left over towards the next step, in seconds.
    private var pending: CGFloat = 0
    private var simulatedTime: Float = 0
    private var lastMouse: CGPoint?
    /// Whether the mouse moved since the last step.
    private var mouseMoved = false
    private var obstacleRects: [CGRect] = []
    private var obstacles: [BoidSchool.Obstacle] = []

    func build(in scene: SKScene) {
        let size = scene.size
        pixelated.build(in: scene, size: size, backZ: Layer.water - 1)

        let water = SKSpriteNode(color: .black, size: size)
        water.anchorPoint = .zero
        water.position = .zero
        water.zPosition = Layer.water
        water.shader = SKShader(
            source: Self.waterShaderSource,
            uniforms: [
                SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height))),
                timeUniform,
            ]
        )
        pixelated.content.addChild(water)

        let school = BoidSchool(
            count: Tuning.fishCount,
            band: (minX: 0, maxX: Float(size.width), minY: 0, maxY: Float(size.height)),
            seed: 0x0CEA_0001
        )
        self.school = school
        fish = (0..<school.count).map { _ in
            let sprite = SKSpriteNode(color: NSColor(calibratedRed: 0.62, green: 0.78, blue: 0.84, alpha: 1),
                                      size: CGSize(width: 12, height: 4))
            sprite.zPosition = Layer.fish
            pixelated.content.addChild(sprite)
            return sprite
        }
        drawn = Array(repeating: (SIMD2(Int32.min, Int32.min), 0, 0), count: school.count)
        draw(alpha: 1)
        pixelated.refresh()
    }

    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        // The water's frequencies are multiples of 2π/120, so wrapping keeps
        // the shader's float precise for days.
        timeUniform.floatValue = Float(time.truncatingRemainder(dividingBy: 120))
        if obstacles != obstacleRects {
            obstacleRects = obstacles
            self.obstacles = obstacles.map {
                let field = ObstacleField(rect: $0, margin: Tuning.iconMargin)
                return BoidSchool.Obstacle(center: SIMD2(Float(field.center.x), Float(field.center.y)),
                                           radius: Float(field.radius))
            }
        }
        if mouse != nil, lastMouse != nil, mouse != lastMouse { mouseMoved = true }
        lastMouse = mouse

        guard let school else { return false }
        let stepDuration = 1 / Tuning.stepRate
        pending += dt
        var steps = 0
        var isActive = false
        while pending >= stepDuration && steps < Tuning.maxStepsPerFrame {
            var threats: [BoidSchool.Threat] = []
            if let mouse {
                threats.append(BoidSchool.Threat(position: SIMD2(Float(mouse.x), Float(mouse.y)),
                                                 radius: Tuning.mouseRadius, isMoving: mouseMoved))
            }
            mouseMoved = false
            simulatedTime += Float(stepDuration)
            isActive = school.step(dt: Float(stepDuration), time: simulatedTime,
                                   threats: threats, obstacles: self.obstacles)
            pending -= stepDuration
            steps += 1
        }
        if steps == Tuning.maxStepsPerFrame { pending = min(pending, stepDuration) }
        draw(alpha: Float(pending / stepDuration))
        pixelated.refresh()
        return isActive
    }

    /// Places each fish between its last two steps, on the art pixel grid,
    /// facing the way it swims and tilted as it climbs or dives; a sprite is
    /// only written when one of those changes.
    private func draw(alpha: Float) {
        guard let school else { return }
        let pixel = Float(Tuning.pixel)
        for index in fish.indices {
            let position = school.position(of: index, at: alpha)
            let velocity = school.velocities[index]
            let cell = SIMD2<Int32>((position / pixel).rounded(.toNearestOrEven))
            let facing: Int8 = velocity.x < 0 ? -1 : 1
            let climb = atan2(velocity.y, abs(velocity.x))
            let tilt = Int8((min(max(climb, -Tuning.maxTilt), Tuning.maxTilt) / Tuning.tiltStep).rounded())
            let last = drawn[index]
            guard cell != last.cell || facing != last.facing || tilt != last.tilt else { continue }
            drawn[index] = (cell, facing, tilt)
            let sprite = fish[index]
            sprite.position = CGPoint(x: CGFloat(cell.x) * Tuning.pixel, y: CGFloat(cell.y) * Tuning.pixel)
            sprite.xScale = CGFloat(facing)
            sprite.zRotation = CGFloat(Float(tilt) * Tuning.tiltStep) * CGFloat(facing)
        }
    }

    // MARK: - Shaders

    /// The water: bands of colour from the top of the screen down to the
    /// depths, their edges broken by an ordered dither on the art pixel grid,
    /// and streaks of light shimmering in the top band, fading with depth.
    private static let waterShaderSource = """
    // Frequencies are multiples of W = 2π/120, so the pattern loops when u_t wraps.
    #define W 0.0523599
    #define PIXEL \(Double(Tuning.pixel))
    #define BANDS 7.0

    // Ordered dither, 0…1, on a 4×4 cell grid.
    float bayer2(vec2 a) {
        a = floor(a);
        return fract(a.x / 2.0 + a.y * a.y * 0.75);
    }
    float bayer4(vec2 a) {
        return bayer2(0.5 * a) * 0.25 + bayer2(a);
    }

    void main() {
        vec2 p = v_tex_coord * u_size;
        vec2 cell = floor(p / PIXEL);

        // 0 at the top of the screen, 1 at the bottom.
        float depth = clamp(1.0 - p.y / u_size.y, 0.0, 1.0);

        vec3 shallow = vec3(0.13, 0.42, 0.52);
        vec3 middle = vec3(0.05, 0.22, 0.36);
        vec3 deep = vec3(0.02, 0.07, 0.15);
        // Depth falls into flat bands; the dither picks between two bands near an edge.
        float level = floor(pow(depth, 0.8) * BANDS + bayer4(cell));
        float shade = clamp(level / BANDS, 0.0, 1.0);
        vec3 color = shade < 0.5
            ? mix(shallow, middle, shade * 2.0)
            : mix(middle, deep, shade * 2.0 - 1.0);

        // Light from the surface far above, shimmering in slanted streaks.
        float streak = sin(p.x * 0.02 + p.y * 0.008 + u_t * 3.0 * W)
                     * sin(p.x * 0.047 - p.y * 0.011 - u_t * 5.0 * W);
        float shimmer = step(0.55, streak) * step(bayer4(cell) * 0.6, 1.0 - depth * 4.0);
        color = mix(color, shallow * 1.35, shimmer * 0.5);

        gl_FragColor = vec4(color, 1.0);
    }
    """
}
