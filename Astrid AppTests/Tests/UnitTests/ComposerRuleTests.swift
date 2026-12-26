//  ComposerRuleTests.swift
//  ADEV-957: every quick add draws from the core's composer model (core ADEV-943). These replay the
//  core's `contracts/fixtures/composer.json` cases through the Swift request, so a drift between
//  the app's wire shape and the core's rule fails here. They replace the
//  `project-composer-has-no-list-picker` source contract.

import XCTest
@testable import Astrid_App

final class ComposerRuleTests: XCTestCase {
    private func list(_ id: String, _ name: String, owner: String = "me",
                      privacy: TaskList.Privacy? = nil, color: String? = "#ef4444") -> TaskList {
        var list = TaskList(id: id, name: name)
        list.ownerId = owner
        list.privacy = privacy
        list.color = color
        return list
    }

    private lazy var work = list("a", "Work")
    private lazy var home = list("b", "Home")
    private lazy var recipes = list("p", "Recipes", owner: "someone-else", privacy: .PUBLIC, color: nil)

    private func ask(_ surface: ComposerRule.Surface, list: TaskList? = nil, lists: [TaskList] = [],
                     statusRole: String? = nil, me: String? = "me",
                     width: ComposerRule.WidthClass = .regular) throws -> ComposerRule.Composer {
        try ComposerRule.ask(surface: surface, list: list, lists: lists, statusRole: statusRole,
                             currentUserId: me, widthClass: width)
    }

    private let fullRows: [ComposerRule.RowId] = [.who, .priority, .due]

    /// fixture `list/the-owner-adds-and-the-new-task-opens`
    func testADEV957_aListHasNoListRowAndOpensTheNewTask() throws {
        let composer = try ask(.list, list: work)
        XCTAssertTrue(composer.canAdd)
        XCTAssertFalse(composer.copyOnly)
        XCTAssertEqual(composer.rowIds, fullRows)
        XCTAssertEqual(composer.afterCreate, .openTask)
        XCTAssertEqual(composer.defaults.listId, "a")
        XCTAssertFalse(composer.defaults.followsPickedList)
        // The bar is the foot of the list's own column (core ADEV-1156), as the iPad draws it.
        XCTAssertEqual(composer.placeholder, .init(key: "tasks.addTaskPlaceholder", listName: nil))
        XCTAssertEqual(composer.layout, "twoColumn")
        XCTAssertEqual(composer.placement, "columnFooter")
    }

    /// fixtures `list/wide-names-the-list-in-the-prompt`, `list/compact-is-fixed-to-the-bottom`
    func testADEV957_widthDecidesThePromptAndPlacement() throws {
        let wide = try ask(.list, list: work, width: .wide)
        XCTAssertEqual(wide.placeholder, .init(key: "tasks.addTaskToList", listName: "Work"))
        XCTAssertEqual(wide.layout, "threeColumn")
        let compact = try ask(.list, list: work, width: .compact)
        XCTAssertTrue(compact.fixedToBottom)
        XCTAssertEqual(compact.placeholder.key, "tasks.addTaskPlaceholder")
    }

    /// fixture `list/my-tasks-needs-only-a-signed-in-viewer`
    func testADEV957_myTasksNeedsOnlyASignedInViewer() throws {
        let composer = try ask(.list)
        XCTAssertTrue(composer.canAdd)
        XCTAssertNil(composer.defaults.listId)
        XCTAssertEqual(composer.rowIds, fullRows)
    }

    /// fixtures `list/a-read-only-public-list-is-copy-only`, `list/nobody-signed-in-can-neither-add-nor-copy`
    func testADEV957_theGate() throws {
        let copy = try ask(.list, list: recipes)
        XCTAssertFalse(copy.canAdd)
        XCTAssertTrue(copy.copyOnly)
        XCTAssertEqual(copy.rows, [])
        let nobody = try ask(.list, list: work, me: nil)
        XCTAssertFalse(nobody.canAdd)
        XCTAssertFalse(nobody.copyOnly)
    }

    /// fixture `boardColumn/is-inline-carries-its-status-and-stays`
    func testADEV957_aBoardColumnIsInlineCarriesItsStatusAndStays() throws {
        let composer = try ask(.boardColumn, list: work, statusRole: "doing", width: .compact)
        XCTAssertEqual(composer.placement, "inline")
        XCTAssertEqual(composer.defaults.statusRole, "doing")
        XCTAssertEqual(composer.afterCreate, .stay)
        // ADEV-1239: a compact column says "Add a task", the words this app already shows.
        XCTAssertEqual(composer.placeholder.key, "tasks.addTaskPlaceholder")
    }

