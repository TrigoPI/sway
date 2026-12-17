import Foundation
import SpriteKit
import simd

/// The Ocean's predators: now and then a larger fish crosses the screen fast,
/// homing on a fish of a nearby school and charging through it, and the
/// schools split around it as they do around the mouse. One at a time.
///
/// A predator swims between two of the schools' layers of depth and
/// frightens the nearer layers more. It is drawn like the fish (its frames
/// in the same atlas, sheared to climb or dive, on a device pixel) and
/// stepped with them at the theme's fixed rate. While one is in the water
/// the theme keeps the full frame rate; between them it costs nothing.
///
/// `SWAY_OCEAN_PREDATOR=shark|barracuda|trevally|any` sends one within
/// seconds of launch and the next ones every few seconds, to check them.
final class OceanPredators {
    struct Kind {
        let fish: OceanFish
        /// Its depth among the schools' layers, 0 the farthest school: half
        /// way between two of them.
        let layer: CGFloat
        /// Cruising and lunging speed, in points per second.
        let speed: ClosedRange<Float>
    }

    enum Tuning {
        /// Seconds before the first predator, and between one leaving and the next.
        static let firstDelay: ClosedRange<Float> = 20...45
        static let interval: ClosedRange<Float> = 35...90
        /// The same while `SWAY_OCEAN_PREDATOR` is set.
        static let checkFirstDelay: ClosedRange<Float> = 2...3
        static let checkInterval: ClosedRange<Float> = 4...8
        /// How far it frightens, in body lengths, on its own layer.
        static let reach: Float = 1.5
        /// How much less it frightens a school per layer between them, and the least.
        static let layerFalloff: Float = 0.3
        static let farthestReach: Float = 0.25
        /// Its target closer ahead than this, in points, it lunges.
        static let lungeDistance: Float = 280
        /// How quickly it heads for its target's depth, per second.
        static let homing: Float = 1.4
        /// How quickly its velocity follows what it wants, per second.
        static let agility: Float = 2.5
        /// Vertical speed allowed, as a share of its speed.
        static let climb: Float = 0.25
    }

    /// The one `SWAY_OCEAN_PREDATOR` names (`any` gives -1), if any.
    private static let forced: Int? = {
        guard let name = ProcessInfo.processInfo.environment["SWAY_OCEAN_PREDATOR"] else { return nil }
        return kinds.firstIndex { $0.fish.name == name } ?? -1
    }()

    private struct Swimmer {
        let kind: Int
        var position: SIMD2<Float>
        var previous: SIMD2<Float>
        var velocity: SIMD2<Float>
        /// 1 swimming right, -1 left.
        let direction: Float
        let target: (school: Int, fish: Int)
        /// Whether it still heads for its target; once past, it swims on level.
        var homing = true
        /// What its sprite last showed: its device pixel and tilt frame.
        var drawn: (cell: SIMD2<Int32>, tilt: Int8) = (SIMD2(Int32.min, Int32.min), 0)
    }

    private let size: CGSize
    private let pixel: CGFloat
    /// One sprite per kind, hidden while that kind is not swimming.
    private let sprites: [SKSpriteNode]
    /// Per kind, the tilt frames from diving to climbing.
    private let frames: [[SKTexture]]
    private var swimmer: Swimmer?
    private var nextTime: Float
    private var random: SeededRandom

    /// Whether a predator is in the water.
    var isActive: Bool { swimmer != nil }

    /// - Parameters:
    ///   - textures: the atlas holding every kind's `OceanFish.images`.
    ///   - fishZ: the farthest school's z; a predator sits at `fishZ + layer`.
    init(textures: [String: SKTexture], parent: SKNode, size: CGSize, pixel: CGFloat, fishZ: CGFloat) {
        self.size = size
        self.pixel = pixel
        let frames = Self.kinds.map { kind in
            (-OceanFish.maxTilt...OceanFish.maxTilt).map { textures[kind.fish.textureName(livery: 0, tilt: $0)]! }
        }
        self.frames = frames
        sprites = Self.kinds.enumerated().map { index, kind in
            let sprite = SKSpriteNode(texture: frames[index][OceanFish.maxTilt],
                                      size: CGSize(width: CGFloat(kind.fish.width) * pixel,
                                                   height: CGFloat(kind.fish.frameHeight) * pixel))
            sprite.zPosition = fishZ + kind.layer
            sprite.isHidden = true
            parent.addChild(sprite)
            return sprite
        }
        random = SeededRandom(seed: UInt64(Date().timeIntervalSince1970) ^ 0x5EA_5EA)
        nextTime = Float.random(in: Self.forced == nil ? Tuning.firstDelay : Tuning.checkFirstDelay, using: &random)
    }

