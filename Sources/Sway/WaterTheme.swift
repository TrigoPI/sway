import AppKit
import SpriteKit
import simd

/// A water surface seen from above: caustics drift over a shallow tropical
/// lagoon, the mouse leaves ripples behind it, and ripples that reach an icon
/// echo off it.
///
/// The water is one full-screen sprite with a fragment shader, so the GPU does
/// the per-pixel work; the CPU only moves a handful of ripples and the rings
/// around the icons.
final class WaterTheme: Theme {
    let backgroundColor = NSColor(calibratedRed: 0.05, green: 0.50, blue: 0.56, alpha: 1)

    enum Tuning {
        /// Slots in the shader. A ripple never takes a busy slot: that would cut a
        /// visible ring off at once.
        static let rippleCount = 10
        /// Free slots kept for the mouse; below this, the faintest ripple fades out early.
        static let spareSlots = 2
        /// How long an early fade-out lasts, in seconds.
        static let retireTime: CGFloat = 0.3
        /// How fast a ring spreads, in points per second. Must match the shader.
        static let rippleSpeed: CGFloat = 190
        /// How fast a ripple fades, per second.
        static let rippleDecay: CGFloat = 0.9
        /// Amplitude under which a ripple is dropped.
        static let rippleFloor: CGFloat = 0.02
        /// Distance the mouse travels between two ripples.
        static let mouseStep: CGFloat = 64
        /// Mouse speed, in points per second, that gives a full-strength ripple.
        static let fullStrengthSpeed: CGFloat = 1400
        /// Share of a ripple's amplitude sent back out by an icon it reaches.
        static let echoShare: CGFloat = 0.5
        static let ringPeriod: CGFloat = 5
        static let ringGrowth: CGFloat = 0.45
        static let ringAlpha: CGFloat = 0.22
        /// Smallest change worth sending to SpriteKit.
        static let minimumScaleChange: CGFloat = 0.002
        static let minimumAlphaChange: CGFloat = 0.01
    }

    private struct Ripple {
        var center: CGPoint
        var age: CGFloat
        var strength: CGFloat
        var isEcho: Bool
        /// Icons this ripple has already echoed off.
        var echoed: Set<Int>
        /// 1, or falling to 0 once the ripple is fading out early to free its slot.
        var fade: CGFloat = 1
        var isRetiring = false

        var amplitude: CGFloat { strength * exp(-Tuning.rippleDecay * age) * fade }
        var isAlive: Bool { strength > 0 && amplitude > Tuning.rippleFloor }

        static let none = Ripple(center: .zero, age: 0, strength: 0, isEcho: false, echoed: [])
    }

    private struct Ring {
        let node: SKSpriteNode
        let phase: CGFloat
        var drawnScale: CGFloat
        var drawnAlpha: CGFloat
    }

    private weak var scene: SKScene?
    private let timeUniform = SKUniform(name: "u_t", float: 0)
    private var rippleUniforms: [SKUniform] = []
    private var ripples = Array(repeating: Ripple.none, count: Tuning.rippleCount)
    /// Whether a slot was alive last frame, so a dead one is cleared only once.
    private var slotWasAlive = Array(repeating: false, count: Tuning.rippleCount)
    private var lastMouse: CGPoint?
    private var lastRippleMouse: CGPoint?
    private var lastRippleTime: CGFloat = 0
    private var obstacles: [CGRect] = []
    private var fields: [ObstacleField] = []
    private var rings: [Ring] = []
    private lazy var ringTexture = Self.ringTexture()
    private let seaweed = SeaweedBed()
    private let school = FishSchool()

    /// Drawing order above the water.
    private enum Layer {
        static let seaweed: CGFloat = 1
        /// Shadows at this level, fish just above.
        static let fish: CGFloat = 2
        static let rings: CGFloat = 5
    }

