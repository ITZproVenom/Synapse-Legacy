import XCTest
@testable import SynapseCore

final class OpenRouterCodeAttemptTests: XCTestCase {
    func testMalformedInputDoesNotConsumeAttemptAndDoesNotEscapeInError() throws {
        let started = ContinuousClock().now
        var attempt = OpenRouterCodeAttempt(started: started)
        for invalid in [" ", "bad code", "bad\u{0000}code", String(repeating: "x", count: 4097)] {
            XCTAssertThrowsError(try attempt.claim(invalid, now: started)) {
                XCTAssertEqual($0 as? OpenRouterCodeAttempt.ClaimError, .invalidCode)
            }
        }
        XCTAssertEqual(try attempt.claim("   fixture-code\n", now: started), "fixture-code")
    }

    func testAttemptIsConsumedBeforeAnExchangeCanStart() throws {
        let started = ContinuousClock().now
        var attempt = OpenRouterCodeAttempt(started: started)
        XCTAssertEqual(try attempt.claim("first-fixture", now: started), "first-fixture")
        XCTAssertThrowsError(try attempt.claim("second-fixture", now: started)) {
            XCTAssertEqual($0 as? OpenRouterCodeAttempt.ClaimError, .alreadySubmitted)
        }
    }

    func testExpiryAtTenMinutes() throws {
        let started = ContinuousClock().now
        var attempt = OpenRouterCodeAttempt(started: started)
        XCTAssertThrowsError(try attempt.claim("fixture-code", now: started.advanced(by: .seconds(600)))) {
            XCTAssertEqual($0 as? OpenRouterCodeAttempt.ClaimError, .expired)
        }
        XCTAssertEqual(try attempt.claim("fixture-code", now: started.advanced(by: .seconds(599))), "fixture-code")
    }
}

