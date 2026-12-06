import Foundation
import XCTest
@testable import SynapseCore

final class ModelBrowserSessionTests: XCTestCase {
    func testAddressPreflightRejectsCommonLocalOrAmbiguousTargets() throws {
        let address = try ModelBrowserAddress("HTTPS://EXAMPLE.ORG:443/articles/one")
        XCTAssertEqual(address.url.absoluteString, "https://example.org/articles/one")
        for raw in ["", "http://example.org", "https://127.0.0.1", "https://[::1]",
                    "https://0x7f000001", "https://0177.0.0.1", "https://printer.local",
                    "https://router", "https://station.home.arpa", "https://x.internal",
                    "https://example.org:444", "https://name:password@example.org",
                    "https://example.org/?q=secret", "https://example.org/#section",
                    "https://%65xample.org", "https://example.org." ] {
            XCTAssertThrowsError(try ModelBrowserAddress(raw), raw)
        }
    }

    func testLinksOnlyWorkOnTheCurrentPageAndBackCreatesNewHandles() async throws {
        let session = ModelBrowserSession()
        let first = try await session.open(ModelBrowserAddress("https://example.org/start"))
        let doc = document(first, links: [
            .init(label: "Read this", absoluteAddress: "https://example.org/story"),
            .init(label: "Private host", absoluteAddress: "https://printer.local"),
        ])
        let page = try await session.finish(first, document: doc)
        XCTAssertEqual(page.links.count, 1)
        let oldLink = try XCTUnwrap(page.links.first)
        let next = try await session.follow(oldLink.id)
        XCTAssertEqual(next.address.url.path, "/story")
        try await session.finish(next, document: document(next))
        do {
            _ = try await session.follow(oldLink.id)
            XCTFail("Previous page's handle must not work")
        } catch { XCTAssertEqual(error as? ModelBrowserNavigationError, .staleLink) }
        let back = try await session.back()
        XCTAssertEqual(back.address, first.address)
        let restored = try await session.finish(back, document: doc)
        XCTAssertNotEqual(restored.links.first?.id, oldLink.id)
    }

    func testCancellationInvalidatesLateCompletionAndConsumesBudget() async throws {
        let session = ModelBrowserSession(visitBudget: 2)
        let address = try ModelBrowserAddress("https://example.org")
        let canceled = try await session.open(address)
        await session.cancelCurrentNavigation()
        let last = try await session.open(address)
        do {
            try await session.finish(canceled, document: document(canceled))
            XCTFail("Canceled response must not become visible")
        } catch { XCTAssertEqual(error as? ModelBrowserNavigationError, .staleNavigation) }
        try await session.finish(last, document: document(last))
        do {
            _ = try await session.open(address)
            XCTFail("Canceled navigation must not refund its visit")
        } catch { XCTAssertEqual(error as? ModelBrowserNavigationError, .budgetExhausted) }
    }

    func testInvalidFinalAddressLeavesLastPageUntouched() async throws {
        let session = ModelBrowserSession()
        let first = try await session.open(ModelBrowserAddress("https://example.org/first"))
        try await session.finish(first, document: document(first))
        let next = try await session.open(ModelBrowserAddress("https://example.org/next"))
        do {
            try await session.finish(next, document: .init(finalAddress: "https://192.168.1.1",
                                                           title: "", untrustedText: "", links: []))
            XCTFail("Invalid final address must not become visible")
        } catch { XCTAssertEqual(error as? ModelBrowserNavigationError, .invalidAddress) }
        let visible = await session.page()
        XCTAssertEqual(visible?.address, first.address)
    }

    func testClosingDiscardsPageAndRejectsFurtherUse() async throws {
        let session = ModelBrowserSession()
        let address = try ModelBrowserAddress("https://example.org")
        let first = try await session.open(address)
        try await session.finish(first, document: document(first))
        let late = try await session.open(address)
        await session.close()
        let visible = await session.page()
        XCTAssertNil(visible)
        do {
            try await session.finish(late, document: document(late))
            XCTFail("Closed session must discard a late result")
        } catch { XCTAssertEqual(error as? ModelBrowserNavigationError, .staleNavigation) }
        do {
            _ = try await session.open(address)
            XCTFail("Closed session must not reopen")
        } catch { XCTAssertEqual(error as? ModelBrowserNavigationError, .sessionClosed) }
    }

    private func document(_ work: ModelBrowserSession.Navigation,
                          links: [ModelBrowserDocument.Link] = []) -> ModelBrowserDocument {
        ModelBrowserDocument(finalAddress: work.address.url.absoluteString,
                             title: "Fixture", untrustedText: "Untrusted fixture content", links: links)
    }
}
