//  CommentFieldHeightTests.swift
//  ADEV-1361: the add-a-comment field is the same height as the add-task field. Measured on the
//  drawn bars, because each view builds its own field: both put `Theme.spacing12` above and below
//  it, so equal bars mean equal fields.

import SwiftUI
import XCTest
@testable import Astrid_App

@MainActor
final class CommentFieldHeightTests: XCTestCase {

    private func height(_ view: some View, at size: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: view.dynamicTypeSize(size))
            .sizeThatFits(in: CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)).height
    }

    func test_ADEV1361_anEmptyCommentFieldIsAsTallAsTheAddTaskField() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            let addTask = height(QuickAddTaskView(selectedList: nil).environmentObject(AuthManager.shared), at: size)
            let comment = height(RichTextInput(placeholder: "Add a comment...", onTimerTap: {}), at: size)
            XCTAssertGreaterThan(addTask, 44, "the add-task bar was not laid out")
            XCTAssertEqual(comment, addTask, accuracy: 0.5, "at \(size)")
        }
    }
}
