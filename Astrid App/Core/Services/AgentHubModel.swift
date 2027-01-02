//  AgentHubModel.swift
//  State and writes behind the Agent Hub, shared by the iOS and Mac views (AITD-297).
//
//  The views are thin: every rule that could drift between the two platforms — which mode an
//  ownership choice writes, that a write is optimistic and rolls back, what "needs setup" means —
//  lives here where AgentHubTests can pin it. Service access goes through a protocol so the
//  rollback path is testable without the network.

import AstridCore
import Foundation
import Combine

// MARK: - Service boundaries

/// The per-provider slice of `RemoteResourceService` the hub needs.
protocol AgentHubServicing: AnyObject {
    func getAgentModes() async throws -> AgentModesResponse
    func updateAgentMode(agent: String, mode: AgentExecutionMode) async throws -> AgentModesResponse
    func getMessagesComputer() async throws -> ChatComputerStatus.Computer
    func getAIAPIKeys() async throws -> AIAPIKeysResponse
    func saveAIAPIKey(serviceId: String, apiKey: String) async throws
    func testAIAPIKey(serviceId: String) async throws -> TestAPIKeyResponse
    func deleteAIAPIKey(serviceId: String) async throws
    func getCopilotIntegrationStatus() async throws -> CopilotIntegrationStatus
    func getCopilotAuthorization() async throws -> CopilotAuthorizationResponse
    func disconnectCopilot() async throws
}

protocol WebhookSettingsServicing: AnyObject {
    func getWebhookSettings() async throws -> WebhookSettings
    func updateWebhookSettings(_ request: UpdateWebhookSettingsRequest) async throws -> WebhookSettingsSaveResponse
    func deleteWebhookSettings() async throws
    func testWebhook() async throws -> WebhookTestResult
}

protocol CustomAgentsServicing: AnyObject {
    func getCustomAgents() async throws -> [CustomAgent]
    func registerCustomAgent(name: String, listIds: [String]?) async throws -> CustomAgentRegistrationResult
    func registerOwnAgent(kind: String) async throws -> CustomAgentRegistrationResult
    func setCustomAgentWorkFrom(id: String, listId: String, workFrom: String) async throws
    func setCustomAgentProjectWorkFrom(id: String, projectId: String, workFrom: String) async throws
    func updateCustomAgent(id: String, image: String?) async throws -> CustomAgentUpdateResponse
    func deleteCustomAgent(id: String) async throws
    func createCopilotCloudAgentToken() async throws -> MCPUserTokenResponse
}

extension RemoteResourceService: AgentHubServicing, WebhookSettingsServicing, CustomAgentsServicing {}

// MARK: - Provider rows

@MainActor
final class AgentHubModel: ObservableObject {
    @Published var modes: [String: AgentExecutionMode] = [:]
    @Published var keyStatuses: [String: AIAPIKeyStatus] = [:]
    @Published var copilotConnected = false
    @Published var isLoading = true
    @Published var loadErrorMessage: String?
    @Published var actionErrorMessage: String?
    @Published var setupErrorMessage: String?
    @Published var savingRowID: String?
    @Published var keyOperationService: String?
    @Published var isPollingCopilot = false
    /// When a connection last worked as each agent, by full address (ADEV-437, ADEV-442).
    @Published var lastWorkedAt: [String: String] = [:]

    /// The person's own computer, once asked (ADEV-1286).
    @Published var messagesComputer: ChatComputerStatus.Computer?

    /// The first read has settled, so the agent picker can start on the right one (ADEV-1763).
    @Published private(set) var hasReadMessagesComputer = false

    let rows = AgentRuntimeRow.all
    private let service: AgentHubServicing
    /// Told who answers Messages whenever the server says, so the next send already knows.
    private let onMessagesMode: @MainActor (AgentExecutionMode?, _ byService: Bool) -> Void

