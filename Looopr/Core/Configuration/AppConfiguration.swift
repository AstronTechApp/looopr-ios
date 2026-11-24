import Foundation

struct AppConfiguration: Sendable {

    static let current: AppConfiguration = {
        switch AppEnvironment.current {
        case .debug:    return .debug
        case .staging:  return .staging
        case .production: return .production
        }
    }()

    // MARK: - Route Generation

    struct Generation: Sendable {
        let debounceSeconds: TimeInterval
        let maxCandidates: Int
        let maxRetryAttempts: Int
        let cacheTTLSeconds: TimeInterval
        let walkingSpeedKmH: Double
        let radiusMultiplier: Double
        let shortRatioThreshold: Double
        let longRatioThreshold: Double
        let scaleUpFactor: Double
        let scaleDownFactor: Double
        let toleranceMinutes: Int
        let maxTerrainFactors: Int
        let significantLocationChangeMeters: Double
        let backtrackOverlapThreshold: Double
        /// Number of legs per loop for MKDirections (freemium). 4 = quadrilateral.
        let freemiumLegCount: Int
        /// Number of legs per loop for Mapbox (paid). 5 = pentagon.
        let paidLegCount: Int
    }
    let generation: Generation

    // MARK: - POI

    struct POIConfig: Sendable {
        struct QualityThresholds: Sendable {
            let minRating: Double
            let minReviewCount: Int
        }
        let attractionThresholds: QualityThresholds
        /// Higher bar for noisy categories (landmark, gallery) that need stronger quality signals.
        let attractionHighBarThresholds: QualityThresholds
        let foodThresholds: QualityThresholds
        let foodFallbackMinRating: Double
        let maxDistanceFromRouteMeters: Double
        /// POIs within this distance are "On Route"; beyond are "Near Route"
        let onRouteThresholdMeters: Double
        /// Cafes & restaurants must be within this distance to appear
        let foodMaxDistanceMeters: Double
        let maxPOIsPerRoute: Int
        let searchRadiusCapMeters: Double
        let cacheTTLSeconds: TimeInterval
        let googlePlacesCacheTTLSeconds: TimeInterval
        /// Spacing between Nearby Search query points along the route.
        let searchIntervalMeters: Double
        /// Radius per Nearby Search query point (strict geographic).
        let searchRadiusPerPointMeters: Double
        /// Post-fetch hard filter: discard results beyond this distance from any route waypoint.
        let maxCorridorDistanceMeters: Double
    }
    let poi: POIConfig

    // MARK: - Navigation

    struct Navigation: Sendable {
        let stepAdvanceThresholdMeters: Double
        let offRouteThresholdMeters: Double
        let offRouteHoldSeconds: TimeInterval
        let rerouteCooldownSeconds: TimeInterval
        let noProgressTimeoutSeconds: TimeInterval
        let directionCheckDistanceMeters: Double
        let directionReverseRatio: Double
        let foodSpotProximityMeters: Double
        // Smart re-routing
        let gpsAccuracyThresholdMeters: Double
        let reentrySearchMinMeters: Double
        let reentrySearchMaxMeters: Double
        let reentryCorridorDegrees: Double
        let suppressRerouteLastPercent: Double
        let rerouteToastDismissSeconds: TimeInterval
        let midWalkDirectionThresholdDegrees: Double
        let midWalkDirectionConsecutiveChecks: Int
        let midWalkDirectionCooldownSeconds: TimeInterval
        // Wrong-way detection
        /// Seconds after walk start during which no detection runs (lets GPS settle).
        let wrongWayWarmupSeconds: TimeInterval
        /// Detection only runs within this many metres of the walk start.
        let wrongWayDetectionWindowMeters: Double
        /// Travel bearing must differ from the route bearing by more than this to count.
        let wrongWayDivergenceDegrees: Double
        /// Metres of sustained wrong-way travel before the prompt is shown.
        let wrongWayTriggerMeters: Double
        /// Seconds of sustained wrong-way travel before the prompt is shown
        /// (both this and `wrongWayTriggerMeters` must be met).
        let wrongWayMinDurationSeconds: TimeInterval
        /// Fixes slower than this (m/s) are treated as standing still and
        /// never count as wrong-way travel — GPS drift while stationary
        /// produces random bearings.
        let wrongWayMinSpeedMetersPerSecond: Double
        /// Travel bearing is measured from a fix at least this far back,
        /// not from the previous fix, so 5 m GPS jitter can't flip it.
        let wrongWayBearingBaselineMeters: Double
        /// Maximum number of user-confirmed route flips per session.
        let wrongWayMaxFlips: Int
    }
    let navigation: Navigation

