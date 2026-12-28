//  PersonalAgentPickerTests.swift
//  ADEV-1382 — "Jon's Claude" in the assignee picker: its name, its tool's icon, and why somebody
//  else's agent cannot be picked.
//
//  Whether you may give an agent work is its owner's choice on each list, so a picker has to ask
//  about the task's own lists. The account's answer, which every picker already had, cannot say.

import SwiftUI
import XCTest
@testable import Astrid_App

@MainActor
final class PersonalAgentPickerTests: DefaultsTestCase {

    /// The user search's record of a personal agent, as the server writes it.
    private func agent(_ id: String, owner: String, kind: String = "claude", mine: Bool, canAssign: Bool) throws -> User {
        let tool = kind.capitalized
        let reason = canAssign ? "" : #","reason":{"code":"ownerOnly","key":"agents.personal.only_owner","owner":"\#(owner)"}"#
        let json = """
        {"id":"\(id)","email":"\(kind)-3f9a1c72@example.com","name":"Stored name","isAIAgent":true,
         "aiAgentType":"openclaw_worker","isConnected":true,
         "agent":{"kind":"\(kind)","owner":{"id":"\(owner.lowercased())","name":"\(owner)"},
                  "name":{"key":"agents.personal.name","owner":"\(owner)","agent":"\(tool)"},
                  "isMine":\(mine),"canAssign":\(canAssign)\(reason)}}
        """
        return try JSONDecoder().decode(User.self, from: Data(json.utf8))
    }

    private let me = User(id: "jon", email: "jon@example.com", name: "Jon", image: nil)

    /// The picker's rows on a list whose members are `members`, as the core answers for `agents`.
    private func rows(members: [String], agents: [User]) throws -> [AssigneeRow] {
        var list = TaskList(id: "l", name: "List")
        list.listMembers = members.map {
            // A list's own record of an agent says nothing of its owner.
            var user = User(id: $0, email: "\($0)@example.com", name: $0, image: nil)
            user.isAIAgent = true
            return ListMember(id: "lm-\($0)", listId: "l", userId: $0, role: "MEMBER", user: user)
        }
        let session = try CoreBoardFixture.session(lists: [list], projects: [])
        let question = AssigneeQuestion(listIds: ["l"], agents: agents, currentUser: me)
        return AssigneeRow.rows(try CoreRowsFixture.wait(session, question.command, as: AssigneeAnswer.self),
                                currentUserId: "jon")
    }

    func testADEV1382APersonalAgentIsNamedAfterItsOwnerAndWearsItsToolsIcon() throws {
        let claude = try agent("a", owner: "Jon", mine: true, canAssign: true)
        XCTAssertEqual(claude.displayName, String(format: NSLocalizedString("agents.personal.name", comment: ""), "Jon", "Claude"))
        XCTAssertNotEqual(claude.displayName, "Stored name")
        XCTAssertEqual(claude.agentBrandImageAsset, "ai-claude")
        XCTAssertEqual(try agent("b", owner: "Cathy", kind: "copilot", mine: false, canAssign: true).agentBrandImageAsset,
                       "ai-copilot")
    }

    /// A name its owner chose is the name, and a string this app does not have falls back to the
    /// name the server stored.
    func testADEV1382AChosenNameWinsAndAnUnknownStringFallsBack() throws {
        var claude = try agent("a", owner: "Jon", mine: true, canAssign: true)
        claude.agent?.name = UserAgent.Words(chosen: "Night shift")
        XCTAssertEqual(claude.displayName, "Night shift")
        claude.agent?.name = UserAgent.Words(key: "agents.personal.not_a_string", owner: "Jon")
        XCTAssertEqual(claude.displayName, "Stored name")
    }

    /// Every one of core's words fills in, in the language the tests run in.
    func testADEV1382EveryWordIsHere() {
        for key in ["name", "name_custom", "name_no_owner", "name_custom_no_owner", "only_owner",
                    "only_owner_no_name", "cannot_edit_list", "not_your_agent"] {
            let owner = key.hasPrefix("name") && !key.hasSuffix("no_owner") || key == "only_owner" ? "Jon" : nil
            let tool = key == "name" || key == "name_no_owner" ? "Claude" : nil
            let text = UserAgent.Words(key: "agents.personal.\(key)", owner: owner, agent: tool).text
            XCTAssertNotNil(text, key)
            XCTAssertFalse(text?.contains("%") == true, "\(key): \(text ?? "")")
            for word in [owner, tool].compactMap({ $0 }) { XCTAssertTrue(text?.contains(word) == true, key) }
        }
    }

    /// Yours comes first and can be picked. Somebody else's says why it cannot, and does not offer
    /// to connect it.
    func testADEV1382SomebodyElsesAgentSaysWhyItCannotBePicked() throws {
        let rows = try rows(members: ["cathys", "jons"],
                            agents: [agent("cathys", owner: "Cathy", kind: "copilot", mine: false, canAssign: false),
                                     agent("jons", owner: "Jon", mine: true, canAssign: true)])
        XCTAssertEqual(rows.prefix(3).map(\.id), ["__unassigned__", "jons", "cathys"])
        XCTAssertEqual(rows.prefix(3).map(\.isAssignable), [true, true, false])
        let reason = String(format: NSLocalizedString("agents.personal.only_owner", comment: ""), "Cathy")
        XCTAssertEqual(rows[2].subtitle, reason)
        XCTAssertEqual(rows[2].whyNot, reason)
        XCTAssertTrue(rows[2].isRefused)
        XCTAssertNil(rows[1].whyNot)
    }

    // MARK: - Asked of the task's own lists

    /// The list's answer comes before the account's, so the owner's choice there is what counts.
    func testADEV1382APickerAsksAboutTheTasksOwnLists() async throws {
        let onList = try agent("cathys", owner: "Cathy", mine: false, canAssign: false)
        let shared = User(id: "claude", email: "claude@example.com", name: "Claude", image: nil, isAIAgent: true)
        let accounts = User(id: "cathys", email: nil, name: "Stored name", image: nil, isAIAgent: true)
        var asked: [[String]] = []
        let agents = AssignableAgents(cache: AIAgentCache(defaults: defaults, key: AIAgentCache.assignableKey),
                                      searchLists: { asked.append($0); return [onList, self.me] },
                                      search: { [shared, accounts] })
        await agents.refresh()
        await agents.refresh(on: ["l"])
        await agents.refresh(on: [])
        XCTAssertEqual(asked, [["l"]], "no list, nothing to ask")
        XCTAssertEqual(agents.offered(on: ["l"]), [onList, shared])
        XCTAssertEqual(agents.offered(on: ["other"]), [shared, accounts])
        agents.reset()
        XCTAssertEqual(agents.offered(on: ["l"]), [])
    }

    /// An owner who opens their agent to the list changes no id and no name, and still reaches the
    /// picker: its answers are kept by key.
    func testADEV1382TheOwnersYesIsANewQuestion() throws {
        let before = AssigneeQuestion(listIds: ["l"], agents: [try agent("a", owner: "Cathy", mine: false, canAssign: false)])
        let after = AssigneeQuestion(listIds: ["l"], agents: [try agent("a", owner: "Cathy", mine: false, canAssign: true)])
        XCTAssertNotEqual(before.key, after.key)
    }
}
