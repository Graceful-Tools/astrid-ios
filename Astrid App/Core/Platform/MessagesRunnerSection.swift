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

    /// The agent the computer answers with. Nil when it has not said one, or named one this version
    /// of the app doesn't know (ADEV-1763).
    static func answering(_ computer: ChatComputerStatus.Computer?) -> MessagesAgent? {
        all.first { $0.harness == computer?.harness }
    }

    /// The picker's choice: the one just picked, else the one that answers, else Claude Code.
    static func shown(picked: MessagesAgent?, computer: ChatComputerStatus.Computer?) -> MessagesAgent {
        picked ?? answering(computer) ?? all[0]
    }

    /// Said while the computer answers with another agent than this one.
    func stillAnswers(_ computer: ChatComputerStatus.Computer?) -> String? {
        guard let answering = Self.answering(computer), answering != self else { return nil }
        return filled("chat.computer.still_answers", with: answering.name)
    }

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

    /// Not saved: the command carries it, and that computer says which one it answers with.
    @State private var picked: MessagesAgent?

    private var agent: MessagesAgent { .shown(picked: picked, computer: model.messagesComputer) }
    /// Nothing about an agent is drawn until then, so the picker never starts on one and jumps.
    private var isReading: Bool { model.ownComputerAnswersMessages && !model.hasReadMessagesComputer }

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

                    if isReading {
                        ProgressView().controlSize(.small)
                    } else {
                        if model.ownComputerAnswersMessages { agentPicker }
                        Text(model.ownComputerAnswersMessages ? agent.note : Self.text("server_note"))
                            .font(Theme.Typography.caption1())
                            .foregroundStyle(.secondary)
                    }
                }
                .task(id: model.canReadMessagesComputer) {
                    if model.canReadMessagesComputer { await model.loadMessagesComputer() }
                }
                if model.ownComputerAnswersMessages, !isReading {
                    OwnComputerSetup(model: model, agent: agent)
                }
            } header: {
                Text(Brand.appName)
            }
        }
    }

    @ViewBuilder private var agentPicker: some View {
        Text(Self.text("which_agent"))
        Picker(Self.text("which_agent"), selection: Binding(get: { agent }, set: { picked = $0 })) {
            ForEach(MessagesAgent.all) { Text($0.name).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("agentRow.astrid.agent")
        if let stillAnswers = agent.stillAnswers(model.messagesComputer) {
            Text(stillAnswers)
                .font(Theme.Typography.caption1())
                .accessibilityIdentifier("agentRow.astrid.stillAnswers")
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
