import AstridCore
import XCTest
@testable import Astrid_App

/// ADEV-958: what an empty list or project says is astrid-core's `emptyState` answer (core
/// ADEV-945), on iOS, the Mac and the project view. `EmptyListCopy` only says what the surface
/// is; the core's fixtures run in `SurfaceRulesTests` (Packages/AstridCore). These pin the
/// description iOS gives and that every key the core answers has words in the app bundle.
final class EmptyListCopyTests: XCTestCase {
    private func virtual(_ type: String?) -> TaskList {
        var list = TestHelpers.createTestList(isVirtual: true)
        list.virtualListType = type
        return list
    }

    private func key(_ request: EmptyStateRequest) throws -> String {
        try CoreRules.emptyState(request).messageKey
    }

    private func listKey(_ list: TaskList?, selectedListId: String? = nil, featured: Bool = false,
                         canAdd: Bool = true) throws -> String {
        try key(EmptyListCopy.request(for: list, selectedListId: selectedListId ?? list?.id, featured: featured,
                                      canAdd: canAdd))
    }

    /// ADEV-1535: a list opened from a read-only seat does not ask for a task its reader cannot
    /// add; a member's still does. `canAdd` is the gate that hides the add box.
    func testADEV1535_aReadOnlySeatIsNotAskedForATask() throws {
        func key(seat: String) throws -> String {
            var list = TestHelpers.createTestList(id: "l", privacy: .SHARED, ownerId: "owner")
            list.listMembers = [ListMember(id: "m", listId: "l", userId: "me", role: seat)]
            return try listKey(list, canAdd: ComposerRule.mayAdd(on: list, currentUserId: "me", feedbackListId: nil))
        }
        XCTAssertEqual(try key(seat: "viewer"), "empty.read_only")
        XCTAssertEqual(try key(seat: "member"), "empty.shared")
    }

    func testADEV1535_aListThatAsksForNoTaskKeepsItsWords() throws {
        XCTAssertEqual(try listKey(nil, selectedListId: "my-tasks", canAdd: false), "empty.my_tasks")
        XCTAssertEqual(try listKey(TestHelpers.createTestList(privacy: .PUBLIC), featured: true, canAdd: false),
                       "empty.featured")
    }

    func testADEV1535_aProjectNobodyHereMayAddToIsNotAskedForATask() throws {
        let project = Project(id: "p", name: "P", lists: [TestHelpers.createTestList()])
        XCTAssertEqual(try key(EmptyListCopy.projectRequest(project, canAdd: false)), "empty.read_only")
        XCTAssertEqual(try key(EmptyListCopy.projectRequest(project, canAdd: true)), "empty.project")
    }

    /// The words the views draw, not only the request behind them.
    func testADEV1535_theReadOnlyWordsAreSaid() {
        let words = NSLocalizedString("empty.read_only", comment: "")
        XCTAssertEqual(EmptyListCopy.taskList(selectedListId: "l", searchText: "",
                                              list: TestHelpers.createTestList(id: "l"), canAdd: false), words)
        XCTAssertEqual(EmptyListCopy.project(nil, canAdd: false), words)
    }

    func testADEV958_myTasksSaysTheCoresLineWhicheverWayItIsOpened() throws {
        XCTAssertEqual(try listKey(nil, selectedListId: "my-tasks"), "empty.my_tasks")
        XCTAssertEqual(try listKey(virtual("my-tasks")), "empty.my_tasks")
    }

    func testADEV958_systemListsAreToldWhichTheyAre() throws {
        XCTAssertEqual(try listKey(virtual("today")), "empty.today")
        XCTAssertEqual(try listKey(virtual("assigned")), "empty.assigned")
        XCTAssertEqual(try listKey(virtual("not-in-list")), "empty.not_in_list")
        XCTAssertEqual(try listKey(virtual("overdue")), "empty.default_no_name",
                       "a saved view of no system kind has no line of its own")
    }

    func testADEV958_aListIsPublicThenSharedThenPersonal() throws {
        XCTAssertEqual(try listKey(TestHelpers.createTestList(privacy: .PUBLIC)), "empty.public")
        XCTAssertEqual(try listKey(TestHelpers.createTestList(privacy: .SHARED)), "empty.shared",
                       "shared by the server's word even when the members were left out")
        var withMembers = TestHelpers.createTestList(privacy: .PRIVATE, ownerId: "owner")
        withMembers.listMembers = [ListMember(id: "m1", listId: withMembers.id, userId: "friend", role: "member")]
        XCTAssertEqual(try listKey(withMembers), "empty.shared", "two people on it make it shared")
        XCTAssertEqual(try listKey(TestHelpers.createTestList(privacy: .PRIVATE, ownerId: "owner")), "empty.personal")
    }

