import SwiftUI
import UIKit
import Security
import SynapseCore

private let accent = Color(uiColor: UIColor { traits in
    if traits.userInterfaceStyle == .dark {
        return UIColor(red: 0.72, green: 0.66, blue: 1.0, alpha: 1)
    }
    return UIColor(red: 0.34, green: 0.25, blue: 0.72, alpha: 1)
})

enum Secrets {
    private static func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Synapse.Provider",
         kSecAttrAccount as String: id.uuidString,
         kSecAttrSynchronizable as String: false]
    }

    static func load(_ id: UUID) throws -> String {
        var q = query(id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw CoreError("The credential could not be read from this iPhone’s Keychain.")
        }
        return value
    }

    static func remove(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CoreError("The credential could not be deleted. The connection was kept.")
        }
    }

    static func save(_ key: String, _ id: UUID) throws {
        if key.isEmpty { try remove(id); return }
        let q = query(id)
        let data = Data(key.utf8)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = q
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
                throw CoreError("The credential could not be saved to Keychain.")
            }
        } else if status != errSecSuccess {
            throw CoreError("The credential could not be replaced in Keychain.")
        }
    }
}

/// Adapts one explicitly selected tool-enabled request to the existing Solo pipeline.
private struct ApprovedCalculatorClient: ModelClient {
    let approved: Agent
    let invoke: @Sendable (Agent, [Message], Int) async throws -> String