    func build(in scene: SKScene) {
        self.scene = scene
        let size = scene.size
        rippleUniforms = (0..<Tuning.rippleCount).map {
            SKUniform(name: "u_r\($0)", vectorFloat4: vector_float4(0, 0, 0, 0))
        }
        let water = SKSpriteNode(color: backgroundColor, size: size)
        water.anchorPoint = .zero
        water.position = .zero
        water.zPosition = -1
        water.shader = SKShader(
            source: Self.shaderSource,
            uniforms: [
                SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height))),
                timeUniform,
            ] + rippleUniforms
        )
        scene.addChild(water)
        seaweed.build(in: scene, zPosition: Layer.seaweed)
        school.build(in: scene, zPosition: Layer.fish)
    }

    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        // The caustics loop every 120 s (their frequencies are multiples of
        // 2π/120), so wrapping keeps the shader's float precise for days.
        timeUniform.floatValue = Float(time.truncatingRemainder(dividingBy: 120))

        if obstacles != self.obstacles { layOutIcons(obstacles) }
        followMouse(mouse, dt: dt, time: time)

        var isActive = false
        for index in ripples.indices where ripples[index].strength > 0 {
            ripples[index].age += dt
            if ripples[index].isRetiring {
                ripples[index].fade = max(ripples[index].fade - dt / Tuning.retireTime, 0)
            }
            if ripples[index].isAlive {
                isActive = true
                echo(ripples[index], from: index)
            } else {
                ripples[index] = .none
            }
        }
        writeRipples()
        animateRings(time: time)
        let seaweedMoves = seaweed.update(dt: dt, time: time, mouse: mouse)
        let fishFlee = school.update(dt: dt, time: time, mouse: mouse, obstacles: fields)
        return isActive || seaweedMoves || fishFlee
    }

    // MARK: - Ripples

    private func followMouse(_ mouse: CGPoint?, dt: CGFloat, time: CGFloat) {
        defer { lastMouse = mouse }
        guard let mouse else { lastRippleMouse = nil; return }
        guard let anchor = lastRippleMouse else { lastRippleMouse = mouse; lastRippleTime = time; return }

        let travelled = hypot(mouse.x - anchor.x, mouse.y - anchor.y)
        guard travelled >= Tuning.mouseStep else { return }
        let speed = travelled / max(time - lastRippleTime, dt, 1.0 / 60)
        let strength = 0.35 + 0.65 * min(speed / Tuning.fullStrengthSpeed, 1)
        spawn(at: mouse, strength: strength, isEcho: false)
        lastRippleMouse = mouse
        lastRippleTime = time
    }

    /// Sends a fainter ripple out from every icon the ring of `ripple` has just reached.
    /// Echoes do not echo again, so one ripple never fills every slot.
    private func echo(_ ripple: Ripple, from index: Int) {
        guard !ripple.isEcho else { return }
        let radius = ripple.age * Tuning.rippleSpeed
        for (icon, field) in fields.enumerated() where !ripple.echoed.contains(icon) {
            let distance = hypot(field.center.x - ripple.center.x, field.center.y - ripple.center.y)
            guard radius >= distance - field.radius * 0.5 else { continue }
            ripples[index].echoed.insert(icon)
            let strength = ripple.amplitude * Tuning.echoShare
            if strength > Tuning.rippleFloor * 2 {
                spawn(at: field.center, strength: strength, isEcho: true)
            }
        }
    }

    /// Puts a ripple in a free slot, or drops it if there is none. A mouse ripple
    /// then fades out the faintest ones early, so the next one finds room.
    private func spawn(at center: CGPoint, strength: CGFloat, isEcho: Bool) {
        if let slot = ripples.indices.first(where: { !ripples[$0].isAlive }) {
            // A ripple born inside an icon area has already reached that icon.
            let inside = Set(fields.indices.filter {
                hypot(fields[$0].center.x - center.x, fields[$0].center.y - center.y) < fields[$0].radius * 0.5
            })
            ripples[slot] = Ripple(center: center, age: 0, strength: strength, isEcho: isEcho, echoed: inside)
        }
        guard !isEcho else { return }
        var free = ripples.filter { !$0.isAlive || $0.isRetiring }.count
        while free < Tuning.spareSlots,
              let faintest = ripples.indices
                  .filter({ ripples[$0].isAlive && !ripples[$0].isRetiring && ripples[$0].age > 0 })
                  .min(by: { ripples[$0].amplitude < ripples[$1].amplitude }) {
            ripples[faintest].isRetiring = true
            free += 1
        }
    }

    /// Hands the live ripples to the shader, clearing a dead slot once.
    private func writeRipples() {
        for index in ripples.indices {
            let ripple = ripples[index]
            let alive = ripple.strength > 0
            guard alive || slotWasAlive[index] else { continue }
            slotWasAlive[index] = alive
            rippleUniforms[index].vectorFloat4Value = alive
                ? vector_float4(Float(ripple.center.x), Float(ripple.center.y),
                                Float(ripple.age), Float(ripple.amplitude))
                : vector_float4(0, 0, 0, 0)
        }
    }

    // MARK: - Rings around icons

    private func layOutIcons(_ obstacles: [CGRect]) {
        self.obstacles = obstacles
        fields = obstacles.map { ObstacleField(rect: $0, margin: 6) }
        rings.forEach { $0.node.removeFromParent() }
        rings = []
        guard let scene else { return }
        for field in fields {
            for phase in [0, 0.5] as [CGFloat] {
                let node = SKSpriteNode(texture: ringTexture)
                node.size = CGSize(width: field.radius * 1.5, height: field.radius * 1.5)
                node.position = field.center
                node.alpha = 0
                node.blendMode = .add
                node.zPosition = Layer.rings
                scene.addChild(node)
                rings.append(Ring(node: node, phase: phase, drawnScale: 1, drawnAlpha: 0))
            }
        }
    }

    /// Each icon breathes out a slow ring, like something floating on still water.
    private func animateRings(time: CGFloat) {
        for index in rings.indices {
            var ring = rings[index]
            let cycle = (time / Tuning.ringPeriod + ring.phase).truncatingRemainder(dividingBy: 1)
            let scale = 1 + Tuning.ringGrowth * cycle
            // Fades in quickly, then out as it spreads.
            let alpha = Tuning.ringAlpha * min(cycle * 6, 1) * (1 - cycle)
            if abs(scale - ring.drawnScale) >= Tuning.minimumScaleChange
                || abs(alpha - ring.drawnAlpha) >= Tuning.minimumAlphaChange {
                ring.node.setScale(scale)
                ring.node.alpha = alpha
                ring.drawnScale = scale
                ring.drawnAlpha = alpha
                rings[index] = ring
            }
        }
    }

    private static func ringTexture() -> SKTexture {
        let side = 256
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let center = CGPoint(x: side / 2, y: side / 2)
        let colors = [
            NSColor(calibratedRed: 0.6, green: 0.9, blue: 0.95, alpha: 0).cgColor,
            NSColor(calibratedRed: 0.6, green: 0.9, blue: 0.95, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.6, green: 0.9, blue: 0.95, alpha: 0).cgColor,
        ] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                  locations: [0.82, 0.92, 1])!
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: CGFloat(side) / 2, options: [])
        return SKTexture(cgImage: context.makeImage()!)
    }

    // MARK: - Shader

    /// u_r0…u_r9: ripple centre (points), age (s), amplitude; amplitude 0 is an empty slot.
    private static let shaderSource: String = {
        let ripples = (0..<Tuning.rippleCount).map { "ripple(u_r\($0), p)" }.joined(separator: " + ")
        return """
        // Frequencies are multiples of W = 2π/120, so the pattern loops when u_t wraps.
        #define W 0.0523599

        // Bright lines where warped waves cross zero: a web like light through water.
        float caustic(vec2 q, float t) {
            q += 0.55 * vec2(sin(q.y * 1.3 + t * 13.0 * W), sin(q.x * 1.1 - t * 11.0 * W));
            q += 0.35 * vec2(sin(q.y * 2.3 - t * 10.0 * W), sin(q.x * 2.1 + t * 15.0 * W));
            float a = sin(q.x * 2.2) * sin(q.y * 2.0);
            float b = sin((q.x - q.y) * 1.7 + t * 6.0 * W);
            float line = 1.0 - abs(a * 0.75 + b * 0.25);
            return pow(line, 7.0);
        }

        // One ring: xy is how far it bends the light, z the height of the surface.
        vec3 ripple(vec4 r, vec2 p) {
            if (r.w <= 0.0) { return vec3(0.0); }
            vec2 d = p - r.xy;
            float dist = length(d);
            float band = dist - r.z * \(Double(Tuning.rippleSpeed));
            float width = 26.0 + r.z * 14.0;
            if (abs(band) > width * 3.0) { return vec3(0.0); }
            float envelope = exp(-band * band / (2.0 * width * width)) * r.w;
            float phase = band * 0.10;
            vec2 direction = d / max(dist, 1.0);
            return vec3(direction * cos(phase) * envelope, sin(phase) * envelope);
        }

        void main() {
            vec2 p = v_tex_coord * u_size;
            vec3 wave = \(ripples);

            vec2 q = (p + wave.xy * 16.0) / 210.0;
            float light = caustic(q, u_t) + 0.6 * caustic(q * 1.7 + 3.1, u_t * 0.8);

            vec2 v = v_tex_coord - 0.5;
            float vignette = 1.0 - dot(v, v) * 0.45;
            // A shallow lagoon: deeper teal at the bottom, sandy turquoise at the top.
            vec3 lagoon = mix(vec3(0.02, 0.42, 0.50), vec3(0.10, 0.62, 0.64), v_tex_coord.y);
            vec3 color = lagoon * vignette;
            color += vec3(0.75, 0.96, 0.92) * light * 0.20;
            color += vec3(0.85, 1.0, 0.98) * max(wave.z, 0.0) * 0.10;
            color -= vec3(0.02, 0.06, 0.06) * max(-wave.z, 0.0);
            gl_FragColor = vec4(color, 1.0);
        }
        """
    }()
}