    init(service: AgentHubServicing = RemoteResourceService.shared,
         onMessagesMode: @escaping @MainActor (AgentExecutionMode?, _ byService: Bool) -> Void = {
             ChatService.shared.rememberMessagesMode($0, byService: $1)
         }) {
        self.service = service
        self.onMessagesMode = onMessagesMode
    }

    // MARK: Derived state

    func mode(for row: AgentRuntimeRow) -> AgentExecutionMode {
        modes[row.modeMailbox] ?? .unset
    }

    func ownership(for row: AgentRuntimeRow) -> AgentOwnership {
        mode(for: row).ownership
    }

    /// "Needs setup" — only "Astrid runs it" needs a credential: a key for key providers, the
    /// GitHub OAuth grant for Copilot. The user's own runtime never needs one here.
    func isConfigured(_ row: AgentRuntimeRow) -> Bool {
        guard mode(for: row) == .api else { return true }
        if row.usesOAuth { return copilotConnected }
        return keyStatuses[row.service]?.hasKey == true
    }

    /// Connected or not, and last seen, for one agent row — core's rule (ADEV-437), the same
    /// answer web's Agents & Connections page and the pickers give (ADEV-442). `attached` is the
    /// connections core filed on this row; `webhookActive` whether the webhook server is live.
    ///
    /// Nil only when the core could not answer; the row then shows no status word rather than
    /// a guessed one.
    func status(for row: AgentRuntimeRow, attached: [Connection], webhookActive: Bool,
                now: Date = Date()) -> AgentRowStatus? {
        let mode = AgentConnectionMode(rawValue: mode(for: row).rawValue) ?? .off
        let credentialConfigured = row.usesOAuth
            ? copilotConnected
            : keyStatuses[row.service]?.hasKey == true
        // The latest work across every mailbox the row can answer as (the Codex row has two).
        let worked = Set([row.modeMailbox, row.pollMailbox])
            .compactMap { lastWorkedAt["\($0)@\(Brand.agentEmailDomain)"] }
            .max()
        return CoreRules.agentRowStatus(mode: mode, credentialConfigured: credentialConfigured,
                                        attached: attached.map(\.attachedForStatus),
                                        webhookActive: webhookActive, lastWorkedAt: worked, now: now)
    }

    // MARK: Loading

    func load() async {
        isLoading = true
        loadErrorMessage = nil
        actionErrorMessage = nil
        setupErrorMessage = nil
        defer { isLoading = false }

        do {
            let response = try await service.getAgentModes()
            hear(response)
            lastWorkedAt = response.lastWorkedAt ?? [:]
        } catch {
            loadErrorMessage = String(
                format: NSLocalizedString("settings.agents.load_failed", comment: ""),
                AgentHubErrors.message(error)
            )
            return
        }

        await refreshCredentials()
    }

    func refreshCredentials() async {
        do {
            keyStatuses = try await service.getAIAPIKeys().keys
        } catch {
            setupErrorMessage = AgentHubErrors.message(error)
        }
        await refreshCopilotStatus()
    }

    func refreshCopilotStatus() async {
        do {
            copilotConnected = try await service.getCopilotIntegrationStatus().connected
        } catch {
            setupErrorMessage = AgentHubErrors.message(error)
        }
    }

    // MARK: Ownership

    /// Apply an ownership choice. Returns whether a write happened.
    @discardableResult
    func select(_ ownership: AgentOwnership, for row: AgentRuntimeRow) async -> Bool {
        guard let mode = AgentOwnership.modeToWrite(selecting: ownership, current: mode(for: row)) else {
            return false
        }
        await setMode(mode, for: row)
        return true
    }

    /// Optimistic write with rollback, exactly like the web: the row shows the new mode at once;
    /// a failed PUT restores whatever was there before (including "nothing").
    func setMode(_ mode: AgentExecutionMode, for row: AgentRuntimeRow) async {
        await setMode(mode, mailbox: row.modeMailbox, savingID: row.id)
    }

