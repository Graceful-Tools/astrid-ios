//  LiveConnectionTests.swift
//  ADEV-1676 — the live connection closes when nobody is using the app, and is replaced only when
//  it is probably dead. The app opened about 5,080 connections in two and a half days because it
//  asked for a new one on every activation, every path report and up to three times a launch.

import AstridCore
import UIKit
import XCTest
@testable import Astrid_App

@MainActor
final class LiveConnectionTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_798_804_800)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    // MARK: - What the core is told

    /// Control Center, an alert and the app switcher make the app active again without it ever
    /// leaving the screen. Each one used to drop the connection.
    func testBecomingActiveWithoutHavingLeftKeepsTheConnection_ADEV1676() {
        var log = AppActivityLog()
        _ = log.shown(at: at(0))
        XCTAssertEqual(log.shown(at: at(5)), [.report(.active)])
        XCTAssertEqual(log.shown(at: at(400)), [.report(.active)])
    }

    func testAShortTripAwayKeepsTheConnectionAndALongOneReplacesItOnce_ADEV1676() {
        var log = AppActivityLog()
        _ = log.shown(at: at(0))
        XCTAssertEqual(log.hidden(at: at(10)), [.report(.hidden)])
        XCTAssertEqual(log.shown(at: at(39)), [.sendWaiting, .report(.active)])

        _ = log.hidden(at: at(100))
        // The order matters: reported first, the core connects, and the reconnect drops that.
        XCTAssertEqual(log.shown(at: at(130)), [.reconnect, .report(.active)])
        XCTAssertEqual(log.shown(at: at(131)), [.report(.active)], "once, not on every activation after")
    }

    /// Saying "hidden" again must not make a long absence look short.
    func testHiddenTwiceIsOneAbsence_ADEV1676() {
        var log = AppActivityLog()
        _ = log.hidden(at: at(0))
        _ = log.hidden(at: at(100))
        XCTAssertEqual(log.shown(at: at(101)), [.reconnect, .report(.active)])
    }

    func testAUseIsReportedOnceAMinuteAndNeverWhileHidden_ADEV1676() {
        var log = AppActivityLog()
        _ = log.shown(at: at(0))
        XCTAssertEqual(log.used(at: at(59)), [])
        XCTAssertEqual(log.used(at: at(60)), [.report(.active)])
        XCTAssertEqual(log.used(at: at(61)), [])
        _ = log.hidden(at: at(200))
        XCTAssertEqual(log.used(at: at(300)), [], "nothing in the background keeps it open")
    }

    func testTheCoreKnowsEveryCommandSent_ADEV1676() async throws {
        let session = try CoreSession(cachePath: ":memory:", baseURL: CoreSearchFixture.server,
                                      credentials: CoreSearchFixture.NoCredentials(), background: false)
        for step: LiveConnectionStep in [.report(.active), .report(.hidden), .reconnect, .sendWaiting] {
            _ = try await session.run(AppCore.command(for: step))
        }
    }

    // MARK: - The network

    func testAPathReportedAgainBreaksNothing_ADEV1676() {
        let wifi = NetworkPathState(isConnected: true, interface: "en0", gateways: ["192.0.2.1"])
        XCTAssertFalse(wifi.breaksConnections(from: nil), "the core connects at launch by itself")
        XCTAssertFalse(wifi.breaksConnections(from: wifi))
        let withIPv6 = NetworkPathState(isConnected: true, interface: "en0", gateways: ["192.0.2.1", "fe80::1"])
        XCTAssertFalse(withIPv6.breaksConnections(from: wifi), "a gateway was added")
    }

    func testAnotherNetworkBreaksTheConnection_ADEV1676() {
        let wifi = NetworkPathState(isConnected: true, interface: "en0", gateways: ["192.0.2.1"])
        let cellular = NetworkPathState(isConnected: true, interface: "pdp_ip0")
        let offline = NetworkPathState(isConnected: false)
        let otherWifi = NetworkPathState(isConnected: true, interface: "en0", gateways: ["198.51.100.1"])
        XCTAssertTrue(cellular.breaksConnections(from: wifi))
        XCTAssertTrue(wifi.breaksConnections(from: offline))
        XCTAssertTrue(otherWifi.breaksConnections(from: wifi))
        XCTAssertFalse(offline.breaksConnections(from: wifi), "there is nothing to connect over")
    }

    // MARK: - Signing in

    func testConfirmingTheSavedSessionAtLaunchKeepsItsConnection_ADEV1676() {
        XCTAssertFalse(SignInConnection.needsReconnect(sessionAtStart: "a", sessionNow: "a"))
        XCTAssertTrue(SignInConnection.needsReconnect(sessionAtStart: nil, sessionNow: "a"), "first sign-in")
        XCTAssertTrue(SignInConnection.needsReconnect(sessionAtStart: "a", sessionNow: "b"), "after it expired")
    }

    // MARK: - Listening to the app

    private final class Told { var steps: [LiveConnectionStep] = [] }

    /// One report for the app, whatever its windows do, and a launch counts as hidden until shown.
    func testTheMonitorSaysWhatTheAppDoes_ADEV1676() {
        let center = NotificationCenter()
        let told = Told()
        var now = at(0)
        let monitor = AppActivityMonitor(now: { now }, send: { told.steps += $0 })
        monitor.start(center: center)
        monitor.start(center: center)
        XCTAssertEqual(told.steps, [.report(.hidden)])

        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(Array(told.steps.dropFirst()), [.sendWaiting, .report(.active)])

        told.steps = []
        now = at(90)
        center.post(name: UITextView.textDidChangeNotification, object: nil)
        center.post(name: UITextView.textDidChangeNotification, object: nil)
        XCTAssertEqual(told.steps, [.report(.active)], "typing is a use, once a minute")

        told.steps = []
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        now = at(1000)
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(told.steps, [.report(.hidden), .reconnect, .report(.active)])
    }

    func testAWindowIsWatchedOnceAndItsTouchesAreNotTaken_ADEV1676() throws {
        let monitor = AppActivityMonitor(send: { _ in })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let before = window.gestureRecognizers?.count ?? 0
        monitor.watch(window)
        monitor.watch(window)
        let added = try XCTUnwrap(window.gestureRecognizers?.last)
        XCTAssertEqual(window.gestureRecognizers?.count, before + 1)
        XCTAssertFalse(added.cancelsTouchesInView)
        XCTAssertFalse(added.delaysTouchesEnded)
        XCTAssertFalse(added.canPrevent(UITapGestureRecognizer()))
    }

    // MARK: - Chat

    func testAChatDoesNotPollWhileNobodyIsUsingTheApp_ADEV1676() {
        XCTAssertFalse(ChatPollingPolicy.shouldPoll(stream: .paused, hasChannel: true, isAuthenticated: true))
    }
}
