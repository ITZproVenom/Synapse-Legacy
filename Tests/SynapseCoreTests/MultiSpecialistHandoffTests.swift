import Foundation
import XCTest
@testable import SynapseCore

final class MultiSpecialistHandoffTests: XCTestCase {
    private struct Seat: Decodable, Sendable {
        let slot: String
        let name: String
    }

    private struct Report: Decodable, Sendable {
        let slot: String
        let agent: String
        let phase: String
        let text: String?
    }

    private struct Briefing: Decodable, Sendable {
        let assignedSlot: String
        let specialists: [Seat]
        let plan: String?
        let ownReports: [Report]?
        let peerReports: [Report]
    }

    private actor Timeline {
        private(set) var events: [Event] = []

        func record(_ event: Event) { events.append(event) }
    }

    private actor Fixture: ModelClient {
        let delayFirst: Bool
        let failSecond: Bool
        let failLead: Bool
        var calls: [(model: String, briefing: Briefing)] = []
        var released = false
        var firstResearch: CheckedContinuation<Void, Never>?

        init(delayFirst: Bool = false, failSecond: Bool = false, failLead: Bool = false) {
            self.delayFirst = delayFirst
            self.failSecond = failSecond
            self.failLead = failLead
        }

        func releaseFirst() {
            released = true
            firstResearch?.resume()
            firstResearch = nil
        }

        func complete(_ agent: Agent, messages: [Message], maxTokens: Int) async throws -> String {
            let user = try XCTUnwrap(messages.last)
            let briefing = try JSONDecoder().decode(Briefing.self, from: Data(user.content.utf8))
            calls.append((agent.model, briefing))
            if agent.model == "model-0" {
                if failLead { throw CoreError("fixture-private-provider-error") }
                if briefing.peerReports.isEmpty { return "specialist-1: test design; specialist-2: verify results" }
                return "synthesized evidence"
            }
            let research = briefing.peerReports.isEmpty && briefing.ownReports == nil
            if research && agent.model == "model-1" && delayFirst && !released {
                await withCheckedContinuation { firstResearch = $0 }
            }
            if agent.model == "model-2" && failSecond {
                throw CoreError("fixture-private-provider-error")
            }
            return "\(research ? "research" : "review") from \(agent.model)"
        }
    }

    private static func seats() -> [Agent] {
        (0..<3).map {
            Agent(preset: "custom", name: "Same name", endpoint: "https://example.invalid/v1",
                  wire: .openAI, model: "model-\($0)", role: "Same role")
        }
    }

    func testCouncilDisambiguatesDuplicateNamesAndSeparatesOwnWork() async throws {
        let secondCompleted = expectation(description: "Second specialist emitted before first is released")
        let fixture = Fixture(delayFirst: true)
        let timeline = Timeline()
        let run = Task {
            try await Collective(client: fixture).run(prompt: "Review the design.", agents: Self.seats(), mode: .council) {
                await timeline.record($0)
                if $0.phase == "Research" && $0.text == "research from model-2" {
                    secondCompleted.fulfill()
                }
            }
        }
        await fulfillment(of: [secondCompleted], timeout: 3)
        await fixture.releaseFirst()
        let answer = try await run.value
        XCTAssertEqual(answer, "synthesized evidence")
        let events = await timeline.events
        for phase in ["Research", "Peer review 1"] {
            for i in 1...2 {
                let seat = "Specialist \(i) · Same name"
                let result = "\(phase == "Research" ? "research" : "review") from model-\(i)"
                XCTAssertEqual(events.filter { $0.agent == seat && $0.phase == phase }.map(\.text),
                               ["Working…", result])
            }
        }
        XCTAssertEqual(events.filter { $0.agent == "Lead · Same name" && $0.phase == "Synthesis" }.map(\.text),
                       ["Working…", "synthesized evidence"])

        let calls = await fixture.calls
        XCTAssertEqual(calls.count, 5)
        for call in calls {
            XCTAssertEqual(call.briefing.specialists.map(\.slot), ["specialist-1", "specialist-2"])
            XCTAssertEqual(call.briefing.specialists.map(\.name), ["Same name", "Same name"])
        }
        for i in 1...2 {
            let research = try XCTUnwrap(calls.first { $0.model == "model-\(i)" && $0.briefing.peerReports.isEmpty })
            XCTAssertEqual(research.briefing.assignedSlot, "specialist-\(i)")
            XCTAssertNil(research.briefing.ownReports)
            let review = try XCTUnwrap(calls.first { $0.model == "model-\(i)" && $0.briefing.ownReports != nil })
            let other = 3 - i
            XCTAssertEqual(review.briefing.assignedSlot, "specialist-\(i)")
            XCTAssertEqual(review.briefing.ownReports?.map(\.slot), ["specialist-\(i)"])
            XCTAssertEqual(review.briefing.ownReports?.map(\.text), ["research from model-\(i)"])
            XCTAssertEqual(review.briefing.peerReports.map(\.slot), ["specialist-\(other)"])
            XCTAssertEqual(review.briefing.peerReports.map(\.text), ["research from model-\(other)"])
        }
        let final = try XCTUnwrap(calls.last?.briefing)
        XCTAssertEqual(final.assignedSlot, "lead")
        XCTAssertNil(final.ownReports)
        XCTAssertEqual(final.peerReports.map(\.slot), ["specialist-1", "specialist-2", "specialist-1", "specialist-2"])
        XCTAssertEqual(final.peerReports.map(\.text), ["research from model-1", "research from model-2",
                                                       "review from model-1", "review from model-2"])
    }

