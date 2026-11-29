import AstridCore
import XCTest

/// iOS ADEV-467: Connect and Add are drawn from core's catalog, as web's are.
final class ConnectionCatalogRulesTests: XCTestCase {
    private let catalog = CoreRules.connectionCatalog(app: "Astrid", agentDomain: "astrid.cc")

    func testADEV_467TheCatalogDecodes() {
        XCTAssertFalse(catalog.isEmpty)
        XCTAssertEqual(Set(catalog.map(\.id)).count, catalog.count, "ids are unique")
        XCTAssertTrue(catalog.contains { $0.isInbound })
        XCTAssertTrue(catalog.contains { !$0.isInbound })
    }

    /// One question, then at most three steps, the last of which is Test (design spec).
    func testADEV_467EveryEntryEndsInTestWithinThreeSteps() {
        for entry in catalog {
            XCTAssertLessThanOrEqual(entry.steps.count, 3, entry.id)
            XCTAssertEqual(entry.steps.last?.isTest, true, entry.id)
        }
    }

    func testADEV_467BrandWordsAreFilledByCore() {
        let claude = catalog.first { $0.id == "claude-code" }
        XCTAssertEqual(claude?.snippet?.kind, "loopConnect")
        XCTAssertEqual(claude?.snippet?.harness, "claude-code")
        XCTAssertFalse(catalog.contains { entry in entry.steps.contains { $0.text.contains("{app}") } })
        let provider = catalog.first { $0.id == "provider-claude" }
        XCTAssertEqual(provider?.method, "provider-key")
        XCTAssertEqual(provider?.service, "claude")
    }
}
