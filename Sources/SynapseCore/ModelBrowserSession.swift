import Foundation

public enum ModelBrowserNavigationError: Error, Equatable, Sendable {
    case invalidAddress
    case staleLink
    case noBackPage
    case alreadyNavigating
    case budgetExhausted
    case staleNavigation
    case sessionClosed
}

/// A syntactically admissible address, not proof of a public destination.
/// The isolated browser backend must enforce public-only DNS/address,
/// redirect and subresource egress on every request.
public struct ModelBrowserAddress: Equatable, Sendable {
    public let url: URL

    public init(_ raw: String) throws {
        guard raw.utf8.count <= 2_048,
              raw.utf8.allSatisfy({ (33...126).contains($0) && $0 != 92 }),
              var parts = URLComponents(string: raw),
              parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil,
              parts.percentEncodedQuery == nil, parts.fragment == nil,
              parts.port == nil || parts.port == 443,
              let host = parts.host?.lowercased(),
              parts.percentEncodedHost?.lowercased() == host,
              host.utf8.count <= 253
        else { throw ModelBrowserNavigationError.invalidAddress }
        let labels = host.utf8.split(separator: 46, omittingEmptySubsequences: false)
        func alpha(_ byte: UInt8) -> Bool { (97...122).contains(byte) }
        guard labels.count >= 2,
              let last = labels.last, last.count >= 2,
              last.allSatisfy({ alpha($0) || (48...57).contains($0) || $0 == 45 }),
              let first = last.first, alpha(first),
              !["local", "localhost", "internal", "lan", "home", "onion", "test", "invalid"].contains(String(decoding: last, as: UTF8.self)),
              !host.hasSuffix(".home.arpa"),
              labels.allSatisfy({ label in
                  (1...63).contains(label.count) && label.first != 45 && label.last != 45
                      && label.allSatisfy { alpha($0) || (48...57).contains($0) || $0 == 45 }
              }) else { throw ModelBrowserNavigationError.invalidAddress }
        parts.host = host
        parts.port = nil
        parts.scheme = "https"
        guard let url = parts.url else { throw ModelBrowserNavigationError.invalidAddress }
        self.url = url
    }
}

/// An isolated browser adapter supplies one document after confirming every
/// network hop complies with its public-only policy. Content is untrusted data.
public struct ModelBrowserDocument: Sendable {
    public struct Link: Sendable {
        public let label: String
        public let absoluteAddress: String

        public init(label: String, absoluteAddress: String) {
            self.label = label
            self.absoluteAddress = absoluteAddress
        }
    }

    public let finalAddress: String
    public let title: String
    public let untrustedText: String
    public let links: [Link]

    public init(finalAddress: String, title: String, untrustedText: String, links: [Link]) {
        self.finalAddress = finalAddress
        self.title = title
        self.untrustedText = untrustedText
        self.links = links
    }
}

/// One user-approved read-only browsing session. This type does not do I/O.
/// Only the app's approved tool bridge may create a session or apply current
/// adapter results. It must cancel any underlying transport when canceling.
public actor ModelBrowserSession {
    public struct Navigation: Sendable {
        fileprivate let id: UUID
        public let address: ModelBrowserAddress
    }

    public struct Page: Sendable {
        public struct Link: Sendable {
            public let id: UUID
            public let label: String
        }

        public let address: ModelBrowserAddress
        public let title: String
        public let untrustedText: String
        public let links: [Link]
    }

    private enum Direction { case forward, back }
    private var pending: (UUID, Direction)?
    private var backStack: [ModelBrowserAddress] = []
    private var linkTargets: [UUID: ModelBrowserAddress] = [:]
    private var current: Page?
    private var remainingVisits: Int
    private var closed = false

    public init(visitBudget: Int = 6) {
        remainingVisits = min(16, max(0, visitBudget))
    }

    public func page() -> Page? { current }

    public func open(_ address: ModelBrowserAddress) throws -> Navigation {
        try begin(address, direction: .forward)
    }

    public func follow(_ linkID: UUID) throws -> Navigation {
        guard !closed else { throw ModelBrowserNavigationError.sessionClosed }
        guard let target = linkTargets[linkID] else { throw ModelBrowserNavigationError.staleLink }
        return try begin(target, direction: .forward)
    }

    public func back() throws -> Navigation {
        guard !closed else { throw ModelBrowserNavigationError.sessionClosed }
        guard let address = backStack.last else { throw ModelBrowserNavigationError.noBackPage }
        return try begin(address, direction: .back)
    }

    /// A canceled or failed attempt does not restore the visit budget. Any
    /// delayed transport result from that attempt must be discarded.
    public func cancelCurrentNavigation() { pending = nil }

    /// Permanently end this session and release page data and link handles.
    public func close() {
        closed = true
        pending = nil
        current = nil
        linkTargets.removeAll()
        backStack.removeAll()
    }

    public func fail(_ navigation: Navigation) throws {
        guard pending?.0 == navigation.id else { throw ModelBrowserNavigationError.staleNavigation }
        pending = nil
    }

    @discardableResult
    public func finish(_ navigation: Navigation, document: ModelBrowserDocument) throws -> Page {
        guard let (id, direction) = pending, id == navigation.id
        else { throw ModelBrowserNavigationError.staleNavigation }
        pending = nil
        let final = try ModelBrowserAddress(document.finalAddress)
        switch direction {
        case .forward:
            if let current, current.address != final { backStack.append(current.address) }
        case .back: _ = backStack.popLast()
        }
        var targets: [UUID: ModelBrowserAddress] = [:]
        var visible: [Page.Link] = []
        for link in document.links.prefix(32) {
            guard let address = try? ModelBrowserAddress(link.absoluteAddress) else { continue }
            let label = Self.bounded(link.label, bytes: 300)
            guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let id = UUID()
            targets[id] = address
            visible.append(Page.Link(id: id, label: label))
        }
        let page = Page(address: final, title: Self.bounded(document.title, bytes: 300),
                        untrustedText: Self.bounded(document.untrustedText, bytes: 12_000), links: visible)
        linkTargets = targets
        current = page
        return page
    }

    private func begin(_ address: ModelBrowserAddress, direction: Direction) throws -> Navigation {
        guard !closed else { throw ModelBrowserNavigationError.sessionClosed }
        guard pending == nil else { throw ModelBrowserNavigationError.alreadyNavigating }
        guard remainingVisits > 0 else { throw ModelBrowserNavigationError.budgetExhausted }
        remainingVisits -= 1
        let id = UUID()
        pending = (id, direction)
        return Navigation(id: id, address: address)
    }

    private static func bounded(_ text: String, bytes: Int) -> String {
        String(decoding: text.utf8.prefix(bytes), as: UTF8.self)
    }
}
