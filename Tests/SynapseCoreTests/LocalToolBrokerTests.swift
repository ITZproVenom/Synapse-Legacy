import Foundation
import XCTest
@testable import SynapseCore

final class LocalToolBrokerTests: XCTestCase {
    private static let calculator = "integer_calculator"

    func testToolIsUnavailableWithoutExplicitApproval() async {
        let broker = LocalToolBroker()
        await assertRejection(.unavailable, broker: broker, name: Self.calculator, args: #"["add",1,2]"#)
    }

    func testUnknownToolIsDeniedAndConsumesAttempt() async {
        let broker = LocalToolBroker(allowedTools: [.integerCalculator], attemptLimit: 1)
        await assertRejection(.unavailable, broker: broker, name: "preview_card", args: #"["add",1,2]"#)
        await assertRejection(.attemptLimitReached, broker: broker, name: Self.calculator, args: #"["add",1,2]"#)
    }

    func testSupportedArithmeticIsDeterministicAndBounded() async throws {
        let broker = LocalToolBroker(allowedTools: [.integerCalculator])
        let vectors: [(String, Int64)] = [
            (#"["add",21,21]"#, 42),
            (#"["subtract",2,5]"#, -3),
            (#"["multiply",1000000000,-1000000000]"#, -1_000_000_000_000_000_000),
            (#"["divide",-7,3]"#, -2)
        ]
        for (text, expected) in vectors {
            let result = try await broker.invoke(Self.calculator, arguments: Data(text.utf8))
            XCTAssertEqual(result, expected)
        }
    }

    func testMalformedAndOversizedArgumentsAreRejected() async {
        let invalid = [
            #"{"op":"add","left":1,"right":2}"#,
            #"["sum",1,2]"#,
            #"["add",1]"#,
            #"["add",1,2,3]"#,
            #"["add","1",2]"#,
            #"["add",1.5,2]"#,
            #"["add",1000000001,2]"#,
            #"["add",1,2]"# + String(repeating: " ", count: 100)
        ]
        let broker = LocalToolBroker(allowedTools: [.integerCalculator], attemptLimit: 8)
        for text in invalid {
            await assertRejection(.invalidArguments, broker: broker, name: Self.calculator, args: text)
        }
    }

    func testZeroDivisionHasControlledError() async {
        let broker = LocalToolBroker(allowedTools: [.integerCalculator])
        await assertRejection(.divisionByZero, broker: broker, name: Self.calculator, args: #"["divide",1,0]"#)
    }

    func testConcurrentCallsCannotExceedHardLimit() async {
        let broker = LocalToolBroker(allowedTools: [.integerCalculator], attemptLimit: .max)
        let results = await withTaskGroup(of: Int.self, returning: [Int].self) { group in
            for _ in 0..<16 {
                group.addTask {
                    do {
                        let result = try await broker.invoke(Self.calculator, arguments: Data(#"["add",1,2]"#.utf8))
                        return result == 3 ? 1 : -1
                    } catch LocalToolBroker.Rejection.attemptLimitReached {
                        return 0
                    } catch {
                        return -1
                    }
                }
            }
            var results: [Int] = []
            for await result in group { results.append(result) }
            return results
        }
        XCTAssertEqual(results.sorted(), Array(repeating: 0, count: 8) + Array(repeating: 1, count: 8))
    }

    private func assertRejection(
        _ expected: LocalToolBroker.Rejection, broker: LocalToolBroker, name: String, args: String
    ) async {
        do {
            _ = try await broker.invoke(name, arguments: Data(args.utf8))
            XCTFail("Expected controlled local tool rejection")
        } catch {
            XCTAssertEqual(error as? LocalToolBroker.Rejection, expected)
        }
    }
}
