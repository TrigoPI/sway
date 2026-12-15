import AppKit
import SpriteKit
import simd

/// A koi pond in pixel art, seen in three-quarter view: dark water with
/// reddish stems under it, koi, lily pads and a clump of reeds, grass and
/// leaves around the icons; the mouse leaves ripples behind it.
///
/// The water lies on a plane seen at a slant, squashed vertically by
/// `Perspective.squash`: a ring on the water shows as an ellipse, a koi swimming
/// up the screen looks shorter. Things that stand (reeds, flowers) are drawn
/// upright, and what is lower on screen is nearer, so drawn in front.
///
/// Everything is pixelated as a whole by an effect node: its content is
/// shrunk by the art pixel's size, so the effect renders it at about one texel
/// per art pixel, and a shader draws each texel back as one crisp block. Moving
/// and rotating things stay on the same pixel grid, and the extra pass stays
/// small.
final class PondTheme: Theme {
    let backgroundColor = NSColor(calibratedRed: 0.05, green: 0.15, blue: 0.20, alpha: 1)

    /// How the water plane maps to the screen.
    enum Perspective {
        /// Screen points per plane point, vertically; horizontally it is 1.
        static let squash: CGFloat = 0.6

        static func toScreen(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: p.y * squash) }
        static func toPlane(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: p.y / squash) }
        static func toPlane(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: rect.minY / squash, width: rect.width, height: rect.height / squash)
        }
    }

    enum Tuning {
        /// Side of one art pixel, in points.
        static let pixel: CGFloat = 4
        /// How far past the screen edges the pixelated layer's render reaches,
        /// in points: more than anything inside it ever sticks out (a koi
        /// turning at the edge, a pad bobbing), so its frame never changes. A
        /// whole number of art pixels, so the render's texels line up with them.
        static let bleed = CGSize(width: 220, height: 140)
        /// Ripple slots in the shader; a ripple with no free slot is dropped. Enough
        /// for a fast sweep: one ring per `mouseStep` lasting `rippleLifetime`
        /// fills them only past about 1200 points per second. Each slot is one
        /// cheap test per water texel, and the water renders at art-pixel size.
        /// A multiple of 4: the shader gets them four to a matrix, as each
        /// uniform takes one of Metal's 31 buffers.
        static let rippleCount = 32
        /// How fast a ring spreads, in plane points per second. Must match the shader.
        static let rippleSpeed: CGFloat = 120
        /// How long a ripple lasts, in seconds; its opacity eases down to zero
        /// over that time, so it never vanishes while it still shows.
        static let rippleLifetime: CGFloat = 2.4
        /// Distance the mouse travels on the water between two ripples, in plane points.
        static let mouseStep: CGFloat = 90
        /// Mouse speed, in plane points per second, that gives a full-strength ripple.
        static let fullStrengthSpeed: CGFloat = 1400
        /// How far beyond an icon area the koi keep away, in plane points.
        static let koiMargin: CGFloat = 30
        /// Where lily pads gather, in unit screen coordinates; stems grow from under them.
        static let clusters = [
            CGPoint(x: 0.10, y: 0.80), CGPoint(x: 0.62, y: 0.93), CGPoint(x: 0.82, y: 0.30),
            CGPoint(x: 0.38, y: 0.42), CGPoint(x: 0.05, y: 0.12),
        ]
    }

    private struct Ripple {
        var center: CGPoint
        var age: CGFloat
        var strength: CGFloat

        /// The ring's opacity: its strength, easing down to zero at the end of its life.
        var amplitude: CGFloat {
            let left = max(1 - age / Tuning.rippleLifetime, 0)
            return strength * left * left
        }
        var isAlive: Bool { strength > 0 && age < Tuning.rippleLifetime }

        static let none = Ripple(center: .zero, age: 0, strength: 0)
    }

    /// Drawing order inside the pixelated layer.
    private enum Layer {
        static let water: CGFloat = -1
        /// The water plane's moving things: the koi.
        static let plane: CGFloat = 1
        /// Leaves and lily pads float over the koi.
        static let floaters: CGFloat = 4
        /// Reeds stand out of the water, over everything floating.
        static let reeds: CGFloat = 5
    }

    private let pixelator = SKEffectNode()
    /// Holds everything pixelated, shrunk by the art pixel's size inside the
    /// effect node, which grows it back: the effect renders at about one
    /// texel per art pixel instead of the screen's full resolution.
    private let content = SKNode()
    /// The effect node's render covers its children's frame, and is made again
    /// whenever that frame changes, which is costly; a clear sprite past the
    /// screen's edges holds it still. The shader needs it to keep its pixel
    /// grid fixed to the screen.
    private var renderFrame: CGRect = .null
    private let frameUniform = SKUniform(name: "u_frame", vectorFloat4: vector_float4(0, 0, 1, 1))
    /// One texel of the render, in scene points: the art pixel over the screen's scale.
    private let texelUniform = SKUniform(name: "u_texel", float: Float(Tuning.pixel / 2))
    private var screenScale: CGFloat?
    private let timeUniform = SKUniform(name: "u_t", float: 0)
    private var rippleUniforms: [SKUniform] = []
    private var ripples = Array(repeating: Ripple.none, count: Tuning.rippleCount)
    private var slotWasAlive = Array(repeating: false, count: Tuning.rippleCount)
    private var lastRippleMouse: CGPoint?
    private var lastRippleTime: CGFloat = 0
    /// The water plane: its children are laid out in plane points and seen squashed.
    private let plane = SKNode()
    private let school = FishSchool(look: .koi)
    private let pads = LilyPads()
    private let reeds = ReedBed()
    private let tufts = IconTufts()
    private var obstacles: [CGRect] = []
    /// The icon areas on the plane.
    private var planeObstacles: [CGRect] = []
    private var koiFields: [ObstacleField] = []

    func build(in scene: SKScene) {
        let size = scene.size
        pixelator.shouldEnableEffects = true
        pixelator.shouldRasterize = false
        pixelator.shader = SKShader(
            source: Self.pixelShaderSource,
            uniforms: [SKUniform(name: "u_pixel", float: Float(Tuning.pixel)), frameUniform, texelUniform]
        )
        scene.addChild(pixelator)
        pixelator.setScale(Tuning.pixel)
        content.setScale(1 / Tuning.pixel)
        pixelator.addChild(content)
        let extent = CGRect(origin: .zero, size: size)
            .insetBy(dx: -Tuning.bleed.width, dy: -Tuning.bleed.height)
        let frameHolder = SKSpriteNode(color: .clear, size: extent.size)
        frameHolder.anchorPoint = .zero
        frameHolder.position = extent.origin
        frameHolder.zPosition = Layer.water - 1
        content.addChild(frameHolder)

        rippleUniforms = (0..<Tuning.rippleCount / 4).map {
            SKUniform(name: "u_r\($0)", matrixFloat4x4: matrix_float4x4())
        }
        let water = SKSpriteNode(texture: PondFloor.texture(size: size, clusters: Tuning.clusters))
        water.size = size
        water.anchorPoint = .zero
        water.position = .zero
        water.zPosition = Layer.water
        water.shader = SKShader(
            source: Self.waterShaderSource,
            uniforms: [
                SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height))),
                timeUniform,
            ] + rippleUniforms
        )
        content.addChild(water)

        plane.yScale = Perspective.squash
        plane.zPosition = Layer.plane
        content.addChild(plane)
        school.build(in: plane, size: CGSize(width: size.width, height: size.height / Perspective.squash),
                     zPosition: 0)
        pads.build(in: content, size: size, clusters: Tuning.clusters, zPosition: Layer.floaters)
        reeds.build(in: content, size: size, zPosition: Layer.reeds)
        tufts.build(in: content, size: size, tuftZ: Layer.reeds, leafZ: Layer.floaters)
        updateRenderFrame()
    }

    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        // The water's frequencies are multiples of 2π/120, so wrapping keeps
        // the shader's float precise for days.
        timeUniform.floatValue = Float(time.truncatingRemainder(dividingBy: 120))

        if obstacles != self.obstacles {
            self.obstacles = obstacles
            planeObstacles = obstacles.map(Perspective.toPlane)
            koiFields = planeObstacles.map { ObstacleField(rect: $0, margin: Tuning.koiMargin) }
            pads.layOut(planeObstacles)
            reeds.layOut(obstacles)
            tufts.layOut(obstacles)
        }
        let planeMouse = mouse.map(Perspective.toPlane)
        followMouse(planeMouse, dt: dt, time: time)
        var isActive = false
        for index in ripples.indices where ripples[index].strength > 0 {
            ripples[index].age += dt
            if ripples[index].isAlive {
                isActive = true
            } else {
                ripples[index] = .none
            }
        }
        writeRipples()
        let koiFlee = school.update(dt: dt, time: time, mouse: planeMouse, obstacles: koiFields)
        let padsMove = pads.update(dt: dt, time: time, mouse: planeMouse, obstacles: planeObstacles)
        let reedsMove = reeds.update(dt: dt, time: time, mouse: mouse)
        let tuftsMove = tufts.update(dt: dt, time: time, mouse: mouse)
        updateRenderFrame()
        return isActive || koiFlee || padsMove || reedsMove || tuftsMove
    }

    /// Hands the pixel shader the frame it renders and the size of its texels,
    /// when they change; with the frame held still, that is only once.
    private func updateRenderFrame() {
        if let scale = pixelator.scene?.view?.window?.backingScaleFactor, scale != screenScale {
            screenScale = scale
            texelUniform.floatValue = Float(Tuning.pixel / scale)
        }
        let frame = pixelator.calculateAccumulatedFrame()
        guard frame != renderFrame, frame.width > 0, frame.height > 0 else { return }
        renderFrame = frame
        frameUniform.vectorFloat4Value = vector_float4(Float(frame.minX), Float(frame.minY),
                                                       Float(frame.width), Float(frame.height))
    }

    // MARK: - Ripples

    /// - Parameter mouse: the pointer on the water plane.
    private func followMouse(_ mouse: CGPoint?, dt: CGFloat, time: CGFloat) {
        guard let mouse else { lastRippleMouse = nil; return }
        guard let anchor = lastRippleMouse else { lastRippleMouse = mouse; lastRippleTime = time; return }
        let travelled = hypot(mouse.x - anchor.x, mouse.y - anchor.y)
        guard travelled >= Tuning.mouseStep else { return }
        let speed = travelled / max(time - lastRippleTime, dt, 1.0 / 60)
        let strength = 0.45 + 0.55 * min(speed / Tuning.fullStrengthSpeed, 1)
        if let slot = ripples.indices.first(where: { !ripples[$0].isAlive }) {
            ripples[slot] = Ripple(center: mouse, age: 0, strength: strength)
        }
        lastRippleMouse = mouse
        lastRippleTime = time
    }

    /// Hands the live ripples to the shader, four to a matrix, rewriting a
    /// matrix only while one of its slots is alive or has just died.
    private func writeRipples() {
        for group in rippleUniforms.indices {
            let slots = group * 4..<group * 4 + 4
            var changed = false
            for index in slots {
                let alive = ripples[index].strength > 0
                changed = changed || alive || slotWasAlive[index]
                slotWasAlive[index] = alive
            }
            guard changed else { continue }
            let columns = slots.map { index -> vector_float4 in
                let ripple = ripples[index]
                guard ripple.strength > 0 else { return vector_float4(0, 0, 0, 0) }
                return vector_float4(Float(ripple.center.x), Float(ripple.center.y),
                                     Float(ripple.age), Float(ripple.amplitude))
            }
            rippleUniforms[group].matrixFloat4x4Value =
                matrix_float4x4(columns: (columns[0], columns[1], columns[2], columns[3]))
        }
    }

    // MARK: - Shaders

    /// Reads the layer's render back in blocks of u_pixel points, each taking
    /// the colour of one texel inside it, sampled at that texel's centre so the
    /// filtering mixes in no neighbour. u_frame is the render's origin and size
    /// in scene points, so the blocks line up with the screen; u_texel is one
    /// texel, in scene points.
    private static let pixelShaderSource = """
    void main() {
        vec2 p = u_frame.xy + v_tex_coord * u_frame.zw;
        vec2 sample = floor(p / u_pixel) * u_pixel + u_texel * 0.5;
        gl_FragColor = texture2D(u_texture, (sample - u_frame.xy) / u_frame.zw);
    }
    """

    /// The pond's water in a few flat shades, worked out on the plane: darker
    /// pools, pale glints of light, the stems below (the texture), and rings
    /// where the mouse passed.
    /// u_r0, u_r1…: four ripples each, one per column: centre (plane points),
    /// age (s), amplitude; 0 is an empty slot.
    private static let waterShaderSource: String = {
        let ripples = (0..<Tuning.rippleCount).map { "ring(u_r\($0 / 4)[\($0 % 4)], p)" }
            .reduce("0.0") { "max(\($0), \($1))" }
        return """
        // Frequencies are multiples of W = 2π/120, so the pattern loops when u_t wraps.
        #define W 0.0523599
        #define SQUASH \(Double(Perspective.squash))

        float swirl(vec2 q, float t) {
            q += 0.7 * vec2(sin(q.y * 0.9 + t * 3.0 * W), sin(q.x * 0.8 - t * 2.0 * W));
            q += 0.4 * vec2(sin(q.y * 1.7 - t * 4.0 * W), sin(q.x * 1.9 + t * 5.0 * W));
            return sin(q.x * 1.1) * sin(q.y * 1.3) + 0.5 * sin((q.x + q.y) * 0.7 + t * 2.0 * W);
        }

        // One ripple: a crisp line at its front and a fainter one behind,
        // as opaque as its amplitude.
        float ring(vec4 r, vec2 p) {
            if (r.w <= 0.0) { return 0.0; }
            float band = length(p - r.xy) - r.z * \(Double(Tuning.rippleSpeed));
            float front = step(abs(band), 5.5);
            float behind = step(abs(band + 24.0), 4.5);
            return max(front, behind * 0.6) * r.w;
        }

        void main() {
            vec2 p = v_tex_coord * u_size;
            p.y /= SQUASH;
            float wave = \(ripples);

            vec2 q = p / 190.0;
            float pools = swirl(q, u_t);
            float glints = swirl(q * 2.6 + 7.0, u_t * 1.4);

            vec3 deep = vec3(0.040, 0.125, 0.175);
            vec3 water = vec3(0.055, 0.165, 0.215);
            vec3 sheen = vec3(0.085, 0.235, 0.280);
            vec3 glint = vec3(0.150, 0.330, 0.360);

            // Glints gather in patches instead of covering the pond evenly.
            float patches = step(0.15, swirl(q * 0.45 + 3.0, u_t * 0.6));
            float inPool = step(0.55, pools);
            vec3 color = mix(water, deep, inPool);
            color = mix(color, sheen, step(abs(glints), 0.07) * patches * (1.0 - inPool));
            // The stems, a little lost in the water's colour, and bent by the ripples.
            vec4 bed = texture2D(u_texture, v_tex_coord + vec2(0.0, wave * 3.0) / u_size);
            color = mix(color, bed.rgb / max(bed.a, 0.001) * 0.6 + color * 0.4, step(0.5, bed.a));
            // A fading ring blends back into the water as its opacity reaches zero.
            color = mix(color, glint, wave);
            gl_FragColor = vec4(color, 1.0);
        }
        """
    }()
}