    func testADEV958_browsingAFeaturedListSaysCopyIt() throws {
        XCTAssertEqual(try listKey(TestHelpers.createTestList(privacy: .PUBLIC), featured: true), "empty.featured")
    }

    func testADEV958_aListNotLoadedYetSaysThePlainLine() throws {
        XCTAssertEqual(try listKey(nil, selectedListId: "some-list-id"), "empty.default_no_name")
    }

    func testADEV958_searchPromptsUntilSomethingIsTyped() {
        XCTAssertEqual(EmptyListCopy.taskList(selectedListId: "search", searchText: "", list: nil, canAdd: true),
                       NSLocalizedString("tasks.search_tasks_placeholder", comment: ""))
    }

    /// ADEV-1520: a typed search that finds nothing says nothing matches. It asked for a first task.
    func testADEV1520_aSearchThatFindsNothingSaysNothingMatches() {
        let words = NSLocalizedString("empty.filtered", comment: "")
        for selected in ["my-tasks", "search"] {
            XCTAssertEqual(EmptyListCopy.taskList(selectedListId: selected, searchText: "milk", list: nil, canAdd: true),
                           words, selected)
        }
    }

    /// ADEV-1520: a list, My Tasks or a project whose filters hide every task says so.
    func testADEV1520_hiddenTasksSayNothingMatches() {
        let words = NSLocalizedString("empty.filtered", comment: "")
        XCTAssertEqual(EmptyListCopy.taskList(selectedListId: "my-tasks", searchText: "", list: nil, canAdd: true,
                                              filtered: true), words)
        XCTAssertEqual(EmptyListCopy.taskList(selectedListId: "l", searchText: "",
                                              list: TestHelpers.createTestList(id: "l"), canAdd: true, filtered: true),
                       words)
        XCTAssertEqual(EmptyListCopy.taskList(selectedListId: "v", searchText: "", list: virtual(nil), canAdd: true,
                                              filtered: true), words)
        XCTAssertEqual(EmptyListCopy.project(nil, canAdd: true, filtered: true), words)
    }

    func testADEV958_aProjectSaysSoInsteadOfABareLine() throws {
        let domain = TestHelpers.createTestList()
        var status = TestHelpers.createTestList()
        status.listType = "status"
        let project = Project(id: "p", name: "P", lists: [domain, status])
        XCTAssertEqual(try key(EmptyListCopy.projectRequest(project, canAdd: true)), "empty.project")
        XCTAssertEqual(try key(EmptyListCopy.projectRequest(Project(id: "p", name: "P", lists: [status]), canAdd: true)),
                       "empty.no_lists", "status columns are not lists to add to")
        XCTAssertEqual(try key(EmptyListCopy.projectRequest(nil, canAdd: true)), "empty.project",
                       "a project not loaded yet never claims to have no lists")
    }

    /// Every key the core can answer has words in every language, and `empty.default` keeps the
    /// name it is given.
    func testADEV958_everyCoreKeyResolvesInEveryLanguage() throws {
        let keys = ["empty.featured", "empty.today", "empty.my_tasks", "empty.assigned", "empty.not_in_list",
                    "empty.shared", "empty.public", "empty.personal", "empty.default",
                    "empty.default_no_name", "empty.no_lists", "empty.project", "empty.read_only",
                    "empty.filtered"]
        for lang in ["en", "es", "fr", "de", "it", "ja", "ko", "nl", "pt", "ru", "zh-Hans", "zh-Hant"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: lang, ofType: "lproj"), lang)
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in keys {
                XCTAssertNotEqual(bundle.localizedString(forKey: key, value: nil, table: nil), key,
                                  "\(lang) is missing \(key)")
            }
        }
        let text = EmptyListCopy.text(EmptyStateRequest(surface: .list, listName: "Groceries"))
        XCTAssertTrue(text.contains("Groceries"), text)
        XCTAssertFalse(text.contains("%"), text)
    }
}
