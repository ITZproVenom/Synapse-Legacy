import Foundation

/// Local lifetime and single-use guard for the pasted-code PKCE flow.
public struct OpenRouterCodeAttempt: Sendable {
    public enum ClaimError: Error, Equatable {
        case invalidCode, expired, alreadySubmitted
    }

    private let started: ContinuousClock.Instant
    private var submitted = false

    public init(started: ContinuousClock.Instant = ContinuousClock().now) {
        self.started = started
    }

    public mutating func claim(
        _ entered: String,
        now: ContinuousClock.Instant = ContinuousClock().now
    ) throws -> String {
        guard !submitted else { throw ClaimError.alreadySubmitted }
        guard started.duration(to: now) < .seconds(600) else { throw ClaimError.expired }
        let code = entered.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, code.utf8.count <= 4096,
              code.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil
        else { throw ClaimError.invalidCode }
        submitted = true
        return code
    }
}

