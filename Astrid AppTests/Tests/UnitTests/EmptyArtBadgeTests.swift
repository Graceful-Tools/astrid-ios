//  EmptyArtBadgeTests.swift
//  ADEV-604 replaced ADEV-527's badge (a flat gear or hourglass on a white tile, covering the
//  frame's baked-in progress bar and clock) with the frame's own 3D marker, painted into the art
//  and drawn moving over the frame without it: Inbox's bulb blinks, Doing's gear turns, Waiting's
//  hourglass runs and turns over. These pin how each moves, in step with web
//  (`.empathy-marker-*` in astrid-web `styles/components.css`).

import XCTest
@testable import Astrid_App

final class EmptyArtBadgeTests: XCTestCase {
    private func at(_ cycle: Double, _ phase: Double) -> Date {
        Date(timeIntervalSince1970: cycle * (1_000_000 + phase))
    }

    func testADEV604TheGearTurnsOnceAPeriodWithTheHeadersGear() {
        let cycle = EmpathyMarkerMotion.gearSecondsPerTurn
        XCTAssertEqual(cycle, BoardColumnSymbolView.secondsPerTurn)
        XCTAssertEqual(EmpathyMarkerMotion.gearAngle(at: at(cycle, 0)), 0, accuracy: 0.01)
        XCTAssertEqual(EmpathyMarkerMotion.gearAngle(at: at(cycle, 0.25)), 90, accuracy: 0.01)
        XCTAssertEqual(EmpathyMarkerMotion.gearAngle(at: at(cycle, 0.5)), 180, accuracy: 0.01)
    }

    /// Sprites in the manifest's order: 0 half (the still pose), 1 full, 2 empty.
    func testADEV604TheHourglassRunsFullHalfEmptyThenTurnsOver() {
        let cycle = EmpathyMarkerMotion.hourglassCycle
        let pose = { EmpathyMarkerMotion.hourglass(at: self.at(cycle, $0)) }
        XCTAssertEqual(pose(0.1), .init(sprite: 1, degrees: 0))
        XCTAssertEqual(pose(0.4), .init(sprite: 0, degrees: 0))
        XCTAssertEqual(pose(0.6), .init(sprite: 2, degrees: 0))
        XCTAssertEqual(pose(0.87).sprite, 2)
        XCTAssertEqual(pose(0.87).degrees, 90, accuracy: 1, "halfway over")
        XCTAssertEqual(pose(0.99).degrees, 180, accuracy: 0.01, "empty upside down is full: the loop has no jump")
    }

    func testADEV604TheBulbIsLitThenFlickersOffAndBack() {
        let cycle = EmpathyMarkerMotion.bulbCycle
        let off = { EmpathyMarkerMotion.bulbOffOpacity(at: self.at(cycle, $0)) }
        XCTAssertEqual(off(0.2), 0, accuracy: 0.01, "lit most of the time")
        XCTAssertEqual(off(0.78), 1, accuracy: 0.01)
        XCTAssertEqual(off(0.835), 0, accuracy: 0.01)
        XCTAssertEqual(off(0.89), 1, accuracy: 0.01)
        XCTAssertEqual(off(0.75), 0.5, accuracy: 0.05, "a soft edge, not a hard cut")
        XCTAssertEqual(off(0.97), 0, accuracy: 0.01)
    }
}
