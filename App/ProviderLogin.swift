import AuthenticationServices
import CryptoKit
import Foundation
import Security
import SwiftUI
import SynapseCore
import UIKit

/// A short-lived, single authorization attempt. The verifier stays on this device.
struct OpenRouterAuthorization {
    let url: URL
    private let verifier: String
    private let state: String
    static let callbackScheme = "app.synapse.collective.auth"
    private static let callbackHost = "openrouter"
    private static let callbackPath = "/oauth"
    private var gate = OpenRouterCodeAttempt()

    init() throws {
        verifier = try Self.randomToken()
        state = try Self.randomToken()
        var callback = URLComponents()
        callback.scheme = Self.callbackScheme
        callback.host = Self.callbackHost
        callback.path = Self.callbackPath
        callback.queryItems = [.init(name: "state", value: state)]
        guard let callbackURL = callback.url else { throw LoginError.badConfiguration }
        let digest = SHA256.hash(data: Data(verifier.utf8))
        var components = URLComponents()
        components.scheme = "https"
        components.host = "openrouter.ai"
        components.path = "/auth"
        components.queryItems = [
            .init(name: "callback_url", value: callbackURL.absoluteString),
            .init(name: "code_challenge", value: Self.base64URL(Data(digest))),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "key_label", value: "Synapse"),
            .init(name: "limit", value: "5.00"),
            .init(name: "expiration", value: "90-days"),
        ]
        guard let url = components.url else { throw LoginError.badConfiguration }
        self.url = url
    }

    mutating func prepareExchange(_ callback: URL) throws -> URLRequest {
        guard callback.absoluteString.utf8.count <= 8192,
              let components = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              components.scheme == Self.callbackScheme, components.host == Self.callbackHost,
              components.percentEncodedPath == Self.callbackPath,
              components.user == nil, components.password == nil, components.port == nil,
              components.fragment == nil,
              let fields = components.queryItems, fields.count == 2,
              fields.filter({ $0.name == "state" }).map(\.value) == [state],
              fields.filter({ $0.name == "code" }).count == 1,
              let returnedCode = fields.first(where: { $0.name == "code" })?.value
        else { throw LoginError.invalidCallback }
        let code: String
        do { code = try gate.claim(returnedCode) }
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

    private static func randomToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let address = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, address)
        }
        guard status == errSecSuccess else { throw LoginError.randomUnavailable }
        return base64URL(Data(bytes))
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
    case randomUnavailable, badConfiguration, invalidCallback, invalidCode, expired, alreadySubmitted, rejected, rateLimited, network, badResponse

    var errorDescription: String? {
        switch self {
        case .randomUnavailable: return "Couldn’t start secure sign-in. Try again."
        case .badConfiguration: return "The official OpenRouter sign-in address couldn’t be loaded."
        case .invalidCallback, .invalidCode: return "The sign-in response didn’t match this request. Start a fresh sign-in."
        case .expired: return "This sign-in attempt expired. Start a new one."
        case .alreadySubmitted: return "This sign-in attempt has already been submitted. Start a new one."
        case .rejected: return "OpenRouter didn’t accept this code. Start a new sign-in."
        case .rateLimited: return "OpenRouter is limiting sign-in requests. Wait a moment before starting a new one."
        case .network: return "Couldn’t confirm the exchange. Check your OpenRouter keys before starting a new sign-in."
        case .badResponse: return "OpenRouter didn’t return a usable key. Check your OpenRouter key settings before trying again."
        }
    }
}

