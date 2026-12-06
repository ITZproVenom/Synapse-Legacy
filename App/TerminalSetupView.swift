import SwiftUI
import SynapseCore

/// Enrolls manually verified host pins. No network work or authentication runs here.
struct TerminalSetupView: View {
    @State private var host = ""
    @State private var port = "22"
    @State private var fingerprint = ""
    @State private var result: Result<TerminalHostEndpoint, TerminalHostPinError>?
    @State private var savedHosts: [EnrolledTerminalHost] = []
    @State private var enrollmentCandidate: EnrolledTerminalHost?
    @State private var removalCandidate: EnrolledTerminalHost?
    @State private var storageMessage: String?
    @State private var showingEnrollment = false
    @State private var showingRemoval = false
    private enum Field: Hashable { case host, port, fingerprint }
    @FocusState private var focusedField: Field?

    var body: some View {
        Form {
            Section {
                Text("Connect to an SSH host you manage. Leaving this tab disconnects the session. Models cannot use this terminal.")
            }
            Section("Host") {
                TextField("Hostname or IP address", text: $host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.next)
                    .focused($focusedField, equals: .host)
                    .onSubmit { focusedField = .port }
                    .accessibilityIdentifier("terminal.host")
                TextField("Port", text: $port)
                    .keyboardType(.numberPad)
                    .focused($focusedField, equals: .port)
                    .accessibilityIdentifier("terminal.port")
            }
            Section {
                TextField("SHA256:…", text: $fingerprint)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($focusedField, equals: .fingerprint)
                    .onSubmit(validate)
                    .accessibilityLabel("Host key fingerprint")
                    .accessibilityIdentifier("terminal.fingerprint")
            } header: {
                Text("Host key fingerprint")
            } footer: {
                Text("Use the OpenSSH SHA-256 fingerprint you obtained through a separate trusted channel, not one shown by an unverified connection.")
            }
            Section {
                Button("Check format", action: validate)
                    .accessibilityIdentifier("terminal.validate")
                if let result {
                    switch result {
                    case .success(let endpoint):
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Format looks valid")
                                .font(.headline)
                                .accessibilityIdentifier("terminal.valid")
                            Text("\(endpoint.displayAddress) · SHA-256 fingerprint")
                                .font(.subheadline)
                            Text("Nothing was saved. The server’s identity was not checked.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Button("Enroll this host") { requestEnrollment(endpoint) }
                                .accessibilityIdentifier("terminal.enroll")
                        }
                    case .failure(let issue):
                        Text(message(for: issue))
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("terminal.invalid")
                    }
                }
            }
            Section {
                if savedHosts.isEmpty {
                    Text("No trusted hosts enrolled").foregroundStyle(.secondary)
                }
                ForEach(savedHosts) { profile in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(profile.id).font(.headline)
                        Text(profile.fingerprint)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        NavigationLink("Open terminal") { TerminalConsoleView(enrollment: profile) }
                        Button("Forget host", role: .destructive) {
                            removalCandidate = profile
                            showingRemoval = true
                        }
                    }
                }
                if let storageMessage {
                    Text(storageMessage).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Trusted hosts")
            } footer: {
                Text("Host trust stays on this device. Saving a fingerprint does not confirm the server presented it.")
            }
        }
        .navigationTitle("Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focusedField == .port {
                    Spacer()
                    Button("Next") { focusedField = .fingerprint }
                        .accessibilityIdentifier("terminal.nextFingerprint")
                }
            }
        }
        .task { loadHosts() }
        .alert("Trust this host key?", isPresented: $showingEnrollment, presenting: enrollmentCandidate) { candidate in
            Button("Enroll host") { enroll(candidate) }
            Button("Cancel", role: .cancel) {}
        } message: { candidate in
            Text("Only continue if you manage \(candidate.id) and verified this fingerprint separately:\n\n\(candidate.fingerprint)")
        }
        .alert("Forget this host?", isPresented: $showingRemoval, presenting: removalCandidate) { candidate in
            Button("Forget host", role: .destructive) { forget(candidate) }
            Button("Cancel", role: .cancel) {}
        } message: { candidate in
            Text("Remove the trusted fingerprint for \(candidate.id).")
        }
        .onChange(of: host) { _, _ in result = nil }
        .onChange(of: port) { _, _ in result = nil }
        .onChange(of: fingerprint) { _, _ in result = nil }
    }

    private func loadHosts() {
        do {
            savedHosts = try TerminalHostStore.load()
            storageMessage = nil
        } catch {
            storageMessage = "Trusted hosts could not be opened. Unlock this device and try again."
        }
    }

    private func requestEnrollment(_ endpoint: TerminalHostEndpoint) {
        do {
            let enteredHost = try TerminalHostEndpoint(host: host, port: Int(port) ?? 0)
            guard enteredHost == endpoint else { return }
            enrollmentCandidate = try EnrolledTerminalHost(endpoint: endpoint, fingerprint: fingerprint)
            showingEnrollment = true
        } catch {
            result = nil
        }
    }

    private func enroll(_ candidate: EnrolledTerminalHost) {
        do {
            savedHosts = try TerminalHostStore.enroll(candidate)
            storageMessage = "Trusted host saved."
            result = nil
            host = ""
            port = "22"
            fingerprint = ""
        } catch TerminalHostStore.Issue.alreadyEnrolled {
            storageMessage = "This host is already enrolled. To replace its key, forget it first and verify the new fingerprint separately."
        } catch TerminalHostStore.Issue.full {
            storageMessage = "You can enroll up to 32 hosts on this device."
        } catch {
            storageMessage = "The trusted host could not be saved."
        }
        enrollmentCandidate = nil
    }

    private func forget(_ candidate: EnrolledTerminalHost) {
        do {
            savedHosts = try TerminalHostStore.forget(candidate)
            storageMessage = "Trusted host forgotten."
        } catch {
            storageMessage = "The trusted host could not be removed."
        }
        removalCandidate = nil
    }

    private func validate() {
        focusedField = nil
        guard let number = Int(port), !port.isEmpty,
              port.utf8.allSatisfy({ (48...57).contains($0) }) else {
            result = .failure(.invalidEndpoint)
            return
        }
        do {
            let endpoint = try TerminalHostEndpoint(host: host, port: number)
            _ = try TerminalHostPin(endpoint: endpoint, fingerprint: fingerprint)
            result = .success(endpoint)
        } catch let issue as TerminalHostPinError {
            result = .failure(issue)
        } catch {
            result = .failure(.invalidEndpoint)
        }
    }

    private func message(for issue: TerminalHostPinError) -> String {
        switch issue {
        case .invalidEndpoint:
            return "Enter a hostname, IPv4 address, or IPv6 address without a zone or brackets, and a port from 1 to 65535."
        case .invalidFingerprint:
            return "Enter a valid OpenSSH SHA256 fingerprint, without padding."
        default:
            return "The draft could not be checked. Nothing was saved or connected."
        }
    }
}
