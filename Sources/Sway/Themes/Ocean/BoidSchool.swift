import simd

/// A school of fish simulated as boids, seen from the side: each fish steers
/// away from its nearest neighbours when too close, lines up with them and
/// drifts towards them, keeps within its band of depth, and flees threats
/// (the mouse, predators). Fright spreads from fish to fish, so a
/// school splits in a wave rather than all at once.
///
/// Built to stay cheap with hundreds of fish:
/// - neighbours are found through a uniform grid whose cell is the
///   neighbour radius, rebuilt each step by counting sort into flat arrays,
///   so a fish only looks at the 3×3 cells around it and nothing is allocated;
/// - a fish heeds at most `Tuning.maxNeighbours` of them, the closest, which
///   bounds the cost and is how real schools behave;
/// - the state is kept as struct-of-arrays of `SIMD2<Float>`;
/// - it steps at a fixed rate (`step(dt:)` is called with the same dt every
///   time), and `position(of:at:)` interpolates between the last two steps
///   for drawing.
///
/// Horizontally the water wraps: a fish swimming off one side comes back
/// on the other, out of sight. Vertically a soft push keeps it in its band.
final class BoidSchool {
    struct Tuning {
        /// How far a fish sees its neighbours, in points; also the grid's cell.
        var neighbourRadius: Float = 32
        /// Closer than this, a neighbour pushes away.
        var separationRadius: Float = 16
        var maxNeighbours = 7
        /// Speeds, in points per second.
        var cruiseSpeed: Float = 38
        var fleeSpeed: Float = 170
        /// How quickly a fish's velocity follows what it wants, per second.
        var agility: Float = 2.2
        /// How quickly a frightened fish turns, per second.
        var fleeAgility: Float = 7
        /// The three boid rules' weights.
        var separation: Float = 2.4
        var alignment: Float = 1.0
        var cohesion: Float = 0.35
        /// Vertical speed allowed, as a share of the speed: fish seen from the
        /// side swim mostly level.
        var climb: Float = 0.45
        /// How far from the top and bottom of its band a fish starts to turn back.
        var bandMargin: Float = 60
        /// How far past the left and right edges the water wraps, in points:
        /// more than a fish is long, so it never pops in or out in view.
        var wrapMargin: Float = 40
        /// Fright: how it fades per second, how much passes to a neighbour,
        /// and under what a fish counts as calm.
        var calming: Float = 0.45
        var contagion: Float = 0.8
        var calm: Float = 0.12
        /// How far an icon area keeps fish away beyond its own field: about
        /// half a fish, so none pokes into it.
        var obstaclePadding: Float = 10
        /// How far threats reach for this school, as a share of their radius:
        /// a farther layer reacts less widely.
        var threatReach: Float = 1
    }

    /// Something a fish flees: the mouse, a predator.
    struct Threat {
        var position: SIMD2<Float>
        var radius: Float
        /// Only a moving threat frightens; a still one is only avoided.
        var isMoving: Bool
    }

    /// An icon area, as a round field (see `ObstacleField`).
    struct Obstacle {
        var center: SIMD2<Float>
        var radius: Float
    }

    let count: Int
    let tuning: Tuning
    /// Where the school may swim: x spans the screen, y its band of depth.
    let band: (minX: Float, maxX: Float, minY: Float, maxY: Float)
    /// How far the band is moved up (down if negative), in points: a school
    /// that migrates swims towards its moved band at its own pace.
    var lift: Float = 0

    private(set) var positions: [SIMD2<Float>]
    private var previous: [SIMD2<Float>]
    /// Where each fish goes at the end of the step, swapped in once all have
    /// moved, so every fish sees its neighbours where the step began.
    private var nextPositions: [SIMD2<Float>]
    private(set) var velocities: [SIMD2<Float>]
    private(set) var fright: [Float]
    private var nextFright: [Float]
    /// Each fish's own phase in the school's meander, so not all turn as one.
    private let phases: [Float]

    // The grid, rebuilt each step.
    private let cellSize: Float
    private let columns: Int
    private let rows: Int
    private let gridOrigin: SIMD2<Float>
    /// Fish indices sorted by cell; the fish of cell c are
    /// `sorted[cellStart[c]..<cellStart[c + 1]]`.
    private var sorted: [Int32]
    private var cellStart: [Int32]
    private var cursor: [Int32]
    private var cellOf: [Int32]
    // The closest neighbours of the fish being stepped.
    private var nearIndex: [Int32]
    private var nearDistance: [Float]

