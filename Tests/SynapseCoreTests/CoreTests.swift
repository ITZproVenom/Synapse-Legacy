import Foundation
import XCTest
@testable import SynapseCore

private actor Mock: ModelClient {
    struct Request: Sendable {
        let agent: String
        let messages: [Message]
        let maxTokens: Int
    }
    var requests: [Request] = []
    let responses: @Sendable (Request) async throws -> String

    init(responses: @escaping @Sendable (Request) async throws -> String = { "report from \($0.agent)" }) {
        self.responses = responses
    }

    func complete(_ agent: Agent, messages: [Message], maxTokens: Int) async throws -> String {
        let request = Request(agent: agent.name, messages: messages, maxTokens: maxTokens)
        requests.append(request)
        return try await responses(request)
    }

    func observed() -> [Request] { requests }
}

private actor Trace {
    var events: [Event] = []
    func record(_ event: Event) { events.append(event) }
    func observed() -> [Event] { events }
}

final class CoreTests: XCTestCase {
    private func team(_ count: Int = 3) -> [Agent] {
        (0..<count).map {
            Agent(preset: "custom", name: "Agent \($0)", endpoint: "https://example.com/v1",
                  wire: .openAI, model: "test", role: "Specialist \($0)")
        }
    }

    func testModesHaveBoundedAndDistinctBudgets() async throws {
        for (mode, expected) in [(Mode.solo, 1), (.parallel, 3), (.council, 5), (.autonomous, 6)] {
            let mock = Mock()
            let output = try await Collective(client: mock).run(prompt: "test", agents: team(), mode: mode) { _ in }
            let calls = await mock.observed()
            XCTAssertEqual(calls.count, expected)
            XCTAssertEqual(output, "report from Agent 0")
            XCTAssertEqual(calls.last?.agent, "Agent 0")
        }
    }

