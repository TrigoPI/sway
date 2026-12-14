import AppKit
import SpriteKit
import simd

/// Sand islands under the desktop icons, for the Water theme: an irregular
/// patch of sand around each icon, a wet edge, turquoise shallows, and foam
/// waves lapping at the shore. Icons close together share one island.
///
/// The shape is computed on the CPU only when the icons move, as a signed
/// distance to the shore stored in a texture; a shader turns it into sand,
/// shallows and foam every frame, so the CPU does nothing per frame but set
/// the time.
final class SandIslands {
    enum Tuning {
        /// How far the sand reaches beyond an icon area, in points.
        static let sandReach: CGFloat = 20
        /// Corner radius of the sand around one icon area, before the coast is
        /// roughened; capped at half the narrow side, which makes a rounded capsule.
        static let cornerRadius: CGFloat = 60
        /// How readily neighbouring islands melt into one, in points.
        static let merge: CGFloat = 30
        /// How far the coast wanders in and out, in points.
        static let coastWander: CGFloat = 12
        /// Width of the shallows around the sand, in points. Must stay under `range`.
        static let shallows: CGFloat = 40
        /// Distances stored in the texture span ±range points.
        static let range: CGFloat = 48
        /// Texels per point: the distance is smooth, so half resolution is enough.
        static let resolution: CGFloat = 0.5
        /// Seconds for a wave to roll in to the shore. The shader time wraps on a multiple of it.
        static let wavePeriod: CGFloat = 6
        static let timeWrap: CGFloat = 120
    }

    private var node: SKSpriteNode?
    private weak var scene: SKScene?
    private var zPosition: CGFloat = 0
    private var obstacles: [CGRect] = []
    /// The icon areas grown by the sand's reach, as the shore is drawn from them.
    private var patches: [CGRect] = []
    /// The patches' bounds grown by the farthest the coast can reach, for a quick miss.
    private var reachBounds: CGRect = .null
    private let timeUniform = SKUniform(name: "u_t", float: 0)

    func build(in scene: SKScene, zPosition: CGFloat) {
        self.scene = scene
        self.zPosition = zPosition
    }

