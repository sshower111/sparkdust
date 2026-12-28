import Foundation

/// Grows a brain out of nerve threads. They leave a few hubs deep inside in bundles, fan out,
/// and then run along the surface, which is what draws the outline.
/// The front points left (-x), up is -y, and the longest reach from the center is about 1.
enum BrainShape {
    struct Thread {
        var points: [SIMD3<Double>] = []
        /// How far each point is from the hub, from 0 to 1 at the tip.
        var along: [Double] = []
        var shade = 1.0
        var beads: [Bead] = []
        var isTwig = false
    }

    /// A dot of light sitting on a thread, somewhere between two of its points.
    struct Bead {
        let index: Int
        let fraction: Double
        let size: Double
    }

    /// The main threads come first, and then the fine twigs that branch off them.
    static let threads: [Thread] = grow()
    /// How many of them are main threads, which are the ones sparks run along.
    static let mainCount = threads.firstIndex { $0.isTwig } ?? threads.count

    private struct Part {
        let center: SIMD3<Double>
        let axes: SIMD3<Double>

        func contains(_ point: SIMD3<Double>) -> Bool {
            let offset = (point - center) / (axes * 0.96)
            return (offset * offset).sum() < 1
        }
    }

    private static let sides = [0.4, -0.4].map {
        Part(center: SIMD3(-0.12, 0.27, $0), axes: SIMD3(0.52, 0.22, 0.27))
    }
    private static let cerebellum = Part(center: SIMD3(0.57, 0.4, 0), axes: SIMD3(0.33, 0.22, 0.46))

