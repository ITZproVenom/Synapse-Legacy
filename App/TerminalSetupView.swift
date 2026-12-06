import SwiftUI
import SynapseCore

/// Validates a draft only. It neither creates a profile nor performs SSH.
struct TerminalSetupView: View {
    @State private var host = ""
    @State private var port = "22"
    @State private var fingerprint = ""
    @State private var result: Result<TerminalHostEndpoint, TerminalHostPinError>?
    private enum Field: Hashable { case host, port, fingerprint }
    @FocusState private var focusedField: Field?

    var body: some View {
        Form {
            Section {
                Text("Check the format of a host and its independently verified key fingerprint. Synapse won’t connect, request credentials, or run commands.")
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
                        }
                    case .failure(let issue):
                        Text(message(for: issue))
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("terminal.invalid")
                    }
                }
            }
        }
        .navigationTitle("SSH setup preview")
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
        .onChange(of: host) { _, _ in result = nil }
        .onChange(of: port) { _, _ in result = nil }
        .onChange(of: fingerprint) { _, _ in result = nil }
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
