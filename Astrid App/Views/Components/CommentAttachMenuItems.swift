//  CommentAttachMenuItems.swift
//  The paperclip menu's entries, as the core lists them (ADEV-758). Each composer passes the
//  actions it has, by entry id; an entry without an action is left out. Put it inside a `Menu`
//  with `.menuOrder(.fixed)`, so the core's first entry is the top one wherever the menu opens.

#if os(iOS)
import SwiftUI
import UIKit

struct CommentAttachMenuItems: View {
    let surface: CommentAttachMenu.Surface
    /// The action for each entry id the composer supports: `decision`, `camera`, `documents`,
    /// `photos`.
    let actions: [String: () -> Void]

    var body: some View {
        // Offer the camera only where there is one: the Simulator and iPads without a usable
        // capture device would present a dead sheet.
        let camera = UIImagePickerController.isSourceTypeAvailable(.camera)
        ForEach(CommentAttachMenu.entries(surface: surface, camera: camera)) { entry in
            if let action = actions[entry.id] {
                Button(action: action) {
                    Label(NSLocalizedString(entry.labelKey, comment: "Comment bar attach menu entry"),
                          systemImage: Self.icon(for: entry.id))
                }
                .accessibilityIdentifier(Self.accessibilityId(for: entry.id))
            }
        }
    }

    static func icon(for id: String) -> String {
        switch id {
        case "decision": return "checklist"
        case "camera": return "camera"
        case "photos": return "photo.on.rectangle"
        default: return "doc"
        }
    }

    /// The decision entry keeps the identifier the UI tests tap.
    static func accessibilityId(for id: String) -> String {
        id == "decision" ? "taskDetail.askForDecision" : "comment.attach.\(id)"
    }
}
#endif
