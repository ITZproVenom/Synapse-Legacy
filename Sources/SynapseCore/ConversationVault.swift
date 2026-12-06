#if canImport(CryptoKit) && canImport(Security)
import CryptoKit
import Foundation
import Security

/// Local-only vault for conversation records. Call serially from one owner.
/// This primitive does not migrate or delete any legacy UserDefaults history.
public struct ConversationVault {
    private static let format = Data("Synapse.ConversationVault.v1\0".utf8)
    static let maximumPlaintextSize = 8 * 1024 * 1024
    private static let maximumEnvelopeSize = maximumPlaintextSize + format.count + 28
    private let file: URL
    private let key: (_ createIfMissing: Bool) throws -> Data

    public static func local() throws -> ConversationVault {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        return ConversationVault(
            file: support.appendingPathComponent("ConversationVault", isDirectory: true)
                .appendingPathComponent("history.vault"),
            key: Self.deviceKey
        )
    }

    init(file: URL, key: @escaping (Bool) throws -> Data) {
        self.file = file
        self.key = key
    }

    public func load() throws -> Data? {
        guard let sealed = try readFile() else { return nil }
        return try Self.open(sealed, key: encryptionKey(createIfMissing: false))
    }

    public func save(_ plaintext: Data) throws {
        guard plaintext.count <= Self.maximumPlaintextSize else { throw VaultError.tooLarge }
        let existing = try readFile()
        let key = try encryptionKey(createIfMissing: existing == nil)
        if let existing {
            // Fail closed: never overwrite an unreadable, damaged or future-format vault.
            _ = try Self.open(existing, key: key)
        }
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: Self.format)
        guard let combined = box.combined else { throw VaultError.invalidEnvelope }
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try directory.setResourceValues(resources)
        #if os(iOS)
        try (Self.format + combined).write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try (Self.format + combined).write(to: file, options: .atomic)
        #endif
    }

    private func readFile() throws -> Data? {
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: Self.maximumEnvelopeSize + 1) ?? Data()
            guard data.count <= Self.maximumEnvelopeSize else { throw VaultError.tooLarge }
            return data
        }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private func encryptionKey(createIfMissing: Bool) throws -> SymmetricKey {
        let bytes = try key(createIfMissing)
        guard bytes.count == 32 else { throw VaultError.invalidKey }
        return SymmetricKey(data: bytes)
    }

    private static func open(_ sealed: Data, key: SymmetricKey) throws -> Data {
        guard sealed.starts(with: format) else { throw VaultError.invalidEnvelope }
        let box = try AES.GCM.SealedBox(combined: Data(sealed.dropFirst(format.count)))
        return try AES.GCM.open(box, using: key, authenticating: format)
    }

    private static func deviceKey(createIfMissing: Bool) throws -> Data {
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Synapse.ConversationVault",
            kSecAttrAccount as String: "AES-256-v1",
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true
        ]
        func read() throws -> Data? {
            var query = identity
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess else { throw VaultError.keychain(status) }
            guard let bytes = result as? Data else { throw VaultError.invalidKey }
            return bytes
        }
        if let bytes = try read() { return bytes }
        guard createIfMissing else { throw VaultError.missingKey }
        let generated = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        var item = identity
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = generated
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecSuccess { return generated }
        if status == errSecDuplicateItem, let bytes = try read() { return bytes }
        throw VaultError.keychain(status)
    }

    private enum VaultError: Error {
        case missingKey, invalidKey, invalidEnvelope, tooLarge, keychain(OSStatus)
    }
}
#endif