    private static func grow() -> [Thread] {
        // The same brain every time.
        var seed: UInt64 = 11
        func random() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 33) / Double(1 << 31)
        }
        func jitter(_ amount: Double) -> SIMD3<Double> {
            SIMD3(random() - 0.5, random() - 0.5, random() - 0.5) * (2 * amount)
        }

        var threads: [Thread] = []
        func add(_ points: [SIMD3<Double>], shade: Double) {
            let points = smoothed(points)
            var thread = Thread(points: points, shade: shade)
            thread.along = points.indices.map { Double($0) / Double(points.count - 1) }
            for index in 0..<(points.count - 1) where random() < 0.16 {
                // Mostly fine dots, with a bright one here and there.
                thread.beads.append(Bead(index: index, fraction: random(), size: 0.5 + 0.7 * random() + (random() < 0.06 ? 1.3 : 0)))
            }
            threads.append(thread)
        }

        /// Threads heading to the same area share their first half, which bundles them like nerves.
        let areas = directions(52)
        func addThread(to direction: SIMD3<Double>, on surface: (SIMD3<Double>) -> SIMD3<Double>, isHidden: (SIMD3<Double>) -> Bool) {
            let target = surface(direction)
            if isHidden(target) { return }
            let area = areas.max { ($0 * direction).sum() < ($1 * direction).sum() }!
            let middle = surface(area)
            let side = target.z < 0 ? -1.0 : 1.0
            let hub = target.x < 0.05 ? SIMD3(-0.2, 0.12, 0.16 * side) : SIMD3(0.26, 0.1, 0.16 * side)
            let bend = SIMD3(0, -0.1, 0.06 * side)

            var points: [SIMD3<Double>] = []
            for step in 0...10 {
                let t = Double(step) / 10, u = 1 - t
                let first = hub * (u * u * u) + (hub * 0.55 + middle * 0.45 + bend) * (3 * u * u * t)
                let place = first + (middle * 0.86) * (3 * u * t * t) + target * (t * t * t)
                points.append(place + jitter(0.004 + 0.012 * t * u * 4))
            }
            // Then along the surface, wandering a little.
            var here = direction
            var heading = cross(direction, normalized(jitter(1)))
            for _ in 0..<(4 + Int(random() * 6)) {
                here = normalized(here + heading * 0.085)
                heading = normalized(cross(cross(here, heading + jitter(0.24)), here))
                let place = surface(here)
                if isHidden(place) { break }
                points.append(place + jitter(0.003))
            }
            add(points, shade: 0.45 + 0.55 * random())
        }

        for direction in directions(400) {
            addThread(to: direction, on: cerebrum) { place in
                sides.contains { $0.contains(place) } || cerebellum.contains(place)
            }
        }
        for part in sides {
            for direction in directions(75) {
                addThread(to: direction, on: { part.center + $0 * part.axes }) { abs($0.z) < 0.3 || insideCerebrum($0) }
            }
        }
        for direction in directions(95) {
            addThread(to: direction, on: { cerebellum.center + $0 * cerebellum.axes }, isHidden: insideCerebrum)
        }
        // The bright bridge between the hubs.
        for index in 0..<26 {
            let side = index.isMultiple(of: 2) ? 1.0 : -1.0
            let from = SIMD3(-0.2, 0.12, 0.16 * side), to = SIMD3(0.26, 0.1, 0.16 * (random() < 0.3 ? -side : side))
            let lift = SIMD3(0, -0.2 * random() + 0.06, 0.12 * (random() - 0.5))
            let points = smoothed((0...9).map { step in
                let t = Double(step) / 9
                return from * (1 - t) + to * t + lift * (4 * t * (1 - t)) + jitter(0.022)
            })
            var thread = Thread(points: points, along: points.map { _ in 0.08 }, shade: 0.5 + 0.5 * random())
            for index in 0..<(points.count - 1) where random() < 0.2 {
                thread.beads.append(Bead(index: index, fraction: random(), size: 0.6 + 0.6 * random()))
            }
            threads.append(thread)
        }

        // Twigs as fine as hair. More of them, or more threads, would blur into a haze.
        for parent in threads where parent.along.last == 1 {
            for _ in 0..<2 {
                let start = Int((0.4 + 0.55 * random()) * Double(parent.points.count - 1))
                var here = parent.points[start]
                var heading = normalized(normalized(here - parent.points[start - 2]) + jitter(0.9))
                var points = [here]
                for _ in 0..<(3 + Int(random() * 4)) {
                    // Bending toward the surface keeps the twigs inside the outline.
                    let outward = normalized(here)
                    heading = normalized(heading + jitter(0.22) - outward * max(0, (heading * outward).sum()))
                    here += heading * 0.03
                    points.append(here)
                }
                let curve = smoothed(points)
                let from = parent.along[start]
                threads.append(Thread(
                    points: curve,
                    along: curve.indices.map { from + (1 - from) * Double($0) / Double(curve.count - 1) },
                    shade: parent.shade * (0.35 + 0.35 * random()),
                    beads: random() < 0.6 ? [Bead(index: curve.count - 2, fraction: 1, size: 0.4 + 0.4 * random())] : [],
                    isTwig: true
                ))
            }
        }
        return threads
    }

    /// A soft curve through the points, with three steps for each one before.
    private static func smoothed(_ points: [SIMD3<Double>]) -> [SIMD3<Double>] {
        var curve: [SIMD3<Double>] = []
        for index in 0..<(points.count - 1) {
            let a = points[max(index - 1, 0)], b = points[index]
            let c = points[index + 1], d = points[min(index + 2, points.count - 1)]
            for step in 0..<3 {
                let t = Double(step) / 3
                let slope = (c - a) * t
                let bend = (a * 2 - b * 5 + c * 4 - d) * (t * t)
                let twist = (b * 3 - a - c * 3 + d) * (t * t * t)
                curve.append(b + (slope + bend + twist) * 0.5)
            }
        }
        return curve + [points[points.count - 1]]
    }

    /// The two halves: long, a little narrower at the front, flat underneath and split along the top.
    private static func cerebrum(_ direction: SIMD3<Double>) -> SIMD3<Double> {
        var place = direction * SIMD3(1, 0.74, 0.7)
        if place.y > 0 { place.y *= 0.55 }
        if place.x < 0 { place.z *= 1 + 0.18 * place.x }
        let split = exp(-pow(place.z / 0.07, 2)) * (place.y < 0.1 ? 1 : 0)
        return place * (1 - 0.17 * split)
    }

    private static func insideCerebrum(_ place: SIMD3<Double>) -> Bool {
        let scaled = place / SIMD3(0.97, place.y > 0 ? 0.39 : 0.71, 0.67)
        return (scaled * scaled).sum() < 1
    }

    /// Evenly spaced directions. Random ones would clump.
    private static func directions(_ count: Int) -> [SIMD3<Double>] {
        (0..<count).map { index in
            let y = 1 - 2 * (Double(index) + 0.5) / Double(count)
            let ring = (1 - y * y).squareRoot()
            let angle = Double.pi * (3 - 5.0.squareRoot()) * Double(index)
            return SIMD3(cos(angle) * ring, y, sin(angle) * ring)
        }
    }

    private static func normalized(_ v: SIMD3<Double>) -> SIMD3<Double> {
        v / max((v * v).sum().squareRoot(), 1e-9)
    }

    private static func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }
}