    // MARK: - Freemium

    struct Freemium: Sendable {
        /// Master switch for monetisation. `false` (pre-launch): every user
        /// gets premium features and the free-tier limits are never enforced,
        /// regardless of purchase state. `true`: only users with the active
        /// RevenueCat entitlement get premium. Flip this at launch.
        let paywallEnabled: Bool
        /// Routes shown to free users. Same Mapbox generator as paid — the
        /// free tier gets the best N of the candidate set, not a weaker set.
        let freeRouteLimit: Int
        /// Routes shown to paid users.
        let paidRouteLimit: Int
    }
    var freemium: Freemium

    // MARK: - Presets

    static let production = AppConfiguration(
        generation: Generation(
            debounceSeconds: 1.0,
            maxCandidates: 8,
            maxRetryAttempts: 3,
            cacheTTLSeconds: 300,
            walkingSpeedKmH: 4.0,
            radiusMultiplier: 0.20,
            shortRatioThreshold: 0.65,
            longRatioThreshold: 1.45,
            scaleUpFactor: 1.3,
            scaleDownFactor: 0.75,
            toleranceMinutes: 10,
            maxTerrainFactors: 20,
            significantLocationChangeMeters: 50,
            backtrackOverlapThreshold: 0.25,
            freemiumLegCount: 4,
            paidLegCount: 5
        ),
        poi: POIConfig(
            attractionThresholds: .init(minRating: 4.0, minReviewCount: 30),
            attractionHighBarThresholds: .init(minRating: 4.0, minReviewCount: 100),
            foodThresholds: .init(minRating: 4.4, minReviewCount: 5),
            foodFallbackMinRating: 4.0,
            maxDistanceFromRouteMeters: 500,
            onRouteThresholdMeters: 100,
            foodMaxDistanceMeters: 400,
            maxPOIsPerRoute: 20,
            searchRadiusCapMeters: 2000,
            // A loop's sights are kept for the session (6 h), so reopening
            // it shows the same list without hitting MapKit's search limit.
            cacheTTLSeconds: 21_600,
            googlePlacesCacheTTLSeconds: 3600,
            searchIntervalMeters: 350,
            searchRadiusPerPointMeters: 300,
            maxCorridorDistanceMeters: 400
        ),
        navigation: Navigation(
            stepAdvanceThresholdMeters: 12,
            // 75 m (was 50): footpath GPS drift of 52–67 m caused
            // five reroutes on one calm walk (1.6 test, Nov 2026).
            offRouteThresholdMeters: 75,
            offRouteHoldSeconds: 8,
            rerouteCooldownSeconds: 30,
            noProgressTimeoutSeconds: 90,
            directionCheckDistanceMeters: 30,
            directionReverseRatio: 0.6,
            foodSpotProximityMeters: 50,
            gpsAccuracyThresholdMeters: 20,
            reentrySearchMinMeters: 150,
            reentrySearchMaxMeters: 500,
            reentryCorridorDegrees: 60,
            suppressRerouteLastPercent: 0.10,
            rerouteToastDismissSeconds: 3,
            midWalkDirectionThresholdDegrees: 150,
            midWalkDirectionConsecutiveChecks: 3,
            midWalkDirectionCooldownSeconds: 60,
            wrongWayWarmupSeconds: 15,
            wrongWayDetectionWindowMeters: 300,
            wrongWayDivergenceDegrees: 120,
            wrongWayTriggerMeters: 40,
            wrongWayMinDurationSeconds: 20,
            wrongWayMinSpeedMetersPerSecond: 0.5,
            wrongWayBearingBaselineMeters: 15,
            wrongWayMaxFlips: 1
        ),
        freemium: Freemium(paywallEnabled: true, freeRouteLimit: 2, paidRouteLimit: 8)
    )

    /// Debug builds mirror production in every respect except the store they
    /// buy from: Debug uses the RevenueCat Test Store key, Release the real
    /// `appl_` key. The paywall is ON in both since launch — `production`
    /// carries `paywallEnabled: true`.
    static let debug: AppConfiguration = {
        var config = production
        config.freemium = Freemium(
            paywallEnabled: true,
            freeRouteLimit: production.freemium.freeRouteLimit,
            paidRouteLimit: production.freemium.paidRouteLimit
        )
        return config
    }()

    static let staging = production
}
