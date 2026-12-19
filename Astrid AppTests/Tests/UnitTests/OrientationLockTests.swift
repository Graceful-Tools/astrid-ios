//  OrientationLockTests.swift
//  ADEV-233 — Jon, 2026-11-23: "on iphone when looking at a decision matrix I am unable to view it
//  in landscape ... the app generally doesn't allow this, but we should enable this through a
//  button." The iPhone stays upright everywhere until a full-screen grid asks for landscape.

import UIKit
import XCTest
@testable import Astrid_App

@MainActor
final class OrientationLockTests: XCTestCase {

    func testADEV233_anIPhoneStaysUprightUnlessAGridAsks() {
        XCTAssertEqual(OrientationLock.mask(idiom: .phone, turn: .upright), [.portrait, .portraitUpsideDown])
        XCTAssertEqual(OrientationLock.mask(idiom: .phone, turn: .right), .landscapeRight)
    }

    func testADEV233_anIPadTurnsFreelyAsBefore() {
        XCTAssertEqual(OrientationLock.mask(idiom: .pad, turn: .upright), .all)
        XCTAssertEqual(OrientationLock.mask(idiom: .pad, turn: .right), .all)
    }

    func testADEV233_theAppDelegateAnswersFromTheLock() {
        let answer = AstridAppDelegate().application(.shared, supportedInterfaceOrientationsFor: nil)
        XCTAssertEqual(answer, OrientationLock.current)
        XCTAssertEqual(OrientationLock.turn, .upright, "upright until a grid asks")
    }
}

/// ADEV-991 — Jon, 2026-12-19: "make it so that the full screen view of the decision matrix can go
/// in 360 degrees, can spin 90 all around. Right now it only goes like one direction or back."
/// Two buttons turn the grid a quarter either way, round the whole circle.
@MainActor
final class TradeOffGridTurnTests: XCTestCase {

    func testADEV991_aQuarterClockwiseGoesRoundTheWholeCircle() {
        var turn = TradeOffGridTurn.upright
        var seen: [TradeOffGridTurn] = []
        for _ in 0..<4 { turn = turn.turned(clockwise: true); seen.append(turn) }
        XCTAssertEqual(seen, [.right, .upsideDown, .left, .upright])
    }

    func testADEV991_aQuarterAnticlockwiseGoesRoundTheOtherWay() {
        var turn = TradeOffGridTurn.upright
        var seen: [TradeOffGridTurn] = []
        for _ in 0..<4 { turn = turn.turned(clockwise: false); seen.append(turn) }
        XCTAssertEqual(seen, [.left, .upsideDown, .right, .upright])
    }

    func testADEV991_eachWayUndoesTheOther() {
        for turn in TradeOffGridTurn.allCases {
            XCTAssertEqual(turn.turned(clockwise: true).turned(clockwise: false), turn)
        }
    }

    func testADEV991_eachTurnFacesItsOwnWay() {
        XCTAssertEqual(OrientationLock.interfaceOrientation(for: .upright), .portrait)
        XCTAssertEqual(OrientationLock.interfaceOrientation(for: .right), .landscapeRight)
        XCTAssertEqual(OrientationLock.interfaceOrientation(for: .left), .landscapeLeft)
        // A Face ID iPhone will not turn the app upside down, so the grid itself is turned instead.
        XCTAssertEqual(OrientationLock.interfaceOrientation(for: .upsideDown), .portrait)
        XCTAssertEqual(TradeOffGridTurn.upsideDown.gridRotation, 180)
        XCTAssertEqual(TradeOffGridTurn.right.gridRotation, 0)
        XCTAssertEqual(OrientationLock.mask(idiom: .phone, turn: .right), .landscapeRight)
        XCTAssertEqual(OrientationLock.mask(idiom: .phone, turn: .left), .landscapeLeft)
        XCTAssertEqual(OrientationLock.mask(idiom: .phone, turn: .upsideDown), [.portrait, .portraitUpsideDown])
        XCTAssertEqual(OrientationLock.mask(idiom: .pad, turn: .left), .all)
    }
}
