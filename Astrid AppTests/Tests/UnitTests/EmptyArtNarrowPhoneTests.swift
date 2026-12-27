//  EmptyArtNarrowPhoneTests.swift
//  Regression guard for ADEV-1358 — "Narrow iPhones: make Astrid smaller beside the speech bubble
//  so long words fit". The art was a fixed 160, so at 375 the words had 123 and
//  "zusammenzuarbeiten!" split in the middle. astrid-core's `emptyArt` (ADEV-1356) sizes it now.

import SwiftUI
import XCTest
@testable import Astrid_App

@MainActor
final class EmptyArtNarrowPhoneTests: XCTestCase {

    /// `EmptyStateView`'s side margins, both sides.
    private let margins = Theme.spacing24 * 2

    func testADEV1358_theDrawnArtGivesWayOnANarrowPhone() throws {
        for (phone, art) in [(375, 99), (390, 114), (430, 154), (440, 160)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(try drawnArtWidth(phone: phone, density: .regular), art, accuracy: 1, "\(phone) wide")
        }
    }

    func testADEV1358_theCompactArtStaysAtItsSize() throws {
        XCTAssertEqual(try drawnArtWidth(phone: 375, density: .compact), AstridTokens.Layout.Compact.emptyArt, accuracy: 1)
        XCTAssertEqual(EmptyStateDensity.compact.artWidth(rowWidth: 1000), AstridTokens.Layout.Compact.emptyArt)
    }

    func testADEV1358_everyWordOfAnEmptyListFitsTheBubbleFrom375() throws {
        let font = UIFont.systemFont(ofSize: 17, weight: .semibold)
        for language in ["en", "de", "es", "fr", "it", "nl", "pt", "ru"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
            let strings = try XCTUnwrap(NSDictionary(contentsOfFile: path + "/Localizable.strings") as? [String: String])
            let messages = strings.filter { $0.key.hasPrefix("empty.") }
            XCTAssertFalse(messages.isEmpty, language)
            for phone in [375, 390, 402, 430] as [CGFloat] {
                let row = phone - margins
                let words = row - EmptyStateDensity.regular.artWidth(rowWidth: row) - Theme.spacing12 - Theme.spacing16 * 2
                for word in messages.values.flatMap({ $0.split(whereSeparator: \.isWhitespace) }) {
                    let width = (String(word) as NSString).size(withAttributes: [.font: font]).width
                    XCTAssertLessThanOrEqual(width, words, "\(language) at \(phone): \(word)")
                }
            }
        }
    }

    /// Not an assertion: the pictures to look at.
    func testADEV1358_picturesInGermanAndRussian() throws {
        for (language, key) in [("de", "empty.shared"), ("ru", "empty.today")] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let message = try XCTUnwrap(Bundle(path: path)).localizedString(forKey: key, value: nil, table: nil)
            for phone in [375, 390] as [CGFloat] {
                let image = draw(AstridSpeechBubble(message: message), phone: phone)
                let attachment = XCTAttachment(image: image)
                attachment.name = "\(language)-\(Int(phone))"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    // MARK: - drawing

    private func draw(_ bubble: AstridSpeechBubble, phone: CGFloat) -> UIImage {
        let host = UIHostingController(rootView: bubble.padding(.horizontal, Theme.spacing24)
            .frame(width: phone, height: 300).background(Color.white).ignoresSafeArea())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: phone, height: 300))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let format = UIGraphicsImageRendererFormat()
        format.preferredRange = .standard
        format.scale = 2
        defer { window.isHidden = true }
        return UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
    }

    /// How wide a plain red square is drawn in the art's place, read off the picture.
    private func drawnArtWidth(phone: CGFloat, density: EmptyStateDensity) throws -> CGFloat {
        let square = CGSize(width: 40, height: 40)
        let red = UIGraphicsImageRenderer(size: square).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(origin: .zero, size: square))
        }
        let image = draw(AstridSpeechBubble(message: "Hi", character: red, density: density), phone: phone)
        let picture = try XCTUnwrap(image.cgImage)
        var row = [UInt8](repeating: 0, count: picture.width * 4)
        let context = try XCTUnwrap(CGContext(
            data: &row, width: picture.width, height: 1, bitsPerComponent: 8, bytesPerRow: picture.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // A row 30 pt off the middle: still in the art, but clear of the bubble's pointer, which
        // lies over the art's last 4 pt on the middle row.
        let line = picture.height / 2 - 30 * Int(image.scale)
        context.draw(picture, in: CGRect(x: 0, y: -line, width: picture.width, height: picture.height))
        let inked = (0..<picture.width).filter { row[$0 * 4] > 200 && row[$0 * 4 + 1] < 90 && row[$0 * 4 + 2] < 90 }
        return CGFloat(inked.count) / image.scale
    }
}