@MainActor
private final class OpenRouterBrowserSession: NSObject, ObservableObject,
                                               ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var window: UIWindow?
    private var generation: UUID?

    func begin(_ url: URL, then complete: @escaping @MainActor (URL?, Error?) -> Void) -> Bool {
        guard session == nil,
              let anchor = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .filter({ $0.activationState == .foregroundActive })
                .compactMap(\.keyWindow).first else { return false }
        let id = UUID()
        generation = id
        window = anchor
        let session = ASWebAuthenticationSession(url: url,
                          callbackURLScheme: OpenRouterAuthorization.callbackScheme) { [weak self] callback, error in
            Task { @MainActor in
                guard let self, self.generation == id else { return }
                self.clear()
                complete(callback, error)
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = true
        self.session = session
        guard session.start() else { clear(); return false }
        return true
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // A scene and attached key window are required before starting.
        window ?? ASPresentationAnchor()
    }

    func cancel() {
        let current = session
        clear()
        current?.cancel()
    }

    private func clear() {
        generation = nil
        session = nil
        window = nil
    }
}

struct OpenRouterLoginSheet: View {
    let onConnected: (String) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser = OpenRouterBrowserSession()
    @State private var attempt: OpenRouterAuthorization?
    @State private var pendingKey: String?
    @State private var task: Task<Void, Never>?
    @State private var status: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("OpenRouter account", systemImage: "key.horizontal")
                        .font(.headline)
                    Text("Approve access on OpenRouter and return to Synapse automatically. Synapse never receives your password.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Section {
                    if pendingKey != nil {
                        Button("Retry adding authorization", systemImage: "lock") { applyKey() }
                    } else if task != nil {
                        HStack { ProgressView(); Text("Finishing sign-in…") }
                    } else {
                        Button("Sign in on OpenRouter", systemImage: "arrow.up.right.square", action: begin)
                            .disabled(attempt != nil)
                    }
                    Text("Review the spending limit and expiry before approving. Model usage is billed to your OpenRouter account. You can use an API key instead.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let status {
                    Section { Text(status).font(.footnote).foregroundStyle(.orange) }
                }
                Section {
                    Link("Manage or revoke OpenRouter keys",
                         destination: URL(string: "https://openrouter.ai/settings/keys")!)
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
        .interactiveDismissDisabled(attempt != nil || task != nil || pendingKey != nil)
        .onDisappear(perform: clear)
    }

    private func begin() {
        guard attempt == nil, task == nil, pendingKey == nil else { return }
        status = nil
        do {
            let authorization = try OpenRouterAuthorization()
            attempt = authorization
            if !browser.begin(authorization.url, then: finishBrowser) {
                attempt = nil
                status = "The sign-in window couldn’t open. Try again or paste an OpenRouter API key instead."
            }
        } catch { status = error.localizedDescription }
    }

    private func finishBrowser(_ callback: URL?, _ error: Error?) {
        guard var attempt else { return }
        self.attempt = nil
        if let webError = error as? ASWebAuthenticationSessionError, webError.code == .canceledLogin {
            status = "Sign-in canceled. You can try again."
            return
        }
        guard error == nil, let callback else {
            status = "OpenRouter didn’t return to Synapse. Try again or paste an OpenRouter API key instead."
            return
        }

        let request: URLRequest
        do { request = try attempt.prepareExchange(callback) }
        catch { status = (error as? LoginError)?.errorDescription ?? LoginError.invalidCallback.errorDescription; return }

        task = Task { @MainActor in
            defer { task = nil }
            do {
                let key = try await OpenRouterAuthorization.exchange(request)
                try Task.checkCancellation()
                pendingKey = key
                applyKey()
            } catch is CancellationError {
                // Dismissal cancels the request, so no update or save is needed.
            } catch {
                status = (error as? LoginError)?.errorDescription ?? LoginError.badResponse.errorDescription
            }
        }
    }

    private func applyKey() {
        guard let pendingKey else { return }
        do {
            try onConnected(pendingKey)
            self.pendingKey = nil
            dismiss()
        } catch {
            status = "The key couldn’t be added to this connection. Retry, or revoke it on OpenRouter."
        }
    }

    private func clear() {
        browser.cancel()
        task?.cancel()
        task = nil
        attempt = nil
        pendingKey = nil
    }
}
