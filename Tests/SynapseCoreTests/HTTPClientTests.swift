import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import SynapseCore

final class HTTPClientTests: XCTestCase {
    private let conversation = [Message("system", "policy"), Message("user", "hello")]

    private func agent(_ wire: Wire, preset: String = "custom", model: String = "example") -> Agent {
        Agent(preset: preset, name: "Agent", endpoint: "https://example.com/v1", wire: wire, model: model)
    }

    private func response(_ request: URLRequest, status: Int = 200, json: String) throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                                    headerFields: ["Content-Type": "application/json"]))
        return (Data(json.utf8), response)
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        let bytes = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    }

    func testOpenAIChatSendsExpectedRequest() async throws {
        let client = HTTPClient(key: { _ in "test" }) { request in
            XCTAssertEqual(request.url?.path, "/v1/chat/completions")
            XCTAssertEqual(request.httpMethod, "POST")
            let body = try self.body(request)
            XCTAssertEqual(body["model"] as? String, "example")
            XCTAssertEqual(body["max_completion_tokens"] as? Int, 512)
            XCTAssertEqual(body["store"] as? Bool, false)
            XCTAssertEqual((body["messages"] as? [[String: String]])?.map { $0["role"] }, ["system", "user"])
            return try self.response(request, json: #"{"choices":[{"message":{"content":"chat answer"}}]}"#)
        }
        let output = try await client.complete(agent(.openAI, preset: "openai"), messages: conversation, maxTokens: 512)
        XCTAssertEqual(output, "chat answer")
    }

    func testAnthropicJoinsTextBlocks() async throws {
        let client = HTTPClient(key: { _ in "test" }) { request in
            XCTAssertEqual(request.url?.path, "/v1/messages")
            let body = try self.body(request)
            XCTAssertEqual(body["system"] as? String, "policy")
            XCTAssertEqual(body["max_tokens"] as? Int, 512)
            XCTAssertEqual((body["messages"] as? [[String: String]])?.map { $0["role"] }, ["user"])
            return try self.response(request, json: #"{"content":[{"type":"thinking","text":"private thought"},{"type":"text","text":"a"},{"type":"text","text":"b"}]}"#)
        }
        let output = try await client.complete(agent(.anthropic), messages: conversation, maxTokens: 512)
        XCTAssertEqual(output, "a\nb")
    }

    func testGeminiFiltersThoughtsAndNormalizesModelPath() async throws {
        let client = HTTPClient(key: { _ in "test" }) { request in
            XCTAssertEqual(request.url?.path, "/v1/models/gemini-test:generateContent")
            let body = try self.body(request)
            XCTAssertEqual((body["generationConfig"] as? [String: Int])?["maxOutputTokens"], 512)
            return try self.response(request, json: #"{"candidates":[{"content":{"parts":[{"thought":true,"text":"hidden"},{"text":"visible"}]}}]}"#)
        }
        let output = try await client.complete(agent(.gemini, model: "models/gemini-test"), messages: conversation, maxTokens: 512)
        XCTAssertEqual(output, "visible")
    }

    func testResponsesUsesNoStorageAndExtractsOutputText() async throws {
        let client = HTTPClient(key: { _ in "test" }) { request in
            XCTAssertEqual(request.url?.path, "/v1/responses")
            let body = try self.body(request)
            XCTAssertEqual(body["store"] as? Bool, false)
            XCTAssertEqual(body["max_output_tokens"] as? Int, 512)
            XCTAssertEqual(body["instructions"] as? String, "policy")
            return try self.response(request, json: #"{"output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"response"}]}]}"#)
        }
        let output = try await client.complete(agent(.responses), messages: conversation, maxTokens: 512)
        XCTAssertEqual(output, "response")
    }

    func testGeminiModelDiscoveryFiltersNonGenerationAndDeduplicates() async throws {
        let client = HTTPClient(key: { _ in "test" }) { request in
            XCTAssertEqual(request.url?.path, "/v1/models")
            XCTAssertEqual(request.httpMethod, "GET")
            return try self.response(request, json: #"{"models":[{"name":"models/m1","supportedGenerationMethods":["generateContent"]},{"name":"models/embedding","supportedGenerationMethods":["embedContent"]},{"name":"models/m1"}]}"#)
        }
        let models = try await client.models(agent(.gemini))
        XCTAssertEqual(models, ["m1"])
    }

    func testRateLimitDoesNotRevealUpstreamBody() async throws {
        let client = HTTPClient(key: { _ in "test" }) { request in
            try self.response(request, status: 429, json: #"{"error":"sensitive output"}"#)
        }
        do {
            _ = try await client.complete(agent(.openAI), messages: conversation, maxTokens: 512)
            XCTFail("Expected a rate limit")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("rate limit"))
            XCTAssertFalse(error.localizedDescription.contains("sensitive"))
        }
    }
}
