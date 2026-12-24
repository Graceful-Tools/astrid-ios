//  TaskDetailWarmUpTests.swift
//  ADEV-1218: the details page is built once off screen, so the first open of a launch is quick.
//  How quick is measured in the running app, by `npm run parity:check -- --screens opendetails`.

import SwiftUI
import XCTest
@testable import Astrid_App

@MainActor
final class TaskDetailWarmUpTests: XCTestCase {

    /// A page that misses an environment object crashes when it is built; so would every launch.
    func testADEV1218_thePageBuildsOffScreen() {
        let task = TestHelpers.createTestTask(title: "Buy milk")
        let size = TaskDetailWarmUp.build(task, fitting: CGSize(width: 402, height: 874))
        XCTAssertGreaterThan(size.height, 0)
        XCTAssertGreaterThan(size.width, 0)
    }

    /// The details fetch in `.task` and save in `onDisappear`: a page built this way does neither, yet
    /// the inside of its scroll view is built too, which is the slow part.
    func testADEV1218_aMeasuredPageIsBuiltAndNeverAppears() {
        let built = expectation(description: "the inside of the scroll view is built")
        built.assertForOverFulfill = false
        let appeared = expectation(description: "appears, starts its task or disappears")
        appeared.isInverted = true
        let page = ScrollView {
            VStack { Inside(built: { built.fulfill() }) }
        }
        .onAppear { appeared.fulfill() }
        .onDisappear { appeared.fulfill() }
        .task { appeared.fulfill() }
        _ = TaskDetailWarmUp.measure(page, fitting: CGSize(width: 402, height: 874))
        wait(for: [built, appeared], timeout: 0.5)
    }

    private struct Inside: View {
        let built: () -> Void
        var body: some View {
            let _ = built()
            Text("Buy milk")
        }
    }

    func testADEV1218_itHappensOnceALaunch() {
        TaskDetailWarmUp.once(with: TestHelpers.createTestTask(title: "Buy milk"))
        XCTAssertTrue(TaskDetailWarmUp.isDone)
    }
}
