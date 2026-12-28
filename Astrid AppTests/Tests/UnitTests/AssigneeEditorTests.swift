import SwiftUI
import XCTest
@testable import Astrid_App

/// ADEV-959 — one Who editor for every surface. iOS task details drew its own rows, quick add's
/// sheet a second set (`AssigneeOptionButton`) and the Mac's popover a third. All three are now
/// layouts of `AssigneeEditor`; these pin that each iOS layout keeps the rows people already see,
/// and the rules the apps now share.
@MainActor
final class AssigneeEditorTests: XCTestCase {

    private func user(_ id: String, _ name: String, agent: Bool = false) -> User {
        var user = User(id: id, email: "\(id)@example.com", name: name, image: nil)
        user.isAIAgent = agent
        return user
    }

    /// The rows for a core answer offering `people`; `notConnected` are the agents it says cannot
    /// be picked.
    private func rows(people: [User], currentUserId: String?, notConnected: Set<String> = []) -> [AssigneeRow] {
        let options = people.map {
            AssigneeAnswer.Option(userId: $0.id, isCurrentUser: $0.id == currentUserId,
                                  isAgent: $0.isAIAgent == true, isAssignable: !notConnected.contains($0.id), user: $0)
        }
        return AssigneeRow.rows(AssigneeAnswer(options: options), currentUserId: currentUserId)
    }

    /// Task details: 32pt faces, 12pt apart, 12×8 padding, every row on a filled card.
    func testADEV959TheDetailLayoutKeepsTheTaskDetailRows() {
        let layout = AssigneeEditorLayout.detail
        XCTAssertEqual(layout.avatarSize, 32)
        XCTAssertEqual(layout.rowSpacing, 12)
        XCTAssertEqual(layout.itemSpacing, 12)
        XCTAssertEqual(layout.rowHorizontalPadding, 12)
        XCTAssertEqual(layout.rowVerticalPadding, 8)
        XCTAssertEqual(layout.fill, .always)
        XCTAssertEqual(layout.subtitle, .below)
        XCTAssertNil(layout.markSize)
    }

    /// Quick add: 36pt faces, 8pt apart, the chosen row filled and outlined, a 16pt check.
    func testADEV959TheQuickAddLayoutKeepsTheSheetRows() {
        let layout = AssigneeEditorLayout.quickAdd
        XCTAssertEqual(layout.avatarSize, 36)
        XCTAssertEqual(layout.rowSpacing, 8)
        XCTAssertEqual(layout.rowHorizontalPadding, 12)
        XCTAssertEqual(layout.rowVerticalPadding, 8)
        XCTAssertEqual(layout.fill, .chosenOutlined)
        XCTAssertEqual(layout.markSize, 16)
    }

    /// "No one" leads, then the core's people in the core's order, untouched; you are marked.
    func testADEV959TheRowsAreNoOneThenTheCoresPeopleInOrder() {
        let people = [user("claude", "Claude", agent: true), user("me", "Zoe"), user("u1", "Adam")]
        let rows = self.rows(people: people, currentUserId: "me")
        XCTAssertEqual(rows.map(\.userId), [nil, "claude", "me", "u1"])
        XCTAssertTrue(rows[0].isUnassigned)
        XCTAssertEqual(rows.filter(\.isCurrentUser).map(\.userId), ["me"])
        XCTAssertEqual(AssigneeRow.rows(nil, currentUserId: nil).map(\.userId), [nil])
    }

    /// "No one" reads the translated word on every surface; task details drew the English literal.
    func testADEV959NoOneReadsTheSharedKey() {
        let row = rows(people: [], currentUserId: nil)[0]
        XCTAssertEqual(row.displayName, NSLocalizedString("assignee.unassigned", comment: ""))
    }

    private func words(_ key: String?) -> String? { key.map { NSLocalizedString($0, comment: "") } }

    /// The line under a name: you before agent, and one agent key on both iOS surfaces.
    func testADEV959TheSubtitleIsYouThenAgent() {
        let rows = self.rows(people: [user("me", "Me", agent: true), user("claude", "Claude", agent: true),
                                      user("u1", "Adam")], currentUserId: "me")
        XCTAssertEqual(rows.map(\.subtitle), [nil, "assignee.you", "picker.ai_agent", nil].map(words))
    }

    /// An agent with no connection says so and cannot be picked; everyone else, and "no one", can.
    func testADEV1123ANotConnectedAgentCannotBePicked() {
        let rows = self.rows(people: [user("claude", "Claude", agent: true), user("neo", "neo", agent: true),
                                      user("u1", "Adam")], currentUserId: nil, notConnected: ["claude"])
        let editor = AssigneeEditor(rows: rows, isSelected: { _ in false }, onPick: { _ in })
        XCTAssertEqual(rows.map(editor.canPick), [true, false, true, true])
        XCTAssertEqual(rows.map(\.subtitle), [nil, "agents.status.not_connected", "picker.ai_agent", nil].map(words))
    }

    /// The task's own agent keeps its row and its check after its connection is gone. It is not
    /// picked again, but on a board that allows several people a tap can still take it off.
    func testADEV1123AChosenAgentThatIsNotConnectedStaysAndCanOnlyBeRemoved() {
        let claude = rows(people: [user("claude", "Claude", agent: true)], currentUserId: nil,
                          notConnected: ["claude"])[1]
        for tapRemoves in [false, true] {
            let editor = AssigneeEditor(rows: [claude], tapRemoves: tapRemoves,
                                        isSelected: { $0.userId == "claude" }, onPick: { _ in })
            XCTAssertTrue(editor.isSelected(claude))
            XCTAssertEqual(editor.canPick(claude), tapRemoves)
        }
    }

    /// The not-connected row lays out in both iOS layouts.
    func testADEV1123TheNotConnectedRowLaysOut() {
        let rows = self.rows(people: [user("claude", "Claude", agent: true)], currentUserId: nil,
                             notConnected: ["claude"])
        for layout in [AssigneeEditorLayout.detail, .quickAdd] {
            let editor = AssigneeEditor(rows: rows, layout: layout, isSelected: { _ in false }, onPick: { _ in })
            let size = UIHostingController(rootView: editor).sizeThatFits(in: CGSize(width: 360, height: 800))
            XCTAssertGreaterThan(size.height, layout.avatarSize * 2)
        }
    }

    /// The editor draws in both iOS layouts, with people, while agents load, and with no one else.
    func testADEV959TheEditorLaysOutInBothLayouts() {
        for layout in [AssigneeEditorLayout.detail, .quickAdd] {
            for people in [[user("u1", "Adam")], []] {
                let editor = AssigneeEditor(rows: rows(people: people, currentUserId: "u1"),
                                            layout: layout, isLoadingAgents: people.isEmpty,
                                            isSelected: { $0.userId == "u1" }, onPick: { _ in })
                let size = UIHostingController(rootView: editor).sizeThatFits(in: CGSize(width: 360, height: 800))
                XCTAssertGreaterThan(size.height, 0, "\(people.count) people")
            }
        }
    }
}