    /// fixtures `project/several-lists-offer-the-list-row-and-stay`, `project/one-list-has-nothing-to-choose`
    func testADEV957_aProjectOffersTheListRowOnlyWithAChoice() throws {
        let several = try ask(.project, lists: [work, home])
        XCTAssertEqual(several.rowIds, [.list, .who, .priority, .due])
        XCTAssertEqual(several.listChoices, [.init(id: "a", name: "Work", color: "#ef4444"),
                                             .init(id: "b", name: "Home", color: "#ef4444")])
        XCTAssertEqual(several.listChoices(in: [home, work]).map(\.id), ["a", "b"], "the core's order")
        XCTAssertTrue(several.defaults.followsPickedList)
        XCTAssertNil(several.defaults.listId)
        XCTAssertEqual(several.afterCreate, .stay)

        let one = try ask(.project, lists: [work])
        XCTAssertEqual(one.rowIds, fullRows)
        XCTAssertEqual(one.defaults.listId, "a")
        XCTAssertFalse(one.defaults.followsPickedList)
    }

    /// fixture `project/lists-the-viewer-cannot-add-to-are-not-offered`
    func testADEV957_listsTheViewerCannotAddToAreNotOffered() throws {
        let composer = try ask(.project, lists: [work, recipes])
        XCTAssertEqual(composer.rowIds, fullRows)
        XCTAssertEqual(composer.defaults.listId, "a")
    }

    /// fixture `projectBoardColumn/offers-the-list-row-inside-the-column`
    func testADEV957_aProjectBoardColumnOffersTheListRow() throws {
        let composer = try ask(.projectBoardColumn, lists: [work, home], statusRole: "todo", width: .wide)
        XCTAssertEqual(composer.rowIds, [.list, .who, .priority, .due])
        XCTAssertEqual(composer.defaults.statusRole, "todo")
        XCTAssertEqual(composer.placeholder.key, "tasks.addTaskToCurrentList")
        XCTAssertEqual(composer.afterCreate, .stay)
    }

    /// fixtures `share/chooses-a-list-and-has-no-who-row`, `globalEntry/offers-the-list-row-and-opens-the-task`
    func testADEV957_shareAndGlobalEntry() throws {
        let share = try ask(.share, lists: [work], width: .compact)
        XCTAssertEqual(share.rowIds, [.list, .priority, .due])
        XCTAssertEqual(share.defaults.listId, "a")
        XCTAssertTrue(share.defaults.followsPickedList)

        let global = try ask(.globalEntry, lists: [work, home])
        XCTAssertEqual(global.rowIds, [.list, .who, .priority, .due])
        XCTAssertEqual(global.afterCreate, .openTask)
    }

    // MARK: - ADEV-962: the Mac global entry

    /// The ⌥Space window files into every list the person may add to, never a saved filter, and
    /// with nothing picked it is My Tasks; a create opens the new task.
    func testADEV962_globalEntryOffersEveryListTheViewerMayAddToButNotASavedFilter() throws {
        var filter = list("f", "Due this week")
        filter.isVirtual = true
        let composer = try ComposerRule.globalEntry(lists: [work, filter, recipes, home],
                                                    currentUserId: "me")
        XCTAssertEqual(composer.listChoices.map(\.id), ["a", "b"],
                       "a saved filter is no destination; a read-only list takes no new task")
        XCTAssertEqual(composer.rowIds, [.list, .who, .priority, .due])
        XCTAssertNil(composer.defaults.listId, "nothing picked is My Tasks")
        XCTAssertTrue(composer.defaults.followsPickedList)
        XCTAssertTrue(composer.opensNewTask)
    }

    /// Nobody signed in may not add from the global entry either.
    func testADEV962_globalEntrySignedOutCannotAdd() throws {
        let composer = try ComposerRule.globalEntry(lists: [work], currentUserId: nil)
        XCTAssertFalse(composer.canAdd)
    }

    // MARK: - ADEV-962: the gate takes over from each caller's own check

    private func shared(_ id: String, role: String) -> TaskList {
        var shared = list(id, "Team", owner: "someone-else", privacy: .SHARED)
        shared.listMembers = [ListMember(id: "m-\(id)", listId: id, userId: "me", role: role)]
        return shared
    }

