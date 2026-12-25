//  SidebarPaneIconTests.swift
//  ADEV-1243: the header's sidebar button was two lines while the messages pane's was a window with
//  a filled rail, so the buttons for the two side panes did not read as a pair. The sidebar's is now
//  the messages pane's icon mirrored. Measured on what is drawn, not on the symbol's name.

import SwiftUI
import XCTest
@testable import Astrid_App

@MainActor
final class SidebarPaneIconTests: XCTestCase {

    func testADEV_1243MenuIconIsTheMessagesPaneIconMirrored() throws {
        let menu = try columnInk(HamburgerMenuIcon())
        let messages = try columnInk(
            Image(systemName: MessagesPaneIcon.systemName)
                .font(Theme.Typography.headline())
                .frame(width: HamburgerMenuIcon.size, height: HamburgerMenuIcon.size))

        let total = messages.reduce(0, +)
        XCTAssertGreaterThan(total, 0, "the messages icon drew nothing")
        let difference = zip(menu, messages.reversed()).map { abs($0 - $1) }.reduce(0, +)
        XCTAssertLessThan(difference / total, 0.1, "the menu icon is not the messages icon mirrored")

        let half = menu.count / 2
        XCTAssertGreaterThan(menu.prefix(half).reduce(0, +), menu.suffix(half).reduce(0, +),
                             "the filled rail is on the sidebar's side")
    }

    /// How much each pixel column of the view is drawn on, left to right.
    private func columnInk(_ view: some View) throws -> [Double] {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 12  // at 3x the edges' half-pixel anti-aliasing alone reads as a 14% difference
        let image = try XCTUnwrap(renderer.cgImage)
        let width = image.width, height = image.height
        var alpha = [UInt8](repeating: 0, count: width * height)
        let drawn = alpha.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        XCTAssertTrue(drawn, "no bitmap context")
        return (0..<width).map { x in
            (0..<height).reduce(0.0) { $0 + Double(alpha[$1 * width + x]) }
        }
    }
}
