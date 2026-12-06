#if DEBUG && targetEnvironment(simulator)
import Foundation
import SynapseCore

/// Exercise the real Council and Workspace rendering without credentials or network traffic.
struct CouncilUIFixture: ModelClient {
    enum Scenario: String { case success, unavailable, stopped }
    let scenario: Scenario

    static var fromLaunchArguments: Self? {
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "-synapse-council-ui-fixture"),
              args.indices.contains(flag + 1),
              let scenario = Scenario(rawValue: args[flag + 1]) else { return nil }
        return Self(scenario: scenario)
    }

    static let agents = [
        Agent(preset: "openai", name: "Fixture OpenAI", endpoint: "https://lead.invalid/v1",
              wire: .openAI, model: "fixture-lead", role: "Lead"),
        Agent(preset: "anthropic", name: "Fixture Anthropic", endpoint: "https://specialist.invalid/v1",
              wire: .anthropic, model: "fixture-specialist", role: "Reviewer")
    ]

    private struct Briefing: Decodable {
        struct Report: Decodable {
            let slot: String?
            let phase: String
            let text: String?
        }
        let assignedSlot: String?
        let peerReports: [Report]

        func has(_ slot: String, phase: String, text: String?) -> Bool {
            peerReports.contains { $0.slot == slot && $0.phase == phase && $0.text == text }
        }
    }

    func complete(_ agent: Agent, messages: [Message], maxTokens: Int) async throws -> String {
        guard let payload = messages.last(where: { $0.role == "user" })?.content else {
            throw CoreError("Fixture expected a Council briefing.")
        }
        let brief = try JSONDecoder().decode(Briefing.self, from: Data(payload.utf8))
        switch (agent.wire, agent.model, brief.assignedSlot) {
        case (.openAI, "fixture-lead", "lead") where brief.peerReports.isEmpty:
            return "Fixture lead draft A7"
        case (.anthropic, "fixture-specialist", "specialist-1")
            where brief.has("lead", phase: "Draft", text: "Fixture lead draft A7"):
            switch scenario {
            case .success: return "Fixture specialist review B8"
            case .unavailable: throw CoreError("Fixture specialist intentionally unavailable.")
            case .stopped:
                // A cancellation-aware suspend, with no external dependency to finish first.
                try await Task.sleep(for: .seconds(90))
                throw CoreError("Fixture expected the test to stop this review.")
            }
        case (.openAI, "fixture-lead", "lead")
            where brief.has("lead", phase: "Draft", text: "Fixture lead draft A7"):
            switch scenario {
            case .success where brief.has("specialist-1", phase: "Peer review 1", text: "Fixture specialist review B8"):
                return "Fixture synthesis AB9"
            case .unavailable where brief.has("specialist-1", phase: "Peer review 1", text: nil):
                return "Fixture lead-only answer A9"
            default: throw CoreError("Fixture rejected missing or unexpected review evidence.")
            }
        default:
            throw CoreError("Fixture rejected unexpected provider, slot, or draft evidence.")
        }
    }
}
#endif
