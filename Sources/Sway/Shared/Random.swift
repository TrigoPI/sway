import CoreGraphics

/// A small deterministic generator (SplitMix64), so a seed always gives the same leaf.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    /// Seeds from an icon's frame, so an icon keeps the same look while it stays put.
    init(seed: UInt64, frame rect: CGRect) {
        self.init(seed: seed
            ^ (UInt64(bitPattern: Int64(rect.minX.rounded())) &* 0x9E37_79B9)
            ^ (UInt64(bitPattern: Int64(rect.minY.rounded())) &* 0x85EB_CA6B))
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
