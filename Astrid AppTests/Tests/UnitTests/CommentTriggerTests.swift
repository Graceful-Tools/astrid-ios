import XCTest
@testable import Astrid_App

/// ADEV-1035: the task comment box opens its @ # ! popup on astrid-core's `mentionTrigger`, the
/// rule every other composer (`detectAutocompleteTrigger`, Mac `MacAutocomplete`) asks — not a
/// hand-written scan of its own.
final class CommentTriggerTests: XCTestCase {

    /// Core closes a trigger on any whitespace after the sigil (Rust `char::is_whitespace`); the
    /// comment box's own scan only looked for a space or a newline, so a tab or a no-break space
    /// kept the popup open, searching for text with whitespace in it.
    func testADEV1035_commentBoxClosesTriggerOnAnyWhitespaceLikeCore() {
        XCTAssertNil(CommentSectionViewEnhanced.commentTrigger(in: "@jo\tb"))
        XCTAssertNil(CommentSectionViewEnhanced.commentTrigger(in: "see !buy\u{00A0}milk"))
    }

    /// The comment box answers exactly what the shared composer path answers, input for input.
    func testADEV1035_commentBoxTriggerIsTheSharedCoreAnswer() {
        let inputs = [
            "hello @", "hello @ast", "add to #car", "see !buy", "hello world", "@jon",
            "@jon hello", "email@test", "line one\n@ast", "@jon mentioned #car", "@jo@b",
            "hi @jo#x", "🎉 #bu", "@jo\tb", "#a\u{00A0}b", "",
        ]
        for text in inputs {
            let comment = CommentSectionViewEnhanced.commentTrigger(in: text)
            let shared = detectAutocompleteTrigger(in: text)
            XCTAssertEqual(comment?.type, shared?.type, text)
            XCTAssertEqual(comment?.search, shared?.search, text)
            XCTAssertEqual(comment?.position, shared?.position, text)
        }
    }
}
