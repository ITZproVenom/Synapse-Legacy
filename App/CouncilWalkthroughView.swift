import SwiftUI
import UIKit

/// A scripted explanation of Council, separate from the live workspace and providers.
struct CouncilWalkthroughView: View {
    @State private var stage: Stage = .draft

    private enum Stage: Int, CaseIterable {
        case draft, critique, synthesis

        var title: String {
            switch self {
            case .draft: return "Draft"
            case .critique: return "Critique"
            case .synthesis: return "Synthesis"
            }
        }

        var symbol: String {
            switch self {
            case .draft: return "pencil.and.list.clipboard"
            case .critique: return "text.bubble"
            case .synthesis: return "checkmark.seal"
            }
        }

        var explanation: String {
            switch self {
            case .draft: return "The lead writes a first draft for the specialist to review."
            case .critique: return "The specialist reads the draft and points out what's missing."
            case .synthesis: return "The lead combines the strongest ideas into one answer."
            }
        }

        var excerpts: [(String, String)] {
            switch self {
            case .draft:
                return [
                    ("Lead model", "Walk to breakfast, then spend the morning outdoors.")
                ]
            case .critique:
                return [
                    ("Specialist", "Plan for rain: check when the free museum opens, and leave enough money for a bus ride home.")
                ]
            case .synthesis:
                return [
                    ("Lead model", "Walk to breakfast and visit the park if it’s dry. If it rains, call ahead to check the free museum’s hours. Set aside money for lunch and a return bus fare.")
                ]
            }
        }

        var next: Self? { Self(rawValue: rawValue + 1) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Offline demo", systemImage: "airplane")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("How Council works")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Follow a scripted example. No models are called and nothing is saved to your workspace.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("EXAMPLE TASK")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Plan a low-cost Sunday in town.")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(.background, in: RoundedRectangle(cornerRadius: 18))

                VStack(alignment: .leading, spacing: 12) {
                    Text("Step \(stage.rawValue + 1) of \(Stage.allCases.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ProgressView(value: Double(stage.rawValue + 1), total: Double(Stage.allCases.count))
                        .accessibilityHidden(true)
                    Label(stage.title, systemImage: stage.symbol)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(stage.explanation)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ForEach(stage.excerpts.indices, id: \.self) { index in
                        let excerpt = stage.excerpts[index]
                        VStack(alignment: .leading, spacing: 4) {
                            Text(excerpt.0).font(.subheadline.weight(.semibold))
                            Text(excerpt.1).font(.body)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(.background, in: RoundedRectangle(cornerRadius: 14))
                    }
                }

                if let next = stage.next {
                    Button {
                        stage = next
                    } label: {
                        Label("Next: \(next.title)", systemImage: "arrow.right")
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("workspace.demo.next")
                }
                if stage != .draft {
                    Button {
                        stage = .draft
                    } label: {
                        Label("Restart demo", systemImage: "arrow.counterclockwise")
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("workspace.demo.reset")
                }
            }
            .frame(maxWidth: 560)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Council walkthrough")
        .navigationBarTitleDisplayMode(.inline)
    }
}
