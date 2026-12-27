import SwiftUI

/// The mic inside a task's add-a-comment field, at its trailing edge (ADEV-1351): a plain glyph in
/// the accent, no filled circle. One view for both apps: `RichTextInput` draws it on iPhone and iPad,
/// `MacCommentComposerBar` on the Mac.
///
/// The same on-device dictation as quick add (`VoiceAdd`, `VoiceAddRecorder`). The words land after
/// anything already typed, and the person sends with the usual button. It draws nothing where the
/// device cannot transcribe or voice add is off in Settings.
struct CommentMicButton: View {
    @Binding var text: String
    /// Called when dictation stops, to put the cursor back in the field.
    let onDictationEnded: () -> Void
    @ThemedPalette private var palette

    @AppStorage(VoiceAdd.enabledKey) private var voiceAddEnabled = true
    @StateObject private var recorder = VoiceAddRecorder()
    @State private var dictation: VoiceDictation?
    @State private var failure: VoiceAddRecorder.Failure?

    var body: some View {
        if VoiceAdd.showsMic(speechAvailable: VoiceAddRecorder.isSupported, enabled: voiceAddEnabled) {
            micButton
                .onChange(of: recorder.transcript) { _, transcript in write(transcript.text) }
                .onChange(of: text) { _, newText in
                    // Sent, or edited by hand: the field is the person's again.
                    guard let dictation, !dictation.wrote(newText) else { return }
                    abandon()
                }
                .onDisappear(perform: abandon)
                .alert(
                    NSLocalizedString("voice_add.failed_title", comment: "Voice add could not start"),
                    isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
                ) {
                    Button(NSLocalizedString("actions.ok", comment: "OK"), role: .cancel) {}
                } message: {
                    Text(failure == .microphoneDenied
                         ? NSLocalizedString("voice_add.microphone_denied", comment: "Mic access is off")
                         : NSLocalizedString("voice_add.unavailable", comment: "Speech unavailable"))
                }
        }
    }

    private var micButton: some View {
        Button(action: toggleDictation) {
            Group {
                switch recorder.phase {
                case .preparing:
                    ProgressView().controlSize(.small)
                case .listening:
                    Image(systemName: "stop.circle.fill").foregroundStyle(palette.priorityHigh)
                case .idle:
                    Image(systemName: "mic.fill").foregroundStyle(Theme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(recorder.phase == .preparing)
        .help(label)
        .accessibilityIdentifier("comment.voice")
        .accessibilityLabel(label)
    }

    private var label: String {
        recorder.phase == .listening
            ? NSLocalizedString("voice_add.stop", comment: "Stop listening")
            : NSLocalizedString("voice_add.comment_start", comment: "Comment by voice")
    }

    private func write(_ transcript: String) {
        guard let written = dictation?.hear(transcript) else { return }
        text = written
    }

    /// Stops listening and leaves the field as it is.
    private func abandon() {
        dictation = nil
        _Concurrency.Task { _ = await recorder.stop() }
    }

    private func toggleDictation() {
        #if os(iOS)
        // The Mac target compiles this folder too; it has no haptics.
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        if recorder.phase == .listening {
            _Concurrency.Task {
                write(await recorder.stop())
                dictation = nil
                onDictationEnded()
            }
            return
        }
        dictation = VoiceDictation(typed: text)
        _Concurrency.Task {
            do {
                try await recorder.start()
                // Sent, edited or closed while the microphone was still starting.
                if dictation == nil { _ = await recorder.stop() }
            } catch {
                dictation = nil
                failure = error as? VoiceAddRecorder.Failure ?? .unavailable
            }
        }
    }
}
