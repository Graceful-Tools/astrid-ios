import XCTest
@testable import Astrid_App

/// ADEV-1037: List Settings' Sort & Filters tab skipped a save while one was in flight, so a
/// second change made during the first save was never sent. The queue keeps the latest change
/// and saves it once the running save finishes.
@MainActor
final class LatestSaveQueueTests: XCTestCase {

    /// A save the test finishes by hand, so a second change can land while it is in flight.
    private final class Gate {
        private var continuations: [CheckedContinuation<Void, Never>] = []
        var waiting: Int { continuations.count }
        func wait() async { await withCheckedContinuation { continuations.append($0) } }
        func openNext() { if !continuations.isEmpty { continuations.removeFirst().resume() } }
    }

    private func settle() async {
        for _ in 0..<20 { await _Concurrency.Task.yield() }
    }

    func testADEV1037_aChangeDuringASaveIsSavedAfterIt() async {
        let queue = LatestSaveQueue()
        let gate = Gate()
        var saved: [String] = []

        queue.submit { saved.append("sort=priority"); await gate.wait() }
        await settle()
        XCTAssertTrue(queue.isSaving)

        queue.submit { saved.append("sort=priority,filter=high"); await gate.wait() }
        await settle()
        XCTAssertEqual(saved, ["sort=priority"], "the second save waits for the first")

        gate.openNext()
        await settle()
        XCTAssertEqual(saved, ["sort=priority", "sort=priority,filter=high"],
                       "the change made during the first save must still be saved")

        gate.openNext()
        await settle()
        XCTAssertFalse(queue.isSaving)
    }

    func testADEV1037_onlyTheLatestOfSeveralChangesIsSaved() async {
        let queue = LatestSaveQueue()
        let gate = Gate()
        var saved: [Int] = []

        queue.submit { saved.append(1); await gate.wait() }
        await settle()
        queue.submit { saved.append(2); await gate.wait() }
        queue.submit { saved.append(3); await gate.wait() }
        await settle()

        gate.openNext()
        await settle()
        gate.openNext()
        await settle()
        XCTAssertEqual(saved, [1, 3], "an intermediate state is superseded, not sent")
        XCTAssertFalse(queue.isSaving)
    }

    func testADEV1037_anIdleQueueSavesAtOnce() async {
        let queue = LatestSaveQueue()
        var saved = 0
        queue.submit { saved += 1 }
        await settle()
        queue.submit { saved += 1 }
        await settle()
        XCTAssertEqual(saved, 2)
        XCTAssertFalse(queue.isSaving)
    }
}
