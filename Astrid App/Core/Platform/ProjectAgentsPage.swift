//  ProjectAgentsPage.swift
//  The Project & Agents tab of List Settings (ADEV-529) and of Project settings (ADEV-1685), on iPhone,
//  iPad and Mac. Which sections there are, and their order, is astrid-core's answer for the subject.
//
//  The first section differs: a list says which project it is in, a project shows its key. The tab gives
//  it. Board columns and the agent policy are asked of the core by list, so a project asks through its
//  first one, and shows neither while it has none.

import SwiftUI

struct ProjectAgentsPage<ProjectSection: View>: View {
    let subject: SettingsSubject
    /// Core's tab: its sections in order, and what each editor offers.
    let tab: ListSettingsLayout.Tab
    /// A list as it is after a change, for a screen that keeps its own copy.
    var onSaved: (TaskList) -> Void = { _ in }
    @ViewBuilder let projectSection: () -> ProjectSection

    @ObservedObject private var listService = ListService.shared
    @ObservedObject private var goalsService = ProjectGoalsService.shared
    /// A project's goals being edited, and as they were read.
    @State private var goalsDraft: ProjectGoalsDraft?
    @State private var goalsRead: ProjectGoalsDraft?
    @State private var savingGoals = false
    @State private var goalsSaveFailed = false
    #if os(macOS)
    @State private var showingAgentPolicy = false
    #endif
    @ThemedPalette private var palette

    var body: some View {
        page.task(id: subject.id) { await loadGoals() }
    }

    #if os(macOS)
    private var page: some View {
        MacSettingsColumn(padding: 0) { sections }
            .sheet(isPresented: $showingAgentPolicy) {
                policyEditor
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(NSLocalizedString("actions.done", comment: "")) { showingAgentPolicy = false }
                                .keyboardShortcut(.return)
                        }
                    }
                    .frame(minWidth: MacLayout.formSheetMinWidth, minHeight: MacLayout.formSheetMinHeight)
            }
    }
    #else
    private var page: some View {
        Form { sections }
            .scrollContentBackground(.hidden)
            .background(palette.bgPrimary)
    }
    #endif

    private var sections: some View {
        ForEach(tab.sectionIds, id: \.self) { section in
            switch section {
            case "project": projectSection()
            case "boardColumns": boardColumns
            case "boardRows": boardRows
            case "goals": goals
            case "connectedServices": sources(section, kinds: [.metric], systemImage: "link",
                                              titleKey: "list_settings.section.connected_services")
            case "ideas": sources(section, kinds: [.experiment, .estimator], systemImage: "lightbulb",
                                  titleKey: "list_settings.section.ideas")
            case "aiAgent":
                group("list_settings.section.ai_agent", "sparkles") { AgentSettingsRows(subject: subject, onSaved: onSaved) }
            case "agentPolicy": agentPolicy
            // A section this build cannot draw shows nothing.
            default: EmptyView()
            }
        }
    }

    private func group<Content: View>(_ titleKey: String, _ systemImage: String,
                                      @ViewBuilder content: @escaping () -> Content) -> some View {
        SettingsGroup(title: NSLocalizedString(titleKey, comment: ""), systemImage: systemImage, content: content)
    }

    /// The list a command addressed to a list is sent with.
    private var list: TaskList? {
        switch subject {
        case .list(let list): return list
        case .project: return subject.lists.first
        }
    }

    // MARK: - Board

    /// The board's columns (ADEV-540): add, rename, reorder and remove, as core's row offers.
    @ViewBuilder private var boardColumns: some View {
        if let list {
            BoardColumnsEditor(list: list, operations: tab.operations("boardColumns")) { editor in
                group("list_settings.section.board_columns", "rectangle.split.3x1") { editor }
            }
        }
    }

    /// The lists the board shows as rows (ADEV-541): add, reorder and remove.
    private var boardRows: some View {
        let list: TaskList
        switch subject {
        case .list(let own): list = own
        case .project(let project): list = ProjectSettings.boardRowsList(for: project)
        }
        return BoardRowsEditor(list: list, operations: tab.operations("boardRows")) { editor in
            group("list_settings.section.board_rows", "rectangle.split.1x2") { editor }
        }
    }

    // MARK: - Goals

    /// On a list, the goals its tasks serve (ADEV-328). In a project, the goals themselves (ADEV-183).
    @ViewBuilder private var goals: some View {
        switch subject {
        case .list(let list):
            if ListProjectControl.isOffered, let projectId = list.projectId {
                GoalChipsView(subject: .list(list.id), projectId: projectId, canEdit: subject.canEditSettings) { chips in
                    group("list_settings.section.goals", "target") { chips }
                }
            }
        case .project(let project):
            if let draft = goalsDraft {
                ProjectGoalsEditor(draft: Binding(get: { draft }, set: { goalsDraft = $0 }), projectId: project.id)
                if goalsSaveFailed || draft != goalsRead { saveGoals(project) }
            }
        }
    }

    private func saveGoals(_ project: Project) -> some View {
        SettingsGroup(systemImage: "target") {
            if goalsSaveFailed {
                Text(NSLocalizedString("project_goals.save_failed", comment: "")).foregroundStyle(palette.errorInk)
            }
            Button(NSLocalizedString("actions.save", comment: "")) {
                guard let draft = goalsDraft else { return }
                let update = draft.update
                savingGoals = true
                _Concurrency.Task {
                    let saved = await goalsService.save(projectId: project.id, update)
                    savingGoals = false
                    goalsSaveFailed = !saved
                    if saved { goalsRead = draft }
                }
            }
            .disabled(savingGoals)
            .accessibilityIdentifier("projectSettings.saveGoals")
        }
    }

    private func loadGoals() async {
        guard case .project(let project) = subject else { return }
        await goalsService.load(projectId: project.id)
        guard goalsDraft == nil, let goals = goalsService.goals(projectId: project.id), goals.canEdit else { return }
        let draft = ProjectGoalsDraft(goals)
        goalsDraft = draft
        goalsRead = draft
    }

    // MARK: - Services and policy

    /// Connected services and How ideas are judged (ADEV-542). Only in a project; nothing when off.
    @ViewBuilder private func sources(_ section: String, kinds: [ProjectSources.Kind], systemImage: String,
                                      titleKey: String) -> some View {
        if let projectId = subject.projectId {
            ProjectSourcesEditor(projectId: projectId, kinds: kinds,
                                 operations: ProjectSources.operations(in: tab, section: section)) { editor in
                group(titleKey, systemImage) { editor }
            }
        }
    }

    @ViewBuilder private var policyEditor: some View {
        if let list { OrchestrationPolicyEditor(list: list, settingsFor: subject.settingsFor) }
    }

    /// The agent policy (ADEV-333): who takes unassigned Ready work, what an agent may do alone, who it
    /// asks. A long form that saves each choice itself, so it opens on its own.
    @ViewBuilder private var agentPolicy: some View {
        if list != nil {
            group("list_settings.section.agent_policy", "checkmark.shield") {
                #if os(macOS)
                Button { showingAgentPolicy = true } label: {
                    Label(NSLocalizedString("orchestrationPolicy.open", comment: ""), systemImage: "checkmark.shield")
                }
                .accessibilityIdentifier("listSettings.agentPolicy")
                #else
                NavigationLink { policyEditor } label: {
                    Label(NSLocalizedString("orchestrationPolicy.title", comment: ""), systemImage: "checkmark.shield")
                }
                .accessibilityIdentifier("listSettings.agentPolicy")
                #endif
            }
        }
    }
}

