import XCTest
@testable import Astrid_App

/// ADEV-1576: when Messages follow the newest line. `MessagesStayAtBottomUITests` sees it move.
final class MessagesFollowTests: XCTestCase {

    private let atEnd = MessagesGeometry(contentHeight: 2000, viewHeight: 600, offset: 1400)

    func testADEV_1576_aTallerNewestMessageIsFollowed() {
        var follow = MessagesFollow()
        var taller = atEnd
        taller.contentHeight += 200
        XCTAssertTrue(follow.moved(from: atEnd, to: taller))
    }

    func testADEV_1576_aShorterViewIsFollowed() {
        var follow = MessagesFollow()
        var shorter = atEnd
        shorter.viewHeight -= 340
        XCTAssertTrue(follow.moved(from: atEnd, to: shorter))
    }

    func testADEV_1576_aReaderWhoScrolledUpIsLeftAlone() {
        var follow = MessagesFollow()
        var up = atEnd
        up.offset -= 300
        XCTAssertFalse(follow.moved(from: atEnd, to: up))
        XCTAssertFalse(follow.isFollowing)
        var taller = up
        taller.contentHeight += 200
        XCTAssertFalse(follow.moved(from: up, to: taller))
    }

    func testADEV_1576_scrollingBackDownFollowsAgain() {
        var follow = MessagesFollow()
        var up = atEnd
        up.offset -= 300
        _ = follow.moved(from: atEnd, to: up)
        XCTAssertFalse(follow.moved(from: up, to: atEnd))
        XCTAssertTrue(follow.isFollowing)
    }

    /// On the way down after a change, the view is far from the end and nobody scrolled up.
    func testADEV_1576_glidingToTheNewestKeepsFollowing() {
        var follow = MessagesFollow()
        var taller = atEnd
        taller.contentHeight += 200
        _ = follow.moved(from: atEnd, to: taller)
        var gliding = taller
        gliding.offset += 50
        XCTAssertFalse(follow.moved(from: taller, to: gliding))
        XCTAssertTrue(follow.isFollowing)
    }
}
