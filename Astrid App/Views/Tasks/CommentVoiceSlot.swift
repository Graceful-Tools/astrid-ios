import SwiftUI

/// The comment bar's trailing slot (ADEV-808): the mic while there is nothing to send, the send
/// button once there is, as in WhatsApp. The mic is the same on-device dictation as quick add
/// (`VoiceAdd`, `VoiceAddRecorder`); its words land in the comment after anything already typed,
/// and the person still sends with the send button that replaces the mic.
struct CommentVoiceSlot<Send: View>: View {
    @Binding var text: String
    let hasAttachments: Bool
    /// A comment being sent keeps the send button (and its spinner) in the slot.
    let isSubmitting: Bool
    /// Called when dictation stops, to put the cursor back in the field.
    let onDictationEnded: () -> Void
    @ViewBuilder let send: () -> Send
    @ThemedPalette private var palette

    @AppStorage(VoiceAdd.enabledKey) private var voiceAddEnabled = true
    @StateObject private var recorder = VoiceAddRecorder()
    @State private var dictationBase: String?
    @State private var failure: VoiceAddRecorder.Failure?

    var body: some View {
        Group {
            switch isSubmitting ? .submit : VoiceAdd.trailingControl(
                text: text,
                hasAttachments: hasAttachments,
                micAvailable: VoiceAdd.showsMic(speechAvailable: VoiceAddRecorder.isSupported, enabled: voiceAddEnabled),
                listening: recorder.phase != .idle
            ) {
            case .mic:
                micButton
            case .submit:
                send()
            }
        }
        .onChange(of: recorder.transcript) { _, transcript in
            guard let base = dictationBase else { return }
            text = VoiceAdd.field(typed: base, transcript: transcript.text)
        }
        .onDisappear {
            dictationBase = nil
            _Concurrency.Task { _ = await recorder.stop() }
        }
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

    private var micButton: some View {
        Button(action: toggleDictation) {
            switch recorder.phase {
            case .preparing:
                ProgressView()
            case .listening:
                Image(systemName: "stop.circle.fill")
                    .foregroundColor(palette.priorityHigh)
            case .idle:
                Image(systemName: "mic.fill")
                    .foregroundColor(Theme.accent)
            }
        }
        .buttonStyle(.plain)
        .disabled(recorder.phase == .preparing)
        .accessibilityIdentifier("comment.voice")
        .accessibilityLabel(recorder.phase == .listening
            ? NSLocalizedString("voice_add.stop", comment: "Stop listening")
            : NSLocalizedString("voice_add.comment_start", comment: "Comment by voice"))
    }

    private func toggleDictation() {
        #if os(iOS)
        // The Mac target compiles this folder too; it has no haptics.
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        if recorder.phase == .listening {
            guard let base = dictationBase else { return }
            dictationBase = nil
            _Concurrency.Task {
                let spoken = await recorder.stop()
                text = VoiceAdd.field(typed: base, transcript: spoken)
                onDictationEnded()
            }
            return
        }
        dictationBase = text
        _Concurrency.Task {
            do {
                try await recorder.start()
            } catch {
                dictationBase = nil
                failure = error as? VoiceAddRecorder.Failure ?? .unavailable
            }
        }
    }
}
