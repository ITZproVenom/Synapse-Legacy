#if canImport(CryptoKit) && canImport(Security)
import Foundation
import XCTest
@testable import SynapseCore

final class ConversationVaultTests: XCTestCase {
    private func withFile(_ test: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SynapseVaultTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try test(directory.appendingPathComponent("history.vault"))
    }

    func testRoundTripUsesRandomNonceAndDoesNotWritePlaintext() throws {
        try withFile { file in
            var keyRequests: [Bool] = []
            let vault = ConversationVault(file: file) { createIfMissing in
                keyRequests.append(createIfMissing)
                return Data(repeating: 42, count: 32)
            }
            let original = Data("private chat sentinel that cannot be stored as plaintext".utf8)
            XCTAssertNil(try vault.load())
            XCTAssertTrue(keyRequests.isEmpty)
            try vault.save(original)
            let first = try Data(contentsOf: file)
            XCTAssertNil(first.range(of: original))
            XCTAssertEqual(try vault.load(), original)
            try vault.save(original)
            XCTAssertNotEqual(try Data(contentsOf: file), first)
            XCTAssertEqual(try vault.load(), original)
            XCTAssertEqual(keyRequests, [true, false, false, false])
        }
    }

    func testWrongOrMissingKeyNeverOverwritesExistingCiphertext() throws {
        try withFile { file in
            let correct = ConversationVault(file: file) { _ in Data(repeating: 42, count: 32) }
            let initial = Data("existing".utf8)
            try correct.save(initial)
            let encrypted = try Data(contentsOf: file)
            for wrong in [Data(), Data(repeating: 43, count: 32)] {
                let other = ConversationVault(file: file) { createIfMissing in
                    XCTAssertFalse(createIfMissing)
                    return wrong
                }
                XCTAssertThrowsError(try other.load())
                XCTAssertThrowsError(try other.save(Data()))
                XCTAssertEqual(try Data(contentsOf: file), encrypted)
            }
            XCTAssertEqual(try correct.load(), initial)
        }
    }

    func testTamperAndUnknownVersionFailClosed() throws {
        try withFile { file in
            let vault = ConversationVault(file: file) { _ in Data(repeating: 42, count: 32) }
            try vault.save(Data("original".utf8))
            let sealed = try Data(contentsOf: file)
            for index in [sealed.startIndex, sealed.index(before: sealed.endIndex)] {
                var corrupted = sealed
                corrupted[index] ^= 1
                try corrupted.write(to: file)
                XCTAssertThrowsError(try vault.load())
                XCTAssertThrowsError(try vault.save(Data("must not replace".utf8)))
                XCTAssertEqual(try Data(contentsOf: file), corrupted)
            }
        }
    }

    func testOversizedValuesAreRejectedWithoutReplacingHistory() throws {
        try withFile { file in
            let vault = ConversationVault(file: file) { _ in Data(repeating: 42, count: 32) }
            let original = Data("existing".utf8)
            try vault.save(original)
            let oversized = Data(repeating: 0, count: ConversationVault.maximumPlaintextSize + 512)
            XCTAssertThrowsError(try vault.save(oversized))
            XCTAssertEqual(try vault.load(), original)
            try oversized.write(to: file, options: .atomic)
            XCTAssertThrowsError(try vault.load())
            XCTAssertThrowsError(try vault.save(original))
        }
    }

    func testKeyProviderFailureNeverWritesPlaintext() throws {
        try withFile { file in
            let vault = ConversationVault(file: file) { _ in throw CocoaError(.fileReadNoPermission) }
            XCTAssertThrowsError(try vault.save(Data("sensitive".utf8)))
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }
}
#endif
