import XCTest
@testable import Astrid_App

/// ADEV-1039: the comment thread, the @/#/! autocomplete, the project board and the chat composer
/// said their chrome in English whatever the device language (core design/EXCEPTIONS.md AP13).
/// Each now reads a `Localizable.strings` key; the shared ones (`mac.reply`, `mac.unknown_author`,
/// `mac.system_comments_*`, `mac.ai`, `actions.ok`, `actions.done`, `comments.add_placeholder`,
/// `navigation.lists`, `tasks.tasks`) are astrid-core's shared catalog, the others are new here.
final class CommentChatBoardCopyTests: XCTestCase {
    private static let languages = ["en", "es", "fr", "de", "it", "ja", "ko", "nl", "pt", "ru", "zh-Hans", "zh-Hant"]

    private static let newKeys = [
        "comments.offline",
        "comments.replying_to",
        "comments.delete_confirm_message",
        "autocomplete.people",
        "board.move_failed",
    ]

    private static let reusedKeys = [
        "mac.reply", "mac.unknown_author", "mac.system_comments_hide", "mac.system_comments_show",
        "mac.ai", "actions.ok", "actions.done", "comments.add_placeholder", "navigation.lists", "tasks.tasks",
    ]

    func testADEV1039_everyKeyResolvesInEveryLanguage() throws {
        for lang in Self.languages {
            let path = try XCTUnwrap(Bundle.main.path(forResource: lang, ofType: "lproj"), lang)
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in Self.newKeys + Self.reusedKeys {
                XCTAssertNotEqual(bundle.localizedString(forKey: key, value: nil, table: nil), key,
                                  "\(lang) is missing \(key)")
            }
        }
    }

    func testADEV1039_englishWordingIsUnchanged() {
        XCTAssertEqual(EnglishStrings.text("comments.offline"), "Offline")
        XCTAssertEqual(EnglishStrings.text("comments.replying_to"), "Replying to %@")
        XCTAssertEqual(EnglishStrings.text("comments.delete_confirm_message"),
                       "Are you sure you want to delete this comment?")
        XCTAssertEqual(EnglishStrings.text("autocomplete.people"), "People")
        XCTAssertEqual(EnglishStrings.text("board.move_failed"), "Couldn't move task")
    }

    /// The reply banner fills in the name in every language: one `%@`, nothing else to format.
    func testADEV1039_replyingToTakesOneNameInEveryLanguage() throws {
        for lang in Self.languages {
            let path = try XCTUnwrap(Bundle.main.path(forResource: lang, ofType: "lproj"), lang)
            let bundle = try XCTUnwrap(Bundle(path: path))
            let format = bundle.localizedString(forKey: "comments.replying_to", value: nil, table: nil)
            XCTAssertEqual(format.components(separatedBy: "%@").count, 2, "\(lang): \(format)")
            let text = String(format: format, "Ada")
            XCTAssertTrue(text.contains("Ada"), "\(lang): \(text)")
        }
    }
}
