import SwiftUI
import UIKit

/// First-run workspace. It never creates a provider, starts a request,
/// or changes the selected team just by showing the onboarding.
struct WorkspaceOnboarding: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let hasModels: Bool
    let openSetup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !hasModels { introduction }
            hero
            guide
            Label("You choose where your prompts go.", systemImage: "lock")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: 600, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var introduction: some View {
        VStack(spacing: 10) {
            SynapseOpeningMark()

            Text("Many minds. One direction.")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("workspace.onboarding.intro")
            Text("Start with one AI model, or give several models one task and let them compare their work.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(hasModels ? "Choose your models" : "Make it yours")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text(hasModels
                     ? "Pick one model for a quick answer or assemble a team to work through a task together."
                     : "Connect a provider, choose a model, then review your team. The offline Council demo needs no account.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            primaryStyle(
                Button(action: openSetup) {
                    Label(hasModels ? "Choose models" : "Connect a provider",
                          systemImage: hasModels ? "person.2" : "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .controlSize(.large)
                .accessibilityIdentifier("workspace.onboarding.setup")
            )

            NavigationLink {
                CouncilWalkthroughView()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Label("See a Council demo", systemImage: "play.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("Runs offline with sample replies")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("workspace.onboarding.demo")
        }
        .padding(20)
        .background {
            let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
            shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
                .overlay {
                    if !reduceTransparency {
                        shape.fill(LinearGradient(colors: [Color.accentColor.opacity(0.11), Color.clear],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
                .overlay { shape.strokeBorder(Color(uiColor: .separator).opacity(0.35)) }
        }
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How it works")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 0) {
                guideRow("1. Connect a model", detail: "Choose a provider you already use.", icon: "square.stack.3d.up")
                Divider().accessibilityHidden(true)
                guideRow("2. Build a team", detail: "Pick a lead and add specialists for tasks that need another perspective.", icon: "person.2")
                Divider().accessibilityHidden(true)
                guideRow("3. Run a task", detail: "See who receives it and how the team arrives at its answer.", icon: "text.bubble")
            }
            .padding(.horizontal, 14)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func guideRow(_ title: String, detail: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 23)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func primaryStyle<V: View>(_ view: V) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            view.buttonStyle(.glassProminent)
        } else {
            view.buttonStyle(.borderedProminent)
        }
#else
        view.buttonStyle(.borderedProminent)
#endif
    }
}