/// Project settings ▸ Project & Agents.
struct ProjectAgentsTab: View {
    let project: Project
    let tab: ListSettingsLayout.Tab

    var body: some View {
        ProjectAgentsPage(subject: .project(project), tab: tab) {
            SettingsGroup(title: NSLocalizedString("list_settings.section.project", comment: ""),
                          systemImage: "rectangle.3.group") {
                ProjectKeyRow(project: project)
            }
        }
    }
}

/// The letters its tasks are numbered with. The owner's to change (web `PATCH { key }`).
struct ProjectKeyRow: View {
    let project: Project
    @State private var key = ""
    @ThemedPalette private var palette

    private var canEdit: Bool {
        ListProjectControl.offersDelete(of: project, userId: AuthManager.shared.userId, offered: ListProjectControl.isOffered)
    }

    private var edited: String { key.trimmingCharacters(in: .whitespaces).uppercased() }

    var body: some View {
        LabeledContent(NSLocalizedString("list_settings.row.project_key", comment: "")) {
            if canEdit {
                TextField("", text: $key)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .onSubmit(save)
                    .accessibilityIdentifier("projectSettings.key")
            } else {
                Text(verbatim: project.key ?? "").foregroundStyle(palette.textSecondary)
            }
        }
        .onChange(of: project.key, initial: true) { _, stored in key = stored ?? "" }
        if canEdit, !edited.isEmpty, edited != project.key ?? "" {
            Button(NSLocalizedString("actions.save", comment: ""), action: save)
                .accessibilityIdentifier("projectSettings.keySave")
        }
    }

    private func save() {
        guard !edited.isEmpty, edited != project.key ?? "" else { return }
        ListProjectControl.updateProject(id: project.id, edit: ProjectEdit(key: edited))
    }
}
