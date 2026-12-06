import Foundation

/// A serial, retryable migration. The caller must isolate all access to both stores
/// (including writes outside migration) for the duration of `run`.
public enum ConversationHistoryMigration {
    public enum Outcome: Equatable {
        case nothingToMigrate
        case alreadyEncrypted
        case migrated
        case removedVerifiedLegacyCopy
    }

    public enum MigrationError: Error, Equatable {
        case conflictingHistories
        case encryptedReadbackMismatch
        case legacyChangedDuringMigration
    }

    /// All reads must distinguish "missing" from inaccessible, corrupt or unreadable
    /// storage by throwing on failure. `saveEncrypted` must never write plaintext and
    /// `removeLegacy` must remove only the legacy history key, not other settings.
    public static func run(
        readLegacy: () throws -> Data?,
        removeLegacy: () throws -> Void,
        loadEncrypted: () throws -> Data?,
        saveEncrypted: (Data) throws -> Void,
        validate: (Data) throws -> Void
    ) throws -> Outcome {
        let legacy = try readLegacy()
        let existing = try loadEncrypted()
        guard let legacy else {
            if let existing {
                try validate(existing)
                return .alreadyEncrypted
            }
            return .nothingToMigrate
        }
        try validate(legacy)
        if let existing {
            try validate(existing)
            // A crash after the encrypted save can leave both copies. Only exact
            // matches can be cleaned up without guessing which history is newer.
            guard existing == legacy else { throw MigrationError.conflictingHistories }
            try removeIfUnchanged(legacy, readLegacy: readLegacy, removeLegacy: removeLegacy)
            return .removedVerifiedLegacyCopy
        }

        try saveEncrypted(legacy)
        guard let readback = try loadEncrypted(), readback == legacy else {
            throw MigrationError.encryptedReadbackMismatch
        }
        try validate(readback)
        try removeIfUnchanged(legacy, readLegacy: readLegacy, removeLegacy: removeLegacy)
        return .migrated
    }

    private static func removeIfUnchanged(
        _ snapshot: Data,
        readLegacy: () throws -> Data?,
        removeLegacy: () throws -> Void
    ) throws {
        guard try readLegacy() == snapshot else { throw MigrationError.legacyChangedDuringMigration }
        try removeLegacy()
    }
}
