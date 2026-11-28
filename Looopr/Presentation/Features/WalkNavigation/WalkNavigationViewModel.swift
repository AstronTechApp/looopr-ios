import ActivityKit
import CoreLocation
import Combine
import UIKit

@MainActor @Observable
final class WalkNavigationViewModel {
    let route: Route
    private(set) var steps: [NavigationStep] = []
    private(set) var currentStepIndex: Int = 0
    private(set) var currentInstruction: String = L10n.WalkNavigation.preparingNavigation
    /// The step behind `currentInstruction`, for language-independent arrows and street names.
    private(set) var currentStep: NavigationStep?
    private(set) var nextInstruction: String?
    private(set) var distanceToNextStep: Double = 0
    private(set) var userLocation: CLLocationCoordinate2D?
    /// Smoothed, route-snapped position and heading for drawing the puck and
    /// aiming the camera. Everything else (track recording, off-route and
    /// step logic) keeps using the raw `userLocation` / `heading`.
    let tracker = SmoothedLocationTracker()
    /// Direction the map camera should face (0 = N, 90 = E …). Driven by
    /// the compass so the map rotates as the user turns, like Google Maps'
    /// walking mode. Seeded with the route's opening bearing so the map
    /// already faces "down the route" before the first compass reading.
    private(set) var heading: CLLocationDirection = 0
    /// True once a real compass reading has arrived.
    private(set) var hasCompassHeading = false
    private(set) var currentAccuracy: Double = 0
    private(set) var distanceWalked: Double = 0
    /// Last fix that was *counted* toward `distanceWalked`. Distance is
    /// measured from here, not from the previous fix: during a walk fixes
    /// arrive at ~1 Hz (see `setHighFrequencyUpdates`), i.e. ~1.2 m apart,
    /// and measuring fix-to-fix with a noise floor threw away most of them —
    /// a 65-minute, 4,800-step walk was recorded as 1.25 km. Moving the
    /// anchor only when the user has clearly moved keeps the noise floor
    /// and counts every metre.
    private var distanceAnchor: CLLocationCoordinate2D?
    /// Movement below this (metres from the anchor) is GPS jitter, not
    /// walking. Matches the 5 m `distanceFilter` the app used before
    /// high-frequency updates, so totals stay comparable with older walks.
    static let distanceStepMinMeters: Double = 5
    /// A jump of this much or more from the anchor is a GPS glitch or a
    /// tunnel exit: re-anchor without counting it.
    static let distanceStepMaxMeters: Double = 100
    private(set) var elapsedSeconds: TimeInterval = 0
    private(set) var isLoading = true
    private(set) var error: NavigationError?
    private(set) var isFinished = false
    /// Which way the user is walking through `activePolyline`.
    private(set) var walkDirection: WalkDirection = .forward
    private(set) var activePolyline: [CLLocationCoordinate2D] = []
    private(set) var stepCount: Int = 0
    private(set) var routeArrows: [RouteArrow] = []
    private(set) var showWrongWayPrompt = false
    /// The "Count your steps?" explainer, shown once before iOS's Motion &
    /// Fitness prompt (see `MotionExplainerState`).
    var showMotionExplainer = false
    private let motionExplainer = MotionExplainerState()
    private(set) var isFlippingRoute = false
    private(set) var routeFlipPhase: RouteFlipPhase = .idle
    private(set) var routeToastMessage: String = L10n.WalkNavigation.routeUpdated
    private(set) var routeToastStyle: RouteToastStyle = .success
    /// Distance remaining along the *active* polyline from the user's current
    /// position to the end of the route. Adapts to reroutes — if the user
    /// skips a leg and the polyline shrinks, this shrinks too. Used as the
    /// source of truth for the "X km remaining" label and progress bar.
    private(set) var remainingMeters: Double = 0
    /// Compass bearing (0 = N, 90 = E …) of the route's direction of travel
    /// at the user's current position, going forward along the polyline.
    /// Computed via monotonic progress (see `lastClosestPolylineIndex`) so
    /// loop routes — where the start and end coordinates are the same point
    /// — don't accidentally point in the *returning* direction at the start.
    private(set) var currentRouteBearing: Double = 0
    private var activePolylineCumulativeDistances: [Double] = []
    private var stepRouteDistancesFromStart: [Double?] = []
    /// User's current best-known position along `activePolyline`, expressed
    /// as a vertex index. Advances monotonically (with a small back-buffer
    /// for GPS noise) so that on loop routes we don't jump from the start
    /// of the loop to the end just because they share a coordinate.
    private var lastClosestPolylineIndex: Int = 0 {
        didSet { debugLastClosestPolylineIndex = lastClosestPolylineIndex }
    }
    private(set) var isRerouting = false
    private(set) var showRouteUpdatedToast = false

    /// True while automatic rerouting is paused because the user keeps
    /// leaving every new route (`rerouteStormCount` reroutes within
    /// `rerouteStormWindowSeconds`): one real user got 20 reroutes in 20
    /// minutes, a buzz and a toast every 41 s, and never finished. The
    /// screen shows a calm banner with "Guide me back" / "End walk"
    /// instead. Clears when they are back on the route or tap the button.
    private(set) var isReroutePaused = false
    /// When the automatic reroutes of this walk happened, newest last.
    private var automaticRerouteTimes: [Date] = []
    /// Tunables; see `isReroutePaused`. The cooldown mirrors
    /// `config.navigation.rerouteCooldownSeconds` so tests can shorten it.
    var rerouteStormCount = 3
    var rerouteStormWindowSeconds: TimeInterval = 180
    var rerouteCooldownSeconds: TimeInterval
    /// Automatic reroutes since the user last actually followed a route
    /// (walked `rejoinFollowMeters` within `rejoinCorridorMeters` of it).
    /// Reaching `rerouteStormCount` pauses rerouting whatever the timing:
    /// on 27 Nov a walker left 20 new routes in a row 65–96 s apart, so
    /// "3 within 3 minutes" never tripped.
    private var reroutesSinceFollowing = 0
    /// Metres walked on the active route since the last automatic reroute.
    private var followedMetersSinceReroute: Double = 0
    private var lastFollowCoordinate: CLLocationCoordinate2D?
    private var lastRerouteSkip: (reason: String, at: Date)?
    var rejoinFollowMeters: Double = 150
    var rejoinCorridorMeters: Double = 30
    /// True once rerouting was paused at least once in this walk (reported
    /// on walk_completed / walk_ended_early).
    private var didPauseReroutes = false

    // Speed of this walk, compared on walk_completed / walk_ended_early with
    // the pace the loop was made for.
    /// Settings › Walking pace (km/h) the loop was generated for.
    var paceSettingKmh: Double
    /// Latest GPS speed (m/s), nil when the fix has none.
    private(set) var lastSpeedMetersPerSecond: Double?
    private var movingSpeedSum: Double = 0
    private var movingSpeedSamples = 0
    /// GPS speed at or above this counts as moving (≈1.8 km/h).
    static let movingSpeedThreshold: Double = 0.5
    /// A wrong-way flip happened since the last reroute (reported on the
    /// next reroute: a flip that is immediately followed by reroutes
    /// means the flipped route pointed somewhere the user didn't want).
    private var flipSinceLastReroute = false

    // Food check-in state
    private(set) var nearbyFoodSpot: POI?
    private(set) var showFoodCheckIn = false
    private var foodCheckInCooldownIds: Set<UUID> = []

