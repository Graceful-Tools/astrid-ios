import SwiftUI
import XCTest
@testable import Astrid_App

/// ADEV-1445: a future date or a blocker moves a board task to Waiting on the server, and the open
/// task details show it.
@MainActor
final class TaskDetailStoredLaneTests: XCTestCase {
    private func task(_ id: String, title: String = "Paint", lane: String?) -> Task {
        Task(id: id, title: title, statusRole: lane)
    }

    func test_ADEV1445_theOpenTaskTakesTheLaneTheServerMovedItTo() {
        let stored = StoredLane.of(taskId: "t1", realId: nil,
                                   in: [task("t2", lane: "doing"), task("t1", lane: "waiting")])
        let updated = stored?.applied(to: task("t1", title: "Typed just now", lane: "ready"))
        XCTAssertEqual(updated?.statusRole, "waiting")
        XCTAssertEqual(updated?.title, "Typed just now", "only the lane is taken")
    }

    func test_ADEV1445_aTaskOpenedUnderItsTemporaryIdIsFound() {
        let stored = StoredLane.of(taskId: "temp_1", realId: "t1", in: [task("t1", lane: "waiting")])
        XCTAssertEqual(stored, StoredLane(lane: "waiting"))
    }

    func test_ADEV1445_inboxIsALaneAndAnUnknownTaskIsNot() {
        XCTAssertNil(StoredLane.of(taskId: "t1", realId: nil, in: [task("t2", lane: "ready")]))
        let inbox = StoredLane.of(taskId: "t1", realId: nil, in: [task("t1", lane: nil)])
        XCTAssertEqual(inbox, StoredLane(lane: nil))
        XCTAssertNil(inbox?.applied(to: task("t1", lane: "waiting"))?.statusRole)
        XCTAssertNil(inbox?.applied(to: task("t1", lane: nil)), "nothing to change")
    }
}
