import Foundation
import XCTest
@testable import SynapseCore

final class ConversationHistoryMigrationTests: XCTestCase {
    private enum TestError: Error, Equatable { case invalidHistory, vaultLocked, write, cleanup }
    private let valid = Data("[\"hello\"]".utf8)
    private let another = Data("[\"different\"]".utf8)

    func testFreshMigrationVerifiesIdenticalReadbackBeforeCleanup() throws {
        var legacy: Data? = valid
        var encrypted: Data?
        var operations: [String] = []
        let result = try ConversationHistoryMigration.run(
            readLegacy: { operations.append("read legacy"); return legacy },
            removeLegacy: { operations.append("remove legacy"); legacy = nil },
            loadEncrypted: { operations.append("read vault"); return encrypted },
            saveEncrypted: { operations.append("save vault"); encrypted = $0 },
            validate: validate
        )
        XCTAssertEqual(result, .migrated)
        XCTAssertNil(legacy)
        XCTAssertEqual(encrypted, valid)
        XCTAssertEqual(operations, ["read legacy", "read vault", "save vault", "read vault", "read legacy", "remove legacy"])
    }

    func testAbsentLegacyNeverWritesOrCleansUp() throws {
        for (encrypted, expected) in [(nil, ConversationHistoryMigration.Outcome.nothingToMigrate), (Optional(valid), .alreadyEncrypted)] {
            let result = try ConversationHistoryMigration.run(
                readLegacy: { nil }, removeLegacy: { XCTFail("no cleanup warranted") },
                loadEncrypted: { encrypted }, saveEncrypted: { _ in XCTFail("no save warranted") },
                validate: validate
            )
            XCTAssertEqual(result, expected)
        }
    }

    func testRetryWithExactDuplicateChecksValidityAndDoesNotRewrite() throws {
        var legacy: Data? = valid
        let result = try ConversationHistoryMigration.run(
            readLegacy: { legacy }, removeLegacy: { legacy = nil },
            loadEncrypted: { valid }, saveEncrypted: { _ in XCTFail("must not rewrite") }, validate: validate
        )
        XCTAssertEqual(result, .removedVerifiedLegacyCopy)
        XCTAssertNil(legacy)
    }

    func testDifferingOrInvalidExistingContentsNeverRewriteOrErase() {
        for (existing, expected) in [
            (another, ConversationHistoryMigration.MigrationError.conflictingHistories as Error),
            (Data("not JSON".utf8), TestError.invalidHistory as Error)
        ] {
            XCTAssertThrowsError(try ConversationHistoryMigration.run(
                readLegacy: { valid }, removeLegacy: { XCTFail("must keep legacy") },
                loadEncrypted: { existing }, saveEncrypted: { _ in XCTFail("must keep encrypted copy") }, validate: validate
            )) { error in
                if let conflict = expected as? ConversationHistoryMigration.MigrationError {
                    XCTAssertEqual(error as? ConversationHistoryMigration.MigrationError, conflict)
                } else {
                    XCTAssertEqual(error as? TestError, expected as? TestError)
                }
            }
        }
    }

    func testInvalidLegacyAndLockedVaultNeverWriteOrErase() {
        XCTAssertThrowsError(try ConversationHistoryMigration.run(
            readLegacy: { Data("invalid".utf8) }, removeLegacy: { XCTFail("must keep legacy") },
            loadEncrypted: { nil }, saveEncrypted: { _ in XCTFail("must not save invalid history") }, validate: validate
        )) { XCTAssertEqual($0 as? TestError, .invalidHistory) }
        XCTAssertThrowsError(try ConversationHistoryMigration.run(
            readLegacy: { valid }, removeLegacy: { XCTFail("must keep legacy") },
            loadEncrypted: { throw TestError.vaultLocked }, saveEncrypted: { _ in XCTFail("must not replace vault") }, validate: validate
        )) { XCTAssertEqual($0 as? TestError, .vaultLocked) }
    }

    func testFailedSaveOrReadbackNeverEraseLegacy() {
        XCTAssertThrowsError(try ConversationHistoryMigration.run(
            readLegacy: { valid }, removeLegacy: { XCTFail("must keep legacy") },
            loadEncrypted: { nil }, saveEncrypted: { _ in throw TestError.write }, validate: validate
        )) { XCTAssertEqual($0 as? TestError, .write) }

        for wrong: Data? in [nil, another] {
            var saved = false
            XCTAssertThrowsError(try ConversationHistoryMigration.run(
                readLegacy: { valid }, removeLegacy: { XCTFail("must keep legacy") },
                loadEncrypted: { saved ? wrong : nil }, saveEncrypted: { _ in saved = true }, validate: validate
            )) { XCTAssertEqual($0 as? ConversationHistoryMigration.MigrationError, .encryptedReadbackMismatch) }
        }
    }

    func testLegacyChangedDuringCopyIsNotErased() {
        var legacy = valid
        var encrypted: Data?
        XCTAssertThrowsError(try ConversationHistoryMigration.run(
            readLegacy: { legacy }, removeLegacy: { XCTFail("must keep newer legacy") },
            loadEncrypted: { encrypted }, saveEncrypted: { encrypted = $0; legacy = another }, validate: validate
        )) { XCTAssertEqual($0 as? ConversationHistoryMigration.MigrationError, .legacyChangedDuringMigration) }
        XCTAssertEqual(legacy, another)
        XCTAssertEqual(encrypted, valid)
    }

    func testCleanupFailureCanBeRetriedWithoutRewritingVault() throws {
        var legacy: Data? = valid
        var encrypted: Data?
        XCTAssertThrowsError(try ConversationHistoryMigration.run(
            readLegacy: { legacy }, removeLegacy: { throw TestError.cleanup },
            loadEncrypted: { encrypted }, saveEncrypted: { encrypted = $0 }, validate: validate
        )) { XCTAssertEqual($0 as? TestError, .cleanup) }
        XCTAssertEqual(legacy, valid)
        XCTAssertEqual(encrypted, valid)
        let retry = try ConversationHistoryMigration.run(
            readLegacy: { legacy }, removeLegacy: { legacy = nil },
            loadEncrypted: { encrypted }, saveEncrypted: { _ in XCTFail("must not rewrite") }, validate: validate
        )
        XCTAssertEqual(retry, .removedVerifiedLegacyCopy)
        XCTAssertNil(legacy)
        XCTAssertEqual(encrypted, valid)
    }

    private func validate(_ data: Data) throws {
        guard (try? JSONDecoder().decode([String].self, from: data)) != nil else { throw TestError.invalidHistory }
    }
}
