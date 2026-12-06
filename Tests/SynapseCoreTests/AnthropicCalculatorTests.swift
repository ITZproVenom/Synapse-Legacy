import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import SynapseCore

final class AnthropicCalculatorTests: XCTestCase {
    private actor Script {
        let replies: [String]
        var requests: [URLRequest] = []

        init(_ replies: [String]) { self.replies = replies }

        func reply(_ request: URLRequest) throws -> (Data, URLResponse) {
            let index = requests.count
            requests.append(request)
            guard index < replies.count else { throw CoreError("Unexpected test request") }
            let url = try XCTUnwrap(request.url)
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(replies[index].utf8), response)
        }
    }

    private static let key = "fixture-synthetic-api-key"
    private static let messages = [Message("system", "Solve the task"), Message("user", "What is 6 times 7?")]
    private static let toolBlock = #"{"type":"tool_use","id":"toolu_fixture","name":"integer_calculator","input":{"operation":"multiply","left":6,"right":7}}"#
    private static let toolResponse = #"{"stop_reason":"tool_use","content":[\#(toolBlock)]}"#
    private static let directToolResponse = toolResponse.replacingOccurrences(of: #""type":"tool_use","id""#,
        with: #""type":"tool_use","caller":{"type":"direct"},"id""#)
    private static let final = #"{"stop_reason":"end_turn","content":[{"type":"text","text":"The result is 42."}]}"#

    private func agent(wire: Wire = .anthropic, endpoint: String = "https://api.anthropic.com/v1") -> Agent {
        Agent(preset: "anthropic", name: "Claude", endpoint: endpoint, wire: wire, model: "fixture")
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testOptInUsesOneCalculatorAndOneFollowUp() async throws {
        let script = Script([Self.directToolResponse, Self.final])
        let client = HTTPClient(key: { _ in Self.key }, transport: { try await script.reply($0) })
        let answer = try await client.completeWithAnthropicCalculator(agent(), messages: Self.messages, maxTokens: 32)
        XCTAssertEqual(answer, "The result is 42.")
        let requests = await script.requests
        XCTAssertEqual(requests.count, 2)
        let first = try body(XCTUnwrap(requests.first))
        let secondRequest = try XCTUnwrap(requests.last)
        let second = try body(secondRequest)
        XCTAssertEqual(secondRequest.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(secondRequest.value(forHTTPHeaderField: "x-api-key"), Self.key)
        let tools = try XCTUnwrap(first["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.count, 1)
        XCTAssertEqual(tools.first?["name"] as? String, "integer_calculator")
        XCTAssertEqual((first["tool_choice"] as? [String: Any])?["disable_parallel_tool_use"] as? Bool, true)
        XCTAssertEqual((second["tool_choice"] as? [String: String])?["type"], "none")

        let input = try XCTUnwrap(second["messages"] as? [[String: Any]])
        XCTAssertEqual(input.compactMap { $0["role"] as? String }, ["user", "assistant", "user"])
        let replay = try XCTUnwrap(input[1]["content"] as? [[String: Any]])
        XCTAssertEqual(replay.first?["id"] as? String, "toolu_fixture")
        let result = try XCTUnwrap(input[2]["content"] as? [[String: String]])
        XCTAssertEqual(result, [["type": "tool_result", "tool_use_id": "toolu_fixture", "content": "42"]])
        XCTAssertFalse(String(decoding: try XCTUnwrap(secondRequest.httpBody), as: UTF8.self).contains(Self.key))
    }

    func testTextOnlyAndOrdinaryCompletionRemainSingleRequest() async throws {
        let script = Script([Self.final, Self.final])
        let client = HTTPClient(key: { _ in Self.key }, transport: { try await script.reply($0) })
        let calculator = try await client.completeWithAnthropicCalculator(agent(), messages: Self.messages, maxTokens: 32)
        let ordinary = try await client.complete(agent(), messages: Self.messages, maxTokens: 32)
        XCTAssertEqual(calculator, ordinary)
        let requests = await script.requests
        XCTAssertEqual(requests.count, 2)
        let plain = try body(XCTUnwrap(requests.last))
        XCTAssertNil(plain["tools"])
        XCTAssertNil(plain["tool_choice"])
    }

    func testUnrecognizedMalformedAndAmbiguousCallsNeverFollowUp() async {
        let block = Self.toolBlock
        let rejected = [
            block.replacingOccurrences(of: "integer_calculator", with: "unavailable_tool"),
            block.replacingOccurrences(of: "toolu_fixture", with: "invalid/identifier"),
            block.replacingOccurrences(of: #""left":6"#, with: #""left":1000000001"#),
            block.replacingOccurrences(of: #""left":6"#, with: #""left":6.5"#),
            block.replacingOccurrences(of: #""left":6"#, with: #""left":true"#),
            block.replacingOccurrences(of: #""left":6"#, with: #""left":6,"unexpected":1"#),
            block.replacingOccurrences(of: #""right":7"#, with: #""right":0"#)
                .replacingOccurrences(of: "multiply", with: "divide"),
            block.replacingOccurrences(of: #""type":"tool_use","id""#,
                with: #""type":"tool_use","caller":{"type":"code_execution_20250825","tool_id":"fixture"},"id""#),
            block + "," + block,
            #"{"type":"text","text":"\#(Self.key)"},\#(block)"#,
            block.replacingOccurrences(of: "toolu_fixture", with: Self.key)
        ]
        for blocks in rejected {
            let script = Script([#"{"stop_reason":"tool_use","content":[\#(blocks)]}"#])
            let client = HTTPClient(key: { _ in Self.key }, transport: { try await script.reply($0) })
            do {
                _ = try await client.completeWithAnthropicCalculator(agent(), messages: Self.messages, maxTokens: 32)
                XCTFail("An invalid tool request should fail")
            } catch {
                XCTAssertFalse(error.localizedDescription.contains(Self.key))
            }
            let requests = await script.requests
            XCTAssertEqual(requests.count, 1)
        }
    }

    func testSecondToolRequestIsRejectedWithoutThirdRequest() async {
        let script = Script([Self.toolResponse, Self.toolResponse])
        let client = HTTPClient(key: { _ in Self.key }, transport: { try await script.reply($0) })
        do {
            _ = try await client.completeWithAnthropicCalculator(agent(), messages: Self.messages, maxTokens: 32)
            XCTFail("A second tool request should fail")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("supported text answer"))
        }
        let requests = await script.requests
        XCTAssertEqual(requests.count, 2)
    }

    func testOtherEndpointAndWireDoNotReadKeyOrSend() async {
        let client = HTTPClient(key: { _ in
            XCTFail("Unsupported endpoint read a credential")
            return Self.key
        }, transport: { _ in
            XCTFail("Unsupported endpoint reached transport")
            throw CoreError("Unexpected test request")
        })
        for unsupported in [agent(wire: .openAI), agent(endpoint: "https://example.invalid/v1")] {
            do {
                _ = try await client.completeWithAnthropicCalculator(unsupported, messages: Self.messages, maxTokens: 32)
                XCTFail("The calculator should be available only on the official Anthropic wire")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("official Anthropic"))
            }
        }
    }

    func testCancellationAfterProviderReplyPreventsFollowUp() async {
        let script = Script([Self.toolResponse])
        let client = HTTPClient(key: { _ in Self.key }, transport: { request in
            let reply = try await script.reply(request)
            withUnsafeCurrentTask { $0?.cancel() }
            return reply
        })
        let target = agent()
        let task = Task {
            try await client.completeWithAnthropicCalculator(target, messages: Self.messages, maxTokens: 32)
        }
        do {
            _ = try await task.value
            XCTFail("Cancellation should stop the tool round")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        let requests = await script.requests
        XCTAssertEqual(requests.count, 1)
    }
}
