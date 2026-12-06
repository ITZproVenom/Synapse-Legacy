import Foundation

/// Identifies one enrolled device, one enrollment revision, and one named operation.
/// No address, shell command, URL, or provider credentials can travel in this value.
public struct DeviceActionRequest: Equatable, Sendable {
    public enum Operation: Equatable, Sendable {
        case readStatus
        case restart
    }

    public let deviceID: UUID
    public let enrollmentRevision: UUID
    public let operation: Operation

    public init(deviceID: UUID, enrollmentRevision: UUID, operation: Operation) {
        self.deviceID = deviceID
        self.enrollmentRevision = enrollmentRevision
        self.operation = operation
    }
}

public enum DeviceActionApprovalError: Error, Equatable, Sendable {
    case missing
    case mismatchedRequest
    case expired
}

/// In-memory approval gate, with no networking or execution. Only the app's
/// confirmation handler should issue a grant. Neither the gate nor its grant
/// may be exposed as a model tool, encoded into a prompt, or persisted.
public actor DeviceActionApprovalGate {
    public struct Grant: Sendable {
        fileprivate let id: UUID
    }

    private struct Pending {
        let id: UUID
        let request: DeviceActionRequest
        let expires: ContinuousClock.Instant
    }

    private let clock = ContinuousClock()
    private let lifetime: Duration
    private var pending: Pending?

    public init() {
        self.lifetime = .seconds(60)
    }

    init(lifetime: Duration) {
        self.lifetime = lifetime
    }

    /// Replaces any outstanding approval. Render the exact action and enrolled
    /// destination to the human before calling this method from trusted UI.
    public func recordUserApproval(for request: DeviceActionRequest) -> Grant {
        let id = UUID()
        pending = Pending(id: id, request: request, expires: clock.now.advanced(by: lifetime))
        return Grant(id: id)
    }

    public func revoke() {
        pending = nil
    }

    /// Check against the device's *current* enrollment revision at dispatch.
    /// A matching grant is burned on the first attempt, even if it fails.
    public func consume(_ grant: Grant, for request: DeviceActionRequest) throws {
        guard let approval = pending, approval.id == grant.id else {
            throw DeviceActionApprovalError.missing
        }
        pending = nil
        guard clock.now < approval.expires else { throw DeviceActionApprovalError.expired }
        guard approval.request == request else { throw DeviceActionApprovalError.mismatchedRequest }
    }
}