    // Contextual nav overlays
    private(set) var approachingPOI: ApproachingPOIInfo?
    private let approachingPOIMonitor = ApproachingPOIMonitor()
    private(set) var currentStreetName: String = ""

    var session: WalkSession

    var progress: Double {
        guard !steps.isEmpty else { return 0 }
        return Double(currentStepIndex) / Double(steps.count)
    }

    /// Coordinate of the step the user is currently navigating toward, in
    /// the active walk direction.
    var currentStepCoordinate: CLLocationCoordinate2D? {
        activeStep(at: 0)?.coordinate
    }

    /// Compass bearing of the route as it arrives at the current step, taken
    /// from roughly the last 15 m of polyline before the step. Used to draw
    /// the next-turn badge in map space: its stem aligns with the street the
    /// user arrives on, so the icon stays glued to the map however the phone
    /// is held, instead of reading "right" relative to the screen.
    var currentStepApproachBearing: Double? {
        guard let target = currentStepCoordinate, activePolyline.count >= 2 else { return nil }
        let endIdx = closestPolylineIndex(to: target, in: activePolyline)
        guard endIdx > 0 else {
            return activePolyline[0].bearing(to: activePolyline[1])
        }
        var startIdx = endIdx
        var walked: Double = 0
        while startIdx > 0 && walked < 15 {
            walked += activePolyline[startIdx - 1].distance(to: activePolyline[startIdx])
            startIdx -= 1
        }
        let from = activePolyline[startIdx]
        let to = activePolyline[endIdx]
        guard from.distance(to: to) > 1 else { return nil }
        return from.bearing(to: to)
    }

    var remainingSteps: Int {
        max(0, steps.count - currentStepIndex)
    }

    /// Returns the step at `offset` ahead of the user in the active walk
    /// direction, or `nil` if that offset falls outside the array.
    ///
    /// - In `.forward`, this is `steps[currentStepIndex + offset]`.
    /// - In `.reverse`, the steps array is read end-to-start, so this is
    ///   `steps[steps.count - 1 - currentStepIndex - offset]`.
    ///
    /// `currentStepIndex` always counts up from 0 regardless of direction —
    /// it represents *how many steps the user has completed in the active
    /// direction*. This helper translates that into the actual array index.
    private func activeStepArrayIndex(at offset: Int) -> Int? {
        guard !steps.isEmpty else { return nil }
        let idx: Int
        switch walkDirection {
        case .forward:
            idx = currentStepIndex + offset
        case .reverse:
            idx = steps.count - 1 - currentStepIndex - offset
        }
        guard idx >= 0, idx < steps.count else { return nil }
        return idx
    }

    private func activeStep(at offset: Int) -> NavigationStep? {
        guard let idx = activeStepArrayIndex(at: offset) else { return nil }
        return steps[idx]
    }

    // Dependencies
    private let locationService: LocationProviding
    private let directionsService: NavigationDirecting
    private let pedometerService: PedometerProviding
    private let elevationService: ElevationProviding
    private let analytics: AnalyticsTracking
    private let walkHistoryRepository: WalkHistoryRepository?

    // Per-walk analytics counters, reported on walk_completed.
    private var flipCount = 0
    private var rerouteCount = 0
    private let stepTracker: StepTracker
    private let wrongWayDetector: WrongWayDetector
    private let config: AppConfiguration
    private let logger = AppLogger(category: "WalkNav")
    private let liveActivityManager = LiveActivityManager.shared
    /// Set by `finish()` so `stop()` ends the Live Activity with "Loop done!"
    /// instead of removing it (an early end or cancel removes it at once).
    private var isCompletingWalk = false
    /// Pro users also see cafés on the Lock Screen track and as "next" stop.
    private var showsCafesOnLockScreen: Bool {
        ServiceContainer.shared.resolveOptional(SubscriptionProviding.self)?.isPaidSubscriber ?? false
    }
    /// The route's planned walking speed, for the first minutes' ETA.
    private var plannedMetersPerSecond: Double {
        let seconds = Double(route.durationMinutes) * 60
        return seconds > 0 ? route.distanceKilometers * 1000 / seconds : 0
    }

    private var locationCancellable: AnyCancellable?
    private var headingCancellable: AnyCancellable?
    private var elapsedTimer: Timer?
    private var liveActivityTimer: Timer?
    private let startTime = Date()

    // Reroute cooldown
    private var lastRerouteTime: Date?

    // Reverse geocoding
    private let geocoder = CLGeocoder()
    private var lastGeocodingLocation: CLLocation?
    private var lastGeocodingDate: Date = .distantPast

    // Navigation diagnostics kept available for logs/tests without showing an in-app overlay.
    var debugDeviationMeters: Double = 0
    var debugReentryCoordinate: CLLocationCoordinate2D?
    var debugLastRerouteDate: Date?
    private(set) var debugRouteFlipMessage: String = "idle"
    private(set) var debugRouteFlipPathPointCount: Int = 0
    private(set) var debugRouteFlipStepCount: Int = 0
    private(set) var debugRouteFlipFirstInstruction: String = ""
    private(set) var debugRouteFlipLastAttemptDate: Date?
    private(set) var debugWrongWaySnapshot = WrongWayDetectorDebugSnapshot()
    /// Mirrors `lastClosestPolylineIndex` for diagnostics. Updated
    /// automatically via `didSet`.
    private(set) var debugLastClosestPolylineIndex: Int = 0