    /// The list as the app holds it carries what the core's access rule reads (owner, privacy,
    /// public type, members and roles): the composer's gate gives the answer ListPermissions
    /// gave the list page, for every role, so the page can ask the composer instead.
    func testADEV962_theGateAgreesWithListPermissionsOnTheAppsOwnLists() {
        let collaborative: TaskList = {
            var l = list("c", "Open", owner: "someone-else", privacy: .PUBLIC)
            l.publicListType = "collaborative"
            return l
        }()
        let cases: [(TaskList, Bool)] = [
            (work, true), (recipes, false), (collaborative, true),
            (shared("s1", role: "member"), true), (shared("s2", role: "MEMBER"), true),
            (shared("s3", role: "admin"), true),
            (list("x", "Stranger's", owner: "someone-else", privacy: .PRIVATE), false),
        ]
        for (l, expected) in cases {
            XCTAssertEqual(ComposerRule.mayAdd(on: l, currentUserId: "me", feedbackListId: nil),
                           expected, l.name)
            XCTAssertEqual(ComposerRule.mayAdd(on: l, currentUserId: "me", feedbackListId: nil),
                           ListPermissions.canAddTasks(l, userId: "me"), "\(l.name) agrees")
        }
    }

    /// No list of its own (My Tasks, a saved filter) is always addable; the deployment's Bugs &
    /// Feedback list takes anyone's task (a brand rule the core does not hold); signed out, no
    /// real list takes one.
    func testADEV962_theGateOutsideTheCoresListRule() {
        var filter = list("f", "Due soon")
        filter.isVirtual = true
        XCTAssertTrue(ComposerRule.mayAdd(on: nil, currentUserId: "me", feedbackListId: nil))
        XCTAssertTrue(ComposerRule.mayAdd(on: filter, currentUserId: "me", feedbackListId: nil))
        XCTAssertTrue(ComposerRule.mayAdd(on: recipes, currentUserId: "me", feedbackListId: "p"))
        XCTAssertFalse(ComposerRule.mayAdd(on: work, currentUserId: nil, feedbackListId: nil))
    }
    // MARK: - ADEV-962: board columns and project add bars ask the same gate

    /// A project's add bar with a List row takes a task when any of its lists does (the core's
    /// `project` composer): a read-only default list still adds, through the row's other lists.
    /// With nothing to choose it is the one list's gate.
    func testADEV962_aProjectWithChoicesTakesATaskWhenAnyOfItsListsDoes() {
        let stranger = list("x", "Stranger's", owner: "someone-else", privacy: .PRIVATE)
        XCTAssertTrue(ComposerRule.mayAdd(on: recipes, choosingFrom: [recipes, work],
                                          currentUserId: "me", feedbackListId: nil))
        XCTAssertFalse(ComposerRule.mayAdd(on: recipes, choosingFrom: [recipes, stranger],
                                           currentUserId: "me", feedbackListId: nil))
        XCTAssertFalse(ComposerRule.mayAdd(on: recipes, choosingFrom: [],
                                           currentUserId: "me", feedbackListId: nil))
        XCTAssertTrue(ComposerRule.mayAdd(on: work, choosingFrom: [],
                                          currentUserId: "me", feedbackListId: nil))
        XCTAssertTrue(ComposerRule.mayAdd(on: recipes, choosingFrom: [recipes, stranger],
                                          currentUserId: "me", feedbackListId: "p"),
                      "the deployment's Bugs & Feedback list takes anyone's task")
        XCTAssertFalse(ComposerRule.mayAdd(on: work, choosingFrom: [work, home],
                                           currentUserId: nil, feedbackListId: nil))
    }

    /// A board column's "+ Add task" shows only where the person may add (ADEV-962), never on
    /// Done, and not without a list to add to. Hidden silently: no message takes its place.
    func testADEV962_aBoardColumnOnAListThePersonMayNotAddToHasNoFooter() {
        let ready = ProjectBoardColumn(id: "ready", name: "Ready", description: "", kind: .inbox)
        let done = ProjectBoardColumn(id: "done", name: "Done", description: "", kind: .done)
        let stranger = list("x", "Stranger's", owner: "someone-else", privacy: .PRIVATE)
        func shows(_ column: ProjectBoardColumn, _ list: TaskList?, _ choices: [TaskList] = []) -> Bool {
            BoardColumnView.showsFooter(column: column, list: list, listChoices: choices,
                                        currentUserId: "me", feedbackListId: nil)
        }
        XCTAssertTrue(shows(ready, work))
        XCTAssertFalse(shows(ready, recipes), "a read-only list's column takes no task")
        XCTAssertFalse(shows(done, work))
        XCTAssertFalse(shows(ready, nil))
        XCTAssertTrue(shows(ready, recipes, [recipes, work]), "a project board picks another list")
        XCTAssertFalse(shows(ready, recipes, [recipes, stranger]))
    }
}
