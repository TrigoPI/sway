import AppKit
import SpriteKit

/// One look for the wallpaper: what is drawn and how it moves.
///
/// The scene owns everything a theme shares (frame loop, mouse, icon areas,
/// frame rate); a theme owns its nodes and their physics.
package protocol Theme: AnyObject {
    var backgroundColor: NSColor { get }

    /// Adds the theme's nodes to `scene`, laid out for its size.
    func build(in scene: SKScene)

    /// Advances one frame.
    /// - Parameters:
    ///   - mouse: the pointer in scene coordinates, or nil when it is on another screen.
    ///   - obstacles: the icon areas to keep away from, in scene coordinates.
    /// - Returns: whether something moves fast enough to need the full frame rate.
    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool

    /// Hands the theme the areas a person covers (SwayCam's camera), in scene
    /// coordinates; called before `update` whenever they change, which can
    /// be every frame. What moves keeps out of them as it does of the icon
    /// areas, but nothing is laid out around them. The wallpaper never sets
    /// them; a theme that ignores them needs nothing.
    func setPersonAreas(_ areas: [CGRect])
}

package extension Theme {
    func setPersonAreas(_ areas: [CGRect]) {}
}

/// An icon area seen as a round field that pushes from its centre with a
/// force fading to zero at its edge, so things can settle next to it without
/// jittering.
struct ObstacleField {
    let center: CGPoint
    let radius: CGFloat

    init(rect: CGRect, margin: CGFloat) {
        let expanded = rect.insetBy(dx: -margin, dy: -margin)
        center = CGPoint(x: rect.midX, y: rect.midY)
        radius = max(expanded.width, expanded.height) * 0.75
    }

    /// Cheap bounding-box test before computing the real push. Pass the same
    /// `padding` as to `repulsion`, or the push would stop short of its reach
    /// and switch on and off at the box's edge.
    func mayReach(_ point: CGPoint, padding: CGFloat = 0) -> Bool {
        let reach = radius + padding
        return abs(point.x - center.x) < reach && abs(point.y - center.y) < reach
    }
}

/// A push away from `source` that fades out at `radius`.
/// - Parameter padding: how far the pushed thing extends around `point`, so a
///   wide shape feels the push as soon as its edge comes near.
func repulsion(from source: CGPoint, at point: CGPoint, radius: CGFloat, strength: CGFloat,
               padding: CGFloat = 0) -> CGVector {
    let dx = point.x - source.x
    let dy = point.y - source.y
    let distance = max(hypot(dx, dy), 0.001)
    let gap = max(distance - padding, 0)
    guard gap < radius else { return .zero }
    let falloff = 1 - gap / radius
    let magnitude = strength * falloff * falloff
    return CGVector(dx: dx / distance * magnitude, dy: dy / distance * magnitude)
}

func += (lhs: inout CGVector, rhs: CGVector) {
    lhs.dx += rhs.dx
    lhs.dy += rhs.dy
}

/// The themes offered in the menu bar.
package enum ThemeKind: String, CaseIterable {
    case dots
    case monstera
    case water
    case pond
    case space
    case forest
    case meadow
    case ocean
    case mountains
    case aurora
    case zenGarden

    package var title: String {
        switch self {
        case .dots: "Dots"
        case .monstera: "Monstera"
        case .water: "Water"
        case .pond: "Pond"
        case .space: "Space"
        case .forest: "Forest"
        case .meadow: "Meadow"
        case .ocean: "Ocean"
        case .mountains: "Mountains"
        case .aurora: "Aurora"
        case .zenGarden: "Zen Garden"
        }
    }

    package func makeTheme() -> Theme {
        switch self {
        case .dots: DotsTheme()
        case .monstera: MonsteraTheme()
        case .water: WaterTheme()
        case .pond: PondTheme()
        case .space: SpaceTheme()
        case .forest: ForestTheme()
        case .meadow: MeadowTheme()
        case .ocean: OceanTheme()
        case .mountains: MountainsTheme()
        case .aurora: AuroraTheme()
        case .zenGarden: ZenGardenTheme()
        }
    }

    private static let defaultsKey = "theme"

    /// The theme picked last, kept across launches.
    package static var saved: ThemeKind {
        get { UserDefaults.standard.string(forKey: defaultsKey).flatMap(ThemeKind.init) ?? .dots }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }
}