    private func setMode(_ mode: AgentExecutionMode, mailbox: String, savingID: String) async {
        let previous = modes[mailbox]
        modes[mailbox] = mode
        savingRowID = savingID
        actionErrorMessage = nil
        defer { savingRowID = nil }

        do {
            hear(try await service.updateAgentMode(agent: mailbox, mode: mode))
        } catch {
            if let previous {
                modes[mailbox] = previous
            } else {
                modes.removeValue(forKey: mailbox)
            }
            actionErrorMessage = String(
                format: NSLocalizedString("settings.agents.save_failed", comment: ""),
                AgentHubErrors.message(error)
            )
        }
    }

    // MARK: Who answers Messages (ADEV-1286)

    /// Astrid's own mailbox, whose mode is who answers Messages.
    nonisolated static let messagesMailbox = "astrid"

    /// Nil when the server does not offer the choice: then there is nothing to draw.
    var messagesMode: AgentExecutionMode? { modes[Self.messagesMailbox] }

    /// The person's own computer answers, so Astrid's model has nothing to do with Messages.
    var ownComputerAnswersMessages: Bool { messagesMode == .polling }

    /// The server's organization answers for everyone, so there is nothing to choose or set up
    /// (ADEV-1388).
    @Published private(set) var serviceAnswersMessages = false

    /// The model picked for Astrid is the one that answers.
    var usesAssistantModel: Bool { !ownComputerAnswersMessages && !serviceAnswersMessages }

    private func hear(_ response: AgentModesResponse) {
        modes = response.modes
        serviceAnswersMessages = response.serviceAnswersMessages
        onMessagesMode(messagesMode, serviceAnswersMessages)
    }

    func selectMessages(_ ownership: AgentOwnership) async {
        guard let current = messagesMode,
              let mode = AgentOwnership.modeToWrite(selecting: ownership, current: current) else { return }
        await setMode(mode, mailbox: Self.messagesMailbox, savingID: Self.messagesMailbox)
    }

    /// The server names a computer only once "I run it" is saved, not while it is being saved.
    var canReadMessagesComputer: Bool { ownComputerAnswersMessages && savingRowID == nil }

    /// Ask whether the computer has checked in. Returns whether the server answered.
    @discardableResult
    func loadMessagesComputer() async -> Bool {
        let computer = try? await service.getMessagesComputer()
        // A read the screen gave up on says nothing; the next one decides.
        guard !_Concurrency.Task.isCancelled else { return false }
        if let computer { messagesComputer = computer }
        hasReadMessagesComputer = true
        return computer != nil
    }

    // MARK: Provider keys ("Astrid runs it")

    func saveKey(_ key: String, for serviceID: String) async {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        keyOperationService = serviceID
        actionErrorMessage = nil
        defer { keyOperationService = nil }

        do {
            try await service.saveAIAPIKey(serviceId: serviceID, apiKey: trimmed)
            keyStatuses = try await service.getAIAPIKeys().keys
        } catch {
            actionErrorMessage = AgentHubErrors.message(error)
        }
    }

    /// Returns the test outcome so a view can show it inline; the key status is updated too.
    @discardableResult
    func testKey(for serviceID: String) async -> TestAPIKeyResponse? {
        keyOperationService = serviceID
        actionErrorMessage = nil
        defer { keyOperationService = nil }

        do {
            let result = try await service.testAIAPIKey(serviceId: serviceID)
            let current = keyStatuses[serviceID]
            keyStatuses[serviceID] = AIAPIKeyStatus(
                hasKey: current?.hasKey ?? true,
                keyPreview: current?.keyPreview,
                isValid: result.success,
                lastTested: current?.lastTested,
                error: result.error
            )
            if let error = result.error {
                actionErrorMessage = error
            }
            return result
        } catch {
            actionErrorMessage = AgentHubErrors.message(error)
            return nil
        }
    }

