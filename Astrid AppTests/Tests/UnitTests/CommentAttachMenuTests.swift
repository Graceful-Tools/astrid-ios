import XCTest
@testable import Astrid_App

/// ADEV-758 (client half of core ADEV-755): the paperclip menu on the comment bar is the core's
/// `commentAttachMenu`, so iOS, web and the rest list the same entries in the same order.
final class CommentAttachMenuTests: XCTestCase {
    /// A task's comments on a phone with a camera: the order Jon marked right on ADEV-747.
    func testTaskCommentWithCameraIsDecisionCameraDocumentsPhotos_ADEV758() throws {
        let ids = try CommentAttachMenu.ask(surface: .taskComment, camera: true).map(\.id)
        XCTAssertEqual(ids, ["decision", "camera", "documents", "photos"])
    }

    /// List chat has no decision (a decision is a question about a task), and no camera where the
    /// device has none.
    func testListChatWithoutCameraHasOnlyDocumentsAndPhotos_ADEV758() throws {
        let ids = try CommentAttachMenu.ask(surface: .listChat, camera: false).map(\.id)
        XCTAssertEqual(ids, ["documents", "photos"])
    }

    /// Every word the core asks iOS to say is in the app's strings.
    func testEveryEntryHasAString_ADEV758() throws {
        for camera in [true, false] {
            for surface in [CommentAttachMenu.Surface.taskComment, .listChat] {
                for entry in try CommentAttachMenu.ask(surface: surface, camera: camera) {
                    XCTAssertNotEqual(NSLocalizedString(entry.labelKey, comment: ""), entry.labelKey,
                                      "\(entry.labelKey) has no string")
                }
            }
        }
    }

    /// Should the core refuse (a binary older than the rule), the menu still offers the
    /// attachments, in the same order.
    func testFallbackKeepsTheOrder_ADEV758() {
        XCTAssertEqual(CommentAttachMenu.fallback(surface: .taskComment, camera: true).map(\.id),
                       ["decision", "camera", "documents", "photos"])
        XCTAssertEqual(CommentAttachMenu.fallback(surface: .listChat, camera: false).map(\.id),
                       ["documents", "photos"])
    }
}
