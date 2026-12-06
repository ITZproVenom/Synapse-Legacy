#if os(macOS) && canImport(CryptoKit) && canImport(Security)
import Foundation
import XCTest
@testable import SynapseCore

final class EncryptedHistoryIntegrationTests: XCTestCase {
    private let legacyKey = "messages"
    private let sentinel = "migration sentinel: local conversation remains private"
    private let key = Data(repeating: 0x21, count: 32)
    private enum TestError: Error { case keyUnavailable }

    func testLegacyRemovalFollowsEncryptedRoundTrip() throws {
        try withStorage { defaults, file in
            let original = try legacyData()
            defaults.set(original, forKey: legacyKey)
            defaults.set("unchanged", forKey: "unrelated-setting")
            let vault = makeVault(file)
            var steps: [String] = []

            let result = try migrate(defaults, vault: vault, removeLegacy: {
                steps.append("remove legacy")
                XCTAssertEqual(defaults.data(forKey: self.legacyKey), original)
                try self.assertEncrypted(vault, file: file, original: original)
                defaults.removeObject(forKey: self.legacyKey)
            }, readVault: {
                steps.append("read vault")
                return try vault.load()
            }, saveVault: {
                steps.append("write vault")
                try vault.save($0)
            })

            XCTAssertEqual(result, .migrated)
            XCTAssertEqual(steps, ["read vault", "write vault", "read vault", "remove legacy"])
            XCTAssertNil(defaults.object(forKey: legacyKey))
            XCTAssertEqual(defaults.string(forKey: "unrelated-setting"), "unchanged")
            try assertEncrypted(vault, file: file, original: original)
        }
    }

    func testRestartAfterSaveRemovesIdenticalLegacyWithoutResealing() throws {
        try withStorage { defaults, file in
            let original = try legacyData()
            let vault = makeVault(file)
            defaults.set(original, forKey: legacyKey)
            try vault.save(original)
            let sealed = try Data(contentsOf: file)
            let restarted = makeVault(file)

            XCTAssertEqual(try migrate(defaults, vault: restarted, saveVault: { _ in
                XCTFail("An already verified identical vault must not be rewritten")
            }), .removedVerifiedLegacyCopy)
            XCTAssertNil(defaults.object(forKey: legacyKey))
            XCTAssertEqual(try Data(contentsOf: file), sealed)
            try assertEncrypted(restarted, file: file, original: original)
        }
    }

    func testLostKeyPreservesBothCopiesAndNeverCreatesReplacementKey() throws {
        try withStorage { defaults, file in
            let original = try legacyData()
            defaults.set(original, forKey: legacyKey)
            let vault = makeVault(file)
            try vault.save(original)
            let sealedBefore = try Data(contentsOf: file)
            var creationRequests: [Bool] = []
            let missingKey = ConversationVault(file: file) { createIfMissing in
                creationRequests.append(createIfMissing)
                throw TestError.keyUnavailable
            }

            XCTAssertThrowsError(try migrate(defaults, vault: missingKey)) { error in
                XCTAssertTrue(error is TestError)
            }
            XCTAssertEqual(creationRequests, [false])
            XCTAssertEqual(defaults.data(forKey: legacyKey), original)
            XCTAssertEqual(try Data(contentsOf: file), sealedBefore)
            try assertEncrypted(vault, file: file, original: original)
        }
    }

    func testTamperedVaultPreservesLegacyAndCiphertext() throws {
        try withStorage { defaults, file in
            let original = try legacyData()
            defaults.set(original, forKey: legacyKey)
            let vault = makeVault(file)
            try vault.save(original)
            var tampered = try Data(contentsOf: file)
            tampered[tampered.index(before: tampered.endIndex)] ^= 1
            try tampered.write(to: file, options: .atomic)

            XCTAssertThrowsError(try migrate(defaults, vault: vault))
            XCTAssertEqual(defaults.data(forKey: legacyKey), original)
            let after = try Data(contentsOf: file)
            XCTAssertEqual(after, tampered)
            XCTAssertNil(after.range(of: original))
            XCTAssertNil(after.range(of: Data(sentinel.utf8)))
        }
    }

    func testClearedHistoryStaysEncryptedAndEmptyAfterRestart() throws {
        try withStorage { defaults, file in
            let original = try legacyData()
            defaults.set(original, forKey: legacyKey)
            let vault = makeVault(file)
            XCTAssertEqual(try migrate(defaults, vault: vault), .migrated)
            let populatedCiphertext = try Data(contentsOf: file)

            let empty = try JSONEncoder().encode([Message]())
            try vault.save(empty)
            XCTAssertNotEqual(try Data(contentsOf: file), populatedCiphertext)
            XCTAssertNil(defaults.object(forKey: legacyKey))

            let reopened = makeVault(file)
            XCTAssertNil(try Data(contentsOf: file).range(of: Data(sentinel.utf8)))
            let restored = try XCTUnwrap(reopened.load())
            XCTAssertTrue(try JSONDecoder().decode([Message].self, from: restored).isEmpty)
        }
    }

    private func withStorage(_ body: (UserDefaults, URL) throws -> Void) throws {
        let name = "Synapse.EncryptedHistoryIntegration.\(UUID().uuidString)"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        try body(defaults, folder.appendingPathComponent("history.vault"))
    }

    private func legacyData() throws -> Data {
        try JSONEncoder().encode([Message("user", sentinel), Message("assistant", "sample reply")])
    }

    private func makeVault(_ file: URL) -> ConversationVault {
        ConversationVault(file: file) { _ in self.key }
    }

    private func migrate(
        _ defaults: UserDefaults, vault: ConversationVault,
        removeLegacy: (() throws -> Void)? = nil,
        readVault: (() throws -> Data?)? = nil,
        saveVault: ((Data) throws -> Void)? = nil
    ) throws -> ConversationHistoryMigration.Outcome {
        try ConversationHistoryMigration.run(
            readLegacy: { defaults.data(forKey: self.legacyKey) },
            removeLegacy: removeLegacy ?? { defaults.removeObject(forKey: self.legacyKey) },
            loadEncrypted: readVault ?? { try vault.load() },
            saveEncrypted: saveVault ?? { try vault.save($0) },
            validate: { _ = try JSONDecoder().decode([Message].self, from: $0) }
        )
    }

    private func assertEncrypted(_ vault: ConversationVault, file: URL, original: Data) throws {
        let ciphertext = try Data(contentsOf: file)
        XCTAssertNil(ciphertext.range(of: original))
        XCTAssertNil(ciphertext.range(of: Data(sentinel.utf8)))
        XCTAssertEqual(try vault.load(), original)
    }
}
#endif