    func complete(_ agent: Agent, messages: [Message], maxTokens: Int) async throws -> String {
        guard agent == approved else {
            throw CoreError("Calculator approval no longer matches the selected model.")
        }
        let clarified = messages.map { message in
            guard message.role == "system" else { return message }
            return Message(message.role, message.content + "\nFor this task only, the user enabled the single built-in integer calculator. This is the only exception to text-only work. Do not claim other tool use or external actions.")
        }
        return try await invoke(agent, clarified, maxTokens)
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct CalculatorUIFixture: ModelClient {
    static let agent = Agent(preset: "anthropic", name: "Fixture Anthropic",
                             endpoint: "https://api.anthropic.com/v1", wire: .anthropic, model: "fixture")

    private struct HistoryBriefing: Decodable {
        let task: String
        let history: [Message]
    }

    func complete(_ agent: Agent, messages: [Message], maxTokens: Int) async throws -> String {
        if let payload = messages.last(where: { $0.role == "user" })?.content,
           let briefing = try? JSONDecoder().decode(HistoryBriefing.self, from: Data(payload.utf8)),
           briefing.task == "Check history." {
            if briefing.history.isEmpty { return "Fixture no prior history" }
            if briefing.history.contains(where: { $0.role == "user" && $0.content == "Private history fixture marker." }) {
                return "Fixture prior prompt received"
            }
            throw CoreError("Fixture received unexpected prior history.")
        }
        return "Fixture text-only answer"
    }

    func calculate() async throws -> String {
        let broker = LocalToolBroker(allowedTools: [.integerCalculator], attemptLimit: 1)
        let result = try await broker.invoke("integer_calculator", arguments: Data(#"["add",19,23]"#.utf8))
        return "Fixture calculator result \(result)"
    }
}
#endif

@MainActor final class Workspace: ObservableObject {
    @Published private(set) var agents: [Agent] = [] { didSet { if oldValue != agents { includeHistory = false }; persist() } }
    @Published private(set) var selected: [UUID] = [] { didSet { if oldValue != selected { includeHistory = false }; persist() } }
    @Published var mode: Mode = .council { didSet { if oldValue != mode { includeHistory = false }; persist() } }
    @Published private(set) var events: [Event] = []
    @Published private(set) var messages: [Message] = []
    @Published private(set) var historyWarning: String?
    @Published private(set) var running = false
    @Published private(set) var stopping = false
    @Published private(set) var endedEarly = false
    @Published var error: String?
    @Published var rounds = 1 { didSet { persist() } }
    @Published var maxTokens = 2048 { didSet { persist() } }
    @Published var includeHistory = false
    private var task: Task<Void, Never>?
    private var ready = false
    private let client: any ModelClient
    private let preferences: UserDefaults?
    private var historyVault: ConversationVault?
    private var hasUnsavedReply = false

    private enum HistoryStorageError: Error { case deviceLocked, unreadableHistory }

    init() {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-synapse-onboarding-ui-fixture") {
            client = CalculatorUIFixture()
            preferences = nil
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-synapse-calculator-ui-fixture") {
            client = CalculatorUIFixture()
            preferences = nil
            agents = [CalculatorUIFixture.agent]
            selected = agents.map(\.id)
            mode = .solo
            return
        }
        if let fixture = CouncilUIFixture.fromLaunchArguments {
            client = fixture
            preferences = nil
            agents = CouncilUIFixture.agents
            selected = agents.map(\.id)
            return
        }
        #endif
        client = HTTPClient(key: { try Secrets.load($0) })
        let d = UserDefaults.standard
        preferences = d
        agents = (try? JSONDecoder().decode([Agent].self, from: d.data(forKey: "agents") ?? Data())) ?? []
        selected = (try? JSONDecoder().decode([UUID].self, from: d.data(forKey: "selected") ?? Data())) ?? []
        let current = Set(agents.map(\.id))
        var seen = Set<UUID>()
        selected = Array(selected.filter { current.contains($0) && seen.insert($0).inserted }.prefix(6))
        mode = d.string(forKey: "collective.mode").flatMap(Mode.init(rawValue:)) ?? .council
        rounds = min(3, max(1, d.object(forKey: "collective.rounds") as? Int ?? 1))
        maxTokens = min(8192, max(512, d.object(forKey: "collective.maxTokens") as? Int ?? 2048))
        // History sharing is an explicit choice for one task with the current recipients.
        ready = true
        retryHistoryStorage()
    }

    var providerSetupAvailable: Bool { preferences != nil }

    var team: [Agent] {
        selected.compactMap { id in agents.first { $0.id == id } }
    }

    var unselected: [Agent] { agents.filter { !selected.contains($0.id) } }

    private func persist() {
        guard ready, let d = preferences else { return }
        d.set(try? JSONEncoder().encode(agents), forKey: "agents")
        d.set(try? JSONEncoder().encode(selected), forKey: "selected")
        d.set(mode.rawValue, forKey: "collective.mode")
        d.set(rounds, forKey: "collective.rounds")
        d.set(maxTokens, forKey: "collective.maxTokens")
    }

    var historyCanAcceptChanges: Bool { historyWarning == nil }

    func retryHistoryStorage() {
        // The Debug simulator fixture neither touches real defaults nor opens a vault.
        guard let preferences else { return }
        do {
            guard UIApplication.shared.isProtectedDataAvailable else { throw HistoryStorageError.deviceLocked }
            if let historyVault {
                // A failed prompt/clear never changes `messages`; a failed reply
                // stays in it until this rewrite succeeds. No plaintext fallback.
                try historyVault.save(JSONEncoder().encode(messages))
                hasUnsavedReply = false
            } else {
                let vault = try ConversationVault.local()
                let result = try ConversationHistoryMigration.run(
                    readLegacy: {
                        guard let value = preferences.object(forKey: "messages") else { return nil }
                        guard let data = value as? Data else { throw HistoryStorageError.unreadableHistory }
                        return data
                    },
                    removeLegacy: { preferences.removeObject(forKey: "messages") },
                    loadEncrypted: { try vault.load() },
                    saveEncrypted: { try vault.save($0) },
                    validate: { _ = try JSONDecoder().decode([Message].self, from: $0) }
                )
                if result != .nothingToMigrate {
                    guard let data = try vault.load() else { throw HistoryStorageError.unreadableHistory }
                    messages = try JSONDecoder().decode([Message].self, from: data)
                }
                historyVault = vault
            }
            historyWarning = nil
        } catch {
            showHistoryWarning(for: error)
        }
    }

    private func writeHistory(_ proposed: [Message]) throws {
        guard preferences != nil else { return }
        guard UIApplication.shared.isProtectedDataAvailable else { throw HistoryStorageError.deviceLocked }
        guard let historyVault else { throw HistoryStorageError.unreadableHistory }
        try historyVault.save(JSONEncoder().encode(proposed))
    }

    private func showHistoryWarning(for error: Error) {
        if hasUnsavedReply {
            historyWarning = "The latest reply hasn’t been saved. Keep Synapse open, unlock your iPhone, then retry. Copy the reply before closing the app if saving still fails."
        } else if (error as? ConversationHistoryMigration.MigrationError) == .conflictingHistories {
            historyWarning = "Synapse found two different copies of your history and kept both. Sending and clearing are paused so neither copy is overwritten."
        } else {
            historyWarning = "Synapse can’t open or save your encrypted history. Unlock your iPhone, check available storage, then retry. Sending and clearing are paused."
        }
    }

    func select(_ agent: Agent) {
        guard !running, selected.count < 6, !selected.contains(agent.id),
              Preset.supportsInference(agent.preset) else { return }
        selected.append(agent.id)
    }

    func deselect(_ agent: Agent) {
        guard !running else { return }
        selected.removeAll { $0 == agent.id }
    }

    func move(from: IndexSet, to: Int) {
        guard !running else { return }
        selected.move(fromOffsets: from, toOffset: to)
    }

    func save(_ agent: Agent, replacement: String?) throws {
        guard !running else { return }
        if let replacement, preferences != nil { try Secrets.save(replacement, agent.id) }
        if let index = agents.firstIndex(where: { $0.id == agent.id }) {
            agents[index] = agent
        } else {
            agents.append(agent)
            select(agent)
        }
    }

    func remove(_ agent: Agent) throws {
        guard !running else { return }
        if preferences != nil { try Secrets.remove(agent.id) }
        deselect(agent)
        agents.removeAll { $0.id == agent.id }
    }

    func clear() {
        guard !running, historyCanAcceptChanges else { return }
        do { try writeHistory([]) }
        catch { showHistoryWarning(for: error); return }
        includeHistory = false
        messages = []
        events = []
        error = nil
        endedEarly = false
    }

    var calculatorCandidate: Agent? {
        guard mode == .solo, let lead = team.first,
              lead.preset == "anthropic", lead.wire == .anthropic, !lead.bearer,
              lead.endpoint == "https://api.anthropic.com/v1" else { return nil }
        return lead
    }

    private func calculatorClient(for approved: Agent) -> ApprovedCalculatorClient? {
        guard calculatorCandidate == approved else { return nil }
        if let http = client as? HTTPClient {
            return ApprovedCalculatorClient(approved: approved) { agent, messages, maxTokens in
                try await http.completeWithAnthropicCalculator(agent, messages: messages, maxTokens: maxTokens)
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = client as? CalculatorUIFixture {
            return ApprovedCalculatorClient(approved: approved) { _, _, _ in
                try await fixture.calculate()
            }
        }
        #endif
        return nil
    }

    @discardableResult func send(_ text: String, calculatorApproval: Agent? = nil,
                                reference: ModelBrowserDocument? = nil) -> Bool {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !running, historyCanAcceptChanges, !prompt.isEmpty else { return false }
        let team = self.team
        guard !team.isEmpty else { error = "Select a model in Collective first."; return false }
        let recipients = mode == .solo ? team.prefix(1) : team[...]
        guard recipients.allSatisfy({ Preset.supportsInference($0.preset) }) else {
            error = "Antigravity isn’t connected. Remove it from this team in Collective before sending."
            return false
        }
        let runClient: any ModelClient
        if let calculatorApproval {
            guard let approvedClient = calculatorClient(for: calculatorApproval) else {
                error = "Calculator approval changed. Review Sending details before trying again."
                return false
            }
            runClient = approvedClient
        } else {
            runClient = client
        }
        let prior = includeHistory ? messages : []
        let proposed = messages + [Message("user", prompt)]
        do { try writeHistory(proposed) }
        catch { showHistoryWarning(for: error); return false }
        includeHistory = false
        messages = proposed
        events = []
        running = true
        stopping = false
        endedEarly = false
        error = nil
        let engine = Collective(client: runClient)
        let mode = self.mode, rounds = self.rounds, tokens = self.maxTokens

        task = Task {
            defer { running = false; stopping = false; task = nil }
            do {
                let answer = try await engine.run(
                    prompt: prompt, history: prior, agents: team, mode: mode,
                    rounds: rounds, maxTokens: tokens, reference: reference
                ) { [weak self] event in
                    await self?.record(event)
                }
                try Task.checkCancellation()
                let proposed = messages + [Message("assistant", answer)]
                do { try writeHistory(proposed) }
                catch {
                    // Keep the provider's completed answer visible and retry only
                    // the local write, not the provider request.
                    hasUnsavedReply = true
                    showHistoryWarning(for: error)
                }
                messages = proposed
            } catch {
                if Task.isCancelled || error is CancellationError {
                    endedEarly = true
                } else {
                    self.error = error.localizedDescription
                }
            }
        }
        return true
    }

    private func record(_ event: Event) {
        if !stopping { events.append(event) }
    }

    func stop() {
        guard running, !stopping else { return }
        stopping = true
        task?.cancel()
    }
}

@main struct SynapseApp: App {
    @StateObject private var workspace = Workspace()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(workspace)
                .tint(accent)
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                    if workspace.historyWarning != nil { workspace.retryHistoryStorage() }
                }
        }
    }
}

private enum Destination: Hashable { case workspace, collective, providers, terminal }

struct RootView: View {
    @State private var tab: Destination = .workspace
    var body: some View {
        TabView(selection: $tab) {
            ChatView(openProviders: { tab = .providers }, openCollective: { tab = .collective })
                .tabItem { Label("Workspace", systemImage: "sparkle") }.tag(Destination.workspace)
            TeamView(openProviders: { tab = .providers }, openWorkspace: { tab = .workspace })
                .tabItem { Label("Collective", systemImage: "point.3.connected.trianglepath.dotted") }.tag(Destination.collective)
            ConnectionsView(openCollective: { tab = .collective })
                .tabItem { Label("Providers", systemImage: "square.stack.3d.up") }.tag(Destination.providers)
            Group {
                if tab == .terminal {
                    NavigationStack { TerminalSetupView() }
                } else {
                    Color.clear.accessibilityHidden(true)
                }
            }
            .tabItem { Label("Terminal", systemImage: "terminal") }.tag(Destination.terminal)
        }
    }
}

private extension Mode {
    var displayName: String {
        switch self {
        case .autonomous: return "Planner"
        default: return rawValue
        }
    }

    var explanation: String {
        switch self {
        case .solo: return "Only the first model answers."
        case .parallel: return "Specialists answer independently, then the first model combines their work."
        case .council: return "Specialists draft and review each other’s work before synthesis."
        case .autonomous: return "The first model writes a plan, then specialists draft, review and synthesize. Text only; no tools are run."
        }
    }
}

struct ChatView: View {
    @EnvironmentObject private var w: Workspace
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var prompt = ""
    @State private var showActivity = false
    @State private var showSendDetails = false
    @State private var showReferencePicker = false
    @State private var taskReference: ModelBrowserDocument?
    @State private var taskReferenceRecipients: [Agent] = []
    @State private var calculatorApproval: Agent?
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmClear = false
    @FocusState private var composing: Bool
    let openProviders: () -> Void
    let openCollective: () -> Void

    private var hasUsableModels: Bool {
        w.agents.contains { Preset.supportsInference($0.preset) }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if w.messages.isEmpty {
                            if w.team.isEmpty {
                                WorkspaceOnboarding(hasModels: hasUsableModels,
                                                    openSetup: hasUsableModels ? openCollective : openProviders)
                            } else {
                                readyWorkspace
                            }
                        }
                        ForEach(w.messages.indices, id: \.self) { index in message(w.messages[index]) }
                        if !w.events.isEmpty { activity }
                        if w.running {
                            runningTeam
                        } else if w.endedEarly {
                            Label("Stopped. Completed replies are still in activity.", systemImage: "pause.circle")
                                .accessibilityIdentifier("workspace.stopped")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if let error = w.error {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                        Color.clear.frame(height: 1).id("latest")
                    }
                    .padding()
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: w.events.count) { _, _ in
                    if showActivity && !composing { proxy.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: w.messages.count) { _, _ in
                    proxy.scrollTo("latest", anchor: .bottom)
                }
                .onChange(of: w.running) { _, _ in
                    if !composing { proxy.scrollTo("latest", anchor: .bottom) }
                }
                .onAppear {
                    if !w.messages.isEmpty { proxy.scrollTo("latest", anchor: .bottom) }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !w.team.isEmpty {
                    composer
                } else if !w.messages.isEmpty {
                    Button(hasUsableModels ? "Choose models" : "Connect a provider",
                           systemImage: hasUsableModels ? "person.2" : "plus",
                           action: hasUsableModels ? openCollective : openProviders)
                        .buttonStyle(.borderedProminent)
                        .padding()
                }
            }
            .sheet(isPresented: $showSendDetails) { sendDetails }
            .onChange(of: w.team) { _, _ in calculatorApproval = nil; taskReference = nil }
            .onChange(of: w.mode) { _, _ in calculatorApproval = nil; taskReference = nil }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    calculatorApproval = nil
                    taskReference = nil
                    w.includeHistory = false
                }
            }
            .onDisappear { if !showSendDetails { calculatorApproval = nil; taskReference = nil } }
            .navigationTitle("Synapse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear conversation", systemImage: "trash") { confirmClear = true }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("workspace.clearConversation")
                        .accessibilityHint("Asks before removing the conversation saved on this iPhone")
                        .disabled(w.running || !w.historyCanAcceptChanges || w.messages.isEmpty)
                }
            }
            .alert("Clear the conversation on this iPhone?", isPresented: $confirmClear) {
                Button("Clear conversation", role: .destructive) { w.clear() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes saved messages and activity from this iPhone. It does not delete anything already sent to a provider.")
            }
        }
    }

    private var readyWorkspace: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Start a task")
                    .font(.largeTitle.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("See which models will work on your next task.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(recipients.count == 1 ? "Your model" : "Your team")
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button("Edit team", action: openCollective)
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .disabled(w.running)
                        .accessibilityIdentifier("workspace.editTeam")
                }

                ForEach(Array(recipients.enumerated()), id: \.element.id) { index, agent in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: index == 0 ? "star.circle.fill" : "person.circle.fill")
                            .font(.title2)
                            .foregroundStyle(accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(agent.name)
                                .font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(index == 0 ? (recipients.count == 1 ? "Answers this task" : "Lead") : "Specialist")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("workspace.teamMember.\(index)")
                }

                Divider()
                Label(w.mode.explanation, systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))

            VStack(alignment: .leading, spacing: 0) {
                Text("Draft starters")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 4)
                draftStarter("Compare options", symbol: "arrow.left.arrow.right", id: "compare",
                             draft: "Help me compare these options. List the trade-offs and recommend one: ")
                Divider()
                draftStarter("Make a plan", symbol: "list.bullet.clipboard", id: "plan",
                             draft: "Make a practical plan for this goal. Give me the first three steps: ")
            }
            .padding(16)
            .background(Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 20))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 16)
    }

    private func draftStarter(_ title: String, symbol: String, id: String, draft: String) -> some View {
        Button {
            guard prompt.isEmpty, !w.running else { return }
            prompt = draft
            composing = true
        } label: {
            HStack(spacing: 12) {
                Label(title, systemImage: symbol)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "arrow.down.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!prompt.isEmpty || w.running)
        .accessibilityHint("Adds a starter to your draft without sending it")
        .accessibilityIdentifier("workspace.starter." + id)
    }

    private func message(_ m: Message) -> some View {
        let isMine = m.role == "user"
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(isMine ? "You" : "Synapse", systemImage: isMine ? "person.circle" : "sparkle")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                if !isMine {
                    Spacer(minLength: 8)
                    Button {
                        UIPasteboard.general.setItems(
                            [["public.utf8-plain-text": m.content]],
                            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)]
                        )
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        UIAccessibility.post(notification: .announcement, argument: "Answer copied")
                    } label: {
                        Image(systemName: "document.on.document")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Copy answer")
                    .accessibilityIdentifier("workspace.copyAnswer")
                    .accessibilityHint("Copies this answer to this device’s clipboard for five minutes")
                }
            }
            Text(m.content).textSelection(.enabled)
                .accessibilityIdentifier(isMine ? "workspace.prompt" : "workspace.answer")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(isMine ? 12 : 0)
        .background {
            if isMine {
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color(uiColor: .secondarySystemBackground))
            }
        }
    }

    private var runningTeam: some View {
        let latest = w.events.reversed().reduce(into: [UUID: Event]()) { seats, event in
            guard let id = event.seatID, event.stage != nil, seats[id] == nil else { return }
            seats[id] = event
        }
        let recipients = w.mode == .solo ? Array(w.team.prefix(1)) : w.team
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(w.stopping ? "Stopping…" : "Team progress")
                    .font(.subheadline.weight(.semibold))
            }
            ForEach(Array(recipients.enumerated()), id: \.element.id) { index, model in
                let event = latest[model.id]
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(index == 0 ? "Lead" : "Specialist \(index)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.name).font(.subheadline.weight(.medium))
                        Text(progressLabel(for: event)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityIdentifier("workspace.teamProgress")
    }

    private func progressLabel(for event: Event?) -> String {
        guard let event, let stage = event.stage else { return "Waiting" }
        switch stage {
        case .working: return "Working: \(event.phase)"
        case .complete: return "Completed: \(event.phase)"
        case .unavailable: return "Unavailable in this step"
        }
    }

    private var activity: some View {
        DisclosureGroup(isExpanded: $showActivity) {
            ForEach(w.events) { event in
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(event.agent) · \(event.phase)")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                    Text(event.text).font(.subheadline).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            }
        } label: {
            Label("Collective activity · \(w.events.count)", systemImage: "waveform.path")
                .font(.subheadline.bold())
        }
        .padding(.vertical, 8)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let taskReference {
                Button {
                    showSendDetails = true
                } label: {
                    Label(taskReference.title, systemImage: "paperclip")
                        .lineLimit(1)
                        .font(.footnote.weight(.medium))
                }
                .accessibilityLabel("Attached public source: \(taskReference.title)")
                .disabled(w.running)
            }
            if let warning = w.historyWarning {
                VStack(alignment: .leading, spacing: 2) {
                    Label(warning, systemImage: "lock.trianglebadge.exclamationmark")
                        .font(.footnote).foregroundStyle(.orange)
                        .accessibilityIdentifier("workspace.historyWarning")
                    Button("Retry history storage") { w.retryHistoryStorage() }
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        .accessibilityIdentifier("workspace.historyRetry")
                }
            }
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) { modeMenu; teamButton }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack { modeMenu; Spacer(minLength: 12); teamButton }
                    VStack(alignment: .leading, spacing: 4) { modeMenu; teamButton }
                }
            }
            Button {
                showSendDetails = true
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label(recipientSummary, systemImage: "info.circle")
                        .font(.footnote.weight(.medium))
                        .lineLimit(2)
                    if w.includeHistory {
                        Label("Recent history included", systemImage: "clock.arrow.circlepath")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityValue(w.includeHistory ? "Recent history included" : "")
            .accessibilityIdentifier("workspace.sendDetails")
            .accessibilityHint("Shows where your task and conversation data can go")
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Task", text: $prompt,
                          prompt: Text("Write a task…").foregroundColor(.secondary), axis: .vertical)
                    .lineLimit(1...5)
                    .focused($composing)
                    .accessibilityIdentifier("workspace.composer")
                    .padding(12)
                    .frame(minHeight: 44)
                    .background(Color(uiColor: .secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 16))
                sendButton
            }
        }
        .padding(12)
        .background {
            let shape = RoundedRectangle(cornerRadius: 24)
            if reduceTransparency {
                shape.fill(Color(uiColor: .systemBackground))
                    .overlay { shape.strokeBorder(Color(uiColor: .separator)) }
            } else {
                shape.fill(.regularMaterial)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var recipients: [Agent] {
        let team = w.team
        return w.mode == .solo ? Array(team.prefix(1)) : team
    }

    private var recipientSummary: String {
        if calculatorApproval != nil && w.includeHistory { return "History and calculator on for this task" }
        if calculatorApproval != nil { return "Calculator on for this task" }
        if w.includeHistory { return "History on for this task" }
        switch recipients.count {
        case 0: return "Sending details · no model selected"
        case 1: return "Sends to \(recipients[0].name)"
        default: return "May send to \(recipients.count) models"
        }
    }

    private var sendDetails: some View {
        NavigationStack {
            List {
                Section("Possible recipients") {
                    if recipients.isEmpty {
                        Text("No receiving connection selected.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(recipients) { agent in
                        let endpoint = URLComponents(string: agent.endpoint)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(agent.name).font(.headline)
                            Text(endpoint?.host ?? "Host unavailable")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(endpoint?.scheme?.lowercased() == "https"
                                 ? "HTTPS" : "Connection not protected by HTTPS")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Section("What can be sent") {
                    Text("Your task goes to the connections above.")
                    if !w.messages.isEmpty && !recipients.isEmpty {
                        Button {
                            w.includeHistory.toggle()
                        } label: {
                            HStack(spacing: 12) {
                                Text("Share recent history for this task")
                                Spacer(minLength: 8)
                                Text(w.includeHistory ? "On" : "Off")
                                    .foregroundStyle(w.includeHistory ? Color.accentColor : Color.secondary)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("workspace.historyPermission")
                        .accessibilityValue(w.includeHistory ? "On" : "Off")
                        .disabled(w.running || !w.historyCanAcceptChanges)
                        Text("Off by default. Permission clears after sending or changing the team or mode.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if w.mode != .solo {
                        Text("Models may also receive work from other models in this run.")
                    }
                }
                Section("Public source for this task") {
                    if let taskReference {
                        LabeledContent("Attached", value: taskReference.title)
                        Button("Remove source", role: .destructive) { self.taskReference = nil }
                    }
                    Button(taskReference == nil ? "Add public source" : "Replace source", systemImage: "paperclip") {
                        showReferencePicker = true
                    }
                    .disabled(w.running || recipients.isEmpty)
                    Text("Preview a public article before sharing it with the connections above. Attachments are not saved with chat history.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let candidate = w.calculatorCandidate {
                    Section {
                        Toggle("Allow calculator for this task", isOn: Binding(
                            get: { calculatorApproval == candidate },
                            set: { calculatorApproval = $0 ? candidate : nil }
                        ))
                        .accessibilityIdentifier("workspace.calculatorPermission")
                        .disabled(w.running)
                        Text("The calculation runs on this iPhone. Anthropic receives the result and may charge for one extra request. The calculator can’t access files or run commands.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("Optional tool")
                    }
                }
                Section("What encryption protects") {
                    Text("Saved history is encrypted on this iPhone. HTTPS protects data in transit, but the receiving provider or server can read and process it. Cloud chats are not end-to-end encrypted.")
                }
            }
            .sheet(isPresented: $showReferencePicker) {
                let approvedRecipients = recipients
                TaskReferenceSheet(recipients: approvedRecipients) { document in
                    guard !w.running, recipients == approvedRecipients, !approvedRecipients.isEmpty,
                          scenePhase == .active else { return }
                    taskReferenceRecipients = approvedRecipients
                    taskReference = document
                }
            }
            .navigationTitle("Sending details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showSendDetails = false }
                }
            }
        }
    }

    private var modeMenu: some View {
        Menu {
            Picker("Mode", selection: $w.mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
        } label: {
            Label(w.mode.displayName, systemImage: "circle.hexagongrid")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
                .frame(minHeight: 44)
        }
        .accessibilityLabel("Mode")
        .accessibilityValue(w.mode.displayName)
        .disabled(w.running)
    }

    private var teamButton: some View {
        Button(action: w.agents.isEmpty ? openProviders : openCollective) {
            Text(w.team.isEmpty ? "Select models" : "\(w.team.count) selected")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
        .disabled(w.running)
    }

    private var sendButton: some View {
        let button = Button {
            if w.running { w.stop() }
            else if w.send(prompt, calculatorApproval: calculatorApproval, reference: recipients == taskReferenceRecipients ? taskReference : nil) {
                calculatorApproval = nil
                taskReference = nil
                prompt = ""
                composing = false
            }
        } label: {
            Image(systemName: w.running ? "stop.fill" : "arrow.up")
                .font(.body.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonBorderShape(.circle)
        .accessibilityLabel(w.running ? "Stop current run" : "Send task")
        .accessibilityIdentifier(w.running ? "workspace.stop" : "workspace.send")
        .disabled(w.stopping || (!w.running && (!w.historyCanAcceptChanges || w.team.isEmpty ||
                  prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)))

        return styledSendButton(button)
    }

    @ViewBuilder
    private func styledSendButton<Content: View>(_ button: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.borderedProminent)
        }
#else
        button.buttonStyle(.borderedProminent)
#endif
    }
}

struct TeamView: View {
    @EnvironmentObject private var w: Workspace
    let openProviders: () -> Void
    let openWorkspace: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if w.team.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Build your team", systemImage: "person.2")
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            Text("Add a model below to make it the lead. In Solo, only the lead answers. To work as a team, add another model and choose a team mode.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 6)
                    }
                    ForEach(w.team) { agent in
                        HStack {
                            Image(systemName: w.team.first?.id == agent.id ? "star.circle.fill" : "person.circle")
                                .font(.title3)
                                .foregroundStyle(accent)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(w.team.first?.id == agent.id ? "Lead" : "Specialist")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                modelLabel(agent)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier(w.team.first?.id == agent.id ? "collective.lead" : "collective.specialist")
                            Spacer()
                            Button("Remove from team", systemImage: "minus.circle") { w.deselect(agent) }
                                .accessibilityIdentifier("collective.remove")
                                .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(w.running)
                        }
                    }
                    .onMove(perform: w.move)
                } header: {
                    Text("Team · \(w.team.count)/6")
                } footer: {
                    Text("The first model coordinates. Tap Edit to change the order.")
                }

                Section("Available models") {
                    ForEach(w.unselected.filter { Preset.supportsInference($0.preset) }) { agent in
                        Button { w.select(agent) } label: {
                            HStack {
                                modelLabel(agent)
                                Spacer()
                                Image(systemName: "plus.circle")
                            }
                        }
                        .disabled(w.running || w.team.count >= 6)
                    }
                    Button("Connect a provider", systemImage: "plus") { openProviders() }
                        .disabled(w.running)
                }

                Section {
                    Picker("Mode", selection: $w.mode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    if w.mode == .council || w.mode == .autonomous {
                        Stepper("Review rounds: \(w.rounds)", value: $w.rounds, in: 1...3)
                    }
                    Stepper("Output limit: \(w.maxTokens) tokens", value: $w.maxTokens, in: 512...8192, step: 512)
                } header: {
                    Text("Orchestration")
                } footer: {
                    Text("\(w.mode.explanation) Providers can charge for requests already sent, even if you stop the run.")
                }.disabled(w.running)

                if let lead = w.team.first, Preset.supportsInference(lead.preset) {
                    Section {
                        Button("Open workspace", systemImage: "arrow.right.circle", action: openWorkspace)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("collective.openWorkspace")
                    } footer: {
                        Text("Review who receives your prompt before sending a task.")
                    }
                }
            }
            .navigationTitle("Collective")
            .toolbar { EditButton().disabled(w.running || w.team.count < 2) }
        }
    }

    private func modelLabel(_ agent: Agent) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(agent.name).font(.headline).foregroundStyle(.primary)
            Text(Preset.supportsInference(agent.preset) ? "\(agent.role) · \(agent.model)" : "Not connected in Synapse")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ProviderSheet: Identifiable {
    let id = UUID()
    var existing: Agent?
    var preset: Preset?
}

struct ConnectionsView: View {
    @EnvironmentObject private var w: Workspace
    @State private var editor: ProviderSheet?
    @State private var pendingDeletion: Agent?
    @State private var error: String?
    @State private var searchText = ""
    let openCollective: () -> Void

    private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var visibleConnections: [Agent] {
        guard !query.isEmpty else { return w.agents }
        return w.agents.filter { agent in
            let provider = Preset.all.first { $0.id == agent.preset }?.name ?? ""
            return [agent.name, agent.model, provider].contains { $0.localizedStandardContains(query) }
        }
    }

    private var visiblePresets: [Preset] {
        guard !query.isEmpty else { return Preset.availableForInference }
        return Preset.availableForInference.filter { $0.name.localizedStandardContains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !query.isEmpty && visibleConnections.isEmpty && visiblePresets.isEmpty {
                    ContentUnavailableView("No providers or models found", systemImage: "magnifyingglass",
                                           description: Text("Try another provider or model name."))
                        .accessibilityIdentifier("providers.noSearchResults")
                }
                if query.isEmpty && w.agents.contains(where: { Preset.supportsInference($0.preset) }) {
                    Section {
                        Button("Review your team", systemImage: "person.2", action: openCollective)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("providers.reviewTeam")
                    } footer: {
                        Text("Choose a lead and, if you want, add specialists before opening the workspace.")
                    }
                }
                if query.isEmpty || !visibleConnections.isEmpty {
                    Section {
                        if w.agents.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(systemName: "square.stack.3d.up")
                                    .font(.title2)
                                    .foregroundStyle(accent)
                                    .accessibilityHidden(true)
                                Text("Connect your first model")
                                    .font(.title2.bold())
                                    .accessibilityAddTraits(.isHeader)
                                Text("Choose a provider, then use an API key or supported sign-in to add a model to Synapse.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 8)
                        }
                        ForEach(visibleConnections) { agent in
                            let supportsInference = Preset.supportsInference(agent.preset)
                            let providerName = Preset.all.first { $0.id == agent.preset }?.name
                            Button {
                                editor = ProviderSheet(existing: agent)
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(agent.name)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        Text(supportsInference ? agent.model : "Not connected in Synapse")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                        if let providerName, providerName != agent.name {
                                            Text(providerName)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .accessibilityHidden(true)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .accessibilityHint(supportsInference ? "Edit model or replace its credential" : "View connection status")
                            .disabled(w.running)
                            .swipeActions(allowsFullSwipe: false) {
                                Button("Delete", role: .destructive) { pendingDeletion = agent }
                                    .disabled(w.running)
                            }
                        }
                        if query.isEmpty {
                            Button("Connect provider", systemImage: "plus.circle.fill") {
                                editor = ProviderSheet()
                            }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("providers.connect")
                            .disabled(w.running)
                        }
                    } header: {
                        Text(visibleConnections.isEmpty ? "Your connections" : "Your connections (\(visibleConnections.count))")
                    }
                }
                if query.isEmpty || !visiblePresets.isEmpty {
                    Section("Provider catalog") {
                        ForEach(visiblePresets) { preset in
                            Button { editor = ProviderSheet(preset: preset) } label: {
                                HStack {
                                    Image(systemName: "cpu")
                                        .foregroundStyle(accent).accessibilityHidden(true)
                                    Text(preset.name).foregroundStyle(.primary)
                                    Spacer()
                                    Text(preset.id == "copilot" ? "Bridge" : "API")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityIdentifier("preset.\(preset.id)")
                            .disabled(w.running)
                        }
                    }
                }
                if query.isEmpty {
                    Section("Google Antigravity") {
                        Text("Opens separately in your browser. Antigravity isn’t connected to Synapse teams.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Link("Open official Antigravity", destination: URL(string: "https://antigravity.google.com")!)
                        Link("Official runtime setup", destination: URL(string: "https://antigravity.google/docs/install/")!)
                    }
                    Section {
                        Label("Provider keys and tokens are saved on this iPhone.", systemImage: "lock.shield")
                        Text("Synapse saves API keys and authorized tokens in the device Keychain, not website passwords. For website sign-in, use Apple Passwords in your own browser. Models do not get access to those passwords.")
                        Text("Apple Passwords may sync if you enable iCloud Passwords & Keychain.")
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .disabled(!w.providerSetupAvailable)
            .navigationTitle("Providers")
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: Text("Search providers and models"))
            .sheet(item: $editor) { item in AddProvider(existing: item.existing, initialPreset: item.preset) }
            .confirmationDialog("Delete this connection and its saved credential?", isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ), titleVisibility: .visible, presenting: pendingDeletion) { agent in
                Button("Delete \(agent.name)", role: .destructive) {
                    do { try w.remove(agent) } catch { self.error = error.localizedDescription }
                }
            }
            .alert("Couldn’t delete connection", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) { Button("OK", role: .cancel) { error = nil } } message: {
                Text(error ?? "")
            }
        }
    }
}

private struct AddProvider: View {
    @EnvironmentObject private var w: Workspace
    @Environment(\.dismiss) private var dismiss
    private let existing: Agent?
    @State private var preset: Preset
    @State private var endpoint: String
    @State private var key = ""
    @State private var model: String
    @State private var name: String
    @State private var role: String
    @State private var bearer: Bool
    @State private var hasStoredKey = false
    @State private var clearStoredKey = false
    @State private var showOpenRouter = false
    @State private var usingOpenRouterLogin = false
    @State private var results: [String] = []
    @State private var feedback = ""
    @State private var discovery: Task<Void, Never>?
    @State private var busy = false

    init(existing: Agent? = nil, initialPreset: Preset? = nil) {
        self.existing = existing
        let match = existing.flatMap { agent in Preset.all.first { $0.id == agent.preset } }
        let initial = match ?? initialPreset.flatMap { Preset.supportsInference($0.id) ? $0 : nil }
            ?? Preset.availableForInference[0]
        _preset = State(initialValue: initial)
        _endpoint = State(initialValue: existing?.endpoint ?? initial.endpoint)
        _model = State(initialValue: existing?.model ?? "")
        _name = State(initialValue: existing?.name ?? initial.name)
        _role = State(initialValue: existing?.role ?? "Specialist")
        _bearer = State(initialValue: existing?.bearer ?? false)
    }

    private var canConfigure: Bool { Preset.supportsInference(preset.id) }
    private var isBridge: Bool { preset.id == "copilot" }
    private var isLocal: Bool { ["ollama", "vllm", "litellm"].contains(preset.id) }
    private var customEndpointAllowed: Bool { preset.id.hasPrefix("custom") || isLocal || isBridge }
    private var keyOptional: Bool { isLocal || preset.id.hasPrefix("custom") }
    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var targetEndpoint: String { customEndpointAllowed ? endpoint.trimmingCharacters(in: .whitespacesAndNewlines) : preset.endpoint }
    private var canReuseKey: Bool {
        guard let existing else { return false }
        return existing.preset == preset.id && existing.endpoint == targetEndpoint
    }
    private var effectiveKeyPresent: Bool { !trimmedKey.isEmpty || (canReuseKey && hasStoredKey && !clearStoredKey) }

    private var endpointIssue: String? {
        if let host = URL(string: targetEndpoint)?.host?.lowercased(),
           host == "example.com" || host.hasSuffix(".example") {
            return "Replace the example URL with your server address."
        }
        return HTTPClient.endpointIssue(targetEndpoint, hasCredential: effectiveKeyPresent)
    }

    private var connection: Agent {
        Agent(id: existing?.id ?? UUID(), preset: preset.id,
              name: name.trimmingCharacters(in: .whitespacesAndNewlines),
              endpoint: targetEndpoint, wire: preset.wire,
              model: model.trimmingCharacters(in: .whitespacesAndNewlines),
              role: role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Specialist" : role.trimmingCharacters(in: .whitespacesAndNewlines),
              bearer: bearer)
    }

    private var connectable: Bool { canConfigure && endpointIssue == nil && (keyOptional || effectiveKeyPresent) }

    var body: some View {
        NavigationStack {
            Form {
                if canConfigure {
                    providerSection
                    credentialSection
                    if preset.id == "copilot" {
                        Section("Copilot connection") {
                            Text("Requires your own authorized runtime bridge. GitHub account sign-in is not built into this app.")
                        }.font(.footnote)
                    }
                    modelSection
                    Section {
                        if !feedback.isEmpty {
                            Text(feedback).font(.footnote).foregroundStyle(.secondary)
                        }
                        if let issue = endpointIssue {
                            Text(issue).font(.footnote).foregroundStyle(.orange)
                        }
                    }
                } else {
                    Section("Not connected in Synapse") {
                        LabeledContent("Service", value: preset.name)
                        LabeledContent("Saved name", value: name)
                        Text("The old configuration is kept but is not used. To remove it and its saved credential, delete the connection from the Providers list.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Link("Open official Antigravity", destination: URL(string: "https://antigravity.google.com")!)
                    }
                }
            }
            .navigationTitle(existing == nil ? "Connect provider" : "Edit connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(canConfigure ? "Cancel" : "Done") { discovery?.cancel(); dismiss() }
                }
                if canConfigure {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: save)
                            .accessibilityIdentifier("connection.save")
                            .disabled(!connectable || connection.name.isEmpty || connection.model.isEmpty || busy)
                    }
                }
            }
            .onAppear {
                if canConfigure, let existing {
                    do { hasStoredKey = !(try Secrets.load(existing.id)).isEmpty }
                    catch { feedback = error.localizedDescription }
                }
            }
            .onDisappear { discovery?.cancel() }
            .sheet(isPresented: $showOpenRouter) {
                OpenRouterLoginSheet { token in
                    guard preset.id == "openrouter", targetEndpoint == preset.endpoint else {
                        throw CoreError("OpenRouter sign-in can only be used with the official OpenRouter connection.")
                    }
                    key = token
                    clearStoredKey = false
                    usingOpenRouterLogin = true
                    feedback = "OpenRouter authorized. Choose a model and save the connection."
                }
            }
        }
    }

    private var providerSection: some View {
        Section("Provider") {
            if existing == nil {
                Picker("Service", selection: Binding(get: { preset.id }, set: choose)) {
                    ForEach(Preset.availableForInference) { Text($0.name).tag($0.id) }
                }
            } else {
                LabeledContent("Service", value: preset.name)
            }
            TextField("Display name", text: $name)
            if customEndpointAllowed {
                TextField("Server URL", text: Binding(
                    get: { endpoint },
                    set: updateServerAddress
                ))
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                if isLocal {
                    Text("localhost refers to this iPhone. For a server on another device, use a reachable HTTPS address with a certificate trusted by iOS.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                LabeledContent("Server") {
                    Text(URL(string: targetEndpoint)?.host ?? targetEndpoint)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }.disabled(busy)
    }

    private var credentialSection: some View {
        Section("Credential") {
            SecureField(isBridge ? "Bridge access token" : "API key", text: Binding(
                get: { key },
                set: updateCredentialDraft
            ))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            PasteButton(payloadType: String.self) { values in
                if let value = values.first {
                    updateCredentialDraft(value.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            .labelStyle(.titleAndIcon)
            if preset.id == "openrouter" {
                Button("Sign in with OpenRouter", systemImage: "person.badge.key") { showOpenRouter = true }
                if usingOpenRouterLogin {
                    Text("Browser authorization will be saved to Keychain with this connection.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if canReuseKey && hasStoredKey {
                Text(trimmedKey.isEmpty ? "Leave blank to keep the saved key." : "Saving will replace the existing key.")
                    .font(.footnote).foregroundStyle(.secondary)
                if keyOptional && trimmedKey.isEmpty {
                    Toggle("Remove saved credential", isOn: $clearStoredKey)
                }
            } else if hasStoredKey && customEndpointAllowed && !canReuseKey {
                Text("The old credential won’t be sent to a different server address.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if trimmedKey.isEmpty {
                Text(keyOptional ? "Leave blank for a server that doesn’t require a key." : "Paste the API key from this provider, not your account password.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if customEndpointAllowed && (preset.wire == .anthropic || preset.wire == .gemini) {
                Toggle("Use bearer authorization", isOn: $bearer)
            }
        }.disabled(busy)
    }

    private var modelSection: some View {
        Section("Model") {
            TextField("Model ID", text: $model)
                .accessibilityIdentifier("connection.model")
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !results.isEmpty {
                let shown = Array(results.prefix(250))
                Picker("Discovered models", selection: $model) {
                    if !shown.contains(model) {
                        Text(model.isEmpty ? "Choose a model" : "Manual: \(model)").tag(model)
                    }
                    ForEach(shown, id: \.self) { Text($0).tag($0) }
                }
            }
            if busy {
                Button("Cancel discovery", role: .cancel) { discovery?.cancel() }
            } else {
                Button("Discover models", systemImage: "sparkle.magnifyingglass", action: discover)
                    .disabled(!connectable)
            }
            TextField("Team role", text: $role)
        }
    }

    private func choose(_ id: String) {
        guard !busy, preset.id != id, let candidate = Preset.availableForInference.first(where: { $0.id == id }) else { return }
        preset = candidate
        endpoint = candidate.endpoint
        name = candidate.name
        model = ""
        key = ""
        bearer = false
        clearStoredKey = false
        usingOpenRouterLogin = false
        resetDiscovery()
    }

    private func updateServerAddress(_ value: String) {
        let previous = targetEndpoint
        endpoint = value
        guard targetEndpoint != previous else { return }
        // The same hostname can host distinct services on other ports or paths.
        // Never take an unsaved credential to a different address.
        updateCredentialDraft("")
    }

    private func updateCredentialDraft(_ value: String) {
        key = value
        usingOpenRouterLogin = false
        clearStoredKey = false
        resetDiscovery()
    }

    private func resetDiscovery() { results = []; feedback = "" }

    private func discover() {
        let agent = connection
        let entered = trimmedKey
        let reuse = canReuseKey && hasStoredKey && !clearStoredKey
        busy = true
        results = []
        feedback = "Checking available models…"
        discovery = Task {
            defer { busy = false; discovery = nil }
            do {
                let models = try await HTTPClient(key: { id in
                    if !entered.isEmpty { return entered }
                    return reuse ? try Secrets.load(id) : ""
                }).models(agent)
                try Task.checkCancellation()
                results = Array(Set(models)).sorted()
                feedback = results.isEmpty
                    ? "No models were listed. Enter the model ID manually."
                    : "\(results.count) models found."
            } catch {
                feedback = Task.isCancelled ? "Discovery canceled." : error.localizedDescription
            }
        }
    }

    private func save() {
        guard connectable else { return }
        do {
            let replacement: String?
            if !trimmedKey.isEmpty {
                replacement = trimmedKey
            } else if clearStoredKey || !canReuseKey {
                replacement = ""
            } else {
                replacement = nil
            }
            try w.save(connection, replacement: replacement)
            key = ""
            dismiss()
        } catch {
            feedback = error.localizedDescription
        }
    }
}
