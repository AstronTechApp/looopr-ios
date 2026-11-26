import Foundation

protocol PedometerProviding: AnyObject, Sendable {
    /// Latest live count since `startCounting()`. May lag the real figure by
    /// several seconds — CoreMotion batches pedometer updates.
    var currentStepCount: Int { get }
    var isAvailable: Bool { get }
    /// True when Motion & Fitness access is denied or restricted, so a zero
    /// count means "no permission", not "no steps".
    var isAuthorizationDenied: Bool { get }
    /// True only when Motion & Fitness access is granted. A step count is
    /// meaningful only then.
    var isAuthorized: Bool { get }
    /// True while iOS has not asked for Motion & Fitness access yet, so the
    /// next `startCounting` call would show the system prompt.
    var needsAuthorizationPrompt: Bool { get }
    /// Starts counting steps from `startDate`, which may lie in the past:
    /// CoreMotion keeps a step history, so a count started a minute into the
    /// walk (after the explainer) still covers the whole walk. Shows the
    /// system Motion & Fitness prompt when access is not determined yet.
    func startCounting(from startDate: Date)
    /// Stops live updates and returns the authoritative step total for the
    /// walk, queried from CoreMotion's history rather than read from the
    /// last live update (which can be stale or never arrive on short walks).
    @discardableResult
    func stopCounting() async -> Int
}
