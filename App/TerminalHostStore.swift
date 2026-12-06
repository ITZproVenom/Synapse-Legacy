import Foundation
import Security
import SynapseCore

/// User-entered trust material, never learned from SSH, DNS, or model output.
struct EnrolledTerminalHost: Codable, Identifiable, Equatable {
    let host: String
    let port: UInt16
    let fingerprint: String

    var id: String { host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)" }

    init(endpoint: TerminalHostEndpoint, fingerprint: String) throws {
        _ = try TerminalHostPin(endpoint: endpoint, fingerprint: fingerprint)
        host = endpoint.host
        port = endpoint.port
        self.fingerprint = fingerprint
    }

    func validatedPin() throws -> TerminalHostPin {
        let endpoint = try TerminalHostEndpoint(host: host, port: Int(port))
        guard endpoint.host == host else { throw TerminalHostPinError.invalidEndpoint }
        return try TerminalHostPin(endpoint: endpoint, fingerprint: fingerprint)
    }
}

enum TerminalHostStore {
    enum Issue: Error { case unavailable, damaged, alreadyEnrolled, full }
    private static let maxHostCount = 32

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.synapse.collective.terminal.enrollments.v1",
            kSecAttrAccount as String: "host-pins",
            kSecAttrSynchronizable as String: false
        ]
    }

    static func load() throws -> [EnrolledTerminalHost] {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw Issue.unavailable }
        guard let data = value as? Data, data.count <= 24_000,
              let profiles = try? JSONDecoder().decode([EnrolledTerminalHost].self, from: data),
              profiles.count <= maxHostCount,
              Set(profiles.map(\.id)).count == profiles.count else { throw Issue.damaged }
        for profile in profiles { _ = try profile.validatedPin() }
        return profiles
    }

    @MainActor static func enroll(_ profile: EnrolledTerminalHost) throws -> [EnrolledTerminalHost] {
        _ = try profile.validatedPin()
        var profiles = try load()
        guard !profiles.contains(where: { $0.id == profile.id }) else { throw Issue.alreadyEnrolled }
        guard profiles.count < maxHostCount else { throw Issue.full }
        profiles.append(profile)
        try write(profiles)
        return profiles
    }

    @MainActor static func forget(_ profile: EnrolledTerminalHost) throws -> [EnrolledTerminalHost] {
        let profiles = try load().filter { $0 != profile }
        try write(profiles)
        return profiles
    }

    private static func write(_ profiles: [EnrolledTerminalHost]) throws {
        let data = try JSONEncoder().encode(profiles)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw Issue.unavailable }
        let item = query.merging(attributes) { _, new in new }
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Issue.unavailable }
    }
}