    /// Every kind's frames, faded towards `water`, for the theme's atlas.
    static func images(water: (r: Double, g: Double, b: Double)) -> [String: CGImage] {
        kinds.reduce(into: [:]) { images, kind in
            images.merge(kind.fish.images(water: water)) { first, _ in first }
        }
    }

    /// Multiplies every predator's colours by `tint`, for the time of day.
    func setTint(_ tint: NSColor) {
        for sprite in sprites {
            sprite.color = tint
            sprite.colorBlendFactor = 1
        }
    }

    /// Advances the predator in the water by one fixed step, or sends the
    /// next one when its time has come.
    /// - Parameter schools: the theme's schools, farthest first.
    func step(dt: Float, time: Float, schools: [BoidSchool]) {
        if swimmer == nil {
            guard time >= nextTime, !schools.isEmpty else { return }
            spawn(schools: schools)
        }
        guard var s = swimmer else { return }
        let kind = Self.kinds[s.kind]
        let length = Float(CGFloat(kind.fish.width) * pixel)
        let margin = length * 0.6 + 8
        let target = schools[s.target.school].positions[s.target.fish]
        let ahead = (target.x - s.position.x) * s.direction
        // Past it, or it wrapped round out of sight.
        if ahead < 0 || ahead > Float(size.width) + 2 * margin { s.homing = false }

        let speed = s.homing && ahead < Tuning.lungeDistance ? kind.speed.upperBound : kind.speed.lowerBound
        let climb = Tuning.climb * speed
        let rise = s.homing ? min(max((target.y - s.position.y) * Tuning.homing, -climb), climb) : 0
        let desire = SIMD2(s.direction * speed, rise)
        s.velocity += (desire - s.velocity) * min(Tuning.agility * dt, 1)
        s.previous = s.position
        s.position += s.velocity * dt
        let bottom = Float(size.height * kind.fish.band.lowerBound)
        let top = Float(size.height * kind.fish.band.upperBound)
        s.position.y = min(max(s.position.y, bottom), top)

        let gone = s.direction > 0 ? s.position.x > Float(size.width) + margin : s.position.x < -margin
        if gone {
            sprites[s.kind].isHidden = true
            swimmer = nil
            nextTime = time + Float.random(in: Self.forced == nil ? Tuning.interval : Tuning.checkInterval,
                                           using: &random)
        } else {
            swimmer = s
        }
    }

    /// The predator in the water, for the plankton it lights up: where it
    /// is, its velocity, its length and its depth among the layers.
    var wake: (position: SIMD2<Float>, velocity: SIMD2<Float>, length: Float, layer: CGFloat)? {
        guard let s = swimmer else { return nil }
        let kind = Self.kinds[s.kind]
        return (s.position, s.velocity, Float(CGFloat(kind.fish.width) * pixel), kind.layer)
    }

    /// The predator as a threat to the school on `layer` (0 the farthest),
    /// reaching less far the more layers lie between them.
    func threat(forLayer layer: Int) -> BoidSchool.Threat? {
        guard let s = swimmer else { return nil }
        let kind = Self.kinds[s.kind]
        let length = Float(CGFloat(kind.fish.width) * pixel)
        let between = abs(Float(CGFloat(layer) - kind.layer))
        let reach = max(1 - Tuning.layerFalloff * between, Tuning.farthestReach)
        // Centred a little ahead of its middle: fish flee its jaws, not its tail.
        return BoidSchool.Threat(position: s.position + SIMD2(s.direction * length * 0.25, 0),
                                 radius: length * Tuning.reach * reach, isMoving: true)
    }

    /// Places the predator `alpha` of the way between its last two steps, on
    /// a device pixel; its sprite is only written when that pixel or its
    /// tilt frame changes.
    func draw(alpha: Float, scale: Float) {
        guard var s = swimmer else { return }
        let position = simd_mix(s.previous, s.position, SIMD2(repeating: alpha))
        let cell = SIMD2<Int32>((position * scale).rounded(.toNearestOrEven))
        let maxTilt = Float(OceanFish.maxTilt)
        let slope = s.velocity.y / max(abs(s.velocity.x), 0.001)
        let tilt = Int8(min(max((slope / Float(OceanFish.shearPerTilt)).rounded(), -maxTilt), maxTilt))
        guard cell != s.drawn.cell || tilt != s.drawn.tilt else { return }
        let sprite = sprites[s.kind]
        sprite.position = CGPoint(x: CGFloat(Float(cell.x) / scale), y: CGFloat(Float(cell.y) / scale))
        if tilt != s.drawn.tilt || s.drawn.cell.x == Int32.min {
            sprite.texture = frames[s.kind][Int(tilt) + OceanFish.maxTilt]
        }
        s.drawn = (cell, tilt)
        swimmer = s
    }

