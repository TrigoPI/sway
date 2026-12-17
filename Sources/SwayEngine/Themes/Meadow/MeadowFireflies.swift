import SpriteKit

extension Fireflies.Look {
    /// The Meadow's, at night: low over the lawn and the grass, some up in
    /// front of the foot of the trees, no moths. Their light is added to the
    /// scene, so the night's tint never dims it.
    static let meadow = Fireflies.Look(
        seed: 0x3EAD_F1, density: 110, moths: 0,
        area: { CGRect(x: 0, y: 0, width: $0.width, height: $0.height * 0.40) },
        lowness: 1.6, edgeMargin: 28, blendMode: .add
    )
}
