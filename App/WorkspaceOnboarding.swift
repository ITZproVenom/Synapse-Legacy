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

    private var hero: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("SYNAPSE WORKSPACE", systemImage: "point.3.connected.trianglepath.dotted")
                .font(.caption.weight(.semibold))
                .tracking(1.2)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                Text(hasModels ? "Choose your models" : "Start with a model")
                    .font(.largeTitle.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text(hasModels
                     ? "Pick one model for a quick answer or assemble a team to work through a task together."
                     : "Use your own API key or a supported sign-in. Start with one model, then bring in more when a task needs them.")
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
            Text("Three places to start")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 0) {
                guideRow("Workspace", detail: "Write a task and see where it will be sent.", icon: "text.bubble")
                Divider().accessibilityHidden(true)
                guideRow("Collective", detail: "Choose a lead and let models draft, review, and combine their work.", icon: "person.2")
                Divider().accessibilityHidden(true)
                guideRow("Providers", detail: "Connect a model service and manage its credential.", icon: "square.stack.3d.up")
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
