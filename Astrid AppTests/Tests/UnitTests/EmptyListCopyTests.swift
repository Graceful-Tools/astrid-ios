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

    private func listKey(_ list: TaskList?, selectedListId: String? = nil, featured: Bool = false) throws -> String {
        try key(EmptyListCopy.request(for: list, selectedListId: selectedListId ?? list?.id, featured: featured))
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
        XCTAssertEqual(EmptyListCopy.taskList(selectedListId: "search", searchText: "", list: nil),
                       NSLocalizedString("tasks.search_tasks_placeholder", comment: ""))
    }

    /// ADEV-1520: a typed search that finds nothing is not a list with no tasks.
    func testADEV1520_aSearchThatFindsNothingSaysNothingMatches() {
        let words = NSLocalizedString("empty.filtered", comment: "")
        XCTAssertNotEqual(words, "empty.filtered")
        XCTAssertEqual(EmptyListCopy.taskList(selectedListId: "my-tasks", searchText: "milk", list: nil), words)
        XCTAssertEqual(EmptyListCopy.taskList(selectedListId: "search", searchText: "milk", list: nil), words)
    }

    /// ADEV-1520: the words when filters hide every task, on My Tasks, a list, a featured list and
    /// a project; each keeps its own words when nothing is hidden.
    func testADEV1520_hiddenTasksSayNothingMatches() throws {
        let list = TestHelpers.createTestList(privacy: .PUBLIC)
        for request in [EmptyListCopy.request(for: nil, selectedListId: "my-tasks", filtered: true),
                        EmptyListCopy.request(for: nil, selectedListId: "loading", filtered: true),
                        EmptyListCopy.request(for: list, selectedListId: list.id, filtered: true),
                        EmptyListCopy.request(for: list, selectedListId: list.id, featured: true, filtered: true),
                        EmptyListCopy.request(for: virtual(nil), selectedListId: "saved", filtered: true),
                        EmptyListCopy.projectRequest(nil, filtered: true)] {
            XCTAssertEqual(try key(request), "empty.filtered")
        }
        XCTAssertEqual(try key(EmptyListCopy.request(for: list, selectedListId: list.id, filtered: false)), "empty.public")
        XCTAssertEqual(EmptyListCopy.taskList(selectedListId: "search", searchText: "", list: nil, filtered: true),
                       NSLocalizedString("tasks.search_tasks_placeholder", comment: ""), "nothing typed yet")
    }

    func testADEV958_aProjectSaysSoInsteadOfABareLine() throws {
        let domain = TestHelpers.createTestList()
        var status = TestHelpers.createTestList()
        status.listType = "status"
        let project = Project(id: "p", name: "P", lists: [domain, status])
        XCTAssertEqual(try key(EmptyListCopy.projectRequest(project)), "empty.project")
        XCTAssertEqual(try key(EmptyListCopy.projectRequest(Project(id: "p", name: "P", lists: [status]))),
                       "empty.no_lists", "status columns are not lists to add to")
        XCTAssertEqual(try key(EmptyListCopy.projectRequest(nil)), "empty.project",
                       "a project not loaded yet never claims to have no lists")
    }

    /// Every key the core can answer has words in every language, and `empty.default` keeps the
    /// name it is given.
    func testADEV958_everyCoreKeyResolvesInEveryLanguage() throws {
        let keys = ["empty.filtered", "empty.featured", "empty.today", "empty.my_tasks", "empty.assigned", "empty.not_in_list",
                    "empty.shared", "empty.public", "empty.personal", "empty.default",
                    "empty.default_no_name", "empty.no_lists", "empty.project"]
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
