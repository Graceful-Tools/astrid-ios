//  ProjectSettingsTests.swift
//  ADEV-915 (Jon, 2026-12-14): "Add project settings accessible through gear in header, just like
//  list settings. Default list, Add list, and rest of project settings from settings menu should be
//  here." The project view's header gets a gear; it opens Project settings.

import XCTest
@testable import Astrid_App

final class ProjectSettingsTests: XCTestCase {

    private let owned = Project(id: "p1", name: "Launch", ownerId: "me")
    private let adminOf = Project(id: "p2", name: "Ops", ownerId: "someone",
                                  members: [ProjectMember(id: "m1", projectId: "p2", userId: "me", role: "admin")])
    private let memberOf = Project(id: "p3", name: "Docs", ownerId: "someone",
                                   members: [ProjectMember(id: "m2", projectId: "p3", userId: "me", role: "member")])

    func testADEV915_theGearShowsOnAProjectOnlyWithProjectMode() {
        XCTAssertTrue(ProjectSettings.showsGear(project: owned, offered: true))
        XCTAssertFalse(ProjectSettings.showsGear(project: owned, offered: false))
        XCTAssertFalse(ProjectSettings.showsGear(project: nil, offered: true), "no project, no gear")
    }

    func testADEV915_theOwnerGetsEverySection() {
        XCTAssertEqual(ProjectSettings.sections(project: owned, userId: "me", offered: true, offersNewList: true),
                       [.defaultList, .lists, .details, .delete])
    }

    func testADEV915_anAdminEditsButDoesNotDelete() {
        XCTAssertEqual(ProjectSettings.sections(project: adminOf, userId: "me", offered: true, offersNewList: true),
                       [.defaultList, .lists, .details])
    }

    /// The default list is the person's own choice (saved with their project view), so a member
    /// who may not edit the project still picks theirs.
    func testADEV915_aMemberStillPicksTheirDefaultList() {
        XCTAssertEqual(ProjectSettings.sections(project: memberOf, userId: "me", offered: true, offersNewList: false),
                       [.defaultList])
        XCTAssertEqual(ProjectSettings.sections(project: memberOf, userId: "me", offered: true, offersNewList: true),
                       [.defaultList, .lists], "New List in Project… where the core offers it")
    }

    func testADEV915_theDefaultListChoicesAreTheProjectsRowsInOrder() {
        let lists = [TaskList(id: "a", name: "Alpha"), TaskList(id: "b", name: "Beta"), TaskList(id: "c", name: "Gamma")]
        XCTAssertEqual(ProjectSettings.defaultListChoices(rowIds: ["c", "missing", "a"], lists: lists).map(\.id),
                       ["c", "a"], "a row whose list is gone is not offered")
    }

    func testADEV915_theProjectHeaderOpensProjectSettings() throws {
        let view = try RepositoryLocator.source(at: "Astrid App/Views/Lists/ProjectTasksView.swift")
        XCTAssertTrue(view.contains("ProjectSettingsSheet("), "the gear opens Project settings")
        XCTAssertTrue(view.contains("projectView.settings"))
    }
}
