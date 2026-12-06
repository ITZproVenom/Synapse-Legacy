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

    func testSavedAntigravityIsBlockedBeforeReadingCredentialsOrSending() async {
        XCTAssertTrue(Preset.all.contains { $0.id == "antigravity" })
        XCTAssertFalse(Preset.availableForInference.contains { $0.id == "antigravity" })
        XCTAssertTrue(Preset.availableForInference.contains { $0.id == "openrouter" })

        let saved = agent(.openAI, preset: "antigravity")
        let client = HTTPClient(key: { _ in
            XCTFail("Disabled Antigravity connection must not read the saved credential")
            return "fixture-unused"
        }) { _ in
            XCTFail("Disabled Antigravity connection must not reach transport")
            throw CoreError("Unexpected transport")
        }
        do {
            _ = try await client.models(saved)
            XCTFail("Antigravity discovery should fail")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Antigravity isn’t connected"))
        }
        do {
            _ = try await client.complete(saved, messages: conversation, maxTokens: 32)
            XCTFail("Antigravity completion should fail")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Antigravity isn’t connected"))
        }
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

    func testUnsolicitedToolCallsDoNotBecomeProviderText() async {
        let fixtures: [(Wire, String)] = [
            (.openAI, #"{"choices":[{"message":{"content":null,"tool_calls":[{"type":"function","function":{"name":"preview_card","arguments":"{}"}}]}}]}"#),
            (.anthropic, #"{"content":[{"type":"tool_use","id":"fixture","name":"preview_card","input":{}}]}"#),
            (.gemini, #"{"candidates":[{"content":{"parts":[{"functionCall":{"name":"preview_card","args":{}}}]}}]}"#),
            (.responses, #"{"output":[{"type":"function_call","name":"preview_card","arguments":"{}","call_id":"fixture"}]}"#)
        ]
        for (wire, fixture) in fixtures {
            let client = HTTPClient(key: { _ in "" }) { request in
                let body = try self.body(request)
                for field in ["tools", "tool_choice", "functions", "function_call", "toolConfig"] {
                    XCTAssertNil(body[field], "\(wire) should not advertise tool capability")
                }
                return try self.response(request, json: fixture)
            }
            do {
                _ = try await client.complete(agent(wire), messages: conversation, maxTokens: 32)
                XCTFail("\(wire) treated a structured tool call as model text")
            } catch {
                XCTAssertTrue(error.localizedDescription.hasPrefix("No text returned by provider"), "\(wire)")
                XCTAssertFalse(error.localizedDescription.contains("preview_card"), "\(wire)")
            }
        }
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

    func testCredentialEchoIsRedactedAcrossWires() async throws {
        let secret = "synthetic-credential-adapter-marker"
        let echo = "before \(secret) between \(secret) after"
        let fixtures: [(Wire, String)] = [
            (.openAI, #"{"choices":[{"message":{"content":"\#(echo)"}}]}"#),
            (.anthropic, #"{"content":[{"type":"text","text":"\#(echo)"}]}"#),
            (.gemini, #"{"candidates":[{"content":{"parts":[{"text":"\#(echo)"}]}}]}"#),
            (.responses, #"{"output":[{"content":[{"type":"output_text","text":"\#(echo)"}]}]}"#)
        ]
        for (wire, fixture) in fixtures {
            let client = HTTPClient(key: { _ in secret }) { request in
                switch wire {
                case .openAI, .responses:
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(secret)")
                case .anthropic:
                    XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), secret)
                case .gemini:
                    XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), secret)
                }
                return try self.response(request, json: fixture)
            }
            let output = try await client.complete(agent(wire), messages: conversation, maxTokens: 512)
            XCTAssertEqual(output, "before [credential redacted] between [credential redacted] after")
        }
    }

    func testCredentialEchoNeverReachesTheLeadInPeerEvidence() async throws {
        let secret = "synthetic-credential-peer-marker"
        let lead = agent(.openAI, model: "lead")
        let specialist = agent(.anthropic, model: "reviewer")
        let client = HTTPClient(key: { $0 == specialist.id ? secret : "" }) { request in
            if request.url?.path == "/v1/messages" {
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), secret)
                return try self.response(request, json: #"{"content":[{"type":"text","text":"finding \#(secret) retained"}]}"#)
            }
            let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertFalse(body.contains(secret))
            XCTAssertTrue(body.contains("finding [credential redacted] retained"))
            return try self.response(request, json: #"{"choices":[{"message":{"content":"safe synthesis"}}]}"#)
        }
        let answer = try await Collective(client: client).run(prompt: "Test handoff", agents: [lead, specialist], mode: .parallel) { event in
            XCTAssertFalse(event.text.contains(secret))
        }
        XCTAssertEqual(answer, "safe synthesis")
    }

    func testModelDiscoveryDropsCredentialBearingIDs() async throws {
        let secret = "synthetic-discovery-marker"
        let client = HTTPClient(key: { _ in secret }) { request in
            return try self.response(request, json: #"{"data":[{"id":"valid-model"},{"id":"model-\#(secret)"}]}"#)
        }
        let models = try await client.models(agent(.openAI))
        XCTAssertEqual(models, ["valid-model"])
    }

    func testPlaintextProviderRequiresKeylessLoopbackBeforeTransport() async {
        let blocked: [(endpoint: String, credential: String)] = [
            ("http://localhost:11434/v1", "fixture-key"),
            ("http://127.0.0.1:11434/v1", "fixture-key"),
            ("http://[::1]:11434/v1", "fixture-key"),
            ("http://192.168.1.30:11434/v1", ""),
            ("http://172.16.1.30:11434/v1", ""),
            ("http://10.0.0.30:11434/v1", ""),
            ("http://[fd00::2]:11434/v1", ""),
            ("http://model.local:11434/v1", ""),
            ("http://127.0.0.2:11434/v1", ""),
            ("http://localhost.example.org/v1", ""),
            ("https://user:secret@example.org/v1", ""),
            ("https://example.org/v1?key=secret", ""),
            ("https://example.org/v1#secret", "")
        ]
        for (endpoint, credential) in blocked {
            var target = agent(.openAI, preset: "ollama")
            target.endpoint = endpoint
            let expected = HTTPClient.endpointIssue(endpoint, hasCredential: !credential.isEmpty)
            XCTAssertNotNil(expected, endpoint)
            let client = HTTPClient(key: { _ in credential }) { _ in
                XCTFail("A rejected endpoint must not reach transport: \(endpoint)")
                throw CoreError("Unexpected request")
            }
            do {
                _ = try await client.complete(target, messages: conversation, maxTokens: 32)
                XCTFail("Expected an invalid endpoint error: \(endpoint)")
            } catch {
                XCTAssertEqual(error.localizedDescription, expected, endpoint)
            }
        }
    }

    func testKeylessLoopbackAndHTTPSLANReachTransport() async throws {
        for endpoint in ["http://localhost:11434/v1", "http://127.0.0.1:11434/v1", "http://[::1]:11434/v1",
                         "https://model.local/v1", "https://192.168.1.30/v1"] {
            XCTAssertNil(HTTPClient.endpointIssue(endpoint, hasCredential: false), endpoint)
            var target = agent(.openAI, preset: "ollama")
            target.endpoint = endpoint
            let expectedURL = try XCTUnwrap(URL(string: endpoint)).appendingPathComponent("chat").appendingPathComponent("completions")
            let client = HTTPClient(key: { _ in "" }) { request in
                XCTAssertEqual(request.url, expectedURL)
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                XCTAssertNil(request.value(forHTTPHeaderField: "x-api-key"))
                XCTAssertNil(request.value(forHTTPHeaderField: "x-goog-api-key"))
                return try self.response(request, json: #"{"choices":[{"message":{"content":"fixture"}}]}"#)
            }
            let output = try await client.complete(target, messages: conversation, maxTokens: 32)
            XCTAssertEqual(output, "fixture")
        }
    }

    func testProviderRedirectIsRejectedEvenWithSuccessShapedBody() async throws {
        let target = agent(.openAI)
        let targetID = target.id
        let marker = "synthetic-redirect-credential"
        let client = HTTPClient(key: { id in
            XCTAssertEqual(id, targetID)
            return marker
        }) { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "example.com")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(marker)")
            let redirect = try XCTUnwrap(HTTPURLResponse(
                url: url, statusCode: 307, httpVersion: "HTTP/1.1",
                headerFields: ["Location": "https://other.example.org/v1/chat/completions"]
            ))
            return (Data(#"{"choices":[{"message":{"content":"redirect body must stay hidden"}}]}"#.utf8), redirect)
        }
        do {
            _ = try await client.complete(target, messages: conversation, maxTokens: 32)
            XCTFail("A redirect must not become a model response")
        } catch {
            XCTAssertEqual(error.localizedDescription,
                           "The provider redirected the request. Use the final HTTPS base URL instead.")
        }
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