    func deleteKey(for serviceID: String) async {
        keyOperationService = serviceID
        actionErrorMessage = nil
        defer { keyOperationService = nil }

        do {
            try await service.deleteAIAPIKey(serviceId: serviceID)
            keyStatuses.removeValue(forKey: serviceID)
        } catch {
            actionErrorMessage = AgentHubErrors.message(error)
        }
    }

    // MARK: Copilot (GitHub OAuth)

    /// The GitHub OAuth URL to present. The callback is handled server-side and ends on a
    /// "return to the app" page, so after the browser closes the caller polls `pollCopilotStatus`.
    func copilotAuthorizationURL() async throws -> URL {
        let response = try await service.getCopilotAuthorization()
        guard let url = URL(string: response.url) else { throw URLError(.badURL) }
        return url
    }

    /// Re-check the connection until it reads connected or the attempts run out.
    func pollCopilotStatus(maxAttempts: Int = 20, interval: Duration = .seconds(2)) async {
        isPollingCopilot = true
        defer { isPollingCopilot = false }
        var attempt = 0
        await refreshCopilotStatus()
        while !copilotConnected && attempt < maxAttempts {
            try? await _Concurrency.Task.sleep(for: interval)
            await refreshCopilotStatus()
            attempt += 1
        }
    }

    func disconnectCopilot() async {
        do {
            // The core answers only "done": a disconnect that did not throw is disconnected.
            try await service.disconnectCopilot()
            copilotConnected = false
        } catch {
            setupErrorMessage = AgentHubErrors.message(error)
        }
    }
}

// MARK: - Webhook transport

@MainActor
final class WebhookSettingsModel: ObservableObject {
    @Published var settings: WebhookSettings = .unconfigured
    @Published var isLoading = true
    @Published var isSaving = false
    @Published var isTesting = false
    @Published var errorMessage: String?
    @Published var requiresWebSession = false
    /// Shown once, right after the save that minted it.
    @Published var newSecret: String?
    @Published var testResult: WebhookTestResult?

    // Draft the editor binds to.
    @Published var webhookUrl = ""
    @Published var enabled = true
    @Published var selectedAgents: [String] = []
    @Published var regenerateSecret = false

    private let service: WebhookSettingsServicing

    init(service: WebhookSettingsServicing = RemoteResourceService.shared) {
        self.service = service
    }

    var availableAgents: [String] {
        settings.availableAgents ?? WebhookSettings.defaultAgents
    }

    var canSave: Bool {
        !isSaving && URL(string: webhookUrl.trimmingCharacters(in: .whitespaces))?.scheme?.hasPrefix("http") == true
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            settings = try await service.getWebhookSettings()
            adoptDraft(from: settings)
        } catch {
            errorMessage = AgentHubErrors.message(error)
        }
    }

    private func adoptDraft(from settings: WebhookSettings) {
        webhookUrl = settings.webhookUrl ?? webhookUrl
        enabled = settings.enabled ?? true
        selectedAgents = settings.agents ?? selectedAgents
    }

    func toggleAgent(_ agent: String) {
        if let index = selectedAgents.firstIndex(of: agent) {
            selectedAgents.remove(at: index)
        } else {
            selectedAgents.append(agent)
        }
    }

    func save() async {
        guard canSave else { return }
        isSaving = true
        errorMessage = nil
        newSecret = nil
        defer { isSaving = false }
        do {
            let response = try await service.updateWebhookSettings(UpdateWebhookSettingsRequest(
                webhookUrl: webhookUrl.trimmingCharacters(in: .whitespaces),
                enabled: enabled,
                regenerateSecret: regenerateSecret,
                events: settings.events ?? WebhookSettings.defaultEvents,
                agents: selectedAgents
            ))
            newSecret = response.webhookSecret
            regenerateSecret = false
            requiresWebSession = false
            settings = try await service.getWebhookSettings()
            adoptDraft(from: settings)
        } catch {
            requiresWebSession = AgentHubErrors.requiresWebSession(error)
            errorMessage = AgentHubErrors.message(error)
        }
    }

    func delete() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            try await service.deleteWebhookSettings()
            settings = .unconfigured
            webhookUrl = ""
            enabled = true
            selectedAgents = []
            newSecret = nil
            testResult = nil
        } catch {
            requiresWebSession = AgentHubErrors.requiresWebSession(error)
            errorMessage = AgentHubErrors.message(error)
        }
    }

    func test() async {
        isTesting = true
        testResult = nil
        defer { isTesting = false }
        do {
            testResult = try await service.testWebhook()
        } catch {
            requiresWebSession = AgentHubErrors.requiresWebSession(error)
            testResult = WebhookTestResult(success: false, message: AgentHubErrors.message(error),
                                           responseTime: nil, statusCode: nil, error: nil)
        }
    }
}

