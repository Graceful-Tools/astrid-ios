//  CommentAttachMenu.swift
//  The entries under the comment bar's paperclip, in order (ADEV-758; core ADEV-755, from
//  ADEV-747). The core's `commentAttachMenu` decides which entries there are and their order;
//  the app keeps only the action and the icon each id names.

import AstridCore
import Foundation

enum CommentAttachMenu {
    /// Where the comment bar is.
    enum Surface: String, Encodable {
        /// The comments under a task: Ask for a decision comes first.
        case taskComment
        /// A list's chat: no decision.
        case listChat
    }

    /// One entry: a stable id (`decision`, `camera`, `documents`, `photos`, `file`) and the
    /// string key that says it.
    struct Entry: Decodable, Equatable, Identifiable {
        let id: String
        let labelKey: String
    }

    /// The core's menu, cached per question: it is asked while the composer draws, and the
    /// answer for one surface and camera never changes within a run.
    static func entries(surface: Surface, camera: Bool) -> [Entry] {
        let key = "\(surface.rawValue):\(camera)"
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cached = cache[key] { return cached }
        let answer: [Entry]
        do {
            answer = try ask(surface: surface, camera: camera)
        } catch {
            AppLog.debug("⚠️ [CommentAttachMenu] core commentAttachMenu failed: \(error)")
            answer = fallback(surface: surface, camera: camera)
        }
        cache[key] = answer
        return answer
    }

    /// Ask the core. iOS has a photo library apart from its files, so attachments split into
    /// documents and photos.
    static func ask(surface: Surface, camera: Bool) throws -> [Entry] {
        try CoreRules.ask(Request(surface: surface,
                                  capabilities: .init(camera: camera, photoLibrary: true)),
                          as: [Entry].self)
    }

    /// The menu a binary older than the rule draws, so the attachments never disappear: the
    /// same order the core answers.
    static func fallback(surface: Surface, camera: Bool) -> [Entry] {
        var entries: [Entry] = []
        if surface == .taskComment { entries.append(Entry(id: "decision", labelKey: "comment_attach.decision")) }
        if camera { entries.append(Entry(id: "camera", labelKey: "comment_attach.camera")) }
        entries.append(Entry(id: "documents", labelKey: "comment_attach.documents"))
        entries.append(Entry(id: "photos", labelKey: "comment_attach.photos"))
        return entries
    }

    private static var cache: [String: [Entry]] = [:]
    private static let cacheLock = NSLock()

    struct Request: Encodable {
        let kind = "commentAttachMenu"
        let surface: Surface
        let capabilities: Capabilities
    }

    struct Capabilities: Encodable {
        let camera: Bool
        let photoLibrary: Bool
    }
}