    /// - Parameter groups: how many loose schools the fish start in, each
    ///   somewhere along the band and swimming its own way.
    init(count: Int, band: (minX: Float, maxX: Float, minY: Float, maxY: Float),
         tuning: Tuning = Tuning(), groups: Int = 1, seed: UInt64) {
        self.count = count
        self.band = band
        self.tuning = tuning
        var random = SeededRandom(seed: seed)
        let groups = max(groups, 1)
        let height = band.maxY - band.minY
        let starts: [(center: SIMD2<Float>, heading: Float)] = (0..<groups).map { group in
            // Spread along the band, a group to each slice, so they start apart.
            let slice = (band.maxX - band.minX) / Float(groups)
            let x = band.minX + slice * (Float(group) + Float.random(in: 0.2...0.8, using: &random))
            let y = band.minY + height * Float.random(in: 0.3...0.7, using: &random)
            return (SIMD2(x, y), Bool.random(using: &random) ? 0 : .pi)
        }
        let perGroup = Float(count) / Float(groups)
        let spread = SIMD2<Float>(perGroup.squareRoot() * tuning.separationRadius * 0.6, height * 0.15)
        var positions: [SIMD2<Float>] = []
        var velocities: [SIMD2<Float>] = []
        for index in 0..<count {
            let start = starts[index % groups]
            positions.append(start.center + SIMD2(Float.random(in: -1...1, using: &random),
                                                  Float.random(in: -1...1, using: &random)) * spread)
            let angle = start.heading + Float.random(in: -0.3...0.3, using: &random)
            velocities.append(SIMD2(cos(angle), sin(angle) * 0.3) * tuning.cruiseSpeed)
        }
        self.positions = positions
        previous = positions
        nextPositions = positions
        self.velocities = velocities
        fright = Array(repeating: 0, count: count)
        nextFright = fright
        phases = (0..<count).map { _ in Float.random(in: 0...(2 * .pi), using: &random) }

        cellSize = tuning.neighbourRadius
        gridOrigin = SIMD2(band.minX - tuning.wrapMargin, band.minY - tuning.bandMargin)
        columns = Int(((band.maxX - band.minX + 2 * tuning.wrapMargin) / cellSize).rounded(.up)) + 1
        rows = Int(((band.maxY - band.minY + 2 * tuning.bandMargin) / cellSize).rounded(.up)) + 1
        sorted = Array(repeating: 0, count: count)
        cellStart = Array(repeating: 0, count: columns * rows + 1)
        cursor = cellStart
        cellOf = Array(repeating: 0, count: count)
        nearIndex = Array(repeating: 0, count: tuning.maxNeighbours)
        nearDistance = Array(repeating: 0, count: tuning.maxNeighbours)
    }

    /// Where fish `index` is drawn, `alpha` of the way from the step before
    /// the last to the last one.
    func position(of index: Int, at alpha: Float) -> SIMD2<Float> {
        simd_mix(previous[index], positions[index], SIMD2(repeating: alpha))
    }

    /// Moves every fish at once, without swimming: to start a school away
    /// from its band.
    func offset(by delta: SIMD2<Float>) {
        for i in 0..<count {
            positions[i] += delta
            previous[i] += delta
        }
    }

    /// The highest fish's height, in points.
    var highest: Float { positions.reduce(-.greatestFiniteMagnitude) { max($0, $1.y) } }