// MARK: - Custom Agents

@MainActor
final class CustomAgentsModel: ObservableObject {
    @Published var agents: [CustomAgent] = []
    @Published var isLoading = true
    @Published var isRegistering = false
    @Published var deletingId: String?
    @Published var updatingPhotoId: String?
    @Published var errorMessage: String?
    @Published var registerErrorMessage: String?
    @Published var successMessage: String?
    /// The one-time credentials of the agent just registered.
    @Published var registrationResult: CustomAgentRegistrationResult?

    /// The agent and list a change is out for.
    @Published private(set) var changingSeat: String?

    private let service: CustomAgentsServicing
    /// Puts one of the person's agents on a list, or takes it off.
    typealias MembershipChange = @MainActor (_ listId: String, _ agent: CustomAgent, _ seated: Bool) async throws -> Void
    private let changeMembership: MembershipChange
    /// The same for a project. The project's people say a refusal themselves, so this only says whether.
    typealias ProjectChange = @MainActor (_ projectId: String, _ agent: CustomAgent, _ seated: Bool) async -> Bool
    private let changeProject: ProjectChange
    /// The server has said which agents there are.
    private var knowsAgents = false

    init(service: CustomAgentsServicing = RemoteResourceService.shared,
         changeMembership: @escaping MembershipChange = { listId, agent, seated in
             if seated {
                 try await ListMembershipActions.addMember(listId: listId, email: agent.email, role: "member")
             } else {
                 try await ListMembershipActions.removeMember(listId: listId, userId: agent.id)
             }
         },
         changeProject: @escaping ProjectChange = { projectId, agent, seated in
             let people = ProjectPeopleService.shared
             return seated
                 ? await people.add(email: agent.email, role: "member", to: projectId, from: nil)
                 : await people.removeFromProject(userId: agent.id, alsoFromLists: false, in: projectId, from: nil)
         }) {
        self.service = service
        self.changeMembership = changeMembership
        self.changeProject = changeProject
    }

    // MARK: Your own agent (ADEV-1382)

    /// What setting up an agent shows: whether to ask whose it is, or the steps for one.
    enum SetupStage: Equatable {
        case loading
        case ask
        /// The steps, for your own agent by name, or for the shared one (nil).
        case steps(ownName: String?)
    }

    /// Someone with their own agent of this kind is not asked again. Where there can be none (`kind`
    /// nil), or it is not known which there are, the steps are the shared agent's, as before.
    func setupStage(kind: String?, choseShared: Bool) -> SetupStage {
        guard let kind, !choseShared else { return .steps(ownName: nil) }
        if let mine = own(kind: kind) { return .steps(ownName: mine.shownName) }
        if knowsAgents { return .ask }
        return isLoading ? .loading : .steps(ownName: nil)
    }

    /// Your own agent of this kind, if you have made one.
    func own(kind: String) -> CustomAgent? { agents.first { $0.kind == kind } }

