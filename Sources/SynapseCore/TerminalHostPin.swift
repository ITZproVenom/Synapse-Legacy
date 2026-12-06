import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// A terminal destination, not a source of trust. Supports ASCII DNS names
/// (including single-label names), canonical dotted-decimal IPv4, and unscoped IPv6.
/// Trailing DNS root dots, IPv6 zones, URL syntax, and Unicode are rejected.
public struct TerminalHostEndpoint: Equatable, Sendable {
    public let host: String
    public let port: UInt16

    public init(host: String, port: Int) throws {
        guard let port = UInt16(exactly: port), port != 0, (1...253).contains(host.utf8.count)
        else { throw TerminalHostPinError.invalidEndpoint }
        if host.contains(":") {
            self.host = try Self.normalizedIPv6(host)
            self.port = port
            return
        }
        let labels = host.utf8.split(separator: 46, omittingEmptySubsequences: false)
        func digit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }
        func alpha(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) }
        guard labels.allSatisfy({ label in
            guard (1...63).contains(label.count), let first = label.first, let last = label.last,
                  first != 45, last != 45 else { return false }
            return label.allSatisfy { alpha($0) || digit($0) || $0 == 45 }
        }) else { throw TerminalHostPinError.invalidEndpoint }
        if labels.last?.allSatisfy(digit) == true {
            // Reject ambiguous short, octal, and integer address notation.
            guard labels.count == 4, labels.allSatisfy({ label in
                label.allSatisfy(digit) && (label.count == 1 || label.first != 48)
                    && UInt8(String(decoding: label, as: UTF8.self)) != nil
            }) else { throw TerminalHostPinError.invalidEndpoint }
        } else {
            // Some networking stacks interpret hexadecimal labels as numbers.
            let numericLike = labels.allSatisfy { label in
                if label.allSatisfy(digit) { return true }
                let bytes = Array(label)
                return bytes.count > 2 && bytes[0] == 48 && (bytes[1] == 88 || bytes[1] == 120)
                    && bytes.dropFirst(2).allSatisfy {
                        digit($0) || (65...70).contains($0) || (97...102).contains($0)
                    }
            }
            guard !numericLike else { throw TerminalHostPinError.invalidEndpoint }
        }
        self.host = host.lowercased()
        self.port = port
    }

    public var displayAddress: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    private static func normalizedIPv6(_ input: String) throws -> String {
        #if canImport(Darwin) || canImport(Glibc)
        // Reject URI syntax, interface zones, embedded IPv4 and embedded NULs before libc.
        guard input.utf8.allSatisfy({
            $0 == 58 || (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { throw TerminalHostPinError.invalidEndpoint }
        var address = in6_addr()
        guard input.withCString({ inet_pton(AF_INET6, $0, &address) }) == 1
        else { throw TerminalHostPinError.invalidEndpoint }
        let rejected = withUnsafeBytes(of: &address) { bytes in
            let mapped = bytes.prefix(10).allSatisfy { $0 == 0 } && bytes[10] == 255 && bytes[11] == 255
            let linkLocal = bytes[0] == 254 && (bytes[1] & 192) == 128
            return mapped || linkLocal || bytes[0] == 255 || bytes.allSatisfy { $0 == 0 }
        }
        guard !rejected else { throw TerminalHostPinError.invalidEndpoint }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let capacity = socklen_t(buffer.count)
        guard inet_ntop(AF_INET6, &address, &buffer, capacity) != nil
        else { throw TerminalHostPinError.invalidEndpoint }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        #else
        throw TerminalHostPinError.invalidEndpoint
        #endif
    }
}

public enum TerminalHostPinError: Error, Equatable, Sendable {
    case invalidEndpoint
    case invalidFingerprint
    case unknownHost
    case invalidPublicKey
    case fingerprintMismatch
    case verificationUnavailable
}

/// A pin must originate from an operator-verified, out-of-band fingerprint,
/// never from an unauthenticated connection or model output.
public struct TerminalHostPin: Sendable {
    public let endpoint: TerminalHostEndpoint
    private let digest: Data

    public init(endpoint: TerminalHostEndpoint, fingerprint: String) throws {
        guard fingerprint.utf8.count == 50, fingerprint.hasPrefix("SHA256:") else {
            throw TerminalHostPinError.invalidFingerprint
        }
        let encoded = String(fingerprint.dropFirst(7))
        guard let bytes = Data(base64Encoded: encoded + "="), bytes.count == 32,
              bytes.base64EncodedString() == encoded + "="
        else { throw TerminalHostPinError.invalidFingerprint }
        self.endpoint = endpoint
        self.digest = bytes
    }

    /// Call before user authentication. The transport must supply the canonical
    /// binary SSH public-key blob (not the public-key line, an RFC 4716 file, or
    /// a server-supplied fingerprint). The transport still owns SSH parsing and
    /// cryptographic proof that the peer holds the corresponding private key.
    /// No unknown key is ever automatically enrolled.
    public static func verify(endpoint: TerminalHostEndpoint, approvedPin: Self?,
                              publicKeyBlob: Data) throws {
        guard let pin = approvedPin, pin.endpoint == endpoint else {
            throw TerminalHostPinError.unknownHost
        }
        guard (5...65_536).contains(publicKeyBlob.count) else {
            throw TerminalHostPinError.invalidPublicKey
        }
        // SSH public-key blobs start with a length-prefixed algorithm identifier.
        let algorithmLength = publicKeyBlob.prefix(4).reduce(0) { ($0 << 8) | UInt64($1) }
        guard (1...128).contains(algorithmLength),
              publicKeyBlob.count > 4 + Int(algorithmLength),
              publicKeyBlob.dropFirst(4).prefix(Int(algorithmLength)).allSatisfy({ (33...126).contains($0) })
        else { throw TerminalHostPinError.invalidPublicKey }
        #if canImport(CryptoKit)
        let presentedDigest = SHA256.hash(data: publicKeyBlob)
        // Both are fixed-width; compare all bytes before branching.
        let difference = zip(pin.digest, presentedDigest).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) }
        guard difference == 0 else { throw TerminalHostPinError.fingerprintMismatch }
        #else
        throw TerminalHostPinError.verificationUnavailable
        #endif
    }
}
