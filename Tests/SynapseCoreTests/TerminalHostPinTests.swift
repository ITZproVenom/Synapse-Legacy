import Foundation
import XCTest
@testable import SynapseCore
#if canImport(CryptoKit)
import CryptoKit
#endif

final class TerminalHostPinTests: XCTestCase {
    private let zeroFingerprint = "SHA256:" + String(repeating: "A", count: 43)

    func testEndpointNormalizationRejectsAmbiguousSyntax() throws {
        XCTAssertEqual(try TerminalHostEndpoint(host: "Dev.EXAMPLE", port: 2222),
                       try TerminalHostEndpoint(host: "dev.example", port: 2222))
        XCTAssertEqual(try TerminalHostEndpoint(host: "192.168.0.2", port: 22).host, "192.168.0.2")
        for bad in ["", "ssh://dev.example", "dev.example.", "dev..example", "dev.example:22",
                    "user@dev.example", "dev/example", "[::1]", "sécurité.example", " dev.example",
                    "-dev.example", "dev-.example", "127.1", "127.0.0.01", "127.0.0.999",
                    "2130706433", "0x7f000001", "0x7f.0.0.0x1", String(repeating: "a", count: 64)] {
            XCTAssertThrowsError(try TerminalHostEndpoint(host: bad, port: 22), bad)
        }
        for port in [-1, 0, 65_536] {
            XCTAssertThrowsError(try TerminalHostEndpoint(host: "dev.example", port: port))
        }
    }

    #if canImport(Darwin) || canImport(Glibc)
    func testIPv6EndpointNormalizesEquivalentAddressesAndKeepsExactPort() throws {
        let long = try TerminalHostEndpoint(host: "FD12:3456:789A:0000:0000:0000:0000:0002", port: 2222)
        let short = try TerminalHostEndpoint(host: "fd12:3456:789a::2", port: 2222)
        XCTAssertEqual(long, short)
        XCTAssertEqual(long.displayAddress, "[fd12:3456:789a::2]:2222")
        XCTAssertNotEqual(short, try TerminalHostEndpoint(host: "fd12:3456:789a::2", port: 22))
        for invalid in ["[fd12::2]", "fe80::1%en0", "fe80::1", "ff02::1", "::", "::ffff:c000:201",
                        "::ffff:192.0.2.1", "fd12::2\0suffix", "fd12::abcd::2"] {
            XCTAssertThrowsError(try TerminalHostEndpoint(host: invalid, port: 22))
        }
    }
    #endif

    func testOnlyCanonicalUnpaddedSHA256FingerprintsAreAccepted() throws {
        let endpoint = try TerminalHostEndpoint(host: "dev.example", port: 22)
        XCTAssertNoThrow(try TerminalHostPin(endpoint: endpoint, fingerprint: zeroFingerprint))
        for bad in [zeroFingerprint + "=", " " + zeroFingerprint, zeroFingerprint + "\n",
                    zeroFingerprint.replacingOccurrences(of: "SHA256:", with: "sha256:"),
                    "SHA256:" + String(repeating: "A", count: 42) + "B",
                    "SHA256:" + String(repeating: "A", count: 42) + "_"] {
            XCTAssertThrowsError(try TerminalHostPin(endpoint: endpoint, fingerprint: bad), bad) {
                XCTAssertEqual($0 as? TerminalHostPinError, .invalidFingerprint)
            }
        }
    }

    func testUnknownHostOrPortDeniesBeforeParsingKey() throws {
        let endpoint = try TerminalHostEndpoint(host: "dev.example", port: 22)
        let pin = try TerminalHostPin(endpoint: endpoint, fingerprint: zeroFingerprint)
        for host in [try TerminalHostEndpoint(host: "dev.example", port: 2222),
                     try TerminalHostEndpoint(host: "another.example", port: 22)] {
            XCTAssertThrowsError(try TerminalHostPin.verify(endpoint: host, approvedPin: pin, publicKeyBlob: Data())) {
                XCTAssertEqual($0 as? TerminalHostPinError, .unknownHost)
            }
        }
        XCTAssertThrowsError(try TerminalHostPin.verify(endpoint: endpoint, approvedPin: nil, publicKeyBlob: Data())) {
            XCTAssertEqual($0 as? TerminalHostPinError, .unknownHost)
        }
    }

    func testMalformedAndOversizedKeyBlobAreRejected() throws {
        let endpoint = try TerminalHostEndpoint(host: "dev.example", port: 22)
        let pin = try TerminalHostPin(endpoint: endpoint, fingerprint: zeroFingerprint)
        for blob in [Data(), Data(repeating: 0, count: 65_537),
                     Data([255, 255, 255, 255, 1, 2, 3]), Data("ssh-ed25519 AAAA".utf8),
                     Data([0, 0, 0, 2, 0, 97, 1])] {
            XCTAssertThrowsError(try TerminalHostPin.verify(endpoint: endpoint, approvedPin: pin, publicKeyBlob: blob)) {
                XCTAssertEqual($0 as? TerminalHostPinError, .invalidPublicKey)
            }
        }
    }

    #if canImport(CryptoKit)
    func testCanonicalBlobAcceptedAndChangedKeyDenied() throws {
        let endpoint = try TerminalHostEndpoint(host: "dev.example", port: 22)
        // Wire shape of an Ed25519 public-key blob, with fixture-only key bytes.
        let blob = Data([0, 0, 0, 11]) + Data("ssh-ed25519".utf8) + Data([0, 0, 0, 32]) + Data((0..<32).map { UInt8($0) })
        // Cross-checked with OpenSSH ssh-keygen -lf for this fixture public key.
        let pin = try TerminalHostPin(endpoint: endpoint,
                                      fingerprint: "SHA256:ZkAslGjFiUHdGf/WUL8rQvkib4PTvQatUV0OUQSncCA")
        XCTAssertNoThrow(try TerminalHostPin.verify(endpoint: endpoint, approvedPin: pin, publicKeyBlob: blob))
        var changed = blob
        changed[changed.count - 1] ^= 1
        XCTAssertThrowsError(try TerminalHostPin.verify(endpoint: endpoint, approvedPin: pin, publicKeyBlob: changed)) {
            XCTAssertEqual($0 as? TerminalHostPinError, .fingerprintMismatch)
        }
    }
    #endif
}
