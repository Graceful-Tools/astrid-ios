import XCTest
import Combine
import SwiftUI
import UIKit
@testable import Astrid_App

/// Task ADEV-524 — "iOS Swipe left-to-right on task details should go back to list. Currently it
/// goes to left list of lists".
///
/// The list's sidebar swipe is installed on the navigation controller's view, which the pushed
/// details share, so one swipe both popped the details and opened the sidebar.
@MainActor
final class LeadingEdgeSwipeStackTests: XCTestCase {
    private final class Router: ObservableObject {
        @Published var path: [Int] = []
    }

    private struct Root: View {
        @ObservedObject var router: Router
        var body: some View {
            NavigationStack(path: $router.path) {
                Color.clear
                    .leadingEdgeSwipe {}
                    .navigationDestination(for: Int.self) { _ in Color.clear }
            }
        }
    }

    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    func testADEV524_theSidebarSwipeTakesTouchesOnTheListAndNotOnPushedDetails() throws {
        let router = Router()
        // A window with no scene is never shown in a scene-based app, so SwiftUI never builds
        // the stack inside it.
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        self.window = window
        window.rootViewController = UIHostingController(rootView: Root(router: router))
        window.makeKeyAndVisible()

        XCTAssertTrue(wait { self.navigation != nil && self.sidebarSwipe != nil }, "the swipe is installed")
        XCTAssertTrue(try takesATouch(), "on the list, the swipe opens the sidebar")

        router.path = [1]
        XCTAssertTrue(wait { self.navigation?.viewControllers.count == 2 }, "details are pushed")
        XCTAssertFalse(try takesATouch(), "on details, the swipe is back and only back")

        router.path = []
        XCTAssertTrue(wait { self.navigation?.viewControllers.count == 1 }, "back on the list")
        XCTAssertTrue(try takesATouch(), "and the list's swipe works again")
    }

    private var navigation: UINavigationController? {
        func find(_ controller: UIViewController?) -> UINavigationController? {
            guard let controller else { return nil }
            if let nav = controller as? UINavigationController { return nav }
            return controller.children.lazy.compactMap { find($0) }.first
        }
        return find(window?.rootViewController)
    }

    /// The system's own back gesture is a screen-edge pan too, so it is excluded by identity.
    private var sidebarSwipe: UIGestureRecognizer? {
        navigation?.view.gestureRecognizers?.first {
            $0 is UIScreenEdgePanGestureRecognizer
                && $0 !== navigation?.interactivePopGestureRecognizer
                && $0.delegate is UIViewController
        }
    }

    /// UIKit's question, asked as UIKit asks it: a delegate with no answer takes the touch.
    private func takesATouch() throws -> Bool {
        let swipe = try XCTUnwrap(sidebarSwipe)
        return swipe.delegate?.gestureRecognizer?(swipe, shouldReceive: UITouch()) ?? true
    }

    private func wait(until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return condition()
    }
}
