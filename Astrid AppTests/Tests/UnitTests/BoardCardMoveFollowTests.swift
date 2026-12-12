//  BoardCardMoveFollowTests.swift
//  ADEV-175: "when completing a task on the board, update where the arrow on the task details
//  points so it points to the moved task item (e.g. points to the done column and the task). When
//  marking as to-do, do the same, moving the arrow and scrolling the board horizontally."
//  The open card moving to another column is told apart from another task being opened, the board
//  scrolls the new column clear of the panel, and the moved card's position survives the old card
//  leaving the column it came from.

import XCTest
@testable import Astrid_App

@MainActor
final class BoardCardMoveFollowTests: XCTestCase {

    // MARK: - A move, not a new selection

    func testCompletingTheOpenCardIsAMoveIntoDone_ADEV175() {
        let before = BoardCardCallout.Spot(taskId: "t", columnId: "doing")
        let after = BoardCardCallout.Spot(taskId: "t", columnId: "done")
        XCTAssertEqual(BoardCardCallout.moved(from: before, to: after), after)
    }

    func testMarkingItToDoIsAMoveOutOfDone_ADEV175() {
        let before = BoardCardCallout.Spot(taskId: "t", columnId: "done")
        let after = BoardCardCallout.Spot(taskId: "t", columnId: "inbox")
        XCTAssertEqual(BoardCardCallout.moved(from: before, to: after), after)
    }

    func testOpeningAnotherTaskOrStayingPutIsNotAMove_ADEV175() {
        let a = BoardCardCallout.Spot(taskId: "a", columnId: "doing")
        XCTAssertNil(BoardCardCallout.moved(from: a, to: .init(taskId: "b", columnId: "done")))
        XCTAssertNil(BoardCardCallout.moved(from: a, to: a))
        XCTAssertNil(BoardCardCallout.moved(from: nil, to: a), "opening the panel is not a move")
        XCTAssertNil(BoardCardCallout.moved(from: a, to: nil), "closing it is not a move")
    }

    // MARK: - Scrolling the new column into view

    private let board = CGRect(x: 0, y: 0, width: 1180, height: 820)

    func testACardOpenedOnTheLeftKeepsItsNewColumnOnTheLeft_ADEV175() {
        // Its panel is on the right, so the column it moved into scrolls to the leading edge.
        let card = CGRect(x: 16, y: 200, width: 280, height: 72)
        XCTAssertEqual(BoardCardCallout.scrollEdge(openedCard: card, board: board), .leading)
    }

    func testACardOpenedOnTheRightKeepsItsNewColumnOnTheRight_ADEV175() {
        let card = CGRect(x: 884, y: 200, width: 280, height: 72)
        XCTAssertEqual(BoardCardCallout.scrollEdge(openedCard: card, board: board), .trailing)
    }

    func testNoOpenedCardScrollsToTheLeadingEdge_ADEV175() {
        XCTAssertEqual(BoardCardCallout.scrollEdge(openedCard: nil, board: board), .leading)
    }

    // MARK: - The reporter follows the card to its new column

    func testTheOldCardLeavingDoesNotEraseTheMovedCardsFrame_ADEV175() {
        let reporter = SelectedRowReporter()
        let inDoing = CGRect(x: 16, y: 200, width: 280, height: 72)
        let inDone = CGRect(x: 900, y: 120, width: 280, height: 72)
        reporter.openCard(taskId: "t", frame: inDoing, source: "card-in-doing")
        // The card is drawn in Done before the Doing card's onDisappear runs.
        reporter.reportCard(taskId: "t", frame: inDone, source: "card-in-done")
        reporter.clear(taskId: "t", source: "card-in-doing")
        XCTAssertEqual(reporter.cardFrame, inDone, "the arrow keeps pointing at the card in Done")
        XCTAssertEqual(reporter.midY, inDone.midY)
    }

