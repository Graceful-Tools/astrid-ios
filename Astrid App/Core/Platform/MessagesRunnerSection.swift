//  MessagesRunnerSection.swift
//  Who answers Messages, on Astrid's own row of Agents & Connections, drawn once for iPhone, iPad
//  and Mac (ADEV-1286). Web's is `components/Settings/MessagesRunner.tsx`.
//
//  It is the agent rows' choice without Off. "Astrid runs it" keeps the model picker below it;
//  "I run it" shows the setup steps for the person's own computer instead. The server offers the
//  choice by sending a mode for Astrid. Without one this draws nothing.

import SwiftUI

struct MessagesRunnerSection: View {
    @ObservedObject var model: AgentHubModel

    /// The command that answers Messages from the person's computer and starts again at sign-in, as
    /// web gives it (ADEV-1316).
    static let command = "npx --yes --package=@gracefultools/astrid-sdk@1.2 astrid-agent chat --install"
    static let choices: [AgentOwnership] = [.user, .astrid]

    private static func text(_ key: String) -> String {
        NSLocalizedString("chat.computer.\(key)", comment: "")
    }

    var body: some View {
        if let mode = model.messagesMode {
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

                    Text(Self.text(model.ownComputerAnswersMessages ? "own_note" : "server_note"))
                        .font(Theme.Typography.caption1())
                        .foregroundStyle(.secondary)
                }
                if model.ownComputerAnswersMessages {
                    OwnComputerSetup(model: model)
                }
            } header: {
                Text(Brand.appName)
            }
        }
    }

    /// Install, run the command, test.
    private struct OwnComputerSetup: View {
        @ObservedObject var model: AgentHubModel
        @ThemedPalette private var palette
        @State private var testing = false
        @State private var tested = false
        @State private var failed = false

        var body: some View {
            step(1, "step_install")
                .task { await model.loadMessagesComputer() }
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                step(2, "step_run")
                // The command asks for these. The computer answers as Claude, as on web (ADEV-1315).
                TransportCredentialsButton(preset: .ownComputer, agent: "claude")
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                CopyableCodeBlock(code: MessagesRunnerSection.command)
            }
            // The list otherwise starts the divider at the Copy button's label.
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                step(3, "step_test")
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

        private func step(_ number: Int, _ key: String) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
                Text("\(number).").foregroundStyle(.secondary)
                Text(MessagesRunnerSection.text(key))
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
