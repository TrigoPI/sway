import AppKit
import SpriteKit
import simd

/// Deep space in pixel art: a dark violet sky with a band of blue nebula and
/// twinkling stars, a large spiral galaxy, tilted, turning very slowly,
/// bright crosses of light that flare now and then, and a small moon
/// orbiting each icon.
///
/// The sky is one full-screen sprite with a fragment shader. Its texture is
/// the sky drawn once at one texel per art pixel; the galaxy is a second
/// texture drawn face-on, which the shader tilts and turns, so the CPU only
/// hands it an angle. The shader works on the centre of each art pixel, so
/// everything stays on the same grid of crisp blocks.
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
    }

    private var size: CGSize = .zero
    private let timeUniform = SKUniform(name: "u_t", float: 0)
    /// The galaxy's centre (points) and the cosine and sine of its turn.
    private let galaxyUniform = SKUniform(name: "u_g", vectorFloat4: vector_float4(0, 0, 1, 0))
    private var galaxyCenter: CGPoint = .zero
    private var galaxyAngle: CGFloat = .nan
    private var obstacles: [CGRect] = []
    private let sparkles = StarSparkles()
    private let moons = IconMoons()

    /// Drawing order over the sky.
    private enum Layer {
        static let sparkles: CGFloat = 1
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
                timeUniform,
            ]
        )
        scene.addChild(sky)

        let art = SpaceArt()
        sparkles.build(in: scene, size: size, art: art, pixel: Tuning.pixel, zPosition: Layer.sparkles)
        moons.build(in: scene, art: art, pixel: Tuning.pixel, zPosition: Layer.moons)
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
        sparkles.update(time: time)
        moons.update(time: time)
        return false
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

    /// Turns the galaxy, writing the angle only once its rim has moved a point.
    private func turnGalaxy(time: CGFloat) {
        let angle = time.truncatingRemainder(dividingBy: Tuning.galaxyPeriod) / Tuning.galaxyPeriod * 2 * .pi
        let rim = size.width * Tuning.galaxyRadius
        guard galaxyAngle.isNaN || abs(angle - galaxyAngle) * rim >= 1 else { return }
        galaxyAngle = angle
        galaxyUniform.vectorFloat4Value = vector_float4(Float(galaxyCenter.x), Float(galaxyCenter.y),
                                                        Float(cos(angle)), Float(sin(angle)))
    }

    // MARK: - Shader

    /// u_texture is the sky, u_sky its size in texels; u_galaxy the galaxy
    /// face-on, u_shape its radius (points), flatness and the cosine and sine
    /// of its slant; u_g its centre (points) and the cosine and sine of its turn.
    private static let shaderSource = """
    #define PIXEL \(Double(Tuning.pixel))
    // Frequencies are multiples of W = 2π/120, so the twinkling loops when u_t wraps.
    #define W 0.0523599

    float hash(vec2 c) { return fract(sin(dot(c, vec2(12.9898, 78.233))) * 43758.5453); }

    void main() {
        vec2 cell = floor(v_tex_coord * u_size / PIXEL);
        vec3 color = texture2D(u_texture, (cell + 0.5) / u_sky).rgb;

        // Stars brighter than the sky twinkle, each at its own pace, in three steps.
        float bright = step(0.3, dot(color, vec3(0.3, 0.5, 0.2)));
        float pace = 3.0 + floor(hash(cell) * 5.0);
        float twinkle = 0.5 + 0.5 * sin(u_t * W * pace + hash(cell + 7.0) * 6.2832);
        color *= mix(1.0, 0.4 + 0.6 * floor(twinkle * 2.0 + 0.5) / 2.0, bright);

        // The galaxy: undo the slant, the tilt and the turn to find the
        // point of the face-on disc under this art pixel.
        vec2 l = (cell + 0.5) * PIXEL - u_g.xy;
        l = vec2(u_shape.z * l.x + u_shape.w * l.y, -u_shape.w * l.x + u_shape.z * l.y);
        l.y /= u_shape.y;
        l = vec2(u_g.z * l.x + u_g.w * l.y, -u_g.w * l.x + u_g.z * l.y);
        vec2 uv = l / (2.0 * u_shape.x) + 0.5;
        float inside = step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
        vec4 disc = texture2D(u_galaxy, clamp(uv, 0.0, 1.0));
        color = mix(color, disc.rgb, step(0.5, disc.a) * inside);

        gl_FragColor = vec4(color, 1.0);
    }
    """
}
