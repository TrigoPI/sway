import AppKit
import SpriteKit
import simd

/// The open sea in pixel art, seen from the side and from well under the
/// surface, which never shows: water darkening with depth in a few flat bands,
/// light shimmering in the shallower water at the top.
///
/// The water is pixelated as a whole by a `PixelatedLayer`, as in the Pond,
/// so its shader runs once per art pixel. The fish are not: inside that layer
/// they could only move by whole art pixels, which reads as a staircase. They
/// are drawn at the screen's resolution instead, their art scaled up with
/// `.nearest` so it stays blocky, and glide by device pixels.
///
/// The fish are boids (`BoidSchool`), one school per kind (`OceanFish`),
/// each on its own layer of depth, stepped at a fixed `Tuning.stepRate`
/// whatever the frame rate, and drawn between their last two steps. A fish's
/// sprite is only written when its device pixel, its facing or its tilt
/// frame changes.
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
        /// How many fish in all, shared between the kinds;
        /// `SWAY_OCEAN_BOIDS=n` overrides it, to measure.
        static let fishCount = ProcessInfo.processInfo.environment["SWAY_OCEAN_BOIDS"].flatMap(Int.init) ?? 380
        /// How far the mouse frightens fish, in points: from a slow or still
        /// mouse to a fast one, for the nearest layer.
        static let mouseRadius: ClosedRange<Float> = 90...190
        /// How the mouse's speed sets its reach.
        static let stir = MouseStir.Tuning(fullSpeed: 1200, rise: 10, fade: 1.5)
        /// How far beyond an icon area fish keep away, in points.
        static let iconMargin: CGFloat = 20
        /// Seconds of the clock between two looks at the sun, and the
        /// shortest real wait however fast `SWAY_TIME_SPEED` runs it.
        static let paletteInterval: Double = 30
        static let shortestPaletteInterval: Double = 0.25
        /// A palette change smaller than this (in a channel, 0…1) is not written.
        static let paletteThreshold: Float = 0.5 / 255
        /// How far the rays slant at sunrise and sunset, in points across per
        /// point down; they hang straight down at noon.
        static let raySlant: Float = 0.45
    }

    /// Drawing order: the water inside the pixelated layer, the fish above it.
    private enum Layer {
        static let water: CGFloat = -1
        /// The farthest kind's fish, in the scene; each nearer kind is one above.
        static let fish: CGFloat = 1
    }

    /// One kind's school and its sprites.
    private struct Shoal {
        let school: BoidSchool
        let sprites: [SKSpriteNode]
        /// Per livery, the tilt frames from diving to climbing.
        let frames: [[SKTexture]]
        /// What each sprite last showed: its device pixel, facing and tilt frame.
        var drawn: [(cell: SIMD2<Int32>, facing: Int8, tilt: Int8)]
    }

    private let pixelated = PixelatedLayer(pixel: Tuning.pixel, bleed: Tuning.bleed)
    private let timeUniform = SKUniform(name: "u_t", float: 0)
    private let shallowUniform = SKUniform(name: "u_shallow", vectorFloat3: OceanPalette.day.shallow)
    private let middleUniform = SKUniform(name: "u_middle", vectorFloat3: OceanPalette.day.middle)
    private let deepUniform = SKUniform(name: "u_deep", vectorFloat3: OceanPalette.day.deep)
    private let raysUniform = SKUniform(name: "u_rays", vectorFloat4: OceanPalette.day.rays)
    private let slantUniform = SKUniform(name: "u_slant", float: 0)

    /// Where the sun is; set its coordinate for the real sun there.
    var clock = SunClock()
    private var palette: OceanPalette?
    private var slant: Float = 0
    /// Scene time of the next look at the sun; nil before the first.
    private var nextPaletteCheck: CGFloat?
    private var shoals: [Shoal] = []
    private var predators: OceanPredators?
    private let kelp = OceanKelp()
    private var bubbles: OceanBubbles?
    private let fishNode = SKNode()
    private weak var scene: SKScene?
    /// Time left over towards the next step, in seconds.
    private var pending: CGFloat = 0
    private var simulatedTime: Float = 0
    private var lastMouse: CGPoint?
    private var stir = MouseStir(Tuning.stir)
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
                timeUniform, shallowUniform, middleUniform, deepUniform, raysUniform, slantUniform,
            ]
        )
        pixelated.content.addChild(water)

        self.scene = scene
        scene.addChild(fishNode)
        let kinds = OceanFish.kinds
        var images: [String: CGImage] = [:]
        for kind in kinds {
            let middle = (kind.band.lowerBound + kind.band.upperBound) / 2
            images.merge(kind.images(water: Self.water(atHeight: middle))) { first, _ in first }
        }
        images.merge(OceanPredators.images(water: Self.water(atHeight: 0.5))) { first, _ in first }
        let textures = Bitmap.atlas(images, filtering: .nearest)
        let shareSum = kinds.reduce(0) { $0 + $1.share }
        shoals = kinds.enumerated().map { layer, kind in
            let count = max(Int((Double(Tuning.fishCount) * kind.share / shareSum).rounded()), 1)
            let school = BoidSchool(
                count: count,
                band: (minX: 0, maxX: Float(size.width),
                       minY: Float(size.height * kind.band.lowerBound),
                       maxY: Float(size.height * kind.band.upperBound)),
                tuning: kind.tuning(pixel: Tuning.pixel),
                groups: kind.groups,
                seed: 0x0CEA_0001 &+ UInt64(layer)
            )
            let frames = kind.liveries.indices.map { livery in
                (-OceanFish.maxTilt...OceanFish.maxTilt).map { textures[kind.textureName(livery: livery, tilt: $0)]! }
            }
            let spriteSize = CGSize(width: CGFloat(kind.width) * Tuning.pixel,
                                    height: CGFloat(kind.frameHeight) * Tuning.pixel)
            let sprites = (0..<count).map { index in
                let sprite = SKSpriteNode(texture: frames[index % frames.count][OceanFish.maxTilt], size: spriteSize)
                sprite.zPosition = Layer.fish + CGFloat(layer)
                fishNode.addChild(sprite)
                return sprite
            }
            return Shoal(school: school, sprites: sprites, frames: frames,
                         drawn: Array(repeating: (SIMD2(Int32.min, Int32.min), 0, 0), count: count))
        }
        kelp.build(in: fishNode, size: size, pixel: Tuning.pixel, fishZ: Layer.fish,
                   water: { Self.water(atHeight: $0) }, timeUniform: timeUniform, lightUniform: raysUniform)
        predators = OceanPredators(textures: textures, parent: fishNode, size: size,
                                   pixel: Tuning.pixel, fishZ: Layer.fish)
        bubbles = OceanBubbles(parent: fishNode, size: size, pixel: Tuning.pixel, fishZ: Layer.fish,
                               water: { Self.water(atHeight: $0) })
        lookAtTheSun()
        draw(alpha: 1)
        pixelated.refresh()
    }

    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        // The water's frequencies are multiples of 2π/120, so wrapping keeps
        // the shader's float precise for days.
        timeUniform.floatValue = Float(time.truncatingRemainder(dividingBy: 120))
        followTheSun(time: time)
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
        if dt > 0 { _ = stir.update(mouse: mouse, dt: dt) }
        kelp.update(mouse: mouse, dt: dt)
        let mouseRadius = Tuning.mouseRadius.lowerBound
            + (Tuning.mouseRadius.upperBound - Tuning.mouseRadius.lowerBound) * Float(stir.strength)

        let stepDuration = 1 / Tuning.stepRate
        pending += dt
        var steps = 0
        var isActive = false
        while pending >= stepDuration && steps < Tuning.maxStepsPerFrame {
            var threats: [BoidSchool.Threat] = []
            if let mouse {
                threats.append(BoidSchool.Threat(position: SIMD2(Float(mouse.x), Float(mouse.y)),
                                                 radius: mouseRadius, isMoving: mouseMoved))
            }
            mouseMoved = false
            simulatedTime += Float(stepDuration)
            predators?.step(dt: Float(stepDuration), time: simulatedTime, schools: shoals.map(\.school))
            for (layer, shoal) in shoals.enumerated() {
                var shoalThreats = threats
                if let predator = predators?.threat(forLayer: layer) { shoalThreats.append(predator) }
                let frightened = shoal.school.step(dt: Float(stepDuration), time: simulatedTime,
                                                   threats: shoalThreats, obstacles: self.obstacles)
                isActive = isActive || frightened
            }
            pending -= stepDuration
            steps += 1
        }
        if steps == Tuning.maxStepsPerFrame { pending = min(pending, stepDuration) }
        // A predator crosses fast: the full frame rate keeps it smooth.
        isActive = isActive || predators?.isActive == true
        // The kelp swings back and settles once the mouse has gone.
        isActive = isActive || kelp.isMoving
        draw(alpha: Float(pending / stepDuration))
        bubbles?.update(dt: dt, mouse: mouse, scale: Float(scene?.view?.window?.backingScaleFactor ?? 2))
        pixelated.refresh()
        return isActive
    }

    /// Places each fish between its last two steps, on a device pixel,
    /// facing the way it swims and showing the tilt frame nearest its climb
    /// or dive; a sprite is only written when one of those changes.
    private func draw(alpha: Float) {
        let scale = Float(scene?.view?.window?.backingScaleFactor ?? 2)
        predators?.draw(alpha: alpha, scale: scale)
        let maxTilt = Float(OceanFish.maxTilt)
        for layer in shoals.indices {
            let school = shoals[layer].school
            let sprites = shoals[layer].sprites
            let frames = shoals[layer].frames
            for index in sprites.indices {
                let position = school.position(of: index, at: alpha)
                let velocity = school.velocities[index]
                let cell = SIMD2<Int32>((position * scale).rounded(.toNearestOrEven))
                let facing: Int8 = velocity.x < 0 ? -1 : 1
                let slope = velocity.y / max(abs(velocity.x), 0.001)
                let tilt = Int8(min(max((slope / Float(OceanFish.shearPerTilt)).rounded(), -maxTilt), maxTilt))
                let last = shoals[layer].drawn[index]
                guard cell != last.cell || facing != last.facing || tilt != last.tilt else { continue }
                shoals[layer].drawn[index] = (cell, facing, tilt)
                let sprite = sprites[index]
                sprite.position = CGPoint(x: CGFloat(Float(cell.x) / scale), y: CGFloat(Float(cell.y) / scale))
                if facing != last.facing { sprite.xScale = CGFloat(facing) }
                if tilt != last.tilt {
                    sprite.texture = frames[index % frames.count][Int(tilt) + OceanFish.maxTilt]
                }
            }
        }
    }

    // MARK: - Time of day

    /// Looks at the sun every `paletteInterval` of the clock; never asks for
    /// the full frame rate, the light changes far too slowly.
    private func followTheSun(time: CGFloat) {
        guard let next = nextPaletteCheck else {
            nextPaletteCheck = time + CGFloat(Self.paletteWait)
            return
        }
        guard time >= next else { return }
        nextPaletteCheck = time + CGFloat(Self.paletteWait)
        lookAtTheSun()
    }

    /// Works out the light for now and writes it if it changed enough to
    /// show: the water's uniforms, and every fish's tint.
    private func lookAtTheSun() {
        let sun = clock.sun(at: clock.now())
        let new = OceanPalette.at(elevation: sun.elevation)
        // Morning light slants one way, evening light the other.
        let newSlant = sun.dayProgress.map { Float($0 * 2 - 1) * Tuning.raySlant } ?? 0
        let slantChanged = abs(newSlant - slant) > 0.005
        if slantChanged {
            slant = newSlant
            slantUniform.floatValue = newSlant
        }
        guard palette.map({ new.differs(from: $0, by: Tuning.paletteThreshold) }) ?? true else { return }
        let tintChanged = palette.map { simd_reduce_max(simd_abs(new.tint - $0.tint)) > Tuning.paletteThreshold } ?? true
        palette = new
        shallowUniform.vectorFloat3Value = new.shallow
        middleUniform.vectorFloat3Value = new.middle
        deepUniform.vectorFloat3Value = new.deep
        raysUniform.vectorFloat4Value = new.rays
        guard tintChanged else { return }
        let tint = NSColor(calibratedRed: CGFloat(new.tint.x), green: CGFloat(new.tint.y),
                           blue: CGFloat(new.tint.z), alpha: 1)
        for shoal in shoals {
            for sprite in shoal.sprites {
                sprite.color = tint
                sprite.colorBlendFactor = 1
            }
        }
        predators?.setTint(tint)
        bubbles?.setTint(tint)
        kelp.tintUniform.vectorFloat3Value = new.tint
    }

    /// Real seconds between two looks at the sun: `paletteInterval` of the
    /// clock, however fast it runs.
    private static let paletteWait: Double = {
        let speed = SunClock.Override.launch.speed ?? 1
        return max(Tuning.paletteInterval / speed, Tuning.shortestPaletteInterval)
    }()

    /// The water's colour at a height, as a share of the screen's from the
    /// bottom, without the shader's bands: what a far fish fades towards.
    private static func water(atHeight height: CGFloat) -> (r: Double, g: Double, b: Double) {
        let shallow = (0.13, 0.42, 0.52), middle = (0.05, 0.22, 0.36), deep = (0.02, 0.07, 0.15)
        let shade = pow(Double(1 - min(max(height, 0), 1)), 0.8)
        func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> (r: Double, g: Double, b: Double) {
            (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
        }
        return shade < 0.5 ? mix(shallow, middle, shade * 2) : mix(middle, deep, shade * 2 - 1)
    }

    // MARK: - Shaders

    /// Caustics: the net of light the waves above focus, as a function of a
    /// point in the scene's points, 0…1, bright along wavering lines that
    /// cross. Shared by the water and the kelp so the light on the kelp is
    /// the water's; needs `W` and `u_t`. Frequencies are multiples of W, so
    /// the net loops when u_t wraps.
    static let causticSource = """
    float caustic(vec2 p) {
        vec2 q = p * 0.011;
        float t = u_t * W;
        q += 0.55 * vec2(sin(q.y * 1.3 + t * 4.0), sin(q.x * 1.1 - t * 3.0));
        q += 0.35 * vec2(sin(q.y * 2.3 - t * 6.0), sin(q.x * 2.1 + t * 5.0));
        float a = sin(q.x * 2.0 + t * 7.0) + sin(q.y * 2.6 - t * 5.0);
        float b = sin((q.x - q.y) * 1.7 - t * 6.0) + sin((q.x + q.y) * 1.2 + t * 8.0);
        float la = 1.0 - smoothstep(0.0, 0.3, abs(a));
        float lb = 1.0 - smoothstep(0.0, 0.3, abs(b));
        return max(la, lb);
    }
    """

    /// The water: bands of colour from the top of the screen down to the
    /// depths, their edges broken by an ordered dither on the art pixel grid,
    /// streaks of light shimmering in the top band, and rays of light
    /// slanting down from the surface, and caustics wavering through the
    /// upper water, all fading with depth. The colours, the light's
    /// strength and the rays' slant come from the time of day.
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

    \(causticSource)

    void main() {
        vec2 p = v_tex_coord * u_size;
        vec2 cell = floor(p / PIXEL);

        // 0 at the top of the screen, 1 at the bottom.
        float depth = clamp(1.0 - p.y / u_size.y, 0.0, 1.0);

        vec3 shallow = u_shallow;
        vec3 middle = u_middle;
        vec3 deep = u_deep;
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

        // Rays from the surface: broad shafts slanting with the sun, slowly
        // widening and narrowing, fading with depth, dithered on the grid.
        float x = p.x + (u_size.y - p.y) * u_slant;
        float shafts = sin(x * 0.0071 + sin(x * 0.0023 + u_t * W) * 1.6 + u_t * 2.0 * W) * 0.5 + 0.5;
        float fine = sin(x * 0.0193 - u_t * 3.0 * W) * 0.5 + 0.5;
        float ray = pow(shafts, 5.0) * (0.6 + 0.4 * fine) * pow(1.0 - depth, 1.6) * u_rays.w;
        float lit = step(bayer4(cell + vec2(2.0, 1.0)), ray * 1.6);
        color = mix(color, u_rays.rgb, lit * 0.16 + ray * 0.10);

        // Caustics: the net of light, brighter in the shafts, fading with
        // depth, dithered on the grid.
        float net = caustic(p) * pow(1.0 - depth, 1.3) * u_rays.w * (0.7 + ray * 1.5);
        float glint = step(bayer4(cell + vec2(1.0, 3.0)), net * 1.3);
        color = mix(color, u_rays.rgb, glint * 0.12);

        gl_FragColor = vec4(color, 1.0);
    }
    """
}
