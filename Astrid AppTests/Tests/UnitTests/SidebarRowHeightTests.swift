import SwiftUI
import UIKit
import XCTest
@testable import Astrid_App

/// ADEV-870 — "Decrease row height in left side menus. Maybe 30% less height. Should look good but
/// allow more lists on iPad and iPhone."
///
/// Measured, not assumed: a `.sidebar` List is rendered in a window and its cells' pitch read back,
/// once laid out the way the rows were and once with `SidebarRowMetrics`. The rows themselves need
/// the services and a session, so the stand-in row carries the same font and padding.
@MainActor
final class SidebarRowHeightTests: XCTestCase {

    private struct Row: View {
        let compact: Bool
        let name: String

        var body: some View {
            let label = HStack {
                Text(verbatim: name).font(Theme.Typography.body())
                Spacer()
            }
            .padding(.vertical, compact ? SidebarRowMetrics.contentPadding : Theme.spacing8)
            if compact { label.sidebarRowInsets() } else { label }
        }
    }

    private struct Sidebar: View {
        let compact: Bool

        var body: some View {
            let list = List {
                Section {
                    ForEach(["Inbox", "Groceries", "Work", "Home", "Reading"], id: \.self) {
                        Row(compact: compact, name: $0)
                    }
                }
            }
            .listStyle(.sidebar)
            if compact { list.sidebarRowHeights() } else { list }
        }
    }

    /// The distance from one row's top to the next, in points — what decides how many lists fit.
    private func rowPitch(compact: Bool) throws -> CGFloat {
        let host = UIHostingController(rootView: Sidebar(compact: compact))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene,
                                  "the test host has no window scene to draw in")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 700)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        var cells: [UIView] = []
        let deadline = Date().addingTimeInterval(5)
        while cells.count < 3 && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.view.layoutIfNeeded()
            cells = Self.cells(in: host.view).sorted { $0.frame.minY < $1.frame.minY }
        }
        XCTAssertGreaterThanOrEqual(cells.count, 3, "the sidebar List drew no rows to measure")
        guard cells.count >= 3 else { return 0 }
        // Rows 2→3, clear of a section's first-row treatment.
        let a = cells[1].convert(cells[1].bounds, to: window)
        let b = cells[2].convert(cells[2].bounds, to: window)
        return b.minY - a.minY
    }

    private static func cells(in view: UIView) -> [UIView] {
        var found: [UIView] = []
        for sub in view.subviews {
            if sub is UICollectionViewCell { found.append(sub) } else { found += cells(in: sub) }
        }
        return found
    }

    func test_adev870_sidebarRowsAreAboutThirtyPercentShorter() throws {
        guard #available(iOS 26.0, *) else {
            throw XCTSkip("the vertical-only row inset is iOS 26+; earlier systems keep the default cell")
        }
        let before = try rowPitch(compact: false)
        let after = try rowPitch(compact: true)
        let measured = XCTAttachment(string: "row pitch before \(before)pt, after \(after)pt")
        measured.name = "adev870-row-pitch"
        measured.lifetime = .keepAlways
        add(measured)
        XCTAssertGreaterThan(before, 0)
        XCTAssertLessThanOrEqual(after, before * 0.72,
                                 "rows are \(after)pt apart, were \(before)pt: asked for about 30% less")
        // "Should look good": not crushed past the ask either.
        XCTAssertGreaterThanOrEqual(after, before * 0.6,
                                    "rows are \(after)pt apart, were \(before)pt: more than asked")
    }

    /// Every row in the sidebar takes the same inset, or the short rows and the tall ones mix.
    func test_adev870_everySidebarRowUsesTheCompactInsets() throws {
        let row = try RepositoryLocator.source(at: "Astrid App/Views/Lists/ListRowView.swift")
        XCTAssertTrue(row.contains(".sidebarRowInsets()"), "the list row")
        let sidebar = try RepositoryLocator.source(at: "Astrid App/Views/Lists/ListSidebarView.swift")
        XCTAssertTrue(sidebar.contains(".sidebarRowHeights()"), "the sidebar List")
        XCTAssertGreaterThanOrEqual(sidebar.components(separatedBy: ".sidebarRowInsets()").count - 1, 2,
                                    "My Tasks and Add list")
    }
}