    func testTheCardItselfLeavingStillClears_ADEV175() {
        let reporter = SelectedRowReporter()
        reporter.openCard(taskId: "t", frame: CGRect(x: 0, y: 0, width: 10, height: 10), source: "x")
        reporter.clear(taskId: "t", source: "x")
        XCTAssertNil(reporter.cardFrame)
    }

    func testReanchoringDocksThePanelBesideTheMovedCard_ADEV175() {
        let reporter = SelectedRowReporter()
        let inDoing = CGRect(x: 16, y: 200, width: 280, height: 72)
        let inDone = CGRect(x: 16, y: 120, width: 280, height: 72)
        reporter.openCard(taskId: "t", frame: inDoing, source: "a")
        reporter.reportCard(taskId: "t", frame: inDone, source: "b")
        XCTAssertEqual(reporter.openedCard?.frame, inDoing, "a scroll alone does not move the panel")
        reporter.reanchorOpenedCard(taskId: "t")
        XCTAssertEqual(reporter.openedCard, .init(taskId: "t", frame: inDone))
    }

    func testReanchoringIgnoresAnotherTask_ADEV175() {
        let reporter = SelectedRowReporter()
        let frame = CGRect(x: 16, y: 200, width: 280, height: 72)
        reporter.openCard(taskId: "t", frame: frame, source: "a")
        reporter.reanchorOpenedCard(taskId: "other")
        XCTAssertEqual(reporter.openedCard, .init(taskId: "t", frame: frame))
    }

    // MARK: - Close, move, open again — ADEV-833
    //
    // "[mac] task details overlay doesn't land in correct location after board move. it should
    // close task details, move card, open task details in right location."

    func testTheOpenCardMovingClosesItsPanelUntilTheCardSettles_ADEV833() {
        var reopen = BoardCardCallout.MoveReopen()
        XCTAssertTrue(reopen.showsPanel(for: "t"))
        reopen.began(.init(taskId: "t", columnId: "done"), openTaskId: "t")
        XCTAssertFalse(reopen.showsPanel(for: "t"), "the panel closes while its card moves")
        XCTAssertTrue(reopen.settled(taskId: "t"), "the card settled: open the panel again")
        XCTAssertTrue(reopen.showsPanel(for: "t"))
        XCTAssertFalse(reopen.settled(taskId: "t"), "only once per move")
    }

    func testAnotherCardMovingLeavesThePanelOpen_ADEV833() {
        var reopen = BoardCardCallout.MoveReopen()
        reopen.began(.init(taskId: "other", columnId: "done"), openTaskId: "t")
        XCTAssertTrue(reopen.showsPanel(for: "t"))
        XCTAssertFalse(reopen.settled(taskId: "other"), "nothing was closed, so nothing reopens")
    }

    func testOpeningAnotherTaskMidMoveShowsThatTask_ADEV833() {
        var reopen = BoardCardCallout.MoveReopen()
        reopen.began(.init(taskId: "t", columnId: "done"), openTaskId: "t")
        reopen.selectionChanged(to: "u")
        XCTAssertTrue(reopen.showsPanel(for: "u"))
        XCTAssertFalse(reopen.settled(taskId: "t"), "the move it was waiting on no longer matters")
        reopen.selectionChanged(to: nil)
        XCTAssertFalse(reopen.showsPanel(for: nil), "nothing open, nothing shown")
    }

    // MARK: - Open again only once the board has stopped — ADEV-846
    //
    // "if changing a tasks state causes the board to shift left or right, the popover doesn't open
    // in the right location. make sure you open the popover AFTER the board shifts left or right."

    func testACardStillSlidingIsNotSettled_ADEV846() {
        var watch = BoardCardCallout.StillWatch()
        // The board is still shifting: each sample finds the card somewhere else.
        for x in stride(from: 900, through: 300, by: -100) {
            XCTAssertFalse(watch.sample(CGRect(x: CGFloat(x), y: 120, width: 280, height: 72)),
                           "the card at x=\(x) is still moving")
        }
    }