    /// "Just mine": the agent of this kind you already have, or a new one, whose credentials are
    /// then in `registrationResult`. Nil when neither could be had. Nothing is made while it is not
    /// known which agents there are, or every visit offline would leave another one behind.
    @discardableResult
    func useOwn(kind: String) async -> CustomAgent? {
        if !knowsAgents { await load() }
        guard knowsAgents, !isRegistering else { return nil }
        if let mine = own(kind: kind) { return mine }
        isRegistering = true
        errorMessage = nil
        defer { isRegistering = false }
        do {
            let made = try await service.registerOwnAgent(kind: kind)
            registrationResult = made
            agents = (try? await service.getCustomAgents()) ?? agents
            // Made, even if the list of agents could not be read again: known, so not made twice.
            if own(kind: kind) == nil {
                agents.append(CustomAgent(id: made.agent.id, email: made.agent.email, name: made.agent.name,
                                          image: nil, agentName: made.agent.email, status: "idle", registeredAt: "",
                                          lastActiveAt: nil, oauthClientId: made.oauth.clientId, kind: kind, lists: []))
            }
        } catch {
            errorMessage = AgentHubErrors.message(error)
            return nil
        }
        return own(kind: kind)
    }

    /// Where an agent's seats are kept: its lists, or its projects (ADEV-1685).
    private func seats(_ scope: ListSettingsLayout.SettingsFor) -> WritableKeyPath<CustomAgent, [CustomAgent.Seat]?> {
        scope == .project ? \.projects : \.lists
    }

    /// Who may give the agent work on one list, or in one project: shown at once, put back when the
    /// server refuses.
    func setWorkFrom(_ choice: String, for agentId: String, on placeId: String,
                     scope: ListSettingsLayout.SettingsFor = .list) async {
        guard let seat = agents.first(where: { $0.id == agentId })?[keyPath: seats(scope)]?.first(where: { $0.id == placeId }),
              seat.workFrom != choice else { return }
        errorMessage = nil
        changingSeat = agentId + placeId
        defer { changingSeat = nil }
        showWorkFrom(choice, for: agentId, on: placeId, scope: scope)
        do {
            switch scope {
            case .list: try await service.setCustomAgentWorkFrom(id: agentId, listId: placeId, workFrom: choice)
            case .project: try await service.setCustomAgentProjectWorkFrom(id: agentId, projectId: placeId, workFrom: choice)
            }
        } catch {
            showWorkFrom(seat.workFrom, for: agentId, on: placeId, scope: scope)
            errorMessage = AgentHubErrors.message(error)
        }
    }

    private func showWorkFrom(_ choice: String?, for agentId: String, on placeId: String,
                              scope: ListSettingsLayout.SettingsFor) {
        guard let index = agents.firstIndex(where: { $0.id == agentId }),
              let seat = agents[index][keyPath: seats(scope)]?.firstIndex(where: { $0.id == placeId }) else { return }
        agents[index][keyPath: seats(scope)]?[seat].workFrom = choice
    }

    /// Put your own agent in what these settings are for, or take it out.
    func setSeat(_ agent: CustomAgent, in subject: SettingsSubject, seated: Bool) async -> Bool {
        switch subject {
        case .list(let list): return await setSeat(agent, on: list, seated: seated)
        case .project(let project):
            errorMessage = nil
            changingSeat = agent.id + project.id
            defer { changingSeat = nil }
            guard await changeProject(project.id, agent, seated) else { return false }
            await showSeat(agent, in: CustomAgent.Seat(id: project.id, name: project.name), scope: .project, seated: seated)
            return true
        }
    }

    /// The change as made, then the server's word on where the agent is, when it can be had.
    private func showSeat(_ agent: CustomAgent, in place: CustomAgent.Seat, scope: ListSettingsLayout.SettingsFor,
                          seated: Bool) async {
        if let index = agents.firstIndex(where: { $0.id == agent.id }) {
            var now = (agents[index][keyPath: seats(scope)] ?? []).filter { $0.id != place.id }
            if seated { now.append(place) }
            agents[index][keyPath: seats(scope)] = now
        }
        agents = (try? await service.getCustomAgents()) ?? agents
    }

