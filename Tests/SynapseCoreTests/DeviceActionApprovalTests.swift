import Foundation
import XCTest
@testable import SynapseCore

final class DeviceActionApprovalTests: XCTestCase {
    private let device = UUID()
    private let revision = UUID()

    private var restart: DeviceActionRequest {
        DeviceActionRequest(deviceID: device, enrollmentRevision: revision, operation: .restart)
    }

    func testPermitCanOnlyBeUsedOnceEvenByConcurrentCallers() async {
        let gate = DeviceActionApprovalGate()
        let request = restart
        let grant = await gate.recordUserApproval(for: request)
        let accepted = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    do {
                        try await gate.consume(grant, for: request)
                        return true
                    } catch {
                        return false
                    }
                }
            }
            var count = 0
            for await value in group { if value { count += 1 } }
            return count
        }
        XCTAssertEqual(accepted, 1)
    }

    func testWrongDeviceRevisionOrOperationBurnsGrant() async {
        let gate = DeviceActionApprovalGate()
        let changes = [
            DeviceActionRequest(deviceID: UUID(), enrollmentRevision: revision, operation: .restart),
            DeviceActionRequest(deviceID: device, enrollmentRevision: UUID(), operation: .restart),
            DeviceActionRequest(deviceID: device, enrollmentRevision: revision, operation: .readStatus),
        ]
        for changed in changes {
            let grant = await gate.recordUserApproval(for: restart)
            await assertDenied(gate, grant, request: changed, expected: .mismatchedRequest)
            await assertDenied(gate, grant, request: restart, expected: .missing)
        }
    }

    func testReplacingRevokingAndExpiringAnApproval() async {
        let gate = DeviceActionApprovalGate()
        let original = await gate.recordUserApproval(for: restart)
        let replacement = await gate.recordUserApproval(for: restart)
        await assertDenied(gate, original, request: restart, expected: .missing)
        await gate.revoke()
        await assertDenied(gate, replacement, request: restart, expected: .missing)

        let immediateExpiry = DeviceActionApprovalGate(lifetime: .zero)
        let expired = await immediateExpiry.recordUserApproval(for: restart)
        await assertDenied(immediateExpiry, expired, request: restart, expected: .expired)
    }

    private func assertDenied(_ gate: DeviceActionApprovalGate, _ grant: DeviceActionApprovalGate.Grant,
                              request: DeviceActionRequest, expected: DeviceActionApprovalError,
                              file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await gate.consume(grant, for: request)
            XCTFail("Unapproved action must be denied", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? DeviceActionApprovalError, expected, file: file, line: line)
        }
    }
}
