import Foundation
import SynapseCore

/// Reads one public reference explicitly supplied by the person. This is
/// not an open URL fetcher or a model tool. No HTML or child requests run.
enum WikipediaSourceReader {
    enum Failure: LocalizedError {
        case unsupportedAddress, unavailable, responseTooLarge, unusableArticle

        var errorDescription: String? {
            switch self {
            case .unsupportedAddress: return "Enter an English Wikipedia article link."
            case .unavailable: return "The public article could not be loaded."
            case .responseTooLarge: return "This article summary is too large to open."
            case .unusableArticle: return "Wikipedia did not return an article summary for that link."
            }
        }
    }

    private struct Summary: Decodable {
        let type: String?
        let title: String
        let extract: String
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func read(_ link: String) async throws -> ModelBrowserDocument {
        let address = try checkedAddress(link)
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: address.api)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Synapse-iOS/0.1 (https://github.com/ITZproVenom/Synapse)", forHTTPHeaderField: "User-Agent")
        let (stream, response): (URLSession.AsyncBytes, URLResponse)
        do { (stream, response) = try await session.bytes(for: request) }
        catch { try Task.checkCancellation(); throw Failure.unavailable }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == address.api, http.mimeType == "application/json" else { throw Failure.unavailable }
        let cap = 96 * 1024
        guard response.expectedContentLength <= Int64(cap) else { throw Failure.responseTooLarge }
        var data = Data()
        for try await byte in stream {
            guard data.count < cap else { throw Failure.responseTooLarge }
            data.append(byte)
        }
        try Task.checkCancellation()
        guard let summary = try? JSONDecoder().decode(Summary.self, from: data),
              summary.type == "standard",
              !summary.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !summary.extract.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw Failure.unusableArticle }
        return ModelBrowserDocument(finalAddress: address.article.absoluteString,
                                    title: String(summary.title.prefix(180)),
                                    untrustedText: String(summary.extract.prefix(2600)), links: [])
    }

    private static func checkedAddress(_ link: String) throws -> (article: URL, api: URL) {
        let raw = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let allowed = try? ModelBrowserAddress(raw),
              let components = URLComponents(url: allowed.url, resolvingAgainstBaseURL: false),
              components.host == "en.wikipedia.org",
              components.percentEncodedPath.hasPrefix("/wiki/"),
              let title = String(components.percentEncodedPath.dropFirst(5)).removingPercentEncoding,
              (1...240).contains(title.utf8.count), title != ".", title != "..",
              title.rangeOfCharacter(from: CharacterSet.controlCharacters.union(
                CharacterSet(charactersIn: "/\\?#:%")
              )) == nil else { throw Failure.unsupportedAddress }
        let segment = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encoded = title.addingPercentEncoding(withAllowedCharacters: segment),
              let api = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/" + encoded)
        else { throw Failure.unsupportedAddress }
        return (allowed.url, api)
    }
}
