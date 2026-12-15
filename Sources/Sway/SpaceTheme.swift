import AppKit
import SpriteKit
import simd

/// Deep space in pixel art: a dark violet sky with a band of blue nebula and
/// twinkling stars, a large spiral galaxy, tilted, turning very slowly and
/// gently breathing (its arms winding and its disc stretching),
/// bright crosses of light that flare now and then, a shooting star now and
/// then, and a small moon orbiting each icon. Moving the mouse bends the sky
/// around it like a gravitational lens.
///
/// The sky is one full-screen sprite with a fragment shader. Its texture is
/// the sky drawn once at one texel per art pixel; the galaxy is a second
/// texture drawn face-on, which the shader tilts and turns, so the CPU only
/// hands it an angle. The sky is drawn on the grid of art pixels; the
/// galaxy's own blocks turn smoothly across it.
final class SpaceTheme: Theme {
    let backgroundColor = NSColor(calibratedRed: 0.06, green: 0.05, blue: 0.12, alpha: 1)

    enum Tuning {
        /// Side of one art pixel, in points. Must match the shader.
        static let pixel: CGFloat = 4
        /// The galaxy's radius, as a share of the screen's width.
        static let galaxyRadius: CGFloat = 0.36
        /// How flat the galaxy's disc looks: its height over its width.
        static let galaxyTilt: CGFloat = 0.42
        /// The disc's slant on screen, in radians, rising to the left.
        static let galaxySlant: CGFloat = -0.2
        /// Seconds per turn of the galaxy.
        static let galaxyPeriod: CGFloat = 900
        /// Where the galaxy's core goes, in unit screen coordinates, best first;
        /// it moves to the next only when an icon covers it.
        static let galaxySpots = [
            CGPoint(x: 0.42, y: 0.55), CGPoint(x: 0.30, y: 0.45), CGPoint(x: 0.58, y: 0.42),
            CGPoint(x: 0.45, y: 0.30), CGPoint(x: 0.35, y: 0.70),
        ]
        /// How far from an icon area the core must be to stay put, in points.
        static let coreClearance: CGFloat = 140
        /// Reach of the lens around the mouse, in points.
        static let lensRadius: CGFloat = 150
        /// Mouse speed, in points per second, that bends the sky the most.
        static let lensFullSpeed: CGFloat = 900
        /// How fast the lens grows towards the mouse's speed, and fades once it slows, per second.
        static let lensRise: CGFloat = 8
        static let lensFade: CGFloat = 0.9
    }

    private var size: CGSize = .zero
    private let timeUniform = SKUniform(name: "u_t", float: 0)
    /// The galaxy's centre (points) and the cosine and sine of its turn.
    private let galaxyUniform = SKUniform(name: "u_g", vectorFloat4: vector_float4(0, 0, 1, 0))
    private var galaxyCenter: CGPoint = .zero
    private var galaxyAngle: CGFloat = .nan
    private var obstacles: [CGRect] = []
    /// The lens: its centre (points), strength (0...1) and reach (points).
    private let lensUniform = SKUniform(name: "u_lens", vectorFloat4: vector_float4(0, 0, 0, 1))
    private var lensCenter: CGPoint = .zero
    private var lensStrength: CGFloat = 0
    private var lastMouse: CGPoint?
    private let sparkles = StarSparkles()
    private let moons = IconMoons()
    private let shootingStars = ShootingStars()

    /// Drawing order over the sky.
    private enum Layer {
        static let sparkles: CGFloat = 1
        static let shootingStars: CGFloat = 1.5
        static let moons: CGFloat = 2
    }

