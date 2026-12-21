//  MacSidebarListSearchTests.swift
//  Regression guard for Task 1b0f034d — "[mac] remove the search for lists from the left side list".
//
//  The sidebar briefly had TWO things called search: the global-task-search row under My Tasks
//  (task 36587d3d) and a list-name filter field pinned above the list in a safe-area inset
//  (task 00145582). They shared the accessibility identifier `sidebar.search`, so the Mac UI
//  test that clicks `sidebar.search`.firstMatch had two candidates — and the field sat higher
//  in the sidebar than the row it meant to hit.
//
//  The filter field is gone, and so is the Search row (ADEV-1051, matching iOS's AITD-497):
//  search opens from the sidebar header's magnifying glass, ⌘F and the toolbar field. These
//  guards keep both gone.

import XCTest

final class MacSidebarListSearchTests: XCTestCase {

    /// Every `.swift` file under `Astrid Mac`, paired with its source.
    private func macSources() throws -> [(name: String, source: String)] {
        let macRoot = RepositoryLocator.root
            .appendingPathComponent("Astrid Mac")

        guard let files = FileManager.default.enumerator(at: macRoot, includingPropertiesForKeys: nil) else {
            XCTFail("Could not enumerate \(macRoot.path)")
            return []
        }
        var out: [(String, String)] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            out.append((url.lastPathComponent, try String(contentsOf: url, encoding: .utf8)))
        }
        return out
    }

    /// ADEV-1051: the sidebar has no Search row, as on iOS (AITD-497). Search is reached from the
    /// sidebar header's magnifying glass (`sidebar.headerSearch`), ⌘F, or the toolbar field.
    func testADEV1051SidebarHasNoSearchRow() throws {
        var sites: [String] = []
        for (name, source) in try macSources() {
            for (index, line) in source.components(separatedBy: .newlines).enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//") else { continue }
                if code.contains("\"sidebar.search\"") || code.contains("ForEach([Self.searchId]") {
                    sites.append("\(name):\(index + 1) — \(code)")
                }
            }
        }
        XCTAssertEqual(sites, [], """
            The Mac sidebar dropped its Search row to match iOS (ADEV-1051). Search opens from \
            the sidebar header, ⌘F or the toolbar field instead. Found:
            \(sites.joined(separator: "\n"))
            """)
    }

    /// The list-name filter field itself must not come back into the sidebar.
    func testSidebarHasNoListFilterField() throws {
        var uses: [String] = []
        for (name, source) in try macSources() {
            for (index, line) in source.components(separatedBy: .newlines).enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//") else { continue }
                if code.contains("MacSidebarSearchField(") || code.contains("listSearch") {
                    uses.append("\(name):\(index + 1) — \(code)")
                }
            }
        }
        XCTAssertEqual(uses, [], """
            The sidebar list-name filter was removed (task 1b0f034d). Lists are filtered by \
            favorite status only:
            \(uses.joined(separator: "\n"))
            """)
    }
}
