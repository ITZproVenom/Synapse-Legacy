import SwiftUI
import SynapseCore

struct TaskReferenceSheet: View {
    let recipients: [Agent]
    let attach: (ModelBrowserDocument) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var article: ModelBrowserDocument?
    @State private var failure: String?
    @State private var lookup: Task<Void, Never>?
    @State private var attemptID: UUID?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("English Wikipedia article URL", text: $link)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(lookup != nil)
                    Button("Preview source", systemImage: "doc.text.magnifyingglass", action: preview)
                        .disabled(lookup != nil || link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if lookup != nil { ProgressView("Loading public summary…") }
                } footer: {
                    Text("Only the article link goes to Wikipedia. Your prompt and history aren’t sent for this preview.")
                }
                if let failure {
                    Section { Text(failure).foregroundStyle(.secondary) }
                }
                if let article {
                    Section("Source preview") {
                        Text(article.title).font(.headline)
                        Text(article.finalAddress).font(.caption).foregroundStyle(.secondary)
                        Text(article.untrustedText).textSelection(.enabled)
                    }
                    Section("Who can receive this") {
                        ForEach(recipients) { agent in
                            LabeledContent(agent.name,
                                           value: URLComponents(string: agent.endpoint)?.host ?? "Host unavailable")
                        }
                        Button("Attach to this task", systemImage: "paperclip") {
                            attach(article)
                            dismiss()
                        }
                        .disabled(recipients.isEmpty)
                        Text("The source is shared with these models only when you send the task.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Add a public source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { cancel(); dismiss() }
                }
            }
        }
        .onChange(of: link) { _, _ in article = nil; failure = nil }
        .onDisappear(perform: cancel)
    }

    private func preview() {
        let requested = link
        let token = UUID()
        attemptID = token
        article = nil
        failure = nil
        lookup = Task { @MainActor in
            defer { if attemptID == token { lookup = nil } }
            do {
                let reference = try await WikipediaSourceReader.read(requested)
                try Task.checkCancellation()
                guard attemptID == token else { return }
                article = reference
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, attemptID == token else { return }
                failure = (error as? WikipediaSourceReader.Failure)?.errorDescription ?? "Couldn’t load that public source."
            }
        }
    }

    private func cancel() {
        attemptID = nil
        lookup?.cancel()
        lookup = nil
    }
}