    func testACardThatHoldsStillIsSettled_ADEV846() {
        var watch = BoardCardCallout.StillWatch()
        let moving = CGRect(x: 500, y: 120, width: 280, height: 72)
        let resting = CGRect(x: 16, y: 120, width: 280, height: 72)
        XCTAssertFalse(watch.sample(moving))
        var settledAfter = 0
        for n in 1...BoardCardCallout.StillWatch.stillSamples + 1 {
            if watch.sample(resting) { settledAfter = n; break }
        }
        XCTAssertEqual(settledAfter, BoardCardCallout.StillWatch.stillSamples + 1,
                       "settled once the card has held its place for every sample the rule asks for")
    }

    func testAHalfPointOfDriftStillCountsAsStill_ADEV846() {
        var watch = BoardCardCallout.StillWatch()
        var settled = false
        for n in 0...BoardCardCallout.StillWatch.stillSamples {
            settled = watch.sample(CGRect(x: 16 + CGFloat(n) * 0.2, y: 120, width: 280, height: 72))
        }
        XCTAssertTrue(settled, "sub-point drift at the end of an ease-out is not a moving board")
    }

    func testNoCardOnScreenIsNotSettled_ADEV846() {
        var watch = BoardCardCallout.StillWatch()
        for _ in 0...BoardCardCallout.StillWatch.stillSamples {
            XCTAssertFalse(watch.sample(nil), "a card not drawn yet has no place to open beside")
        }
    }

    func testTheWatchGivesUpSoTheDetailsAlwaysComeBack_ADEV846() {
        var watch = BoardCardCallout.StillWatch()
        var x: CGFloat = 0
        var samples = 0
        while !watch.expired {
            x += 50
            _ = watch.sample(CGRect(x: x, y: 0, width: 10, height: 10))
            samples += 1
            XCTAssertLessThanOrEqual(samples, BoardCardCallout.StillWatch.maxSamples, "bounded")
        }
        XCTAssertEqual(samples, BoardCardCallout.StillWatch.maxSamples)
    }

    // MARK: - iPad: re-dock only once the board has stopped — ADEV-848
    //
    // "When changing a task's state on the iPad board moves its card to another column and the
    // board scrolls left or right, the details panel must open (or re-dock) beside the card only
    // AFTER the board has finished shifting."

    func testThePanelDocksWhereTheMovedCardStopsNotMidSlide_ADEV848() async {
        let reporter = SelectedRowReporter()
        reporter.openCard(taskId: "t", frame: CGRect(x: 16, y: 200, width: 280, height: 72), source: "doing")
        // The scroll has called itself done, but the board is still sliding the card into place.
        var slide = [900, 640, 380, 160, 40, 16].map { CGRect(x: CGFloat($0), y: 120, width: 280, height: 72) }
        reporter.reportCard(taskId: "t", frame: slide.removeFirst(), source: "done")
        var pauses = 0
        await reporter.reanchorOpenedCardOnceStill(taskId: "t") {
            pauses += 1
            if !slide.isEmpty { reporter.reportCard(taskId: "t", frame: slide.removeFirst(), source: "done") }
        }
        XCTAssertEqual(reporter.openedCard?.frame.minX, 16, "docked beside the card where it came to rest")
        XCTAssertLessThan(pauses, BoardCardCallout.StillWatch.maxSamples, "settled, not timed out")
    }

    func testARedockForAnotherTaskLeavesThePanelWhereItWas_ADEV848() async {
        let reporter = SelectedRowReporter()
        let opened = CGRect(x: 16, y: 200, width: 280, height: 72)
        reporter.openCard(taskId: "t", frame: opened, source: "a")
        await reporter.reanchorOpenedCardOnceStill(taskId: "other") {}
        XCTAssertEqual(reporter.openedCard, .init(taskId: "t", frame: opened))
    }
}
