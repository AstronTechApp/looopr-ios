import CoreLocation
import Foundation

/// Turns a route into the small, static pieces the Lock Screen card draws:
/// the loop's shape and where the sights and cafés sit along it. Kept free of
/// UI and ActivityKit so it can be unit tested.
enum LiveActivityRouteSummary {

    /// The route's outline as x/y pairs in 0…1, evenly spaced along the
    /// route, at most `maxPoints` points. Keeps the route's proportions: the
    /// longer side spans 0…1, the shorter one is centred.
    static func loopShape(
        for coordinates: [CLLocationCoordinate2D],
        maxPoints: Int = 40
    ) -> [Double] {
        guard coordinates.count >= 3, maxPoints >= 3 else { return [] }

        // Equirectangular projection around the route's mean latitude:
        // plenty accurate for a walk of a few kilometres.
        let meanLat = coordinates.map(\.latitude).reduce(0, +) / Double(coordinates.count)
        let cosLat = cos(meanLat * .pi / 180)
        let projected = coordinates.map { (x: $0.longitude * cosLat, y: -$0.latitude) }

        // Resample evenly by distance so straight stretches don't hog points.
        var cumulative: [Double] = [0]
        for i in 1..<projected.count {
            let dx = projected[i].x - projected[i - 1].x
            let dy = projected[i].y - projected[i - 1].y
            cumulative.append(cumulative[i - 1] + (dx * dx + dy * dy).squareRoot())
        }
        guard let total = cumulative.last, total > 0 else { return [] }

        var samples: [(x: Double, y: Double)] = []
        var segment = 1
        for k in 0..<maxPoints {
            let target = total * Double(k) / Double(maxPoints - 1)
            while segment < projected.count - 1 && cumulative[segment] < target { segment += 1 }
            let start = cumulative[segment - 1]
            let length = cumulative[segment] - start
            let t = length > 0 ? min(max((target - start) / length, 0), 1) : 0
            let a = projected[segment - 1]
            let b = projected[segment]
            samples.append((a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t))
        }

        let minX = samples.map(\.x).min() ?? 0
        let maxX = samples.map(\.x).max() ?? 0
        let minY = samples.map(\.y).min() ?? 0
        let maxY = samples.map(\.y).max() ?? 0
        let span = max(maxX - minX, maxY - minY)
        guard span > 0 else { return [] }
        let offsetX = (span - (maxX - minX)) / 2
        let offsetY = (span - (maxY - minY)) / 2

        return samples.flatMap { point -> [Double] in
            [rounded((point.x - minX + offsetX) / span), rounded((point.y - minY + offsetY) / span)]
        }
    }

    /// Where each place sits along the route, as a fraction 0…1, sorted, at
    /// most `limit` of them. Places further than `maxOffRouteMeters` from the
    /// route are left out: they aren't "on the way".
    static func stops(
        sights: [CLLocationCoordinate2D],
        cafes: [CLLocationCoordinate2D],
        along route: [CLLocationCoordinate2D],
        maxOffRouteMeters: Double = 150,
        limit: Int = 6
    ) -> [WalkActivityAttributes.Stop] {
        guard route.count >= 2 else { return [] }
        var cumulative: [Double] = [0]
        for i in 1..<route.count {
            cumulative.append(cumulative[i - 1] + route[i - 1].distance(to: route[i]))
        }
        guard let total = cumulative.last, total > 0 else { return [] }

        // Nearest point on any segment (not just the nearest vertex, so long
        // straight stretches work), in a local metric projection.
        let metersPerDegreeLat = 111_320.0
        let metersPerDegreeLon = 111_320.0 * cos(route[0].latitude * .pi / 180)
        func local(_ c: CLLocationCoordinate2D) -> (x: Double, y: Double) {
            (c.longitude * metersPerDegreeLon, c.latitude * metersPerDegreeLat)
        }
        let projected = route.map(local)

        func fraction(of place: CLLocationCoordinate2D) -> Double? {
            let p = local(place)
            var best: (along: Double, distance: Double)?
            for i in 1..<projected.count {
                let a = projected[i - 1]
                let b = projected[i]
                let abx = b.x - a.x, aby = b.y - a.y
                let lengthSquared = abx * abx + aby * aby
                let t = lengthSquared > 0
                    ? min(max(((p.x - a.x) * abx + (p.y - a.y) * aby) / lengthSquared, 0), 1)
                    : 0
                let cx = a.x + abx * t, cy = a.y + aby * t
                let distance = ((p.x - cx) * (p.x - cx) + (p.y - cy) * (p.y - cy)).squareRoot()
                if best == nil || distance < best!.distance {
                    let along = cumulative[i - 1] + (cumulative[i] - cumulative[i - 1]) * t
                    best = (along, distance)
                }
            }
            guard let best, best.distance <= maxOffRouteMeters else { return nil }
            return min(max(best.along / total, 0), 1)
        }

        let all = sights.compactMap { place in
            fraction(of: place).map { WalkActivityAttributes.Stop(fraction: $0, kind: WalkActivityAttributes.Stop.Kind.sight.rawValue) }
        } + cafes.compactMap { place in
            fraction(of: place).map { WalkActivityAttributes.Stop(fraction: $0, kind: WalkActivityAttributes.Stop.Kind.cafe.rawValue) }
        }
        // Skip the very start and end: those markers would sit under the
        // walker badge and the finish pin.
        let inside = all.filter { $0.fraction > 0.03 && $0.fraction < 0.97 }
        // Evenly thinned when there are more than `limit`.
        let sorted = inside.sorted { $0.fraction < $1.fraction }
        guard sorted.count > limit else { return sorted }
        let step = Double(sorted.count) / Double(limit)
        return (0..<limit).map { sorted[Int(Double($0) * step)] }
    }

    /// When the walker should be back, from what's left and their pace.
    /// Their own pace counts once they have walked two minutes at a
    /// believable walking speed; before that the route's planned pace does.
    static func expectedFinishDate(
        now: Date,
        remainingMeters: Double,
        walkedMeters: Double,
        elapsedSeconds: TimeInterval,
        plannedMetersPerSecond: Double
    ) -> Date {
        let fallback = plannedMetersPerSecond > 0.3 ? plannedMetersPerSecond : 1.33
        var pace = fallback
        if elapsedSeconds >= 120 {
            let own = walkedMeters / elapsedSeconds
            if own >= 0.5 && own <= 2.5 { pace = own }
        }
        return now.addingTimeInterval(max(remainingMeters, 0) / pace)
    }

    private static func rounded(_ value: Double) -> Double {
        (value * 1000).rounded() / 1000
    }
}
