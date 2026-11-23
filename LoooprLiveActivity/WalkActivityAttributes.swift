import ActivityKit
import Foundation

/// Defines the data model for the Looopr walking Live Activity.
/// Static attributes are set once at the start; ContentState is updated throughout the walk.
struct WalkActivityAttributes: ActivityAttributes {
    // MARK: - Static Data (set once when the activity starts)

    /// Name of the walking route (e.g. "Northwest Loop")
    let routeName: String

    /// Total route distance in meters
    let totalDistanceMeters: Double

    /// Total number of POIs on the route
    let totalPOIs: Int

    /// The route's own shape for the small loop drawing: x/y pairs in 0…1
    /// (x to the east, y to the south), at most ~40 points. Empty when the
    /// route has too few points; the card then leaves the drawing out.
    var loopShape: [Double] = []

    /// Sights (and, for Pro, cafés) along the route, at their position as a
    /// fraction of the route, for the markers on the progress track.
    var stops: [Stop] = []

    struct Stop: Codable, Hashable {
        /// Position along the route, 0…1.
        let fraction: Double
        /// `Kind.rawValue`.
        let kind: String

        enum Kind: String {
            case sight
            case cafe
        }
    }

    // MARK: - Dynamic Data (updated throughout the walk)

    struct ContentState: Codable, Hashable {
        /// The moment the walk started.
        /// Used with `Text(date, style: .timer)` so the elapsed time counts
        /// up automatically on the Lock Screen / Dynamic Island without
        /// needing frequent updates from the app.
        let walkStartDate: Date

        /// Distance walked so far in meters
        let distanceWalkedMeters: Double

        /// Current walking pace in m/s (distance / time). Zero if not moving.
        let currentPaceMetersPerSecond: Double

        /// Name of the next upcoming POI, if any
        let nextPOIName: String?

        /// Distance to the next upcoming POI in meters, if any
        let nextPOIDistanceMeters: Double?

        /// Walk progress as a percentage (0.0 – 1.0)
        let progressFraction: Double

        /// Arrow character for the next navigation direction (e.g. "↑", "→", "↗").
        /// Nil when no turn-by-turn data is available.
        let nextDirectionArrow: String?

        /// Human-readable next navigation instruction (e.g. "Turn right").
        let nextDirectionText: String?

        /// Distance in meters to the next navigation step.
        let nextDirectionDistanceMeters: Double?

        /// When the walker is expected back at the start, from the distance
        /// left and their pace. Drives "18 min left" and "Back by 10:42".
        var expectedFinishDate: Date? = nil

        /// `Stop.Kind.rawValue` of `nextPOIName` ("sight" or "cafe").
        var nextPOIKind: String? = nil

        /// The walk was completed: the card shows "Loop done!".
        var isFinished: Bool = false

        /// Total walk time in seconds, set when finished.
        var finishedDurationSeconds: Double? = nil

        /// Steps for the walk, set when finished (nil without motion access).
        var finishedStepCount: Int? = nil
    }
}