    init(
        route: Route,
        locationService: LocationProviding = ServiceContainer.shared.resolve(LocationProviding.self),
        directionsService: NavigationDirecting = ServiceContainer.shared.resolve(NavigationDirecting.self),
        pedometerService: PedometerProviding = ServiceContainer.shared.resolve(PedometerProviding.self),
        elevationService: ElevationProviding = ServiceContainer.shared.resolve(ElevationProviding.self),
        analytics: AnalyticsTracking = ServiceContainer.shared.resolve(AnalyticsTracking.self),
        walkHistoryRepository: WalkHistoryRepository? = ServiceContainer.shared.resolve(WalkHistoryRepository.self),
        configuration: AppConfiguration = .current
    ) {
        self.route = route
        self.locationService = locationService
        self.directionsService = directionsService
        self.pedometerService = pedometerService
        self.elevationService = elevationService
        self.analytics = analytics
        self.walkHistoryRepository = walkHistoryRepository
        self.config = configuration
        self.rerouteCooldownSeconds = configuration.navigation.rerouteCooldownSeconds
        self.paceSettingKmh = SettingsManager.shared.walkingPace.kilometresPerHour
        self.stepTracker = StepTracker(configuration: configuration)
        self.wrongWayDetector = WrongWayDetector(configuration: configuration)
        // Capture the route forecast on the session so planned-vs-actual is
        // queryable once the walk is synced to Supabase.
        self.session = WalkSession(
            routeId: route.id,
            plannedDurationMinutes: route.durationMinutes,
            plannedDistanceMeters: route.distanceKilometers * 1000
        )
        self.activePolyline = route.pathCoordinates
        self.activePolylineCumulativeDistances = Self.cumulativeDistances(for: route.pathCoordinates)
        self.routeArrows = RouteArrowHelper.arrows(along: route.pathCoordinates)
        // Seed remaining distance with the full polyline length so the
        // progress bar shows a sensible "0 / total" before the first GPS
        // fix arrives.
        self.remainingMeters = WalkNavigationViewModel.polylineLength(route.pathCoordinates)
        // Seed initial route bearing from the first polyline segment so the
        // user-location arrow points the right way at t=0, even before any
        // GPS update has triggered the monotonic progress search.
        self.currentRouteBearing = route.pathCoordinates.count >= 2
            ? route.pathCoordinates[0].bearing(to: route.pathCoordinates[1])
            : 0
        self.heading = self.currentRouteBearing

        self.wrongWayDetector.onWrongWayDetected = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.routeFlipPhase = .awaitingConfirmation
                self.debugRouteFlipMessage = "Prompt shown"
                self.syncWrongWayDebug()
                self.showWrongWayPrompt = true
                self.triggerHaptic()
            }
        }
    }

    func start() async {
        analytics.track(.walkStarted(
            routeId: route.id,
            plannedMinutes: route.durationMinutes,
            plannedDistanceKm: route.distanceKilometers,
            paceSettingKmh: paceSettingKmh,
            plannedSpeedKmh: plannedSpeedKmh
        ))
        wrongWayDetector.startSession()
        syncWrongWayDebug()
        locationService.setHighFrequencyUpdates(true)
        locationService.startUpdating()
        if motionExplainer.shouldShow(needsAuthorizationPrompt: pedometerService.needsAuthorizationPrompt) {
            // Hold off counting (and the system prompt) until the person has
            // read the explainer. Counting later still covers the whole walk.
            showMotionExplainer = true
        } else {
            pedometerService.startCounting(from: startTime)
        }
        elevationService.startTracking()

        // Seed blue dot from an existing GPS fix immediately
        if let existing = locationService.currentCoordinate {
            userLocation = existing
        }

        tracker.setRoute(activePolyline)
        approachingPOIMonitor.setRoute(activePolyline, pois: route.attractions)
        tracker.start(initialCoordinate: userLocation ?? route.startLocation.clCoordinate,
                      initialHeading: heading)
        subscribeToLocation()
        startElapsedTimer()

        do {
            steps = try await directionsService.computeSteps(for: route)
            refreshStepRouteDistances()
            refreshCurrentStepPresentation(currentLocation: userLocation)
            isLoading = false
            logger.info("Navigation started with \(steps.count) steps")

            // Start Live Activity and its dedicated update timer
            let cafes = showsCafesOnLockScreen ? route.foodSpots.map { $0.location.clCoordinate } : []
            liveActivityManager.startActivity(
                routeName: L10n.RouteName.localized(route.baseName),
                totalDistanceMeters: route.distanceKilometers * 1000,
                totalPOIs: route.pois.count,
                startDate: startTime,
                loopShape: LiveActivityRouteSummary.loopShape(for: activePolyline),
                stops: LiveActivityRouteSummary.stops(
                    sights: route.attractions.map { $0.location.clCoordinate },
                    cafes: cafes,
                    along: activePolyline
                ),
                expectedFinishDate: LiveActivityRouteSummary.expectedFinishDate(
                    now: Date(),
                    remainingMeters: remainingMeters,
                    walkedMeters: 0,
                    elapsedSeconds: 0,
                    plannedMetersPerSecond: plannedMetersPerSecond
                )
            )
            startLiveActivityTimer()
        } catch {
            self.error = .stepsUnavailable
            isLoading = false
            logger.error("Failed to compute steps: \(error)")
        }
    }

    func stop() async {
        tracker.stop()
        locationService.setHighFrequencyUpdates(false)
        locationService.stopUpdating()
        locationCancellable?.cancel()
        headingCancellable?.cancel()
        elapsedTimer?.invalidate()
        elevationService.stopTracking()
        session.finishedAt = Date()
        session.durationSeconds = Date().timeIntervalSince(startTime)
        // Authoritative total from CoreMotion's history — the live count the
        // timer was mirroring can lag or never update on a short walk.
        stepCount = await pedometerService.stopCounting()
        session.stepCount = stepCount
        // Read the barometer *after* stopping it, so the figure covers the
        // whole walk. Stays nil on a device without one.
        session.elevationGainMeters = measuredElevationGain

        // End Live Activity and its dedicated timer
        liveActivityTimer?.invalidate()
        liveActivityTimer = nil
        liveActivityManager.endActivity(finished: isCompletingWalk
            ? LiveActivityManager.FinishedWalk(
                distanceMeters: distanceWalked,
                durationSeconds: session.durationSeconds,
                stepCount: stepCount > 0 ? stepCount : nil
            )
            : nil)
    }

    /// "Count my steps" on the explainer: iOS shows its prompt next.
    func allowStepCounting() {
        guard showMotionExplainer else { return }
        showMotionExplainer = false
        analytics.track(.motionExplainerAnswered(choice: "allow"))
        pedometerService.startCounting(from: startTime)
    }

    /// "Not now", or the explainer was swiped away. Asks again in two weeks.
    func declineStepCounting() {
        guard showMotionExplainer else { return }
        showMotionExplainer = false
        motionExplainer.snooze()
        analytics.track(.motionExplainerAnswered(choice: "not_now"))
    }

    func finish() async {
        isCompletingWalk = true
        await stop()
        analytics.track(.walkCompleted(
            routeId: route.id,
            durationSeconds: session.durationSeconds,
            distanceMeters: session.distanceWalkedMeters,
            // Without Motion & Fitness access the count is always 0, which
            // says nothing about the walk — leave it out rather than send 0.
            stepCount: pedometerService.isAuthorized ? session.stepCount : nil,
            motionAuthorized: pedometerService.isAuthorized,
            plannedMinutes: session.plannedDurationMinutes,
            flipCount: flipCount,
            rerouteCount: rerouteCount,
            speed: speedStats
        ))
        isFinished = true
    }

    /// "End walk": the user leaves without finishing. Nothing goes into
    /// their history, but a signed-in user's walk (with its GPS track) is
    /// uploaded as an unfinished session so a walk that went wrong can be
    /// replayed — before this, abandoned walks left no trace at all.
    func endEarly() async {
        await stop()
        analytics.track(.walkEndedEarly(
            routeId: route.id,
            durationSeconds: session.durationSeconds,
            distanceMeters: session.distanceWalkedMeters,
            rerouteCount: rerouteCount,
            flipCount: flipCount,
            reroutesPaused: didPauseReroutes,
            speed: speedStats
        ))
        // `stop()` stamps finishedAt; an ended walk is not a finished one.
        session.finishedAt = nil
        guard let walkHistoryRepository else { return }
        let snapshot = session
        Task.detached(priority: .utility) {
            await walkHistoryRepository.pushEndedWalkIfSignedIn(snapshot)
        }
    }

    // MARK: - Food Check-in

    func checkInFoodSpot() {
        guard let spot = nearbyFoodSpot else { return }
        session.visitedFoodStops.append(FoodStopVisit(poiId: spot.id, name: spot.name))
        foodCheckInCooldownIds.insert(spot.id)
        showFoodCheckIn = false
        nearbyFoodSpot = nil
        triggerHaptic()
        logger.info("Checked in at \(spot.name)")
    }

    func dismissFoodCheckIn() {
        guard let spot = nearbyFoodSpot else { return }
        foodCheckInCooldownIds.insert(spot.id)
        showFoodCheckIn = false
        nearbyFoodSpot = nil
    }

    // MARK: - Re-routing

    /// The off-route detector confirmed the user is `distanceMeters` off
    /// the active route. Reroutes automatically, unless that has just
    /// happened `rerouteStormCount` times in a row — then rerouting pauses
    /// and the banner takes over.
    func offRouteConfirmed(distanceMeters: Double) {
        guard !isRerouting, !isFlippingRoute, !showWrongWayPrompt else { return }
        analytics.track(.offRouteDetected(
            routeId: route.id,
            distanceMeters: distanceMeters,
            speedKmh: lastSpeedMetersPerSecond.map { $0 * 3.6 }
        ))
        guard !isReroutePaused else { return }

        let windowStart = Date().addingTimeInterval(-rerouteStormWindowSeconds)
        automaticRerouteTimes.removeAll { $0 < windowStart }
        // Pause when the last reroutes came in quick succession, or when the
        // user hasn't followed any of the last few new routes at all.
        if automaticRerouteTimes.count >= rerouteStormCount
            || reroutesSinceFollowing >= rerouteStormCount {
            pauseRerouting()
            return
        }
        rerouteFromCurrentPosition(trigger: .automatic, distanceMeters: distanceMeters)
    }

    /// "Guide me back" on the paused banner: one reroute now, and
    /// automatic rerouting is on again.
    func resumeGuidance() {
        isReroutePaused = false
        automaticRerouteTimes.removeAll()
        reroutesSinceFollowing = 0
        rerouteFromCurrentPosition(bypassCooldown: true, trigger: .manual, distanceMeters: nil)
    }

    private func pauseRerouting() {
        isReroutePaused = true
        didPauseReroutes = true
        triggerHaptic()
        logger.info("Rerouting paused after \(rerouteCount) reroutes — user is going their own way")
        analytics.track(.reroutePaused(
            routeId: route.id,
            reroutes: rerouteCount,
            secondsSinceWalkStart: Date().timeIntervalSince(startTime)
        ))
    }

    /// Back within the off-route threshold of the active route while
    /// paused: guidance resumes quietly.
    private func clearReroutePauseIfBackOnRoute(_ coordinate: CLLocationCoordinate2D) {
        guard isReroutePaused, activePolyline.count >= 2 else { return }
        let distance = RouteGeometry.minimumDistance(from: coordinate, toPolyline: activePolyline)
        if distance <= config.navigation.offRouteThresholdMeters {
            isReroutePaused = false
            automaticRerouteTimes.removeAll()
            reroutesSinceFollowing = 0
            logger.info("Back on route — automatic rerouting resumed")
        }
    }

    /// Counts metres walked along the active route after an automatic
    /// reroute; once the user has clearly followed it, the run of
    /// unfollowed reroutes is over.
    private func trackRouteFollowing(_ coordinate: CLLocationCoordinate2D) {
        guard reroutesSinceFollowing > 0, !isReroutePaused, activePolyline.count >= 2 else {
            lastFollowCoordinate = nil
            return
        }
        let distance = RouteGeometry.minimumDistance(from: coordinate, toPolyline: activePolyline)
        guard distance <= rejoinCorridorMeters else {
            lastFollowCoordinate = nil
            return
        }
        if let last = lastFollowCoordinate {
            let step = last.distance(to: coordinate)
            // Ignore GPS jumps.
            if step < Self.distanceStepMaxMeters { followedMetersSinceReroute += step }
        }
        lastFollowCoordinate = coordinate
        if followedMetersSinceReroute >= rejoinFollowMeters {
            reroutesSinceFollowing = 0
            followedMetersSinceReroute = 0
            lastFollowCoordinate = nil
        }
    }

    /// The route's own speed: distance ÷ duration, i.e. what its "N min" assumes.
    var plannedSpeedKmh: Double? {
        guard route.durationMinutes > 0, route.distanceKilometers > 0 else { return nil }
        return route.distanceKilometers / (Double(route.durationMinutes) / 60)
    }

    /// Speeds for walk_completed / walk_ended_early.
    var speedStats: WalkSpeedStats {
        let duration = session.durationSeconds > 0 ? session.durationSeconds : Date().timeIntervalSince(startTime)
        let average: Double? = (duration >= 60 && session.distanceWalkedMeters > 0)
            ? (session.distanceWalkedMeters / duration) * 3.6 : nil
        let moving: Double? = movingSpeedSamples >= 10
            ? (movingSpeedSum / Double(movingSpeedSamples)) * 3.6 : nil
        return WalkSpeedStats(averageKmh: average, movingKmh: moving,
                              paceSettingKmh: paceSettingKmh, plannedKmh: plannedSpeedKmh)
    }

    private func recordSpeed(_ location: CLLocation) {
        guard location.speed >= 0, location.speedAccuracy < 0 || location.speedAccuracy <= 2.5 else {
            lastSpeedMetersPerSecond = nil
            return
        }
        lastSpeedMetersPerSecond = location.speed
        if location.speed >= Self.movingSpeedThreshold {
            movingSpeedSum += location.speed
            movingSpeedSamples += 1
        }
    }

    enum RerouteTrigger: String {
        case automatic = "auto"
        case manual
    }

    /// Trigger a reroute from the user's current position.
    /// bypassCooldown=true is used for explicit taps ("Guide me back").
    func rerouteFromCurrentPosition(
        bypassCooldown: Bool = false,
        trigger: RerouteTrigger = .automatic,
        distanceMeters: Double? = nil
    ) {
        guard let location = userLocation,
              !isRerouting,
              !isFlippingRoute,
              !showWrongWayPrompt
        else { return }
        if !bypassCooldown, let last = lastRerouteTime,
           Date().timeIntervalSince(last) < rerouteCooldownSeconds {
            logger.info("Reroute skipped — cooldown active")
            return
        }
        wrongWayDetector.resetAccumulator()
        syncWrongWayDebug()
        isRerouting = true
        Task {
            await performReroute(from: location, trigger: trigger, distanceMeters: distanceMeters)
            isRerouting = false
        }
    }

    func confirmWrongWayFlip() {
        showWrongWayPrompt = false

        guard let location = userLocation, !isRerouting, !isFlippingRoute else {
            logger.warning("Route flip skipped — location unavailable or reroute already active")
            recordRouteFlipFailure("Missing location or already busy")
            wrongWayDetector.recordFailedFlip()
            syncWrongWayDebug()
            showRouteFlipFailedToast()
            return
        }

        isFlippingRoute = true
        isRerouting = true
        routeFlipPhase = .preparing
        debugRouteFlipLastAttemptDate = Date()
        debugRouteFlipMessage = "Accepted prompt"
        debugRouteFlipPathPointCount = 0
        debugRouteFlipStepCount = 0
        debugRouteFlipFirstInstruction = ""
        routeToastMessage = L10n.WalkNavigation.routeFlipping
        routeToastStyle = .status
        showRouteUpdatedToast = true
        Task {
            await performConfirmedRouteFlip(from: location)
            isFlippingRoute = false
            isRerouting = false
        }
    }

    func keepOriginalRouteAfterWrongWayPrompt() {
        showWrongWayPrompt = false
        routeFlipPhase = .idle
        debugRouteFlipMessage = "User kept original"
        wrongWayDetector.recordDismissal()
        syncWrongWayDebug()
    }

    // MARK: - Private

    private func subscribeToLocation() {
        locationCancellable = locationService.locationPublisher
            .receive(on: RunLoop.main)
            .sink { [weak self] clLocation in
                self?.handleLocationUpdate(clLocation)
            }

        headingCancellable = locationService.headingPublisher
            .receive(on: RunLoop.main)
            .sink { [weak self] newHeading in
                self?.handleHeadingUpdate(newHeading)
            }

        // Adopt any reading the compass already produced before we subscribed.
        if let existing = locationService.currentHeading {
            handleHeadingUpdate(existing)
        }
    }

    /// Smallest signed angle between two compass bearings, in degrees (-180…180).
    private static func angleDelta(_ a: CLLocationDirection, _ b: CLLocationDirection) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    private func handleHeadingUpdate(_ newHeading: CLLocationDirection) {
        let normalized = (newHeading.truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360)
        // Ignore sub-threshold wobble so the camera isn't re-targeted for
        // every 1° of compass noise. The first real reading always wins.
        if hasCompassHeading, abs(Self.angleDelta(heading, normalized)) < 2 { return }
        hasCompassHeading = true
        heading = normalized
        tracker.ingestHeading(normalized)
    }

    /// One GPS fix from the location service. Internal so tests can drive
    /// a walk without CoreLocation.
    func handleLocationUpdate(_ clLocation: CLLocation) {
        let coordinate = clLocation.coordinate
        let accuracy = clLocation.horizontalAccuracy

        userLocation = coordinate
        currentAccuracy = accuracy
        tracker.ingest(clLocation)
        recordTrackPoint(clLocation)
        // Heading is driven by `handleHeadingUpdate` (compass). Until the
        // compass reports, fall back to the GPS course when the user is
        // actually moving so the map still faces the direction of travel.
        if !hasCompassHeading, clLocation.course >= 0, clLocation.speed > 0.7 {
            heading = clLocation.course
        }

        accumulateDistance(to: coordinate)
        recordSpeed(clLocation)

        // Refresh progress index, remaining distance, and route bearing now
        // that the user has moved.
        updateRouteProgress()
        clearReroutePauseIfBackOnRoute(coordinate)
        trackRouteFollowing(coordinate)
        checkWrongWayIfNeeded(clLocation)

        // Food spot proximity
        checkFoodSpotProximity(coordinate)

        // Attraction proximity banner + street name
        updateApproachingPOI(coordinate)
        updateStreetNameIfNeeded(clLocation)

        updateStepInstructionProgress(from: coordinate)
    }

    /// Adds the distance from the last counted position to `coordinate`
    /// once the user has clearly moved. Internal so tests can feed fixes.
    func accumulateDistance(to coordinate: CLLocationCoordinate2D) {
        guard let anchor = distanceAnchor else {
            distanceAnchor = coordinate
            return
        }
        let delta = anchor.distance(to: coordinate)
        if delta >= Self.distanceStepMaxMeters {
            distanceAnchor = coordinate
        } else if delta > Self.distanceStepMinMeters {
            distanceWalked += delta
            session.distanceWalkedMeters = distanceWalked
            distanceAnchor = coordinate
        }
    }

    /// Fixes less accurate than this (metres) are left out of the recorded
    /// track so a GPS hiccup under a bridge doesn't put a spike in the GPX.
    private static let trackAccuracyLimitMeters: Double = 50

    /// Core Location hands over its last cached fix the instant updates
    /// start, and that fix can be minutes old and kilometres away — from
    /// wherever the phone last had a lock. Keeping it would open the GPX
    /// with a straight line across town, so anything staler than this is
    /// dropped and we wait for a live one.
    private static let maxTrackPointAgeSeconds: TimeInterval = 10

    /// Appends the fix to the session's walked track (used for GPX export /
    /// Strava). Keeps every reasonably accurate fix in chronological order.
    /// Metres climbed during this walk, or nil on a device with no barometer
    /// — a dash is honest there, zero is not.
    var measuredElevationGain: Double? {
        elevationService.isAvailable ? elevationService.elevationGainMeters : nil
    }

    private func recordTrackPoint(_ location: CLLocation) {
        guard location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= Self.trackAccuracyLimitMeters,
              -location.timestamp.timeIntervalSinceNow <= Self.maxTrackPointAgeSeconds
        else { return }
        if let last = session.trackPoints?.last, location.timestamp <= last.timestamp {
            return
        }
        if session.trackPoints == nil { session.trackPoints = [] }
        session.trackPoints?.append(TrackPoint(location: location))
    }

    private func checkWrongWayIfNeeded(_ clLocation: CLLocation) {
        guard !isLoading else {
            markWrongWaySkipped("loading")
            return
        }
        guard error == nil else {
            markWrongWaySkipped("navigation error")
            return
        }
        guard !isRerouting else {
            markWrongWaySkipped("rerouting")
            return
        }
        guard !isFlippingRoute else {
            markWrongWaySkipped("flipping")
            return
        }
        guard activePolyline.count >= 2 else {
            markWrongWaySkipped("no route")
            return
        }
        guard clLocation.horizontalAccuracy > 0 else {
            markWrongWaySkipped("gps unavailable")
            return
        }
        guard clLocation.horizontalAccuracy <= config.navigation.gpsAccuracyThresholdMeters else {
            markWrongWaySkipped("gps \(Int(clLocation.horizontalAccuracy))m")
            return
        }

        // The tracker's reversal state is what turns the puck arrow
        // around; driving the prompt from it keeps the two in agreement.
        wrongWayDetector.observeReversal(tracker.isReversed)
        syncWrongWayDebug()
    }

    private func markWrongWaySkipped(_ reason: String) {
        wrongWayDetector.recordSkipped(reason: reason)
        syncWrongWayDebug()
    }

    private func syncWrongWayDebug() {
        debugWrongWaySnapshot = wrongWayDetector.debugSnapshot
    }

    private func updateStepInstructionProgress(from coordinate: CLLocationCoordinate2D) {
        guard !steps.isEmpty else { return }

        var didAdvance = false
        while shouldAdvanceActiveStep(from: coordinate) {
            stepTracker.advance()
            currentStepIndex = stepTracker.currentStepIndex
            didAdvance = true

            // Auto-skip stray arrival instructions at non-final steps.
            while let stepNow = activeStep(at: 0),
                  currentStepIndex < steps.count - 1,
                  NavigationSemantics.isArrival(stepNow) {
                stepTracker.advance()
                currentStepIndex = stepTracker.currentStepIndex
                didAdvance = true
            }
        }

        refreshCurrentStepPresentation(currentLocation: coordinate)
        if didAdvance {
            triggerHaptic()
        }
    }

    private func shouldAdvanceActiveStep(from coordinate: CLLocationCoordinate2D) -> Bool {
        guard let target = activeStep(at: 0),
              currentStepIndex < steps.count - 1
        else {
            return false
        }

        if stepTracker.shouldAdvance(
            userLocation: coordinate,
            targetCoordinate: target.coordinate,
            totalSteps: steps.count
        ) {
            return true
        }

        return hasPassedActiveStepByRouteProgress(from: coordinate)
    }

    private func hasPassedActiveStepByRouteProgress(from coordinate: CLLocationCoordinate2D) -> Bool {
        guard activePolyline.count >= 2,
              let stepDistanceFromStart = activeStepRouteDistanceFromStart(at: 0),
              let totalDistance = activePolylineCumulativeDistances.last
        else {
            return false
        }

        let progressDistanceFromStart = routeDistanceFromStart(atVertexIndex: lastClosestPolylineIndex)
        let minSearchDistance = max(0, progressDistanceFromStart - 80)
        if let match = Self.nearestRouteProgress(
            to: coordinate,
            in: activePolyline,
            cumulativeDistances: activePolylineCumulativeDistances,
            minimumDistanceFromStart: minSearchDistance
        ) {
            let routeSnapThreshold = max(
                config.navigation.offRouteThresholdMeters,
                config.navigation.gpsAccuracyThresholdMeters * 2
            )
            guard match.distanceToRouteMeters <= routeSnapThreshold else {
                return false
            }
        }

        return Self.hasPassedStepByRouteProgress(
            progressDistanceFromStart: progressDistanceFromStart,
            stepDistanceFromStart: stepDistanceFromStart,
            totalDistance: totalDistance,
            walkDirection: walkDirection,
            toleranceMeters: config.navigation.stepAdvanceThresholdMeters
        )
    }

    private func activeStepRouteDistanceFromStart(at offset: Int) -> Double? {
        guard let idx = activeStepArrayIndex(at: offset),
              idx >= 0,
              idx < stepRouteDistancesFromStart.count
        else {
            return nil
        }
        return stepRouteDistancesFromStart[idx]
    }

    private func routeDistanceFromStart(atVertexIndex index: Int) -> Double {
        guard !activePolylineCumulativeDistances.isEmpty else { return 0 }
        let clampedIndex = min(max(0, index), activePolylineCumulativeDistances.count - 1)
        return activePolylineCumulativeDistances[clampedIndex]
    }

    private func refreshStepRouteDistances() {
        activePolylineCumulativeDistances = Self.cumulativeDistances(for: activePolyline)
        stepRouteDistancesFromStart = Self.routeDistancesForSteps(steps, along: activePolyline)
    }

    private func refreshCurrentStepPresentation(currentLocation: CLLocationCoordinate2D?) {
        guard let stepNow = activeStep(at: 0) else {
            currentInstruction = L10n.WalkNavigation.arrived
            currentStep = nil
            nextInstruction = nil
            distanceToNextStep = 0
            return
        }

        currentInstruction = stepNow.instruction
        currentStep = stepNow
        nextInstruction = activeStep(at: 1)?.instruction
        if let currentLocation {
            distanceToNextStep = currentLocation.distance(to: stepNow.coordinate)
        }
    }

    private func checkFoodSpotProximity(_ coordinate: CLLocationCoordinate2D) {
        guard !showFoodCheckIn else { return }
        let threshold = config.navigation.foodSpotProximityMeters
        for foodSpot in route.foodSpots {
            guard !foodCheckInCooldownIds.contains(foodSpot.id) else { continue }
            if coordinate.distance(to: foodSpot.location.clCoordinate) <= threshold {
                nearbyFoodSpot = foodSpot
                showFoodCheckIn = true
                return
            }
        }
    }

    private func performReroute(
        from location: CLLocationCoordinate2D,
        trigger: RerouteTrigger,
        distanceMeters: Double?
    ) async {
        let closestIdx = closestPolylineIndex(to: location, in: activePolyline)

        // Don't reroute in the last 10% of the route
        let routeProgress = Double(closestIdx) / Double(max(1, activePolyline.count - 1))
        if routeProgress > (1.0 - config.navigation.suppressRerouteLastPercent) {
            logger.info("Last 10% — skipping reroute")
            trackRerouteSkipped("last_part", distanceMeters: distanceMeters)
            return
        }

        guard closestIdx + 1 < activePolyline.count else {
            trackRerouteSkipped("no_path", distanceMeters: distanceMeters)
            return
        }
        let remaining = Array(activePolyline[(closestIdx + 1)...])

        // Try smart re-entry: forward-facing intersection in heading corridor
        let candidate = ReentryPointFinder.findReentryPoint(
            userLocation: location,
            userHeading: heading,
            remainingPolyline: remaining,
            config: config.navigation
        )

        let pathAfterRejoin: [CLLocationCoordinate2D]
        let reentry: String

        if let candidate {
            // Use the candidate's polylineIndex offset from the remaining slice,
            // NOT a closest-point search on the full polyline. On loop routes the
            // full-polyline search can match a geographically-close vertex near
            // the *end* of the loop, skipping most of the walk.
            let reentryIdx = closestIdx + 1 + candidate.polylineIndex
            pathAfterRejoin = Array(activePolyline[reentryIdx...])
            debugReentryCoordinate = candidate.coordinate
            reentry = "smart"
            logger.info("Smart re-entry \(Int(candidate.distanceFromUser))m ahead")
        } else {
            // Fallback: skip 80m ahead on polyline
            var skipIdx = closestIdx + 1
            var skipDist: Double = 0
            while skipIdx < activePolyline.count - 1 && skipDist < 80 {
                skipDist += activePolyline[skipIdx - 1].distance(to: activePolyline[skipIdx])
                skipIdx += 1
            }
            guard skipIdx < activePolyline.count else {
                trackRerouteSkipped("no_path", distanceMeters: distanceMeters)
                return
            }
            pathAfterRejoin = Array(activePolyline[skipIdx...])
            debugReentryCoordinate = nil
            reentry = "fallback"
            logger.info("Fallback: skip-80m reroute")
        }

        do {
            let result = try await directionsService.computeStepsAlongPath([location] + pathAfterRejoin)
            applyRecomputedNavigation(result)
            let now = Date()
            let secondsSinceLast = lastRerouteTime.map { now.timeIntervalSince($0) }
            lastRerouteTime = now
            debugLastRerouteDate = lastRerouteTime
            if trigger == .automatic {
                automaticRerouteTimes.append(now)
                reroutesSinceFollowing += 1
            }
            followedMetersSinceReroute = 0
            lastFollowCoordinate = nil
            triggerHaptic()
            logger.info("Rerouted: \(steps.count) steps")
            rerouteCount += 1
            analytics.track(.rerouteTriggered(
                routeId: route.id,
                number: rerouteCount,
                distanceMeters: distanceMeters,
                secondsSinceLast: secondsSinceLast,
                afterFlip: flipSinceLastReroute,
                reentry: reentry,
                trigger: trigger.rawValue
            ))
            flipSinceLastReroute = false

            // Show green "Route updated" toast. Dismissed from its own task
            // so `isRerouting` (and the "Recalculating…" banner) ends with
            // the reroute, not 3 s later.
            routeToastMessage = L10n.WalkNavigation.routeUpdated
            routeToastStyle = .success
            showRouteUpdatedToast = true
            let dismissDelay = config.navigation.rerouteToastDismissSeconds
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(dismissDelay))
                if self?.routeToastStyle == .success {
                    self?.showRouteUpdatedToast = false
                }
            }
        } catch {
            logger.error("Reroute failed: \(error)")
            trackRerouteSkipped("directions_failed", distanceMeters: distanceMeters)
        }
    }

    /// Off route but no reroute: logged once per off-route episode (the
    /// detector re-confirms every ~10 s while the user stays off route).
    private func trackRerouteSkipped(_ reason: String, distanceMeters: Double?) {
        let now = Date()
        if let last = lastRerouteSkip, last.reason == reason,
           now.timeIntervalSince(last.at) < 120 { return }
        lastRerouteSkip = (reason, now)
        analytics.track(.rerouteSkipped(routeId: route.id, reason: reason, distanceMeters: distanceMeters))
    }

    private func performConfirmedRouteFlip(from location: CLLocationCoordinate2D) async {
        let sourcePolyline = route.pathCoordinates.count >= 2 ? route.pathCoordinates : activePolyline
        routeFlipPhase = .preparing
        debugRouteFlipMessage = "Building reversed path"

        let path = Self.makeRouteFlipPath(from: location, sourcePolyline: sourcePolyline)
        debugRouteFlipPathPointCount = path.count

        guard path.count >= 2 else {
            logger.warning("Route flip skipped — no reversed path remains")
            recordRouteFlipFailure("No reversed path remains")
            wrongWayDetector.recordFailedFlip()
            syncWrongWayDebug()
            showRouteFlipFailedToast()
            return
        }

        routeFlipPhase = .recomputing(pathPoints: path.count)
        debugRouteFlipMessage = "Requesting walking directions"

        do {
            let result = try await directionsService.computeStepsAlongPath(path)
            debugRouteFlipStepCount = result.steps.count
            debugRouteFlipFirstInstruction = result.steps.first?.instruction ?? ""
            routeFlipPhase = .applying(steps: result.steps.count)
            debugRouteFlipMessage = "Applying recomputed route"

            applyRecomputedNavigation(result)
            routeToastMessage = L10n.WalkNavigation.routeFlipped
            routeToastStyle = .success
            showRouteUpdatedToast = true
            routeFlipPhase = .succeeded(steps: result.steps.count)
            debugRouteFlipMessage = "Applied: \(result.steps.count) steps"
            wrongWayDetector.recordFlip()
            syncWrongWayDebug()
            triggerHaptic()
            logger.info("Route flipped with \(steps.count) recomputed steps from \(path.count) reversed path points")
            flipCount += 1
            flipSinceLastReroute = true
            analytics.track(.routeFlipped(routeId: route.id))

            try? await Task.sleep(for: .seconds(config.navigation.rerouteToastDismissSeconds))
            showRouteUpdatedToast = false
        } catch {
            let message = "Directions failed: \(String(describing: error))"
            logger.error("Route flip failed: \(error)")
            recordRouteFlipFailure(message)
            wrongWayDetector.recordFailedFlip()
            syncWrongWayDebug()
            showRouteFlipFailedToast()
        }
    }

    private func applyRecomputedNavigation(_ result: RerouteResult) {
        steps = result.steps
        activePolyline = result.polyline
        tracker.setRoute(result.polyline)
        approachingPOIMonitor.setRoute(result.polyline, pois: route.attractions)
        // Recomputed routes are generated from the user's current location
        // toward the desired remaining path, so they are always read forward.
        walkDirection = .forward
        routeArrows = RouteArrowHelper.arrows(along: activePolyline, direction: walkDirection)
        lastClosestPolylineIndex = 0
        refreshStepRouteDistances()
        updateRouteProgress()
        stepTracker.reset()
        currentStepIndex = 0
        refreshCurrentStepPresentation(currentLocation: userLocation)
    }

    private func recordRouteFlipFailure(_ message: String) {
        routeFlipPhase = .failed(message)
        debugRouteFlipMessage = message
    }

    static func makeRouteFlipPath(
        from location: CLLocationCoordinate2D,
        sourcePolyline: [CLLocationCoordinate2D]
    ) -> [CLLocationCoordinate2D] {
        let reversedPath = Array(sourcePolyline.reversed())
        guard reversedPath.count >= 2 else { return [] }

        let nextIdx = nextPolylineVertexIndex(after: location, in: reversedPath)
        var path = [location]
        path.append(contentsOf: reversedPath[nextIdx...])

        var deduped = removingConsecutiveNearDuplicates(path)
        if deduped.count < 2,
           let fallback = reversedPath.first(where: { location.distance(to: $0) >= 5 }) {
            deduped.append(fallback)
        }
        return deduped
    }

    private func showRouteFlipFailedToast() {
        routeToastMessage = L10n.WalkNavigation.routeFlipFailed
        routeToastStyle = .error
        showRouteUpdatedToast = true

        let dismissDelay = config.navigation.rerouteToastDismissSeconds
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(dismissDelay))
            if self?.routeToastStyle == .error {
                self?.showRouteUpdatedToast = false
            }
        }
    }

    /// Updates `lastClosestPolylineIndex`, `remainingMeters`, and
    /// `currentRouteBearing` based on the user's current position. Call
    /// after every location update *and* after every polyline-changing event
    /// (reroute, reverse) so the progress bar, "X km remaining" label, and
    /// next-step direction arrow always reflect what's actually ahead.
    ///
    /// Uses a *windowed forward search* rather than a global nearest-point
    /// search so loop routes (where start and end coordinates coincide)
    /// don't accidentally jump from the start of the loop to the end.
    /// Points within this distance of the nearest one count as tied for
    /// route progress (metres).
    static let progressTieMeters = 2.0

    private func updateRouteProgress() {
        guard activePolyline.count >= 2 else {
            remainingMeters = 0
            currentRouteBearing = 0
            return
        }

        if let userCoord = userLocation {
            // Search a window around the previous index. Small back-buffer
            // tolerates GPS noise; generous look-ahead captures brisk
            // walking. The window flips orientation in `.reverse` so that
            // "ahead of the user" walks the polyline backward (N → 0).
            let backBuffer = 5
            let lookAhead = 100
            let lowerBound: Int
            let upperBound: Int
            // While the tracker sees the user walking the route backwards,
            // "ahead" is the other way, so the window flips with them —
            // otherwise progress would stick at the back-buffer edge.
            let searchDirection = tracker.isReversed ? walkDirection.toggled : walkDirection
            switch searchDirection {
            case .forward:
                lowerBound = max(0, lastClosestPolylineIndex - backBuffer)
                upperBound = min(activePolyline.count - 1, lastClosestPolylineIndex + lookAhead)
            case .reverse:
                lowerBound = max(0, lastClosestPolylineIndex - lookAhead)
                upperBound = min(activePolyline.count - 1, lastClosestPolylineIndex + backBuffer)
            }

            var bestDist = Double.infinity
            for i in lowerBound ... upperBound {
                bestDist = min(bestDist, userCoord.distance(to: activePolyline[i]))
            }
            // Of the points about as near as the nearest, take the one
            // closest to the last progress index. Where the route uses the
            // same road twice (an out-and-back walk near its turning point)
            // both sides are equally near, and progress must not jump to
            // the way back before the user gets there.
            var bestIdx = lastClosestPolylineIndex
            var bestGap = Int.max
            for i in lowerBound ... upperBound
            where userCoord.distance(to: activePolyline[i]) <= bestDist + Self.progressTieMeters {
                let gap = abs(i - lastClosestPolylineIndex)
                if gap < bestGap { bestGap = gap; bestIdx = i }
            }
            lastClosestPolylineIndex = bestIdx
        }

        let progressIdx = lastClosestPolylineIndex

        // Remaining distance = sum of segment lengths from progress index
        // to whichever end of the polyline is "ahead" in the active
        // direction (end in forward, start in reverse).
        var total: Double = 0
        switch walkDirection {
        case .forward:
            var idx = progressIdx
            while idx + 1 < activePolyline.count {
                total += activePolyline[idx].distance(to: activePolyline[idx + 1])
                idx += 1
            }
        case .reverse:
            var idx = progressIdx
            while idx - 1 >= 0 {
                total += activePolyline[idx].distance(to: activePolyline[idx - 1])
                idx -= 1
            }
        }
        remainingMeters = total

        // Bearing = direction of the segment immediately ahead of the user
        // in the active direction.
        switch walkDirection {
        case .forward:
            let nextIdx = min(progressIdx + 1, activePolyline.count - 1)
            if nextIdx > progressIdx {
                currentRouteBearing = activePolyline[progressIdx].bearing(to: activePolyline[nextIdx])
            }
        case .reverse:
            let nextIdx = max(progressIdx - 1, 0)
            if nextIdx < progressIdx {
                currentRouteBearing = activePolyline[progressIdx].bearing(to: activePolyline[nextIdx])
            }
        }
    }

    private func angleDifference(_ a: Double, _ b: Double) -> Double {
        var diff = a - b
        while diff > 180  { diff -= 360 }
        while diff < -180 { diff += 360 }
        return diff
    }

    private func startElapsedTimer() {
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.elapsedSeconds = Date().timeIntervalSince(self?.startTime ?? Date())
                self?.stepCount = self?.pedometerService.currentStepCount ?? 0
                self?.session.stepCount = self?.stepCount ?? 0
            }
        }
    }

    // MARK: - Live Activity Timer (separate from UI timer)

    /// Starts a dedicated timer for Live Activity updates at ~8-second intervals,
    /// well within Apple's ActivityKit rate limit (~15s). Decoupled from the
    /// 1-second UI timer to avoid flooding ActivityKit with updates.
    private func startLiveActivityTimer() {
        liveActivityTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pushLiveActivityUpdate()
            }
        }
    }

    /// Pushes the current walk state to the Live Activity.
    /// Note: elapsed time is handled on-device via `Text(date, style: .timer)`
    /// and does not need to be sent here.
    private func pushLiveActivityUpdate() {
        let pace: Double = elapsedSeconds > 0 ? distanceWalked / elapsedSeconds : 0
        // Use a *dynamic* total = walked + remaining, so the Live Activity
        // progress bar reaches 100% when the user actually finishes the
        // route — even if a reroute shrank the total relative to the
        // originally-planned `route.distanceKilometers`.
        let totalDistance = distanceWalked + remainingMeters
        let progressFraction = totalDistance > 0 ? min(distanceWalked / totalDistance, 1.0) : progress

        // Find the next upcoming POI based on distance along route
        let nextPOI = findNextUpcomingPOI()

        // Parse turn-by-turn direction from current navigation instruction
        let directionArrow = currentStep.flatMap { NavigationSemantics.arrowGlyph(for: NavigationSemantics.turn(for: $0)) }
        let directionText = currentInstruction == L10n.WalkNavigation.preparingNavigation ? nil : currentInstruction
        let directionDistance: Double? = distanceToNextStep > 0 ? distanceToNextStep : nil

        liveActivityManager.updateActivity(
            distanceWalkedMeters: distanceWalked,
            currentPaceMetersPerSecond: pace,
            nextPOIName: nextPOI?.name,
            nextPOIDistanceMeters: nextPOI?.distance,
            progressFraction: progressFraction,
            nextDirectionArrow: directionArrow,
            nextDirectionText: directionText,
            nextDirectionDistanceMeters: directionDistance,
            nextPOIKind: nextPOI?.kind,
            expectedFinishDate: LiveActivityRouteSummary.expectedFinishDate(
                now: Date(),
                remainingMeters: remainingMeters,
                walkedMeters: distanceWalked,
                elapsedSeconds: elapsedSeconds,
                plannedMetersPerSecond: plannedMetersPerSecond
            )
        )
    }

    /// Finds the nearest sight (and, for Pro, café) the user hasn't passed yet.
    private func findNextUpcomingPOI() -> (name: String, distance: Double, kind: String)? {
        guard let location = userLocation else { return nil }

        let sights = route.attractions.map { ($0, WalkActivityAttributes.Stop.Kind.sight) }
        let cafes = showsCafesOnLockScreen
            ? route.foodSpots.map { ($0, WalkActivityAttributes.Stop.Kind.cafe) }
            : []

        let upcomingPOIs = (sights + cafes)
            .compactMap { poi, kind -> (name: String, distance: Double, kind: String)? in
                let distanceToPOI = location.distance(to: poi.location.clCoordinate)
                // Only show POIs that are still ahead (more than 50m away)
                guard distanceToPOI > 50 else { return nil }
                return (name: poi.name, distance: distanceToPOI, kind: kind.rawValue)
            }
            .sorted { $0.distance < $1.distance }

        return upcomingPOIs.first
    }

    private func triggerHaptic() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    // MARK: - POI Proximity (attractions)

    /// Fixes further than this from the route don't drive the banner —
    /// their along-route position is meaningless.
    private static let approachingPOIMaxOffRouteMeters: Double = 50

    private func updateApproachingPOI(_ coordinate: CLLocationCoordinate2D) {
        let along = userDistanceAlongRoute(coordinate).flatMap {
            $0.offRouteMeters <= Self.approachingPOIMaxOffRouteMeters ? $0.alongMeters : nil
        }
        let reversed = tracker.isReversed != (walkDirection == .reverse)
        let info = approachingPOIMonitor.update(userAlongRouteMeters: along, isReversed: reversed)
        if info != approachingPOI { approachingPOI = info }
    }

    /// The user's arc-length position on `activePolyline`, projected onto
    /// the segments around the monotonic progress index rather than the
    /// whole polyline, so on a loop route the start isn't mistaken for the
    /// end.
    private func userDistanceAlongRoute(_ coordinate: CLLocationCoordinate2D)
        -> (alongMeters: Double, offRouteMeters: Double)? {
        guard activePolyline.count >= 2,
              activePolylineCumulativeDistances.count == activePolyline.count else { return nil }
        let lower = max(0, lastClosestPolylineIndex - 1)
        let upper = min(activePolyline.count - 1, lastClosestPolylineIndex + 1)
        guard upper > lower,
              let projection = SmoothedLocationTracker.project(coordinate, onto: Array(activePolyline[lower...upper]))
        else { return nil }
        return (activePolylineCumulativeDistances[lower] + projection.distanceAlongRouteMeters,
                projection.distanceMeters)
    }

    /// Hides the current "Approaching" banner for the rest of the walk.
    func dismissApproachingPOI() {
        approachingPOIMonitor.dismiss()
        approachingPOI = nil
    }

    // MARK: - Reverse Geocoding

    private func updateStreetNameIfNeeded(_ clLocation: CLLocation) {
        if let last = lastGeocodingLocation {
            let dist = clLocation.distance(from: last)
            let elapsed = Date().timeIntervalSince(lastGeocodingDate)
            guard dist > 50 || elapsed > 10 else { return }
        }
        lastGeocodingLocation = clLocation
        lastGeocodingDate = Date()
        Task { await reverseGeocode(clLocation) }
    }

    private func reverseGeocode(_ location: CLLocation) async {
        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(location)
            if let p = placemarks.first {
                var parts: [String] = []
                if let street = p.thoroughfare { parts.append(street) }
                if let city = p.locality { parts.append(city) }
                currentStreetName = parts.joined(separator: ", ")
            }
        } catch { }
    }
}

// MARK: - Motion & Fitness explainer

/// Decides whether to show the "Count your steps?" explainer before iOS's
/// Motion & Fitness prompt. The system prompt can only be shown once, so the
/// explainer comes first and explains why. "Not now" hides it for a while
/// instead of for good, so the person can still opt in on a later walk.
struct MotionExplainerState {
    static let snoozeInterval: TimeInterval = 14 * 24 * 60 * 60
    private static let snoozedAtKey = "motionExplainer.snoozedAt"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func shouldShow(needsAuthorizationPrompt: Bool, now: Date = Date()) -> Bool {
        guard needsAuthorizationPrompt else { return false }
        guard let snoozedAt = defaults.object(forKey: Self.snoozedAtKey) as? Date else { return true }
        return now.timeIntervalSince(snoozedAt) >= Self.snoozeInterval
    }

    func snooze(now: Date = Date()) {
        defaults.set(now, forKey: Self.snoozedAtKey)
    }
}