    /// Put your own agent on a list you can edit (`ListPermissions.canAddOwnAgent`), or take it off.
    /// Returns whether that happened. The server's word on where it is follows, when it can be had.
    func setSeat(_ agent: CustomAgent, on list: TaskList, seated: Bool) async -> Bool {
        errorMessage = nil
        changingSeat = agent.id + list.id
        defer { changingSeat = nil }
        do {
            try await changeMembership(list.id, agent, seated)
        } catch {
            errorMessage = AgentHubErrors.message(error)
            return false
        }
        await showSeat(agent, in: CustomAgent.Seat(id: list.id, name: list.name), scope: .list, seated: seated)
        return true
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            agents = try await service.getCustomAgents()
            knowsAgents = true
        } catch {
            errorMessage = AgentHubErrors.message(error)
        }
    }

    /// Returns whether registration succeeded; on success `registrationResult` holds the
    /// credentials to show once.
    @discardableResult
    func register(name: String, listIds: [String]? = nil) async -> Bool {
        let cleaned = name.lowercased().trimmingCharacters(in: .whitespaces)
        guard CustomAgentNaming.isValid(cleaned) else { return false }
        isRegistering = true
        registerErrorMessage = nil
        defer { isRegistering = false }
        do {
            let result = try await service.registerCustomAgent(name: cleaned, listIds: listIds)
            registrationResult = result
            agents = (try? await service.getCustomAgents()) ?? agents
            flash(NSLocalizedString("settings.openclaw.agent_created", comment: ""))
            return true
        } catch {
            registerErrorMessage = AgentHubErrors.message(error)
            return false
        }
    }

    func delete(_ agent: CustomAgent) async {
        deletingId = agent.id
        errorMessage = nil
        defer { deletingId = nil }
        do {
            try await service.deleteCustomAgent(id: agent.id)
            agents.removeAll { $0.id == agent.id }
            flash(NSLocalizedString("settings.openclaw.agent_deleted", comment: ""))
        } catch {
            errorMessage = AgentHubErrors.message(error)
        }
    }

    /// Edit — the profile photo is the one field the server lets a registered agent change.
    func updatePhoto(_ agent: CustomAgent, imageData: Data) async {
        updatingPhotoId = agent.id
        errorMessage = nil
        defer { updatingPhotoId = nil }
        do {
            let upload = try await AccountService.shared.uploadProfileImage(
                imageData, fileName: "\(agent.agentName)-avatar.jpg", mimeType: "image/jpeg"
            )
            let response = try await service.updateCustomAgent(id: agent.id, image: upload.url)
            if let index = agents.firstIndex(where: { $0.id == agent.id }) {
                agents[index].image = response.image
            }
        } catch {
            errorMessage = AgentHubErrors.message(error)
        }
    }

    private func flash(_ message: String) {
        successMessage = message
        _Concurrency.Task {
            try? await _Concurrency.Task.sleep(for: .seconds(3))
            if successMessage == message { successMessage = nil }
        }
    }
}

// MARK: - Copilot cloud agent (GitHub.com) token

@MainActor
final class CopilotCloudAgentModel: ObservableObject {
    @Published var token: String?
    @Published var isCreating = false
    @Published var errorMessage: String?
    @Published var requiresWebSession = false

    private let service: CustomAgentsServicing

    init(service: CustomAgentsServicing = RemoteResourceService.shared) {
        self.service = service
    }

    var secretName: String { CopilotCloudAgentSetup.secretName(wordmark: Brand.wordmark) }

    var config: String {
        CopilotCloudAgentSetup.mcpConfig(origin: Constants.API.baseURL, wordmark: Brand.wordmark)
    }

    func createToken() async {
        isCreating = true
        errorMessage = nil
        defer { isCreating = false }
        do {
            token = try await service.createCopilotCloudAgentToken().token
            requiresWebSession = false
        } catch {
            requiresWebSession = AgentHubErrors.requiresWebSession(error)
            errorMessage = AgentHubErrors.message(error)
        }
    }
}