    func testPlannerAssignsStableSeatsAndNeverSendsSelfAsPeer() async throws {
        let fixture = Fixture()
        let timeline = Timeline()
        let answer = try await Collective(client: fixture).run(
            prompt: "Review the design.", agents: Self.seats(), mode: .autonomous
        ) { await timeline.record($0) }
        XCTAssertEqual(answer, "synthesized evidence")

        let calls = await fixture.calls
        XCTAssertEqual(calls.count, 6)
        XCTAssertEqual(calls.first?.briefing.assignedSlot, "lead")
        XCTAssertNil(calls.first?.briefing.plan)
        let expectedPlan = "specialist-1: test design; specialist-2: verify results"
        for i in 1...2 {
            let seat = "specialist-\(i)"
            let other = "specialist-\(3 - i)"
            let model = "model-\(i)"
            let research = try XCTUnwrap(calls.first {
                $0.model == model && $0.briefing.ownReports == nil
            })
            XCTAssertEqual(research.briefing.assignedSlot, seat)
            XCTAssertEqual(research.briefing.specialists.map(\.slot), ["specialist-1", "specialist-2"])
            XCTAssertEqual(research.briefing.plan, expectedPlan)
            let review = try XCTUnwrap(calls.first {
                $0.model == model && $0.briefing.ownReports != nil
            })
            XCTAssertEqual(review.briefing.assignedSlot, seat)
            XCTAssertEqual(review.briefing.ownReports?.map(\.slot), [seat])
            XCTAssertEqual(review.briefing.peerReports.map(\.slot), [other])
            XCTAssertEqual(review.briefing.plan, expectedPlan)
        }
        let final = try XCTUnwrap(calls.last?.briefing)
        XCTAssertEqual(final.assignedSlot, "lead")
        XCTAssertEqual(final.plan, expectedPlan)
        XCTAssertEqual(final.peerReports.map(\.slot), ["specialist-1", "specialist-2", "specialist-1", "specialist-2"])
        let events = await timeline.events
        XCTAssertTrue(events.contains { $0.agent == "Lead · Same name" && $0.phase == "Plan" })
        XCTAssertTrue(events.contains { $0.agent == "Specialist 2 · Same name" && $0.phase == "Peer review 1" })
    }

    func testMissingSpecialistKeepsItsSlotWithoutLeakingProviderError() async throws {
        let fixture = Fixture(failSecond: true)
        let timeline = Timeline()
        _ = try await Collective(client: fixture).run(prompt: "Review the design.", agents: Self.seats(), mode: .council) {
            await timeline.record($0)
        }
        let events = await timeline.events
        XCTAssertEqual(events.filter { $0.phase == "Error" }.map(\.agent),
                       ["Specialist 2 · Same name", "Specialist 2 · Same name"])
        XCTAssertFalse(events.contains { $0.text.contains("fixture-private-provider-error") })
        let calls = await fixture.calls
        XCTAssertEqual(calls.count, 5)
        let firstReview = try XCTUnwrap(calls.first { $0.model == "model-1" && $0.briefing.ownReports != nil })
        let missingPeer = try XCTUnwrap(firstReview.briefing.peerReports.first)
        XCTAssertEqual(missingPeer.slot, "specialist-2")
        XCTAssertEqual(missingPeer.phase, "Research")
        XCTAssertNil(missingPeer.text)

        let final = try XCTUnwrap(calls.last?.briefing)
        let unavailable = final.peerReports.filter { $0.slot == "specialist-2" }
        XCTAssertEqual(unavailable.map(\.agent), ["Same name", "Same name"])
        XCTAssertEqual(unavailable.map(\.phase), ["Research", "Peer review 1"])
        XCTAssertTrue(unavailable.allSatisfy { $0.text == nil })
        XCTAssertFalse(final.peerReports.compactMap(\.text).contains { $0.contains("fixture-private-provider-error") })
    }

    func testLeadFailureIdentifiesFallbackSpecialistSeat() async throws {
        let fixture = Fixture(failLead: true)
        let timeline = Timeline()
        let result = try await Collective(client: fixture).run(prompt: "Review the design.", agents: Self.seats(), mode: .council) {
            await timeline.record($0)
        }
        XCTAssertTrue(result.contains("from Specialist 1 · Same name:\n\nreview from model-1"))
        XCTAssertFalse(result.contains("fixture-private-provider-error"))
        let events = await timeline.events
        XCTAssertEqual(events.filter { $0.phase == "Synthesis" }.map(\.agent),
                       ["Lead · Same name", "Lead · Same name"])
    }
}