    /// Advances the school by one fixed step.
    /// - Parameter time: seconds, for the school's slow meander.
    /// - Returns: whether a fish is frightened.
    @discardableResult
    func step(dt: Float, time: Float, threats: [Threat], obstacles: [Obstacle]) -> Bool {
        rebuildGrid()
        var isActive = false
        let t = tuning
        let radiusSquared = t.neighbourRadius * t.neighbourRadius
        let span = band.maxX - band.minX + 2 * t.wrapMargin

        positions.withUnsafeBufferPointer { positions in
        velocities.withUnsafeMutableBufferPointer { velocities in
        previous.withUnsafeMutableBufferPointer { previous in
        nextPositions.withUnsafeMutableBufferPointer { nextPositions in
        fright.withUnsafeBufferPointer { fright in
        nextFright.withUnsafeMutableBufferPointer { nextFright in
        sorted.withUnsafeBufferPointer { sorted in
        cellStart.withUnsafeBufferPointer { cellStart in
        nearIndex.withUnsafeMutableBufferPointer { nearIndex in
        nearDistance.withUnsafeMutableBufferPointer { nearDistance in
            for i in 0..<count {
                let p = positions[i]
                let v = velocities[i]

                // The closest neighbours, kept sorted by distance.
                var found = 0
                let cell = cellIndex(of: p)
                let cx = cell % columns, cy = cell / columns
                for y in max(cy - 1, 0)...min(cy + 1, rows - 1) {
                    for x in max(cx - 1, 0)...min(cx + 1, columns - 1) {
                        let c = y * columns + x
                        for k in Int(cellStart[c])..<Int(cellStart[c + 1]) {
                            let j = Int(sorted[k])
                            guard j != i else { continue }
                            let d2 = simd_distance_squared(p, positions[j])
                            guard d2 < radiusSquared else { continue }
                            if found == t.maxNeighbours {
                                guard d2 < nearDistance[found - 1] else { continue }
                                found -= 1
                            }
                            var slot = found
                            while slot > 0 && nearDistance[slot - 1] > d2 {
                                nearDistance[slot] = nearDistance[slot - 1]
                                nearIndex[slot] = nearIndex[slot - 1]
                                slot -= 1
                            }
                            nearDistance[slot] = d2
                            nearIndex[slot] = Int32(j)
                            found += 1
                        }
                    }
                }

                var separation = SIMD2<Float>.zero
                var heading = SIMD2<Float>.zero
                var center = SIMD2<Float>.zero
                var caught: Float = 0
                for n in 0..<found {
                    let j = Int(nearIndex[n])
                    let offset = p - positions[j]
                    let distance = max(nearDistance[n].squareRoot(), 0.001)
                    if distance < t.separationRadius {
                        separation += offset / distance * (1 - distance / t.separationRadius)
                    }
                    heading += velocities[j]
                    center += positions[j]
                    caught = max(caught, fright[j])
                }

                var panic = max(fright[i] - t.calming * dt, caught * t.contagion - t.calming * dt, 0)
                var desire = v
                if found > 0 {
                    let n = Float(found)
                    desire += (heading / n - v) * t.alignment
                    desire += (center / n - p) * t.cohesion
                }
                desire += separation * t.separation * t.cruiseSpeed

                // The school's slow meander, mostly up and down.
                let wander = sin(time * 0.21 + phases[i] * 0.15) * 0.5 + sin(time * 0.53 + phases[i] * 0.1) * 0.3
                desire.y += wander * t.cruiseSpeed * 0.4

                // Back into the band.
                let below = band.minY + lift + t.bandMargin - p.y
                let above = p.y - (band.maxY + lift - t.bandMargin)
                if below > 0 { desire.y += below / t.bandMargin * t.cruiseSpeed * 1.5 }
                if above > 0 { desire.y -= above / t.bandMargin * t.cruiseSpeed * 1.5 }

                // Icon areas: pushed out, and leaning over or under whichever
                // side is nearer, so a school flows around instead of piling up
                // and turning back.
                var avoiding: Float = 0
                for obstacle in obstacles {
                    let offset = p - obstacle.center
                    let reach = obstacle.radius + t.obstaclePadding
                    guard abs(offset.x) < reach, abs(offset.y) < reach else { continue }
                    let distance = max(simd_length(offset), 0.001)
                    guard distance < reach else { continue }
                    let falloff = 1 - distance / reach
                    desire += offset / distance * falloff * falloff * t.cruiseSpeed * 4
                    desire.y += (offset.y >= 0 ? 1 : -1) * falloff * t.cruiseSpeed * 3
                    avoiding = max(avoiding, falloff)
                }

                for threat in threats {
                    let radius = threat.radius * t.threatReach
                    let offset = p - threat.position
                    guard abs(offset.x) < radius, abs(offset.y) < radius else { continue }
                    let distance = max(simd_length(offset), 0.001)
                    guard distance < radius else { continue }
                    let falloff = 1 - distance / radius
                    if threat.isMoving { panic = max(panic, 1 - distance / radius * 0.6) }
                    desire += offset / distance * falloff * falloff * t.fleeSpeed * (threat.isMoving ? 3 : 1)
                    avoiding = max(avoiding, falloff)
                }
                nextFright[i] = panic
                if panic > t.calm { isActive = true }

                // Follow the wish, faster when frightened, at a speed between cruising and fleeing.
                let agility = t.agility + (t.fleeAgility - t.agility) * panic
                var velocity = v + (desire - v) * min(agility * dt, 1)
                let speed = t.cruiseSpeed + (t.fleeSpeed - t.cruiseSpeed) * panic
                let length = max(simd_length(velocity), 0.001)
                velocity *= speed / length
                // Mostly level, unless getting round an icon or away from a threat.
                let climb = (t.climb + (1 - t.climb) * avoiding) * speed
                velocity.y = min(max(velocity.y, -climb), climb)
                velocities[i] = velocity

                var next = p + velocity * dt
                var from = p
                // Wrap around out of sight, moving the interpolation's start along.
                if next.x > band.maxX + t.wrapMargin { next.x -= span; from.x -= span }
                if next.x < band.minX - t.wrapMargin { next.x += span; from.x += span }
                previous[i] = from
                nextPositions[i] = next
            }
        }}}}}}}}}}
        swap(&positions, &nextPositions)
        swap(&fright, &nextFright)
        return isActive
    }

    private func cellIndex(of p: SIMD2<Float>) -> Int {
        let q = (p - gridOrigin) / cellSize
        let x = min(max(Int(q.x), 0), columns - 1)
        let y = min(max(Int(q.y), 0), rows - 1)
        return y * columns + x
    }

    /// Sorts the fish by cell: a count per cell, a running sum for where each
    /// cell starts, then each fish dropped into its cell's next free place.
    private func rebuildGrid() {
        for c in cellStart.indices { cellStart[c] = 0 }
        for i in 0..<count {
            let c = cellIndex(of: positions[i])
            cellOf[i] = Int32(c)
            cellStart[c + 1] += 1
        }
        for c in 1..<cellStart.count { cellStart[c] += cellStart[c - 1] }
        for c in cellStart.indices { cursor[c] = cellStart[c] }
        for i in 0..<count {
            let c = Int(cellOf[i])
            sorted[Int(cursor[c])] = Int32(i)
            cursor[c] += 1
        }
    }
}
