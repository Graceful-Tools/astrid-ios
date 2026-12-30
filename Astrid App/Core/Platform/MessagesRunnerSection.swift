//  MessagesRunnerSection.swift
//  Who answers Messages, on Astrid's own row of Agents & Connections, drawn once for iPhone, iPad
//  and Mac (ADEV-1286). Web's is `components/Settings/MessagesRunner.tsx`.
//
//  It is the agent rows' choice without Off. "Astrid runs it" keeps the model picker below it;
//  "I run it" shows the setup steps for the person's own computer instead. The server offers the
//  choice by sending a mode for Astrid. Without one this draws nothing, or one line saying that the
//  server's organization answers for everyone (ADEV-1388).

import SwiftUI

/// An agent that can answer Messages from the person's computer (ADEV-1396). The setup steps, the
/// command and the notes all come from here.
nonisolated struct MessagesAgent: Hashable, Identifiable, Sendable {
    /// Its name in the command's `--harness`, and the agent the computer answers as.
    let harness: String
    /// The program's own name. Not translated.
    let name: String
    /// Whose plan pays for it. Not translated.
    let plan: String
    /// The key of its first step. The shared one takes the agent's name.
    var installKey = "chat.computer.install_agent"
    /// The key of the line about its model, when it has one.
    var modelNoteKey: String?

    /// Those the runner accepts: web's `CHAT_HARNESSES` (`packages/astrid-sdk/src/chat-harness.ts`).
    /// An agent is added there only once it is proven to use Astrid's tools and nothing else.
    static let all = [
        MessagesAgent(harness: "claude", name: "Claude Code", plan: "Claude", modelNoteKey: "chat.computer.model_note"),
        // It signs in through GitHub's command line, not Copilot's own program (ADEV-1437).
        MessagesAgent(harness: "copilot", name: "GitHub Copilot", plan: "GitHub Copilot",
                      installKey: "chat.computer.install_copilot"),
        MessagesAgent(harness: "codex", name: "Codex", plan: "ChatGPT"),  // ADEV-1546
    ]

    var id: String { harness }

    /// Answers Messages from the person's computer and starts again at sign-in, as web gives it
    /// (ADEV-1316). It always names the agent: a computer keeps the one it was set up with.
    var command: String {
        "npx --yes --package=@gracefultools/astrid-sdk@1.6 astrid-agent chat --install --harness \(harness)"
    }

    var installStep: String { filled(installKey, with: name) }
    var note: String { filled("chat.computer.agent_note", with: plan) }

    /// The option in it stays in one piece: a line may otherwise break after its hyphens.
    var modelNote: String? {
        modelNoteKey.map {
            NSLocalizedString($0, comment: "").replacingOccurrences(of: "--model ", with: "-\u{2060}-\u{2060}model\u{00A0}")
        }
    }

    private func filled(_ key: String, with value: String) -> String {
        String(format: NSLocalizedString(key, comment: ""), value)
    }
}

struct MessagesRunnerSection: View {
    @ObservedObject var model: AgentHubModel

    @State private var agent = MessagesAgent.all[0]

    static let choices: [AgentOwnership] = [.user, .astrid]

    private static func text(_ key: String) -> String {
        NSLocalizedString("chat.computer.\(key)", comment: "")
    }

    /// What stands here when the organization's service answers: no choice and no steps (ADEV-1388).
    static var serviceNote: String {
        String(format: NSLocalizedString("chat.messages_service.note", comment: ""), Brand.appName)
    }

    var body: some View {
        if model.serviceAnswersMessages {
            Section {
                Text(Self.serviceNote)
                    .font(Theme.Typography.body())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("agentRow.astrid.service")
            } header: {
                Text(Brand.appName)
            }
        } else if let mode = model.messagesMode {
            Section {
                VStack(alignment: .leading, spacing: Theme.spacing8) {
                    Text(Self.text("choice"))
                    Picker(Self.text("choice"), selection: Binding(
                        get: { mode.ownership },
                        set: { choice in _Concurrency.Task { await model.selectMessages(choice) } }
                    )) {
                        ForEach(Self.choices) { choice in
                            Text(choice.localizedLabel).tag(choice)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(model.savingRowID != nil)
                    .accessibilityIdentifier("agentRow.astrid.ownership")

                    if model.ownComputerAnswersMessages {
                        // Not saved: the command carries it, and that computer remembers it.
                        Text(Self.text("which_agent"))
                        Picker(Self.text("which_agent"), selection: $agent) {
                            ForEach(MessagesAgent.all) { Text($0.name).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .accessibilityIdentifier("agentRow.astrid.agent")
                    }

                    Text(model.ownComputerAnswersMessages ? agent.note : Self.text("server_note"))
                        .font(Theme.Typography.caption1())
                        .foregroundStyle(.secondary)
                }
                if model.ownComputerAnswersMessages {
                    OwnComputerSetup(model: model, agent: agent)
                }
            } header: {
                Text(Brand.appName)
            }
        }
    }

    /// Install, run the command, test.
    private struct OwnComputerSetup: View {
        @ObservedObject var model: AgentHubModel
        let agent: MessagesAgent
        @ThemedPalette private var palette
        @State private var testing = false
        @State private var tested = false
        @State private var failed = false

        var body: some View {
            step(1, agent.installStep)
                .task { await model.loadMessagesComputer() }
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                step(2, MessagesRunnerSection.text("step_run"))
                // The command asks for these. The computer answers as this agent, as on web (ADEV-1315).
                TransportCredentialsButton(preset: .ownComputer, agent: agent.harness)
                    .id(agent)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                CopyableCodeBlock(code: agent.command)
                if let modelNote = agent.modelNote {
                    Text(modelNote)
                        .font(Theme.Typography.caption1())
                        .foregroundStyle(.secondary)
                }
            }
            // The list otherwise starts the divider at the Copy button's label.
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                step(3, MessagesRunnerSection.text("step_test"))
                HStack {
                    Button(ConnectionFlowCopy.text("test")) { test() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(testing)
                        .accessibilityIdentifier("agentRow.astrid.test")
                    if testing { ProgressView().controlSize(.small) }
                }
                result
            }
        }

        @ViewBuilder private var result: some View {
            Group {
                if failed {
                    Text(NSLocalizedString("mac.ai_settings_load_failed", comment: ""))
                        .foregroundStyle(palette.errorInk)
                } else if tested, let computer = model.messagesComputer {
                    Text(MessagesRunnerSection.text(computer.online ? "connected" : "not_seen"))
                        .foregroundStyle(computer.online ? palette.successInk : palette.warningInk)
                }
                if let seen = model.messagesComputer?.lastSeenAt {
                    Text(String(format: NSLocalizedString("settings.connections.last_used", comment: ""),
                                ConnectionDates.display(seen)))
                        .foregroundStyle(.secondary)
                }
            }
            .font(Theme.Typography.caption1())
        }

        private func step(_ number: Int, _ text: String) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
                Text("\(number).").foregroundStyle(.secondary)
                Text(text)
            }
            .font(Theme.Typography.body())
        }

        private func test() {
            testing = true
            _Concurrency.Task {
                failed = !(await model.loadMessagesComputer())
                tested = true
                testing = false
            }
        }
    }
}
