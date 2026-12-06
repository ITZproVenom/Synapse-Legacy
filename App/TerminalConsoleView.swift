import SwiftUI
import SwiftTerm
import UIKit

struct TerminalConsoleView: View {
    let enrollment: EnrolledTerminalHost
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var console = TerminalConsoleModel()
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        Group {
            if console.isOpen {
                VStack(spacing: 0) {
                    HStack {
                        Label(console.connected ? "Connected" : "Connecting",
                              systemImage: console.connected ? "lock.shield" : "hourglass")
                            .font(.footnote.weight(.semibold))
                        Spacer()
                        Button("Disconnect") { console.disconnect() }
                            .font(.footnote.weight(.semibold))
                    }
                    .padding(.horizontal)
                    .frame(minHeight: 48)
                    TerminalViewport(console: console)
                        .accessibilityLabel("Interactive SSH terminal")
                    HStack(spacing: 8) {
                        key("Esc", bytes: [27])
                        Button("Ctrl") { console.toggleControl() }
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel("Control modifier")
                            .accessibilityValue(console.controlActive ? "On" : "Off")
                        key("Tab", bytes: [9])
                        key("↑", label: "Up arrow", bytes: [27, 91, 65])
                        key("↓", label: "Down arrow", bytes: [27, 91, 66])
                        Spacer(minLength: 0)
                        Button { console.focusKeyboard() } label: {
                            Image(systemName: "keyboard")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Show terminal keyboard")
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 8)
                    .disabled(!console.connected)
                }
            } else {
                Form {
                    Section("Enrolled host") {
                        Text(enrollment.id).font(.headline)
                        Text(enrollment.fingerprint)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Section {
                        TextField("Username", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.username)
                        SecureField("SSH password", text: $password)
                            .textContentType(.password)
                        Button("Connect") {
                            let suppliedPassword = password
                            password = ""
                            console.connect(enrollment: enrollment, username: username,
                                            password: suppliedPassword)
                        }
                        .disabled(username.isEmpty || password.isEmpty || scenePhase != .active)
                        .accessibilityIdentifier("terminal.connect")
                    } header: {
                        Text("Sign in to SSH")
                    } footer: {
                        Text("The password is used for one sign-in attempt. Terminal input and output stay out of model conversations.")
                    }
                    if let message = console.message {
                        Section { Text(message).accessibilityIdentifier("terminal.status") }
                    }
                }
            }
        }
        .navigationTitle("SSH terminal")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .overlay {
            if scenePhase != .active {
                Rectangle().fill(Color(uiColor: .systemBackground)).ignoresSafeArea()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { console.disconnect(); password = "" }
        }
        .onDisappear { console.disconnect(); password = "" }
    }

    private func key(_ title: String, label: String? = nil, bytes: [UInt8]) -> some View {
        Button(title) { console.send(bytes) }
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel(label ?? title)
    }
}

@MainActor
private final class TerminalConsoleModel: ObservableObject {
    @Published private(set) var isOpen = false
    @Published private(set) var connected = false
    @Published private(set) var message: String?
    @Published private(set) var controlActive = false
    private var session: TerminalSSHSession?
    private var consumer: Task<Void, Never>?
    private var generation = UUID()
    private weak var viewport: TerminalView?
    private var waitingBytes = [UInt8]()

    func connect(enrollment: EnrolledTerminalHost, username: String, password: String) {
        guard session == nil else { return }
        let token = UUID()
        generation = token
        do {
            // A removed or replaced enrollment must not survive in a stale navigation link.
            guard try TerminalHostStore.load().contains(enrollment) else {
                message = "This fingerprint is no longer enrolled."
                return
            }
            let pair = AsyncStream<TerminalSSHSession.Update>.makeStream(
                bufferingPolicy: .bufferingOldest(24)
            )
            let handle = try TerminalSSHSession(enrollment: enrollment, username: username,
                                                password: password) { update in
                switch pair.continuation.yield(update) {
                case .dropped:
                    // Stop rather than dropping arbitrary bytes from a terminal stream.
                    pair.continuation.finish()
                default: break
                }
                if case .ended = update { pair.continuation.finish() }
            }
            session = handle
            message = nil
            connected = false
            isOpen = true
            consumer = Task { [weak self] in
                for await update in pair.stream {
                    guard let self, self.generation == token else { return }
                    switch update {
                    case .connected:
                        self.connected = true
                        if let terminal = self.viewport?.getTerminal() {
                            self.resize(columns: terminal.cols, rows: terminal.rows)
                        }
                    case .output(let bytes):
                        if let viewport = self.viewport {
                            viewport.feed(byteArray: bytes[...])
                        } else {
                            guard self.waitingBytes.count + bytes.count <= 65_536 else {
                                self.disconnect(message: "SSH output arrived before the terminal was ready.")
                                return
                            }
                            self.waitingBytes.append(contentsOf: bytes)
                        }
                    case .ended(let reason):
                        self.disconnect(message: reason ?? "SSH session ended.")
                        return
                    }
                }
                guard let self, self.generation == token else { return }
                self.disconnect(message: "SSH output exceeded the terminal’s buffer.")
            }
            handle.start(columns: 80, rows: 24)
        } catch {
            message = "The host could not be opened. Check the enrollment and login details."
        }
    }

    func disconnect(message: String? = nil) {
        generation = UUID()
        consumer?.cancel()
        consumer = nil
        session?.close()
        session = nil
        waitingBytes = []
        viewport?.terminalDelegate = nil
        viewport?.resignFirstResponder()
        viewport = nil
        isOpen = false
        connected = false
        controlActive = false
        self.message = message
    }

    func attach(_ view: TerminalView) {
        guard isOpen else { return }
        viewport = view
        if !waitingBytes.isEmpty {
            view.feed(byteArray: waitingBytes[...])
            waitingBytes = []
        }
    }

    func send(_ bytes: [UInt8]) {
        guard connected else { return }
        session?.sendTypedBytes(bytes)
    }

    func resize(columns: Int, rows: Int) { session?.resize(columns: columns, rows: rows) }
    func focusKeyboard() { viewport?.becomeFirstResponder() }
    func toggleControl() {
        guard let viewport else { return }
        viewport.controlModifier.toggle()
        controlActive = viewport.controlModifier
    }
    func reflectControl(_ value: Bool) { controlActive = value }
}

/// Uses the native terminal renderer. Host-issued clipboard, links, title,
/// directory and iTerm integration are intentionally inert.
private struct TerminalViewport: UIViewRepresentable {
    let console: TerminalConsoleModel

    func makeCoordinator() -> Coordinator { Coordinator(console: console) }

    func makeUIView(context: Context) -> TerminalView {
        let view = TerminalView(frame: .zero)
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        view.nativeBackgroundColor = UIColor(red: 0.037, green: 0.052, blue: 0.080, alpha: 1)
        view.nativeForegroundColor = UIColor(red: 0.88, green: 0.93, blue: 0.97, alpha: 1)
        view.changeScrollback(800)
        view.linkReporting = .none
        view.terminalDelegate = context.coordinator
        let model = console
        Task { @MainActor [weak model, weak view] in
            if let view { model?.attach(view) }
        }
        return view
    }

    func updateUIView(_ uiView: TerminalView, context: Context) {}

    static func dismantleUIView(_ uiView: TerminalView, coordinator: Coordinator) {
        uiView.terminalDelegate = nil
        uiView.resignFirstResponder()
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency TerminalViewDelegate {
        private weak var console: TerminalConsoleModel?
        init(console: TerminalConsoleModel) { self.console = console }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            console?.resize(columns: newCols, rows: newRows)
        }

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            console?.send(Array(data))
            console?.reflectControl(source.controlModifier)
        }

        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func scrolled(source: TerminalView, position: Double) {}
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
        func bell(source: TerminalView) {}
        func clipboardCopy(source: TerminalView, content: Data) {}
        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}