    /// Sends a predator in from one side, at the depth of a fish of the
    /// school nearest its layer, which it will charge.
    private func spawn(schools: [BoidSchool]) {
        let index = Self.forced.flatMap { $0 >= 0 ? $0 : nil } ?? Int.random(in: Self.kinds.indices, using: &random)
        let kind = Self.kinds[index]
        let nearest = Bool.random(using: &random) ? kind.layer.rounded(.down) : kind.layer.rounded(.up)
        let school = min(max(Int(nearest), 0), schools.count - 1)
        let fish = Int.random(in: 0..<schools[school].count, using: &random)
        let direction: Float = Bool.random(using: &random) ? 1 : -1
        let length = Float(CGFloat(kind.fish.width) * pixel)
        let margin = length * 0.6 + 8
        let bottom = Float(size.height * kind.fish.band.lowerBound)
        let top = Float(size.height * kind.fish.band.upperBound)
        let y = min(max(schools[school].positions[fish].y + Float.random(in: -80...80, using: &random), bottom), top)
        let start = SIMD2(direction > 0 ? -margin : Float(size.width) + margin, y)
        swimmer = Swimmer(kind: index, position: start, previous: start,
                          velocity: SIMD2(direction * kind.speed.lowerBound, 0),
                          direction: direction, target: (school, fish))
        let sprite = sprites[index]
        sprite.xScale = CGFloat(direction)
        sprite.isHidden = false
    }

    // MARK: - Kinds

    /// Farthest first.
    static let kinds: [Kind] = [shark, barracuda, trevally]

    /// A grey reef shark, far back between the sardines and the anthias.
    static let shark = Kind(
        fish: OceanFish(
            name: "shark",
            art: [
                "............k.......................",
                "............dd......................",
                "t...........ddd.....................",
                "tt...bbbbbbbbbbbbbbbbbbbbbbbbb......",
                ".tt.bbbbbbbbbbbbbbbbbbbbbbbbbbbbb...",
                "..tbbbbbbbbbbbbbbbbbbbbbbbbbbbbbebb.",
                "..tsssssssssssssssssssssssssssssssss",
                ".tt...sssssssssss..ssssssssssssss...",
                "tt...........ppp....................",
                "t.............pp....................",
            ],
            liveries: [
                ["t": 0x58697A, "k": 0x1E2630, "d": 0x58697A, "b": 0x6C7E8E,
                 "s": 0xD2DADF, "p": 0x58697A, "e": 0x080C10],
            ],
            share: 0, groups: 1, band: 0.15...0.80, fog: 0.22, pace: 1
        ),
        layer: 1.5, speed: 150...300
    )

    /// A barracuda, banded, between the anthias and the chromis.
    static let barracuda = Kind(
        fish: OceanFish(
            name: "barracuda",
            art: [
                "t........f.........f........",
                "tt.bdbbdbbdbbdbbdbbdbbbbbb..",
                ".tbbdbbdbbdbbdbbdbbdbbbbbebb",
                "tt.ssssssssssssssssssssssss.",
                "t.......f.........f.........",
            ],
            liveries: [
                ["t": 0x4A5C70, "f": 0x4A5C70, "b": 0x6A8098, "d": 0x3A4A5C,
                 "s": 0xCAD6DE, "e": 0x101820],
            ],
            share: 0, groups: 1, band: 0.15...0.80, fog: 0.1, pace: 1
        ),
        layer: 2.5, speed: 190...400
    )

    /// A bluefin trevally, in front of everything: steel-blue, electric-blue fins.
    static let trevally = Kind(
        fish: OceanFish(
            name: "trevally",
            art: [
                "t.......ff........",
                "tt....bbbbbb......",
                ".tt.bbbbbbbbbb....",
                "..tbbbbbbbbbbbbb..",
                "...bbbbbbbbbbbbbeb",
                "..tsssssssssssssss",
                ".tt.ssssssssssss..",
                "tt....sssssss.....",
                "t.......ff........",
            ],
            liveries: [
                ["t": 0x3A9AF0, "f": 0x3A9AF0, "b": 0x4C6E90, "s": 0xC4D4E0, "e": 0x0C1420],
            ],
            share: 0, groups: 1, band: 0.15...0.80, fog: 0, pace: 1
        ),
        layer: 4.5, speed: 210...420
    )
}