    /// Redraws the islands for these icon areas, if they changed.
    func layOut(_ obstacles: [CGRect]) {
        guard obstacles != self.obstacles else { return }
        self.obstacles = obstacles
        patches = Self.patches(for: obstacles)
        reachBounds = patches.reduce(CGRect.null) { $0.union($1) }
            .insetBy(dx: -Self.farthestCoast, dy: -Self.farthestCoast)
        node?.removeFromParent()
        node = nil
        guard let scene, !obstacles.isEmpty else { return }

        let reach = Tuning.sandReach + Tuning.coastWander + Tuning.range
        let bounds = obstacles.reduce(CGRect.null) { $0.union($1) }
            .insetBy(dx: -reach, dy: -reach)
            .intersection(CGRect(origin: .zero, size: scene.size))
            .integral
        guard !bounds.isEmpty else { return }

        let sprite = SKSpriteNode(texture: Self.distanceTexture(for: obstacles, in: bounds))
        sprite.size = bounds.size
        sprite.anchorPoint = .zero
        sprite.position = bounds.origin
        sprite.zPosition = zPosition
        sprite.shader = SKShader(source: Self.shaderSource, uniforms: [
            SKUniform(name: "u_origin", vectorFloat2: vector_float2(Float(bounds.minX), Float(bounds.minY))),
            SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(bounds.width), Float(bounds.height))),
            timeUniform,
        ])
        scene.addChild(sprite)
        node = sprite
    }

    func update(time: CGFloat) {
        guard node != nil else { return }
        timeUniform.floatValue = Float(time.truncatingRemainder(dividingBy: Tuning.timeWrap))
    }

    /// Signed distance to the shore, in points: negative on the sand. Far
    /// from every island it is only a lower bound, which is all a caller
    /// keeping clear of the sand needs.
    func shoreDistance(at p: CGPoint) -> CGFloat {
        guard reachBounds.contains(p) else { return Self.farthestCoast }
        return Self.shoreDistance(at: p, islands: patches)
    }

    // MARK: - Shape

    /// How far beyond a patch the sand can reach: where up to eight neighbours
    /// melt together (the smooth minimum dips by k·ln n), plus the coast's wander.
    private static let farthestCoast = Tuning.merge * log(8) + Tuning.coastWander

    private static func patches(for obstacles: [CGRect]) -> [CGRect] {
        obstacles.map { $0.insetBy(dx: -Tuning.sandReach, dy: -Tuning.sandReach) }
    }

    /// Signed distance to the shore, in points: negative on the sand.
    private static func shoreDistance(at p: CGPoint, islands: [CGRect]) -> CGFloat {
        // A smooth minimum (log-sum-exp) of the distances to each rounded patch
        // melts patches that come close into one island.
        let k = Tuning.merge
        var sum: CGFloat = 0
        var nearest = CGFloat.greatestFiniteMagnitude
        for rect in islands {
            let d = roundedRectDistance(p, rect)
            nearest = min(nearest, d)
            if d < Tuning.range + 6 * k { sum += exp(-d / k) }
        }
        let merged = sum > 0 ? -k * log(sum) : nearest
        return merged + Tuning.coastWander * coastNoise(p)
    }

    private static func roundedRectDistance(_ p: CGPoint, _ rect: CGRect) -> CGFloat {
        let r = min(Tuning.cornerRadius, rect.width / 2, rect.height / 2)
        let qx = abs(p.x - rect.midX) - (rect.width / 2 - r)
        let qy = abs(p.y - rect.midY) - (rect.height / 2 - r)
        let outside = hypot(max(qx, 0), max(qy, 0))
        return outside + min(max(qx, qy), 0) - r
    }

    /// Smooth noise in -1…1, fixed in screen space so a coast stays put while
    /// other icons move.
    private static func coastNoise(_ p: CGPoint) -> CGFloat {
        0.7 * valueNoise(p.x / 95, p.y / 95) + 0.3 * valueNoise(p.x / 32 + 17.3, p.y / 32 - 4.1)
    }

    private static func valueNoise(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
        let x0 = floor(x), y0 = floor(y)
        let fx = x - x0, fy = y - y0
        let ux = fx * fx * (3 - 2 * fx), uy = fy * fy * (3 - 2 * fy)
        func corner(_ i: CGFloat, _ j: CGFloat) -> CGFloat {
            var h = UInt64(bitPattern: Int64(i)) &* 0x9E37_79B9_7F4A_7C15
                ^ UInt64(bitPattern: Int64(j)) &* 0xC2B2_AE3D_27D4_EB4F
            h ^= h >> 29
            h = h &* 0xBF58_476D_1CE4_E5B9
            h ^= h >> 32
            return CGFloat(h & 0xFFFF) / 0xFFFF * 2 - 1
        }
        let top = corner(x0, y0) + (corner(x0 + 1, y0) - corner(x0, y0)) * ux
        let bottom = corner(x0, y0 + 1) + (corner(x0 + 1, y0 + 1) - corner(x0, y0 + 1)) * ux
        return top + (bottom - top) * uy
    }

    /// The shore distance over `bounds`, scaled to 0…255 in the red channel.
    private static func distanceTexture(for obstacles: [CGRect], in bounds: CGRect) -> SKTexture {
        let islands = patches(for: obstacles)
        let width = max(Int((bounds.width * Tuning.resolution).rounded(.up)), 1)
        let height = max(Int((bounds.height * Tuning.resolution).rounded(.up)), 1)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let step = 1 / Tuning.resolution
        for row in 0..<height {
            // Row 0 is the top of the image.
            let y = bounds.maxY - (CGFloat(row) + 0.5) * step
            for column in 0..<width {
                let x = bounds.minX + (CGFloat(column) + 0.5) * step
                let d = shoreDistance(at: CGPoint(x: x, y: y), islands: islands)
                let encoded = (d / Tuning.range * 0.5 + 0.5).clamped(to: 0...1)
                let value = UInt8((encoded * 255).rounded())
                let index = (row * width + column) * 4
                pixels[index] = value
                pixels[index + 1] = value
                pixels[index + 2] = value
            }
        }
        let image = pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!.makeImage()!
        }
        let texture = SKTexture(cgImage: image)
        texture.filteringMode = .linear
        return texture
    }

    // MARK: - Shader

    private static let shaderSource = """
    #define RANGE \(Double(Tuning.range))
    #define SHALLOWS \(Double(Tuning.shallows))
    #define PERIOD \(Double(Tuning.wavePeriod))
    #define TAU 6.2831853

    float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

    // A thin bright line where s crosses `at`.
    float line(float s, float at, float width) {
        float x = (s - at) / width;
        return exp(-x * x);
    }

    void main() {
        vec2 p = u_origin + v_tex_coord * u_size;
        float s = (texture2D(u_texture, v_tex_coord).r - 0.5) * 2.0 * RANGE;
        // No early return: SpriteKit's translation to Metal rejects one.

        // Varies slowly along the coast, so waves do not move in lockstep.
        float along = 0.5 * sin(p.x * 0.031 + p.y * 0.022) + 0.5 * sin(p.y * 0.047 - p.x * 0.017);
        // The water creeps up the sand and back as each wave arrives.
        float swash = 2.5 * sin(u_t * TAU / PERIOD + along * 0.9);
        float shore = s - swash;

        float grain = hash(floor(p * 1.5)) - 0.5;
        // Faint ripples left in the sand by the wind.
        float dunes = sin(p.x * 0.045 + sin(p.y * 0.03) * 2.0) * sin(p.y * 0.021 + p.x * 0.008);
        vec3 dry = vec3(0.84, 0.74, 0.55) * (1.0 + grain * 0.10 + dunes * 0.035);
        vec3 wet = vec3(0.64, 0.55, 0.40) * (1.0 + grain * 0.06);
        vec3 sand = mix(dry, wet, smoothstep(-16.0, -1.0, s));

        vec3 shallow = vec3(0.38, 0.80, 0.76);
        vec3 color = mix(sand, shallow, smoothstep(-1.0, 14.0, shore));
        float alpha = 1.0 - smoothstep(8.0, SHALLOWS, shore);

        // Foam where the water meets the sand, and two waves rolling in.
        float foam = 0.55 * line(shore, 1.0, 1.8) * smoothstep(-2.0, 1.0, shore);
        for (int k = 0; k < 2; k++) {
            float cycle = fract(u_t / PERIOD + float(k) * 0.5 + along * 0.12);
            float front = SHALLOWS * 0.75 * (1.0 - cycle);
            float broken = 0.55 + 0.45 * sin(p.x * 0.09 - p.y * 0.07 + float(k) * 2.1 + along * 3.0);
            foam += 0.45 * line(s, front, 1.4 + 2.0 * cycle)
                * smoothstep(0.0, 0.2, cycle) * (1.0 - cycle) * broken;
        }
        foam = min(foam, 1.0);
        color = mix(color, vec3(0.95, 0.99, 0.97), foam);
        alpha = max(alpha, foam);
        gl_FragColor = vec4(color * alpha, alpha);
    }
    """
}

private extension Comparable {
    func clamped(to limits: ClosedRange<Self>) -> Self { min(max(self, limits.lowerBound), limits.upperBound) }
}