    func build(in scene: SKScene) {
        size = scene.size
        let columns = Int((size.width / Tuning.pixel).rounded(.up))
        let rows = Int((size.height / Tuning.pixel).rounded(.up))
        let radius = size.width * Tuning.galaxyRadius
        let galaxy = SpaceSky.galaxy(radius: max(Int((radius / Tuning.pixel).rounded()), 8))
        placeGalaxy(Tuning.galaxySpots[0])

        let sky = SKSpriteNode(texture: SpaceSky.background(width: columns, height: rows))
        sky.size = size
        sky.anchorPoint = .zero
        sky.position = .zero
        sky.zPosition = -1
        sky.shader = SKShader(
            source: Self.shaderSource,
            uniforms: [
                SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height))),
                SKUniform(name: "u_sky", vectorFloat2: vector_float2(Float(columns), Float(rows))),
                SKUniform(name: "u_galaxy", texture: galaxy),
                SKUniform(name: "u_shape", vectorFloat4: vector_float4(
                    Float(radius), Float(Tuning.galaxyTilt),
                    Float(cos(Tuning.galaxySlant)), Float(sin(Tuning.galaxySlant)))),
                galaxyUniform,
                lensUniform,
                timeUniform,
            ]
        )
        scene.addChild(sky)

        let art = SpaceArt()
        sparkles.build(in: scene, size: size, art: art, pixel: Tuning.pixel, zPosition: Layer.sparkles)
        moons.build(in: scene, art: art, pixel: Tuning.pixel, zPosition: Layer.moons)
        shootingStars.build(in: scene, size: size, art: art, pixel: Tuning.pixel, zPosition: Layer.shootingStars)
    }

    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        // The twinkling's frequencies are multiples of 2π/120, so wrapping
        // keeps the shader's float precise for days.
        timeUniform.floatValue = Float(time.truncatingRemainder(dividingBy: 120))
        if obstacles != self.obstacles {
            self.obstacles = obstacles
            moveGalaxyOffIcons()
            sparkles.layOut(obstacles)
            moons.layOut(obstacles)
        }
        turnGalaxy(time: time)
        let lensActive = bendSky(mouse: mouse, dt: dt)
        sparkles.update(time: time)
        moons.update(time: time)
        let shooting = shootingStars.update(time: time)
        return lensActive || shooting
    }

    // MARK: - Galaxy

    private func placeGalaxy(_ spot: CGPoint) {
        galaxyCenter = CGPoint(x: spot.x * size.width, y: spot.y * size.height)
        galaxyAngle = .nan
    }

    /// Moves the galaxy to the first spot whose core no icon covers, but only
    /// when an icon covers it where it is, so it seldom jumps.
    private func moveGalaxyOffIcons() {
        func isClear(_ center: CGPoint) -> Bool {
            !obstacles.contains { $0.insetBy(dx: -Tuning.coreClearance, dy: -Tuning.coreClearance).contains(center) }
        }
        guard !isClear(galaxyCenter) else { return }
        let spots = Tuning.galaxySpots.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        guard let spot = spots.first(where: isClear) else { return }
        placeGalaxy(CGPoint(x: spot.x / size.width, y: spot.y / size.height))
    }

    /// Turns the galaxy, writing the angle once its rim has moved a quarter
    /// point (half a pixel on a Retina screen), so the turn looks continuous.
    private func turnGalaxy(time: CGFloat) {
        let angle = time.truncatingRemainder(dividingBy: Tuning.galaxyPeriod) / Tuning.galaxyPeriod * 2 * .pi
        let rim = size.width * Tuning.galaxyRadius
        guard galaxyAngle.isNaN || abs(angle - galaxyAngle) * rim >= 0.25 else { return }
        galaxyAngle = angle
        galaxyUniform.vectorFloat4Value = vector_float4(Float(galaxyCenter.x), Float(galaxyCenter.y),
                                                        Float(cos(angle)), Float(sin(angle)))
    }

    // MARK: - Lens

    /// Bends the sky around the mouse like a gravitational lens, as much as
    /// it moves fast, fading out once it stops.
    /// - Returns: whether the lens still shows, so it fades at the full frame rate.
    private func bendSky(mouse: CGPoint?, dt: CGFloat) -> Bool {
        var target: CGFloat = 0
        if let mouse {
            if let lastMouse {
                let speed = hypot(mouse.x - lastMouse.x, mouse.y - lastMouse.y) / dt
                target = min(speed / Tuning.lensFullSpeed, 1)
            }
            lensCenter = mouse
        }
        lastMouse = mouse
        let strength = target > lensStrength
            ? lensStrength + (target - lensStrength) * min(dt * Tuning.lensRise, 1)
            : max(target, lensStrength - dt * Tuning.lensFade)
        let changed = strength != lensStrength || (strength > 0 && mouse != nil)
        lensStrength = strength < 0.005 ? 0 : strength
        if changed {
            lensUniform.vectorFloat4Value = vector_float4(Float(lensCenter.x), Float(lensCenter.y),
                                                          Float(lensStrength), Float(Tuning.lensRadius))
        }
        return lensStrength > 0
    }

    // MARK: - Shader

    /// u_texture is the sky, u_sky its size in texels; u_galaxy the galaxy
    /// face-on, u_shape its radius (points), flatness and the cosine and sine
    /// of its slant; u_g its centre (points) and the cosine and sine of its turn;
    /// u_lens the lens's centre (points), strength and reach (points).
    private static let shaderSource = """
    #define PIXEL \(Double(Tuning.pixel))
    // Frequencies are multiples of W = 2π/120, so the twinkling loops when u_t wraps.
    #define W 0.0523599

    float hash(vec2 c) { return fract(sin(dot(c, vec2(12.9898, 78.233))) * 43758.5453); }

    void main() {
        // The lens swirls and magnifies what lies near its centre; it works
        // on whole art pixels, so the bent sky stays in crisp blocks.
        vec2 q = (floor(v_tex_coord * u_size / PIXEL) + 0.5) * PIXEL;
        vec2 d = q - u_lens.xy;
        float dist = length(d);
        float k = u_lens.z * clamp(1.0 - dist / u_lens.w, 0.0, 1.0);
        k *= k;
        float c = cos(k * 1.8), s = sin(k * 1.8);
        d = vec2(c * d.x - s * d.y, s * d.x + c * d.y) * (1.0 - 0.5 * k);
        vec2 cell = floor((u_lens.xy + d) / PIXEL);
        vec3 color = texture2D(u_texture, (cell + 0.5) / u_sky).rgb;

        // Stars brighter than the sky twinkle, each at its own pace, in three steps.
        float bright = step(0.3, dot(color, vec3(0.3, 0.5, 0.2)));
        float pace = 3.0 + floor(hash(cell) * 5.0);
        float twinkle = 0.5 + 0.5 * sin(u_t * W * pace + hash(cell + 7.0) * 6.2832);
        color *= mix(1.0, 0.4 + 0.6 * floor(twinkle * 2.0 + 0.5) / 2.0, bright);

        // The galaxy: undo the slant, the tilt and the turn to find the
        // point of the face-on disc under this screen point. It is sampled
        // here rather than at the art pixel's centre, so its blocks turn as
        // a whole instead of flickering from one grid cell to the next; the
        // lens moves it by as much as it moves this art pixel.
        vec2 p = v_tex_coord * u_size;
        vec2 l = p + (cell + 0.5) * PIXEL - q - u_g.xy;
        l = vec2(u_shape.z * l.x + u_shape.w * l.y, -u_shape.w * l.x + u_shape.z * l.y);
        l.y /= u_shape.y;
        l = vec2(u_g.z * l.x + u_g.w * l.y, -u_g.w * l.x + u_g.z * l.y);

        // The disc breathes: its heart winds its arms tighter and looser,
        // a slow tide stretches it one way then the other, and a faint wave
        // runs out along the arms. All loop when u_t wraps.
        float rn = length(l) / u_shape.x;
        float wind = 0.35 * sin(u_t * W * 2.0) * (1.0 - smoothstep(0.0, 1.0, rn));
        float cw = cos(wind), sw = sin(wind);
        l = vec2(cw * l.x - sw * l.y, sw * l.x + cw * l.y);
        float theta = atan(l.y, l.x);
        l *= 1.0 + 0.05 * rn * sin(2.0 * theta - u_t * W * 3.0)
                 + 0.02 * sin(rn * 14.0 - u_t * W * 8.0);

        vec2 uv = l / (2.0 * u_shape.x) + 0.5;
        float inside = step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
        vec4 disc = texture2D(u_galaxy, clamp(uv, 0.0, 1.0));
        color = mix(color, disc.rgb, step(0.5, disc.a) * inside);

        // A ring of bent light and a small dark heart, as strong as the lens.
        float ring = step(abs(dist - u_lens.w * 0.32), PIXEL * 0.6);
        color = mix(color, vec3(0.80, 0.72, 1.0), ring * u_lens.z * 0.45);
        color *= 1.0 - step(dist, u_lens.w * 0.08) * u_lens.z * 0.85;

        gl_FragColor = vec4(color, 1.0);
    }
    """
}
