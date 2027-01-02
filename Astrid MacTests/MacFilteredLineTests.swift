//  MacFilteredLineTests.swift
//  ADEV-1708: the "Filtered" line in a Mac window: one line at any width, and the title bar's filter
//  buttons look the same with filters on.

#if os(macOS)
import AppKit
import AstridCore
import SwiftUI
import XCTest
@testable import Astrid_Mac

@MainActor
final class MacFilteredLineTests: XCTestCase {

    private func line(_ change: (inout TaskList) -> Void) throws -> FilteredLine {
        var list = TaskList(id: "l1", name: "Work")
        change(&list)
        return try XCTUnwrap(FilteredLineRule.list(list, onBoard: false, lists: [], projects: []))
    }

    /// The attached picture shows the line in each theme, wide, and too narrow for its words.
    func test_adev1708_longWordsStayOnOneLine() throws {
        let short = try line { $0.filterPriority = "3" }
        let ada = User(id: "ada", email: "ada@example.com", name: String(repeating: "Ada ", count: 30), image: nil, isPending: false)
        let long = try line {
            $0.filterAssignee = "ada"
            $0.listMembers = [ListMember(id: "m", listId: "l1", userId: "ada", role: "member", createdAt: nil, updatedAt: nil, user: ada)]
        }
        XCTAssertTrue(long.words.contains("Ada Ada"), long.words)

        func height(_ line: FilteredLine, width: CGFloat) -> CGFloat {
            NSHostingView(rootView: FilteredLineBar(line: line, onOpen: {}, onHide: {}, onClear: {}).frame(width: width)).fittingSize.height
        }
        XCTAssertEqual(height(long, width: 240), height(short, width: 640), "long words truncate")
        XCTAssertLessThan(height(short, width: 640), 32, "a slim bar")

        for theme in [ThemeMode.light, .dark, .ocean] {
            let suite = "MacFilteredLineTests.\(theme.rawValue)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defaults.set(theme.rawValue, forKey: "themeMode")
            defer { defaults.removePersistentDomain(forName: suite) }
            try attachPicture(of: VStack(alignment: .leading) {
                FilteredLineBar(line: short, onOpen: {}, onHide: {}, onClear: {})
                FilteredLineBar(line: long, onOpen: {}, onHide: {}, onClear: {})
                FilteredLineBar(line: long, onOpen: {}, onHide: {}, onClear: {}).frame(width: 240)
            }
            .padding().frame(width: 640)
            .background(AstridTokens.palette(for: theme, colorScheme: .light).bgPrimary)
            .defaultAppStorage(defaults), name: "ADEV-1708 mac \(theme.rawValue)")
        }
    }

    func test_adev1708_theFilterButtonsDoNotFill() throws {
        for path in ["Astrid Mac/App/MacRootView.swift", "Astrid Mac/Views/MacProjectSortFilters.swift"] {
            let source = try String(contentsOf: RepositoryLocator.root.appendingPathComponent(path), encoding: .utf8)
            XCTAssertTrue(source.contains("\"line.3.horizontal.decrease.circle\""), path)
            XCTAssertFalse(source.contains("decrease.circle.fill"), path)
        }
    }

    private func attachPicture(of view: some View, name: String) throws {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let picture = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])),
                                    uniformTypeIdentifier: "public.png")
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
#endif
