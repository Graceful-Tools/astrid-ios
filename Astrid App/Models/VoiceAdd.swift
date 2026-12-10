import Foundation

/// Voice add-task (ADEV-745): when the quick-add mic shows, and what dictation does to the field.
///
/// Speech becomes text with Apple's on-device speech (SpeechAnalyzer / SpeechTranscriber), Jon's
/// choice on 2026-12-10 over a downloaded WhisperKit model. The audio never leaves the device and
/// the app downloads nothing: the OS owns the language model. So no server offering gates the
/// mic. It shows when the OS can transcribe on this device and the person has not turned voice
/// add off in Settings.
enum VoiceAdd {
    /// The device-local switch in Settings. On unless the person turns it off.
    static let enabledKey = "voiceAddEnabled"

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    static func showsMic(speechAvailable: Bool, enabled: Bool) -> Bool {
        speechAvailable && enabled
    }

    /// What the composer's trailing slot holds (ADEV-808). The mic and the add/send button share
    /// one slot, as in WhatsApp: the mic while there is nothing to add or send, the + (quick add)
    /// or send (comments) once there is. While listening it stays the stop button.
    enum TrailingControl: Equatable {
        case mic
        case submit
    }

    static func trailingControl(
        text: String,
        hasAttachments: Bool = false,
        micAvailable: Bool,
        listening: Bool
    ) -> TrailingControl {
        guard micAvailable else { return .submit }
        if listening { return .mic }
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hasAttachments
        return empty ? .mic : .submit
    }

    /// The quick-add field after dictation: what was already typed stays first (a `#list` typed
    /// before speaking keeps working), the words follow after one space, and silence changes
    /// nothing. The task is added by the person's usual tap, and the quick-add parser then reads
    /// the date, priority and lists out of the words.
    static func field(typed: String, transcript: String) -> String {
        let spoken = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { return typed }
        return kept.isEmpty ? spoken : kept + " " + spoken
    }
}

/// The running transcript of one dictation. A progressive transcriber sends guesses for the words
/// still being spoken (volatile) and then the settled text for that stretch of audio (final). A
/// newer guess replaces the older one; a final segment is kept and the next guess starts after it.
struct VoiceTranscript: Equatable {
    private(set) var finalized = ""
    private(set) var volatile = ""

    mutating func apply(_ text: String, isFinal: Bool) {
        if isFinal {
            finalized = Self.join(finalized, text)
            volatile = ""
        } else {
            volatile = text
        }
    }

    var text: String { Self.join(finalized, volatile) }

    private static func join(_ a: String, _ b: String) -> String {
        let left = a.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = b.trimmingCharacters(in: .whitespacesAndNewlines)
        if left.isEmpty { return right }
        if right.isEmpty { return left }
        return left + " " + right
    }
}
