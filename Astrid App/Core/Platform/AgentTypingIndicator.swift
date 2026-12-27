import SwiftUI

/// The line under a conversation while an answer is on its way, the same on iPhone, iPad and Mac
/// (ADEV-1286): dots while an agent is working, words alone while the person's computer is not.
struct ChatStatusLineView: View {
    let status: ChatStatusLine
    @ThemedPalette private var palette

    var body: some View {
        Group {
            if status.isWorking {
                AgentTypingIndicator(text: status.text)
            } else {
                Text(status.text)
                    .font(Theme.Typography.caption2())
                    .foregroundColor(palette.textMuted)
                    .padding(.horizontal, Theme.spacing12)
                    .padding(.vertical, Theme.spacing8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat.status")
    }
}

/// Bouncing dots, and what is being done.
struct AgentTypingIndicator: View {
    let text: String
    @ThemedPalette private var palette

    @State private var dot1 = false
    @State private var dot2 = false
    @State private var dot3 = false

    var body: some View {
        HStack(spacing: Theme.spacing8) {
            // Bouncing dots
            HStack(spacing: 3) {
                Circle()
                    .fill(palette.textMuted)
                    .frame(width: 6, height: 6)
                    .offset(y: dot1 ? -4 : 0)
                Circle()
                    .fill(palette.textMuted)
                    .frame(width: 6, height: 6)
                    .offset(y: dot2 ? -4 : 0)
                Circle()
                    .fill(palette.textMuted)
                    .frame(width: 6, height: 6)
                    .offset(y: dot3 ? -4 : 0)
            }
            .frame(height: 16)

            Text(text)
                .font(Theme.Typography.caption2())
                .foregroundColor(palette.textMuted)
        }
        .padding(.horizontal, Theme.spacing12)
        .padding(.vertical, Theme.spacing8)
        .onAppear { startAnimation() }
    }

    private func startAnimation() {
        let pulse = Animation.easeInOut(duration: AstridTokens.Motion.typingDotDuration)
            .repeatForever(autoreverses: true)
        let stagger = AstridTokens.Timing.typingDotStaggerMs / 1000
        withAnimation(pulse) { dot1 = true }
        withAnimation(pulse.delay(stagger)) { dot2 = true }
        withAnimation(pulse.delay(stagger * 2)) { dot3 = true }
    }
}
