import CryptoKit
import Foundation
import Security
import SwiftUI
import SynapseCore

/// A short-lived, single authorization attempt. The verifier stays on this device.
struct OpenRouterAuthorization {
    let url: URL
    private let verifier: String
    private var gate = OpenRouterCodeAttempt()

    init() throws {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let address = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, address)
        }
        guard status == errSecSuccess else { throw LoginError.randomUnavailable }

        verifier = Self.base64URL(Data(bytes))
        let digest = SHA256.hash(data: Data(verifier.utf8))
        var components = URLComponents()
        components.scheme = "https"
        components.host = "openrouter.ai"
        components.path = "/auth"
        components.queryItems = [
            .init(name: "code_challenge", value: Self.base64URL(Data(digest))),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "key_label", value: "Synapse"),
            .init(name: "limit", value: "5.00"),
            .init(name: "expiration", value: "90-days"),
        ]
        guard let url = components.url else { throw LoginError.badConfiguration }
        self.url = url
    }

    mutating func prepareExchange(_ entered: String) throws -> URLRequest {
        let code: String
        do { code = try gate.claim(entered) }
        catch OpenRouterCodeAttempt.ClaimError.invalidCode { throw LoginError.invalidCode }
        catch OpenRouterCodeAttempt.ClaimError.expired { throw LoginError.expired }
        catch { throw LoginError.alreadySubmitted }

        guard let endpoint = URL(string: "https://openrouter.ai/api/v1/auth/keys") else {
            throw LoginError.badConfiguration
        }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(ExchangeInput(
            code: code, code_verifier: verifier, code_challenge_method: "S256"
        ))

        return request
    }

    static func exchange(_ request: URLRequest) async throws -> String {
        try Task.checkCancellation()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 25
        let session = URLSession(configuration: configuration, delegate: RejectExchangeRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch {
            try Task.checkCancellation()
            throw LoginError.network
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw LoginError.badResponse }
        switch http.statusCode {
        case 200..<300: break
        case 400, 401, 403, 404, 409, 410, 422: throw LoginError.rejected
        case 429: throw LoginError.rateLimited
        default: throw LoginError.badResponse
        }
        guard data.count < 65_536,
              let result = try? JSONDecoder().decode(ExchangeOutput.self, from: data),
              !result.key.isEmpty, result.key.utf8.count <= 4096,
              result.key.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil
        else { throw LoginError.badResponse }
        return result.key
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private struct ExchangeInput: Encodable {
        let code: String
        let code_verifier: String
        let code_challenge_method: String
    }

    private struct ExchangeOutput: Decodable {
        let key: String
    }
}

private final class RejectExchangeRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Never forward the authorization code or PKCE verifier to a redirect.
        completionHandler(nil)
    }
}

private enum LoginError: LocalizedError {
    case randomUnavailable, badConfiguration, invalidCode, expired, alreadySubmitted, rejected, rateLimited, network, badResponse

    var errorDescription: String? {
        switch self {
        case .randomUnavailable: return "Couldn’t start secure sign-in. Try again."
        case .badConfiguration: return "The official OpenRouter sign-in address couldn’t be loaded."
        case .invalidCode: return "Paste only the authorization code shown by OpenRouter."
        case .expired: return "This sign-in attempt expired. Start a new one."
        case .alreadySubmitted: return "This sign-in attempt has already been submitted. Start a new one."
        case .rejected: return "OpenRouter didn’t accept this code. Start a new sign-in."
        case .rateLimited: return "OpenRouter is limiting sign-in requests. Wait a moment before starting a new one."
        case .network: return "Couldn’t confirm the exchange. Check your OpenRouter keys before starting a new sign-in."
        case .badResponse: return "OpenRouter didn’t return a usable key. Check your OpenRouter key settings before trying again."
        }
    }
}

struct OpenRouterLoginSheet: View {
    let onConnected: (String) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var attempt: OpenRouterAuthorization?
    @State private var code = ""
    @State private var pendingKey: String?
    @State private var task: Task<Void, Never>?
    @State private var status: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("OpenRouter account", systemImage: "key.horizontal")
                        .font(.headline)
                    Text("Sign in on OpenRouter, then bring back the one-time code. Synapse never sees your password.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if pendingKey == nil {
                    Section("1. Authorize") {
                        Button(attempt == nil ? "Open OpenRouter" : "Open a new sign-in", systemImage: "arrow.up.right.square") {
                            begin()
                        }
                        .disabled(task != nil)
                        Text("OpenRouter prefills a $5 spend limit and 90-day expiry. Review or change these before approving. Model usage is billed to your OpenRouter account.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if attempt != nil || task != nil {
                        Section("2. Enter the one-time code") {
                            SecureField("Authorization code", text: $code)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .privacySensitive()
                                .disabled(task != nil)
                            Button {
                                exchange()
                            } label: {
                                if task != nil {
                                    HStack {
                                        ProgressView()
                                        Text("Connecting…")
                                    }
                                } else {
                                    Label("Connect OpenRouter", systemImage: "checkmark.circle")
                                }
                            }
                            .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || task != nil)
                        }
                    }
                } else {
                    Section {
                        Button("Retry saving securely", systemImage: "lock") { saveKey() }
                    }
                }
                if let status {
                    Section { Text(status).font(.footnote).foregroundStyle(.orange) }
                }
                Section {
                    Link("Manage or revoke OpenRouter keys", destination: URL(string: "https://openrouter.ai/settings/keys")!)
                }
            }
            .navigationTitle("OpenRouter sign-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { clear(); dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(task != nil || pendingKey != nil)
        .onDisappear(perform: clear)
    }

    private func begin() {
        code = ""
        status = nil
        attempt = nil
        do {
            let request = try OpenRouterAuthorization()
            attempt = request
            openURL(request.url) { accepted in
                if !accepted { status = "The browser couldn’t open OpenRouter. Try opening sign-in again." }
            }
        } catch { status = error.localizedDescription }
    }

    private func exchange() {
        guard task == nil, var attempt else { return }
        defer { code = "" }
        status = nil
        let request: URLRequest
        do {
            request = try attempt.prepareExchange(code)
        } catch LoginError.invalidCode {
            status = LoginError.invalidCode.errorDescription
            return
        } catch {
            self.attempt = nil
            status = (error as? LoginError)?.errorDescription ?? LoginError.badConfiguration.errorDescription
            return
        }
        // A valid submission consumes the attempt before any network request. Do not
        // retry a code after a timeout: the provider may already have created its key.
        self.attempt = nil
        task = Task { @MainActor in
            defer { task = nil }
            do {
                let key = try await OpenRouterAuthorization.exchange(request)
                try Task.checkCancellation()
                pendingKey = key
                saveKey()
            } catch is CancellationError {
                // Dismissal cancels the request, so no update or save is needed.
            } catch {
                status = (error as? LoginError)?.errorDescription ?? LoginError.badResponse.errorDescription
            }
        }
    }

    private func saveKey() {
        guard let pendingKey else { return }
        do {
            try onConnected(pendingKey)
            self.pendingKey = nil
            dismiss()
        } catch {
            status = "OpenRouter connected, but the key couldn’t be saved. Retry saving, or revoke the key on OpenRouter."
        }
    }

    private func clear() {
        task?.cancel()
        task = nil
        attempt = nil
        code = ""
        pendingKey = nil
    }
}

