#if os(iOS)
import XCTest
@testable import Astrid_App

/// ADEV-931 (reopened): a project's sidebar opened without the haptic a list's gives, because
/// every screen hand-copied the drawer's open. Every phone and iPad drawer now opens and closes
/// through `SidebarDrawer`, so the keyboard dismissal, the spring and the settle haptic change
/// together.
@MainActor
final class SidebarDrawerTests: XCTestCase {

    @MainActor
    private final class Probe {
        var events: [String] = []
        var delays: [TimeInterval] = []
        lazy var effects = SidebarDrawer.Effects(
            dismissKeyboard: { [unowned self] in events.append("keyboard") },
            haptic: { [unowned self] in events.append("haptic") },
            after: { [unowned self] delay, work in delays.append(delay); work() }
        )
    }

    func test_ADEV931_openingDismissesTheKeyboardOpensAndBuzzesOnceItSettles() {
        let probe = Probe()
        SidebarDrawer.open(animation: nil, effects: probe.effects) { probe.events.append("open") }
        XCTAssertEqual(probe.events, ["keyboard", "open", "haptic"])
        XCTAssertEqual(probe.delays, [SidebarDrawer.settleDelay])
    }

    func test_ADEV931_closingBuzzesOnceItSettlesAndRunsTheSettleWork() {
        let probe = Probe()
        SidebarDrawer.close(animation: nil, effects: probe.effects,
                            onSettled: { probe.events.append("settled") }) {
            probe.events.append("close")
        }
        XCTAssertEqual(probe.events, ["close", "settled", "haptic"])
        XCTAssertEqual(probe.delays, [SidebarDrawer.settleDelay])
    }

    func test_ADEV931_theHapticWaitsForTheDrawerSpring() {
        XCTAssertEqual(SidebarDrawer.settleDelay, 0.25, accuracy: 0.0001)
    }
}
#endif
