import CoreLocation
import XCTest
@testable import Looopr

/// The pieces the 1.7 Lock Screen card is drawn from.
final class LockScreenCardTests: XCTestCase {

    /// A square loop of ~400 m per side around Utrecht, closed.
    private let square: [CLLocationCoordinate2D] = [
        .init(latitude: 52.0900, longitude: 5.1200),
        .init(latitude: 52.0900, longitude: 5.1259),
        .init(latitude: 52.0936, longitude: 5.1259),
        .init(latitude: 52.0936, longitude: 5.1200),
        .init(latitude: 52.0900, longitude: 5.1200)
    ]

    func testLoopShapeIsNormalisedAndEvenlySampled() {
        let shape = LiveActivityRouteSummary.loopShape(for: square, maxPoints: 40)
        XCTAssertEqual(shape.count, 80)
        XCTAssertTrue(shape.allSatisfy { $0 >= 0 && $0 <= 1 })
        // Square route: both axes use the full 0…1 span.
        let xs = stride(from: 0, to: shape.count, by: 2).map { shape[$0] }
        let ys = stride(from: 1, to: shape.count, by: 2).map { shape[$0] }
        XCTAssertEqual(xs.min()!, 0, accuracy: 0.02)
        XCTAssertEqual(xs.max()!, 1, accuracy: 0.02)
        XCTAssertEqual(ys.min()!, 0, accuracy: 0.02)
        XCTAssertEqual(ys.max()!, 1, accuracy: 0.02)
        // Closed loop: first and last points meet.
        XCTAssertEqual(shape[0], shape[78], accuracy: 0.001)
        XCTAssertEqual(shape[1], shape[79], accuracy: 0.001)
        // North is up: the first leg runs east along the bottom edge (y = 1).
        XCTAssertEqual(shape[1], 1, accuracy: 0.02)
    }

    func testLoopShapeKeepsProportionsOfAThinRoute() {
        let thin: [CLLocationCoordinate2D] = [
            .init(latitude: 52.0900, longitude: 5.1200),
            .init(latitude: 52.0900, longitude: 5.1400),
            .init(latitude: 52.0905, longitude: 5.1400),
            .init(latitude: 52.0905, longitude: 5.1200)
        ]
        let shape = LiveActivityRouteSummary.loopShape(for: thin, maxPoints: 20)
        let ys = stride(from: 1, to: shape.count, by: 2).map { shape[$0] }
        // Wide and flat: the y range is small and centred, not stretched.
        XCTAssertLessThan(ys.max()! - ys.min()!, 0.1)
        XCTAssertEqual((ys.max()! + ys.min()!) / 2, 0.5, accuracy: 0.05)
    }

    func testLoopShapeNeedsThreePoints() {
        XCTAssertTrue(LiveActivityRouteSummary.loopShape(for: Array(square.prefix(2))).isEmpty)
    }

    func testStopsArePlacedAlongTheRouteAndFarPlacesSkipped() {
        let sightOnSecondLeg = CLLocationCoordinate2D(latitude: 52.0918, longitude: 5.1260)  // east side
        let cafeOnThirdLeg = CLLocationCoordinate2D(latitude: 52.0937, longitude: 5.1230)    // north side
        let farAway = CLLocationCoordinate2D(latitude: 52.1100, longitude: 5.1500)
        let stops = LiveActivityRouteSummary.stops(
            sights: [sightOnSecondLeg, farAway],
            cafes: [cafeOnThirdLeg],
            along: square
        )
        XCTAssertEqual(stops.count, 2)
        guard stops.count == 2 else { return }
        XCTAssertEqual(stops[0].kind, "sight")
        XCTAssertEqual(stops[1].kind, "cafe")
        XCTAssertLessThan(stops[0].fraction, stops[1].fraction)
        XCTAssertTrue(stops.allSatisfy { $0.fraction > 0 && $0.fraction < 1 })
    }

    func testStopsAreThinnedToTheLimit() {
        let many = (0..<20).map { i in
            CLLocationCoordinate2D(latitude: 52.0900, longitude: 5.1203 + Double(i) * 0.00027)
        }
        let dense = [square[0]] + many + Array(square.dropFirst())
        let stops = LiveActivityRouteSummary.stops(sights: many, cafes: [], along: dense, limit: 6)
        XCTAssertEqual(stops.count, 6)
        XCTAssertEqual(stops, stops.sorted { $0.fraction < $1.fraction })
    }

    func testExpectedFinishUsesPlannedPaceEarlyAndOwnPaceLater() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        // First minute: planned 1.25 m/s, 1,500 m left → 20 min.
        let early = LiveActivityRouteSummary.expectedFinishDate(
            now: now, remainingMeters: 1500, walkedMeters: 60, elapsedSeconds: 60, plannedMetersPerSecond: 1.25)
        XCTAssertEqual(early.timeIntervalSince(now), 1200, accuracy: 1)
        // After 10 min at 1.0 m/s, own pace counts: 1,500 m → 25 min.
        let later = LiveActivityRouteSummary.expectedFinishDate(
            now: now, remainingMeters: 1500, walkedMeters: 600, elapsedSeconds: 600, plannedMetersPerSecond: 1.25)
        XCTAssertEqual(later.timeIntervalSince(now), 1500, accuracy: 1)
        // Standing still (unbelievable pace): back to the plan.
        let stalled = LiveActivityRouteSummary.expectedFinishDate(
            now: now, remainingMeters: 1500, walkedMeters: 50, elapsedSeconds: 600, plannedMetersPerSecond: 1.25)
        XCTAssertEqual(stalled.timeIntervalSince(now), 1200, accuracy: 1)
    }

    func testContentStateRoundTripsWithNewFields() throws {
        let state = WalkActivityAttributes.ContentState(
            walkStartDate: Date(timeIntervalSince1970: 0),
            distanceWalkedMeters: 1900,
            currentPaceMetersPerSecond: 1.3,
            nextPOIName: "Dom Tower",
            nextPOIDistanceMeters: 200,
            progressFraction: 0.42,
            nextDirectionArrow: "\u{2192}",
            nextDirectionText: "Turn right onto Oudegracht",
            nextDirectionDistanceMeters: 80,
            expectedFinishDate: Date(timeIntervalSince1970: 3000),
            nextPOIKind: "sight",
            isFinished: false
        )
        let data = try JSONEncoder().encode(state)
        XCTAssertEqual(try JSONDecoder().decode(WalkActivityAttributes.ContentState.self, from: data), state)
        // ActivityKit's limit for the whole payload is 4 KB.
        let attributes = WalkActivityAttributes(
            routeName: "Canal Loop", totalDistanceMeters: 4500, totalPOIs: 6,
            loopShape: LiveActivityRouteSummary.loopShape(for: square),
            stops: Array(repeating: .init(fraction: 0.5, kind: "sight"), count: 6))
        XCTAssertLessThan(try JSONEncoder().encode(attributes).count + data.count, 4096)
    }
}