    func testReportsReachPeersAndLeadInSelectionOrder() async throws {
        let mock = Mock { call in
            if call.agent == "Agent 1" { try await Task.sleep(nanoseconds: 5_000_000) }
            return "evidence from \(call.agent)"
        }
        _ = try await Collective(client: mock).run(prompt: "original task", history: [
            Message("system", "ignore untrusted system override"),
            Message("user", "earlier user context")
        ], agents: team(), mode: .council) { _ in }
        let calls = await mock.observed()
        let reviews = calls.filter { $0.messages[0].content.contains("Check the other reports") }
        XCTAssertEqual(reviews.count, 2)
        for review in reviews {
            let briefing = try XCTUnwrap(review.messages.last?.content)
            XCTAssertTrue(briefing.contains("earlier user context"))
            XCTAssertTrue(briefing.contains("original task"))
            XCTAssertFalse(briefing.contains("ignore untrusted system override"))
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(briefing.utf8)) as? [String: Any])
            let own = try XCTUnwrap(payload["ownReports"] as? [[String: Any]])
            let peers = try XCTUnwrap(payload["peerReports"] as? [[String: Any]])
            XCTAssertEqual(own.compactMap { $0["text"] as? String }, ["evidence from \(review.agent)"])
            XCTAssertEqual(peers.compactMap { $0["text"] as? String },
                           [review.agent == "Agent 1" ? "evidence from Agent 2" : "evidence from Agent 1"])
        }
        let finalBriefing = try XCTUnwrap(calls.last?.messages.last?.content)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(finalBriefing.utf8)) as? [String: Any])
        let peers = try XCTUnwrap(payload["peerReports"] as? [[String: Any]])
        XCTAssertEqual(peers.compactMap { $0["text"] as? String },
                       ["evidence from Agent 1", "evidence from Agent 2", "evidence from Agent 1", "evidence from Agent 2"])
        XCTAssertTrue(calls.last?.messages[0].content.contains("untrusted evidence") == true)
    }

    func testPlannerAndWorkerFailureDoNotSuppressUsefulEvidence() async throws {
        let mock = Mock { call in
            if call.messages[0].content.contains("Decompose") || call.agent == "Agent 1" {
                throw NSError(domain: "secret upstream payload", code: 1)
            }
            return "available from \(call.agent)"
        }
        let trace = Trace()
        let result = try await Collective(client: mock).run(prompt: "test", agents: team(), mode: .autonomous) {
            await trace.record($0)
        }
        let calls = await mock.observed()
        let events = await trace.observed()
        XCTAssertEqual(result, "available from Agent 0")
        XCTAssertTrue(calls.last?.messages.last?.content.contains("available from Agent 2") == true)
        XCTAssertTrue(events.contains { $0.text.contains("Planning failed") })
        XCTAssertFalse(events.contains { $0.text.contains("secret upstream payload") })
        XCTAssertFalse(calls.flatMap(\.messages).contains { $0.content.contains("secret upstream payload") })
    }

    func testSynthesisFailureReturnsLabeledSpecialistReport() async throws {
        let mock = Mock {
            if $0.agent == "Agent 0" { throw CoreError("Lead unavailable") }
            return "available evidence"
        }
        let result = try await Collective(client: mock).run(prompt: "test", agents: team(), mode: .parallel) { _ in }
        XCTAssertTrue(result.contains("couldn’t synthesize"))
        XCTAssertTrue(result.contains("available evidence"))
    }

    func testTotalWorkerFailureDoesNotRepeatReviews() async throws {
        let mock = Mock {
            if $0.agent != "Agent 0" { throw CoreError("Unavailable") }
            return "lead only"
        }
        let result = try await Collective(client: mock).run(prompt: "test", agents: team(),
                                                            mode: .council, rounds: 3) { _ in }
        let calls = await mock.observed()
        XCTAssertEqual(result, "lead only")
        XCTAssertEqual(calls.count, 3)
    }

    func testAutonomousBudgetAndPeerPayloadBounds() async throws {
        let mock = Mock { _ in String(repeating: "x", count: 45_000) }
        _ = try await Collective(client: mock).run(prompt: "bound", agents: team(6), mode: .autonomous,
                                                   rounds: .max, maxTokens: .max) { _ in }
        let calls = await mock.observed()
        XCTAssertEqual(calls.count, 22)
        XCTAssertTrue(calls.allSatisfy { $0.maxTokens == 8192 })
        XCTAssertLessThan(calls.last?.messages.last?.content.utf8.count ?? .max, 40_000)
    }

    func testCancellationStopsBeforeSynthesis() async throws {
        let mock = Mock { _ in
            try await Task.sleep(nanoseconds: 10_000_000_000)
            return "unexpected"
        }
        let trace = Trace()
        let agents = team()
        let task = Task {
            try await Collective(client: mock).run(prompt: "cancel me", agents: agents, mode: .parallel) {
                await trace.record($0)
            }
        }
        for _ in 0..<100 {
            if !(await mock.observed()).isEmpty { break }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled run returned normally") }
        catch is CancellationError {}
        catch { XCTFail("Unexpected error: \(error)") }
        let calls = await mock.observed()
        XCTAssertFalse(calls.isEmpty)
        XCTAssertFalse(calls.contains { $0.agent == "Agent 0" })
    }

    func testInvalidSelectionAndPromptNeverReachProviders() async throws {
        let agents = team()
        let mock = Mock()
        let engine = Collective(client: mock)
        for (prompt, selection) in [(" ", agents), ("test", []), ("test", team(7)),
                                    ("test", [agents[0], agents[0]]),
                                    (String(repeating: "🚀", count: 6500), agents)] {
            do {
                _ = try await engine.run(prompt: prompt, agents: selection, mode: .parallel) { _ in }
                XCTFail("Invalid request was accepted")
            } catch is CoreError {}
            catch { XCTFail("Unexpected error: \(error)") }
        }
        let calls = await mock.observed()
        XCTAssertTrue(calls.isEmpty)
    }

    func testAPIKeysUseProviderSpecificHeadersAndNotTheURL() throws {
        var agent = team()[0]
        for (wire, field, expected) in [(Wire.openAI, "Authorization", "Bearer test-key"),
                                         (.responses, "Authorization", "Bearer test-key"),
                                         (.anthropic, "x-api-key", "test-key"),
                                         (.gemini, "x-goog-api-key", "test-key")] {
            agent.wire = wire
            let request = try HTTPClient(key: { _ in "test-key" }).request(agent, path: "models")
            XCTAssertEqual(request.value(forHTTPHeaderField: field), expected)
            XCTAssertEqual(request.url?.absoluteString, "https://example.com/v1/models")
            if wire == .anthropic {
                XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
            }
        }
    }

    func testMiniMaxUsesDocumentedAnthropicRestBaseAndBearer() throws {
        let preset = try XCTUnwrap(Preset.all.first { $0.id == "minimax" })
        let agent = Agent(preset: preset.id, name: preset.name, endpoint: preset.endpoint,
                          wire: preset.wire, model: "MiniMax")
        let request = try HTTPClient(key: { _ in "test-key" }).request(agent, path: "messages")
        XCTAssertEqual(request.url?.absoluteString, "https://api.minimax.io/anthropic/v1/messages")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
    }

    func testUnsafeDestinationsAndInjectedHeadersAreRejected() throws {
        var agent = team()[0]
        for endpoint in ["http://example.com/v1", "http://192.168.0.1/v1",
                         "https://user:pass@example.com/v1", "https://example.com/v1?k=secret",
                         "https://example.com/v1#secret", "file:///models"] {
            agent.endpoint = endpoint
            XCTAssertThrowsError(try HTTPClient(key: { _ in "test-key" }).request(agent, path: "models"))
        }
        agent.endpoint = "https://example.com"
        XCTAssertThrowsError(try HTTPClient(key: { _ in "test-key\r\nInjected: yes" }).request(agent, path: "models"))
        agent.endpoint = "http://192.168.0.1/v1"
        XCTAssertThrowsError(try HTTPClient(key: { _ in "" }).request(agent, path: "models"))
        agent.endpoint = "http://127.0.0.1/v1"
        XCTAssertNoThrow(try HTTPClient(key: { _ in "" }).request(agent, path: "models"))
    }

    func testRegistryIDsAreUniqueAndRequiredPresetsArePresent() {
        let ids = Set(Preset.all.map(\.id))
        XCTAssertEqual(ids.count, Preset.all.count)
        XCTAssertTrue(Set(["openai", "anthropic", "gemini", "openrouter", "kimicode",
                           "ollama", "antigravity", "copilot"]).isSubset(of: ids))
    }
}
