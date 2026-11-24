import CoreLocation
import XCTest
@testable import Looopr

/// Off-route detection must ignore footpath GPS drift (Nov 2026: a calm
/// 1.6 test walk rerouted five times on 52–67 m readings vs a 50 m limit).
final class OffRouteDetectorTests: XCTestCase {
    // A straight north–south route through Utrecht.
    private let route = [
        CLLocationCoordinate2D(latitude: 52.0900, longitude: 5.1200),
        CLLocationCoordinate2D(latitude: 52.1000, longitude: 5.1200)
    ]

    /// A point `meters` east of the route, halfway along it.
    private func point(eastMeters meters: Double) -> CLLocationCoordinate2D {
        let lat = 52.0950
        let metersPerDegreeLon = 111_320 * cos(lat * .pi / 180)
        return CLLocationCoordinate2D(latitude: lat, longitude: 5.1200 + meters / metersPerDegreeLon)
    }

    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func isConfirmed(_ status: OffRouteDetector.OffRouteStatus) -> Bool {
        if case .confirmed = status { return true }
        return false
    }

    func testThresholdIs75Meters() {
        XCTAssertEqual(AppConfiguration.current.navigation.offRouteThresholdMeters, 75)
    }

    func testFootpathDriftOf52To67MetersNeverConfirms() {
        let detector = OffRouteDetector()
        for (i, drift) in [52.0, 58, 61, 67, 63, 55, 66, 60, 59, 64].enumerated() {
            let status = detector.check(
                userLocation: point(eastMeters: drift),
                horizontalAccuracy: 10,
                polyline: route,
                now: start.addingTimeInterval(Double(i) * 3)
            )
            XCTAssertFalse(isConfirmed(status), "drift \(drift) m confirmed off-route")
        }
    }

    func testRealDetourConfirmsAfterHold() {
        let detector = OffRouteDetector()
        let first = detector.check(userLocation: point(eastMeters: 120), horizontalAccuracy: 10,
                                   polyline: route, now: start)
        XCTAssertFalse(isConfirmed(first))
        let second = detector.check(userLocation: point(eastMeters: 130), horizontalAccuracy: 10,
                                    polyline: route, now: start.addingTimeInterval(4))
        XCTAssertFalse(isConfirmed(second), "must hold 8 s first")
        let third = detector.check(userLocation: point(eastMeters: 140), horizontalAccuracy: 10,
                                   polyline: route, now: start.addingTimeInterval(9))
        XCTAssertTrue(isConfirmed(third))
    }

    func testComingBackRestartsTheHold() {
        let detector = OffRouteDetector()
        _ = detector.check(userLocation: point(eastMeters: 100), horizontalAccuracy: 10,
                           polyline: route, now: start)
        _ = detector.check(userLocation: point(eastMeters: 10), horizontalAccuracy: 10,
                           polyline: route, now: start.addingTimeInterval(4))
        let late = detector.check(userLocation: point(eastMeters: 100), horizontalAccuracy: 10,
                                  polyline: route, now: start.addingTimeInterval(10))
        XCTAssertFalse(isConfirmed(late), "hold restarts after a back-on-route fix")
    }

    func testResetRestartsTheHold() {
        let detector = OffRouteDetector()
        _ = detector.check(userLocation: point(eastMeters: 100), horizontalAccuracy: 10,
                           polyline: route, now: start)
        detector.reset()
        let status = detector.check(userLocation: point(eastMeters: 100), horizontalAccuracy: 10,
                                    polyline: route, now: start.addingTimeInterval(10))
        XCTAssertFalse(isConfirmed(status))
    }
}
