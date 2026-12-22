import Agentic
import AgenticConfiguration
import AgenticConversation
import AgenticHost
import AgenticInterfaces
import AgenticPresentation
import AgenticRuntime
import Clipboard
import Foundation
import Primitives
import Terminal
import Writers
import Surface

/// The single terminal owner for one or many independent Agent conversations.
/// View selection never owns, cancels, or reconfigures a conversation's work.
@MainActor
@_spi(Testing) public final class AgenticWorkConsole {
    @_spi(Testing) public enum ConversationLifecycle: Sendable, Equatable {
        case active
        case closing
        case archived
    }

    private struct Conversation {
        let id: String
        let agent: AgentIdentifier
        let session: AgenticConversationSession
        let work: AgenticConversationWork
        var control: AgenticConversationControl
        var seenCompletedGeneration = 0
        var queuedSubmission: AgenticConversationSubmission?
        var lastWorkState: AgenticConversationWork.Snapshot?
        var lifecycle: ConversationLifecycle = .active
        /// Written changes awaiting review, counted when archived.
        var unreviewedChanges = 0
    }

    private enum View {
        case dashboard
        case agentPicker
        case conversation(String)
        case exitConfirmation
    }

    private let runtime: AgenticRuntime
    private let service: any AgentHost.Service
    private let capabilities: AgentHost.Capabilities
    private let workspace: String
    private let voiceInput: (any VoiceInputProvider)?
    /// Live views for structured attachments, from the application.
    private let interactiveViews: (any AgenticInteractiveViewProviding)?
    private let keyConfiguration: AgenticConversationKeyConfiguration
    /// The sessions belong to a serving host: closing a view here must not
    /// stop what the host is running.
    private let attached: Bool
    private var hostTick = 0
    /// Attached: how many views each session has open, by the host's word.
    private var viewCounts: [String: Int] = [:]
    private var conversations: [Conversation] = []
    private var view: View = .dashboard
    // Netrw-like listings: conversations by Agent, installed Agents by namespace.
    private var dashboardList = TerminalTreeList<AgenticWorkEntry>(matcher: { AgenticTreeListMatcher.ranked($0, $1) })
    private var pickerList = TerminalTreeList<AgenticWorkEntry>(matcher: { AgenticTreeListMatcher.ranked($0, $1) })
    private var listNavigator = AgenticListNavigator()
    private var commandLine = TerminalCommandLine()
    /// The quit prompt, on the Surface confirmation engine: quitting is
    /// destructive, so it always starts on Cancel.
    private var quit = SurfaceConfirmation.State(AgenticWorkConsole.quitConfirmation)
    private var quitBindings = SurfaceBinding.Table.standard
    private static let quitConfirmation = SurfaceConfirmation(
        confirmLabel: "Quit",
        cancelLabel: "Cancel",
        isDestructive: true
    )
    /// Written changes awaiting review, counted when quit was requested.
    private var unreviewedAtExit = 0
    private var viewBeforeExit: View?
    private var pendingPickerSessionID: String?
    private var notice: String?

    @_spi(Testing) public init(
        runtime: AgenticRuntime,
        service: any AgentHost.Service,
        capabilities: AgentHost.Capabilities,
        workspace: String,
        voiceInput: (any VoiceInputProvider)? = nil,
        interactiveViews: (any AgenticInteractiveViewProviding)? = nil,
        keyConfiguration: AgenticConversationKeyConfiguration = .init(),
        attached: Bool = false
    ) {
        self.runtime = runtime
        self.service = service
        self.capabilities = capabilities
        self.workspace = workspace
        self.voiceInput = voiceInput
        self.interactiveViews = interactiveViews
        self.keyConfiguration = keyConfiguration
        self.attached = attached
    }

    public var installedAgents: [AgentDefinition] {
        runtime.agents.definitions.sorted {
            $0.identifier.rawValue < $1.identifier.rawValue
        }
    }

    public var sessionIDs: [String] {
        conversations.map(\.id)
    }

    public var archivedSessionIDs: [String] {
        conversations.filter { $0.lifecycle == .archived }.map(\.id)
    }

    public func lifecycle(for id: String) throws -> ConversationLifecycle {
        guard let item = conversations.first(where: { $0.id == id }) else {
            throw Failure.unknownSession(id)
        }
        return item.lifecycle
    }

    public var selectedSessionID: String? {
        if case .conversation(let id) = view { return id }
        return nil
    }

    /// Creates a session using an installed Agent's actual realization, not a
    /// launch entry or a second registry of Agent declarations.
    @discardableResult
    public func create(
        agent identifier: AgentIdentifier,
        sessionID: String? = nil
    ) async throws -> String {
        let realization = try runtime.realizeAgent(identifiedBy: identifier)
        let id = sessionID ?? UUID().uuidString
        guard !conversations.contains(where: { $0.id == id }) else {
            throw Failure.duplicateSession(id)
        }
        let session = try await AgenticConversationSession(
            workspace: workspace,
            service: service,
            capabilities: capabilities,
            sessionID: id,
            primaryAgent: realization,
            textRendering: TerminalConversationTextRendering()
        )
        // A named session may already have a log: continue it.
        if sessionID != nil {
            try await session.restore()
        }
        await session.setVoiceAvailability(
            await voiceInput?.availability() ?? .unconfigured
        )
        let work = AgenticConversationWork(conversation: session)
        var control = AgenticConversationControl(
            snapshot: await session.presentationSnapshot(),
            keyConfiguration: keyConfiguration
        )
        control.hostCommands = AgenticConsoleCommands.catalog.names
        control.interactiveViews = interactiveViews
        let pathScopes = session.pathScopes
        let workspaceCompleter = AgenticWorkspaceCommand.completer(
            directory: session.workingDirectory,
            scopes: { (try? pathScopes().keys.sorted()) ?? [] }
        )
        let capabilityCompleter = AgenticCapabilityCommand.completer(
            programs: capabilities.programs.map(\.identifier.rawValue),
            inferences: capabilities.installedCapabilities.inferences.map(\.rawValue)
        )
        control.commandCompleter = { text in
            workspaceCompleter(text) ?? capabilityCompleter(text)
        }
        conversations.append(.init(
            id: id,
            agent: identifier,
            session: session,
            work: work,
            control: control
        ))
        view = .conversation(id)
        return id
    }

    package enum Failure: Error {
        case duplicateSession(String)
        case unknownSession(String)
        case noInstalledAgents
        /// `--attach` found no host serving the workspace.
        case noHost(workspace: String, reason: String)
        case closingSession(String)
    }

    public func select(_ id: String) throws {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else {
            throw Failure.unknownSession(id)
        }
        guard conversations[index].lifecycle != .closing else {
            throw Failure.closingSession(id)
        }
        // Reopen archived conversations without rebuilding the session or editor.
        conversations[index].lifecycle = .active
        view = .conversation(id)
    }

    /// Explicit close: retain transcript/control and the stable session ID.
    /// If a run is active, issue a runtime interruption and archive after it
    /// actually settles. Do not cancel the Task as a substitute.
    package func archive(_ id: String) async throws {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else {
            throw Failure.unknownSession(id)
        }
        guard conversations[index].lifecycle == .active else { return }
        // Attached, `:q` only closes this view: the host keeps the session
        // and its run. Stopping a run is its own act (Ctrl-G).
        if attached {
            conversations[index].queuedSubmission = nil
            conversations[index].lifecycle = .archived
            if selectedSessionID == id { showDashboard() }
            notice = "Closed the view of \(id); the host still holds it."
            return
        }
        let work = conversations[index].work
        let running = await work.snapshot().isRunning
        if running {
            try await work.interrupt(
                mode: .urgent,
                reason: "Conversation archived by the user."
            )
        }
        conversations[index].queuedSubmission = nil
        conversations[index].unreviewedChanges = await unreviewedChanges(in: conversations[index].session)
        conversations[index].lifecycle = running ? .closing : .archived
        if selectedSessionID == id { showDashboard() }
    }

    public func showDashboard() {
        pendingPickerSessionID = nil
        commandLine = TerminalCommandLine()
        listNavigator.reset()
        view = .dashboard
    }

    private func showAgentPicker(initialSessionID: String? = nil) {
        pickerList.filter("")
        pendingPickerSessionID = initialSessionID
        commandLine = TerminalCommandLine()
        listNavigator.reset()
        view = .agentPicker
    }

    private func unreviewedChanges(
        in session: AgenticConversationSession
    ) async -> Int {
        (try? await session.unreviewedChanges()) ?? 0
    }

    public var isExitConfirmationPresented: Bool {
        if case .exitConfirmation = view { return true }
        return false
    }

    /// A dashboard quit always requires an explicit confirmation, even when idle.
    @discardableResult
    public func requestExit() async -> Bool {
        viewBeforeExit = view
        quit = SurfaceConfirmation.State(AgenticWorkConsole.quitConfirmation)
        var unreviewed = 0
        for item in conversations {
            unreviewed += await unreviewedChanges(in: item.session)
        }
        unreviewedAtExit = unreviewed
        view = .exitConfirmation
        return false
    }

    private func cancelExit() {
        view = viewBeforeExit ?? .dashboard
        viewBeforeExit = nil
        commandLine = TerminalCommandLine()
    }

    public func work(for id: String) throws -> AgenticConversationWork {
        guard let conversation = conversations.first(where: { $0.id == id }) else {
            throw Failure.unknownSession(id)
        }
        return conversation.work
    }

    public func session(for id: String) throws -> AgenticConversationSession {
        guard let conversation = conversations.first(where: { $0.id == id }) else {
            throw Failure.unknownSession(id)
        }
        return conversation.session
    }

    /// Both CLI commands enter this exact implementation. `work` is empty;
    /// `conversation` preselects an installed primary Agent, then remains free
    /// to return to the dashboard and create more conversations.
    package static func launch<Application: AgenticApplicationProviding>(
        _ application: Application.Type,
        workspace configuration: AgenticRuntimeWorkspaceConfiguration,
        voiceInput: (any VoiceInputProvider)?,
        startConversation: Bool,
        preferredAgent: AgentIdentifier? = nil,
        sessionID: String? = nil,
        attach: Bool = false
    ) async throws {
        let runtime = try await AgenticRuntime.resolve(application)
        let (local, workspacePath) = try localService(
            application,
            runtime: runtime,
            workspace: configuration
        )
        // Attached, the sessions are the serving host's: this process only
        // shows them. The runtime here names agents and their instructions.
        let service: any AgentHost.Service
        if attach {
            let path = AgentHost.SocketPath.path(
                home: AgentHomeLocator().resolveHome(),
                workspace: workspacePath
            )
            do {
                service = try AgentHost.Remote(path: path)
            } catch {
                throw Failure.noHost(workspace: workspacePath, reason: error.localizedDescription)
            }
        } else {
            service = local()
        }
        let capabilities = try await service.capabilities()
        let primary = startConversation
            ? try entryAgent(runtime: runtime, explicit: preferredAgent)
            : nil
        try await run(
            runtime: runtime,
            service: service,
            capabilities: capabilities,
            workspace: workspacePath,
            voiceInput: voiceInput,
            interactiveViews: Application.hostInteractiveViews,
            initialAgent: primary,
            initialSessionID: sessionID,
            selectAgentOnEntry: startConversation && primary == nil,
            attached: attach
        )
    }

    /// The in-process host of a workspace, and the workspace's absolute root
    /// path. The console runs it itself; `agentic host serve` offers the
    /// same host to attached consoles.
    package nonisolated static func localService<Application: AgenticApplicationProviding>(
        _ application: Application.Type,
        runtime: AgenticRuntime,
        workspace configuration: AgenticRuntimeWorkspaceConfiguration
    ) throws -> (service: @Sendable () -> any AgentHost.Service, workspace: String) {
        let workspace = try AgenticRuntimeWorkspace.resolve(configuration)
        // Render the resolved workspace's absolute root path (never the raw
        // configuration string) so a "." launch renders an explicit path.
        let workspacePath = workspace
            .root(identifier: workspace.defaultRootIdentifier ?? workspace.roots[0].id)
            .map(\.rootPath)
            ?? configuration.path
        let serviceFactory = AgenticSessionServices.Factory(Application.self)
        let home = AgentHomeLocator().resolveHome()
        let logs = try Run.Log.Store.home(home)
        let publication = try home.settings().mutations.publication
        let workers = try home.settings().mutations.workers
        let review = try home.settings().mutations.review
        return ({ AgentHost.Local(
            runtime: runtime,
            workspace: workspace,
            mutations: .coordinated(StandardMutationCoordinator()),
            logs: logs,
            publication: publication,
            workers: workers,
            review: review,
            tasks: .home(home),
            intents: .home(home),
            pathSettings: {
                .init(paths: try home.settings().paths, scopes: try home.pathScopes())
            },
            services: { sessionID in
                try serviceFactory.resolve(sessionID: sessionID.rawValue)
            }
        ) }, workspacePath)
    }

    /// A shortcut must not silently bind a conversation to an unrelated Agent.
    /// The application's launch Agent is its declared default; otherwise a
    /// unique installation is unambiguous and multiple Agents require selection.
    public static func entryAgent(
        runtime: AgenticRuntime,
        explicit identifier: AgentIdentifier? = nil
    ) throws -> AgentIdentifier? {
        if let identifier = identifier ?? runtime.launchAgent {
            _ = try runtime.realizeAgent(identifiedBy: identifier)
            return identifier
        }
        let installed = runtime.agents.definitions
        guard !installed.isEmpty else { throw Failure.noInstalledAgents }
        return installed.count == 1 ? installed[0].identifier : nil
    }

    package static func run(
        runtime: AgenticRuntime,
        service: any AgentHost.Service,
        capabilities: AgentHost.Capabilities,
        workspace: String,
        voiceInput: (any VoiceInputProvider)?,
        interactiveViews: (any AgenticInteractiveViewProviding)? = nil,
        initialAgent: AgentIdentifier? = nil,
        initialSessionID: String? = nil,
        selectAgentOnEntry: Bool = false,
        attached: Bool = false
    ) async throws {
        let console = Self(
            runtime: runtime,
            service: service,
            capabilities: capabilities,
            workspace: workspace,
            voiceInput: voiceInput,
            interactiveViews: interactiveViews,
            attached: attached
        )
        if let initialAgent {
            try await console.create(agent: initialAgent, sessionID: initialSessionID)
        } else if selectAgentOnEntry {
            console.showAgentPicker(initialSessionID: initialSessionID)
        }
        try await console.run()
        // The terminal is the shell's again: say how to come back.
        let commands = console.resumeCommands()
        if !commands.isEmpty {
            print(attached ? "The host still holds:" : "Continue with:")
            for command in commands {
                print("  " + command)
            }
        }
    }

    /// One command per conversation something was said in, to open it again.
    public func resumeCommands() -> [String] {
        conversations
            .filter { !$0.control.snapshot.messages.isEmpty }
            .map { conversation in
                (["agentic", "conversation"]
                    + (attached ? ["--attach"] : [])
                    + ["--session", conversation.id, "--agent", conversation.agent.rawValue])
                    .joined(separator: " ")
            }
    }

    private func run() async throws {
        let stream = TerminalStream.standardError
        let terminalSession = try TerminalSession(
            options: TerminalSession.Options(
                useAlternateScreen: true,
                hideCursor: true,
                useRawMode: true,
                useBracketedPaste: true,
                useMouseTracking: true,
                keyboardProtocol: .kitty,
                controlSignalBehavior: .input,
                restoreOnInterrupt: true,
                outputStream: stream
            )
        )
        defer { terminalSession.restore() }

        let reader = TerminalKeyReader()
        let progress = TerminalProgress(stream: stream)
        var progressActive = false
        var status = AgenticProgramStatus(stream: stream)
        var attended = false
        var resume = AgenticProgramResume(stream: stream)
        defer { status.clear() }
        var renderer = TerminalFrameRenderer(stream: stream)
        while true {
            await refreshConversations()
            let currentlyActive = conversations.contains {
                $0.lastWorkState?.isRunning == true
            }
            status.update(
                blocked: blockedStatus(),
                running: currentlyActive,
                settled: progressActive && !currentlyActive,
                attended: attended
            )
            // The conversation on screen, once something was said in it.
            if case .conversation(let id) = view,
               let open = conversations.first(where: { $0.id == id }),
               !open.control.snapshot.messages.isEmpty {
                resume.update(
                    session: open.id,
                    agent: open.agent.rawValue,
                    directory: workspace
                )
            }
            if currentlyActive != progressActive {
                progressActive = currentlyActive
                if currentlyActive {
                    await progress.start(.indeterminate)
                } else {
                    await progress.stop()
                }
            }
            let size = Terminal.size(for: stream)
            var frame = TerminalFrame(rows: size.rows, columns: size.columns)
            render(into: &frame, rows: size.rows, columns: size.columns)
            renderer.render(frame)

            let events = reader.readEvents(
                timeoutMilliseconds: 100,
                maximumCount: 128
            )
            attended = !events.isEmpty
            for event in events {
                do {
                    if try await handle(event) {
                        await progress.stop()
                        // Quit by the owner: nothing to resume.
                        resume.clear()
                        return
                    }
                } catch {
                    let message = "Operation failed: \(error.localizedDescription)"
                    notice = message
                    if case .conversation(let id) = view,
                       let index = conversations.firstIndex(where: { $0.id == id }) {
                        await conversations[index].session.setActivity(message)
                        conversations[index].control.update(
                            await conversations[index].session.presentationSnapshot()
                        )
                    }
                }
            }
        }
    }

    /// What an open conversation waits on its owner for: a question first,
    /// then an approval, a review or a run limit.
    private func blockedStatus() -> AgenticProgramStatus.State? {
        let open = conversations.filter { $0.lifecycle == .active }
        if let input = open.lazy.compactMap(\.control.snapshot.pendingUserInput).first {
            return .question(input.request.prompt)
        }
        if let interruption = open.lazy
            .flatMap(\.control.snapshot.hostConsole.interruptions).first {
            return .permission(interruption.title)
        }
        return nil
    }

    public func render(into frame: inout TerminalFrame, rows: Int, columns: Int) {
        guard rows > 0, columns > 0 else { return }
        let root = TerminalRegion(rows: rows, columns: columns)
        let pending = listNavigator.pendingText.map { $0 + "  " } ?? ""
        switch view {
        case .dashboard:
            dashboardList.update(dashboardTree())
            AgenticWorkSurface.renderTree(
                into: &frame,
                in: root,
                section: "conversations",
                summary: "\(conversations.count) sessions  ·  \(conversations.filter { $0.lastWorkState?.isRunning == true }.count) active",
                list: &dashboardList,
                footer: pending + "j/k move  h/l fold  Enter open  / filter  n new  :review  :q quit",
                commandLine: commandLine,
                notice: notice
            )
        case .agentPicker:
            pickerList.update(AgenticWorkTree.agents(installedAgents))
            AgenticWorkSurface.renderTree(
                into: &frame,
                in: root,
                section: "new conversation",
                summary: "\(installedAgents.count) installed Agents",
                list: &pickerList,
                footer: pending + "j/k move  h/l fold  Enter create  / filter  Esc back  :q quit",
                commandLine: commandLine,
                notice: notice
            )
        case .exitConfirmation:
            // Preserve the gallery behind the modal, with its own focus and command state.
            AgenticWorkSurface.renderGallery(
                into: &frame,
                in: root,
                section: "Conversations",
                subtitle: "Application exit requires confirmation.",
                summary: "\(conversations.count) sessions",
                pads: [],
                selectedIndex: 0,
                footer: "Esc cancel",
                commandLine: TerminalCommandLine()
            )
            AgenticWorkSurface.renderQuit(
                into: &frame,
                in: root,
                activeOperations: conversations.filter { $0.lastWorkState?.isRunning == true }.count,
                unreviewedChanges: unreviewedAtExit,
                confirms: quit.confirms
            )
        case .conversation(let id):
            guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
            AgenticWorkSurface.renderConversationHeader(
                into: &frame,
                in: root,
                agent: conversations[index].agent.rawValue,
                position: index + 1,
                count: conversations.count
            )
            guard rows > 1 else { return }
            conversations[index].control.render(
                into: &frame,
                in: TerminalRegion(top: 1, leading: 0, rows: rows - 1, columns: columns)
            )
        }
    }

    private func key(_ input: SurfaceInput) -> SurfaceInput.Key? {
        switch input {
        case .key(let key): return key
        case .stroke(let stroke): return stroke.key
        case .paste, .pointer: return nil
        }
    }

    /// Terminal navigation never implies application termination.
    /// :q in Work requires confirmation; :q in a conversation uses its
    /// existing composer confirmation and emits .archiveRequested only afterward.
    public func handle(_ input: SurfaceInput) async throws -> Bool {
        let pressed = key(input)

        if case .exitConfirmation = view {
            guard case .intents(let intents) = quitBindings.interpret(input, in: .confirmation, at: 0) else {
                return false
            }
            for intent in intents {
                let answer: Bool?
                switch intent {
                case .answer(.confirmation(let value)):
                    answer = value
                default:
                    switch quit.apply(intent) {
                    case .propose(.confirmation(let value))?:
                        answer = value
                    case .cancel?:
                        answer = false
                    default:
                        answer = nil
                    }
                }
                if answer == true {
                    return true
                }
                if answer == false {
                    cancelExit()
                    return false
                }
            }
            return false
        }

        // A typed filter, then the command line, keep keyboard focus before
        // global navigation.
        if case .dashboard = view, dashboardList.capturesInput, let pressed {
            _ = dashboardList.handle(pressed)
            return false
        }
        if case .agentPicker = view, pickerList.capturesInput, let pressed {
            _ = pickerList.handle(pressed)
            return false
        }
        if case .dashboard = view {
            if await handleWorkCommand(pressed) { listNavigator.reset(); return false }
        } else if case .agentPicker = view {
            if await handleWorkCommand(pressed) { listNavigator.reset(); return false }
        }

        if pressed == .control("W") {
            if await canNavigate() { showDashboard() }
            return false
        }

        switch view {
        case .dashboard:
            dashboardList.update(dashboardTree())
            switch pressed {
            case .some(let key) where listNavigator.handle(key, list: &dashboardList):
                break
            case .char("n"), .char("a"):
                showAgentPicker()
            case .some(let key):
                switch dashboardList.handle(key) {
                case .activated(.newConversation):
                    showAgentPicker()
                case .activated(.conversation(let id)):
                    try select(id)
                default:
                    break
                }
            // Escape on the root surface is deliberately inert, never quit.
            case .none:
                break
            }
        case .agentPicker:
            pickerList.update(AgenticWorkTree.agents(installedAgents))
            guard let pressed else { break }
            if listNavigator.handle(pressed, list: &pickerList) {
                break
            }
            if pressed == .escape, pickerList.query.isEmpty {
                showDashboard()
                break
            }
            if case .activated(.agent(let identifier)) = pickerList.handle(pressed) {
                try await create(
                    agent: .init(rawValue: identifier),
                    sessionID: pendingPickerSessionID
                )
                pendingPickerSessionID = nil
                notice = nil
            }
        case .conversation(let id):
            guard let index = conversations.firstIndex(where: { $0.id == id }) else { break }
            try await handleConversation(input, index: index)
        case .exitConfirmation:
            break
        }
        return false
    }

    /// The same TerminalCommandLine primitive used by the editor family.
    /// Bare q is not a command here and Escape only cancels the command entry.
    private func handleWorkCommand(_ pressed: SurfaceInput.Key?) async -> Bool {
        guard let pressed else { return commandLine.isActive }
        if commandLine.isActive {
            if let result = commandLine.handle(pressed) {
                switch result {
                case .submitted(let raw):
                    let command = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if command == "q" || command == "quit" {
                        _ = await requestExit()
                    } else if command.hasPrefix("s/") {
                        let query = String(command.dropFirst(2))
                            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                        if case .agentPicker = view {
                            pickerList.filter(query)
                        } else {
                            dashboardList.filter(query)
                        }
                    } else if let definition = AgenticConsoleCommands.catalog.definition(for: command) {
                        guard definition.scopes.contains(.dashboard) else {
                            commandLine.setStatus(":\(definition.name) acts in an open conversation.")
                            break
                        }
                        switch definition.chapter {
                        case .review: await runDashboardStagedCommand(":" + command)
                        case .workspace: await runDashboardWorkspaceCommand(command)
                        case .run: await runDashboardControlCommand(command)
                        case .capabilities, .context, .results:
                            commandLine.setStatus(":\(definition.name) acts in an open conversation.")
                        }
                    } else {
                        commandLine.setStatus("Unknown Work command :\(command)")
                    }
                case .cancelled:
                    break
                case .changed:
                    break
                }
            }
            return true
        }
        if pressed == .char(":") {
            commandLine.begin()
            return true
        }
        return false
    }

    private func canNavigate() async -> Bool {
        guard let id = selectedSessionID,
              let item = conversations.first(where: { $0.id == id }) else { return true }
        if (await item.session.snapshot).voiceState == .recording {
            await item.session.setActivity("Stop voice recording before switching conversations.")
            return false
        }
        return true
    }

    /// Attached: the sessions the host holds that this console does not
    /// show yet join the dashboard as closed views, about every two seconds.
    private func adoptHostSessions() async {
        guard attached else { return }
        hostTick += 1
        guard hostTick % 20 == 1,
              let held = try? await service.sessions()
        else { return }
        // What this console has on screen, and what the others have.
        if let host = service as? AgentHost.Remote {
            try? await host.present(
                session: selectedSessionID.map { AgentHost.Session.ID($0) },
                view: "chat"
            )
            if let presences = try? await host.presences() {
                viewCounts = presences.reduce(into: [:]) { counts, presence in
                    if let session = presence.session {
                        counts[session.rawValue, default: 0] += 1
                    }
                }
            }
        }
        for summary in held {
            let id = summary.id.rawValue
            // A retrospective is another session's review, not a conversation.
            guard !conversations.contains(where: { $0.id == id }),
                  !id.contains("-retro-"),
                  let agent = summary.agent,
                  (try? runtime.realizeAgent(identifiedBy: agent)) != nil
            else { continue }
            let shown = view
            if (try? await create(agent: agent, sessionID: id)) != nil,
               let index = conversations.firstIndex(where: { $0.id == id }) {
                conversations[index].lifecycle = .archived
            }
            view = shown
        }
    }

    private func refreshConversations() async {
        await adoptHostSessions()
        for index in conversations.indices {
            let work = conversations[index].work
            let state = await work.snapshot()
            // A settled run changes the presentation once; idle ticks must not
            // re-project every conversation.
            let settled = state.completedGeneration
                > conversations[index].seenCompletedGeneration
            conversations[index].lastWorkState = state
            conversations[index].control.setWorkRunning(state.isRunning)
            let unsent = await conversations[index].session.takeUnsent()
            for submission in unsent {
                conversations[index].control.restoreUnsent(submission)
            }
            if !unsent.isEmpty {
                conversations[index].control.update(
                    await conversations[index].session.presentationSnapshot()
                )
            }
            if conversations[index].lifecycle == .closing && !state.isRunning {
                conversations[index].lifecycle = .archived
            }
            if state.completedGeneration > conversations[index].seenCompletedGeneration {
                conversations[index].seenCompletedGeneration = state.completedGeneration
                conversations[index].control.endPendingTurn()
                conversations[index].control.endUserInputResolution()
                // A settled turn is its unit's publication boundary; the
                // session has already put its staged changes up for review.
                conversations[index].control.update(
                    await conversations[index].session.presentationSnapshot()
                )
                if conversations[index].control.snapshot.hostConsole.interruptions
                    .contains(where: { $0.kind == .publication }) {
                    commandLine.setStatus(
                        "Staged changes not yet on disk · :review to inspect · :publish · :discard"
                    )
                }
                if conversations[index].lifecycle != .active {
                    conversations[index].queuedSubmission = nil
                }
                if conversations[index].lifecycle == .active,
                   let queued = conversations[index].queuedSubmission {
                    conversations[index].queuedSubmission = nil
                    do {
                        try await start(
                            .supersedingSubmission(
                                queued,
                                expectedRunID:
                                    await conversations[index].session.unsettledRunID()
                            ),
                            index: index,
                            pending: queued
                        )
                    } catch {
                        await conversations[index].session.recordFailure(error)
                    }
                }
            }
            let followed = await conversations[index].session.takeFollowedChange()
            if state.isRunning || settled || followed {
                await conversations[index].session.refreshAgents()
                conversations[index].control.update(
                    await conversations[index].session.presentationSnapshot()
                )
            }
            if (await conversations[index].session.snapshot).voiceState == .recording,
               let voiceInput, case .conversation(let selected) = view,
               selected == conversations[index].id {
                await conversations[index].session.setVoiceStatus(
                    await voiceInput.status()
                )
                conversations[index].control.update(
                    await conversations[index].session.presentationSnapshot()
                )
            }
        }
    }

    private func start(
        _ operation: AgenticConversationWork.Operation,
        index: Int,
        pending: AgenticConversationSubmission? = nil,
        userInputID: String? = nil
    ) async throws {
        let item = conversations[index]
        _ = try await item.work.start(operation)
        conversations[index].control.setWorkRunning(true)
        if let pending { conversations[index].control.beginPendingTurn(pending) }
        if let userInputID {
            conversations[index].control.beginUserInputResolution(interactionID: userInputID)
        }
        conversations[index].control.update(await item.session.presentationSnapshot())
    }

    /// What a `:` command left for the terminal: the review menu, or the
    /// composer's mark for work it started.
    private func applyCommandOutcome(
        _ outcome: AgenticConversationWork.CommandOutcome,
        index: Int
    ) async throws {
        let session = conversations[index].session
        switch outcome {
        case .done:
            break
        case .reviewRequested:
            conversations[index].control.update(await session.presentationSnapshot())
            _ = conversations[index].control.openStagedReview()
        case .started(let pending):
            conversations[index].control.setWorkRunning(true)
            if let pending { conversations[index].control.beginPendingTurn(pending) }
        }
        conversations[index].control.update(await session.presentationSnapshot())
    }

    private func handleConversation(
        _ input: SurfaceInput,
        index: Int
    ) async throws {
        let item = conversations[index]
        guard let event = conversations[index].control.handle(input) else { return }
        let conversation = item.session
        let work = item.work
        let running = await work.snapshot().isRunning
        switch event {
        case .archiveRequested:
            try await archive(item.id)

        case .showWorkRequested:
            if await canNavigate() { showDashboard() }

        case .hostCommandRequested(let command):
            try await applyCommandOutcome(
                await work.runCommand(command),
                index: index
            )

        case .steeringRequested(let submission):
            do {
                try await conversation.steer(submission)
            } catch {
                // No run is executing (it settled, or waits on a decision):
                // the message follows the run instead.
                await conversation.notePending(submission, policy: .await)
                try await work.start(.queuedSubmission(submission))
            }
            conversations[index].control.update(await conversation.presentationSnapshot())

        case .pendingMessageCancelRequested(let messageID):
            if let submission = await work.cancel(id: messageID) {
                await conversation.withdrawPending([submission])
                for unsent in await conversation.takeUnsent() {
                    conversations[index].control.restoreUnsent(unsent)
                }
            } else {
                await conversation.setActivity(
                    "This message was already handed to the run; it can no longer be cancelled."
                )
            }
            conversations[index].control.update(await conversation.presentationSnapshot())

        case .queuedSubmissionRequested(let submission):
            // The run may have settled meanwhile: then it is an ordinary submission.
            if try await work.send(submission) == .started {
                conversations[index].control.setWorkRunning(true)
                conversations[index].control.beginPendingTurn(submission)
            }
            conversations[index].control.update(await conversation.presentationSnapshot())

        case .submissionRequested(let submission):
            guard !running else {
                await conversation.returnUnstarted(submission, reason: "a model response is already pending.")
                break
            }
            await conversation.setActivity("invoking model")
            do {
                try await start(.submission(submission), index: index, pending: submission)
            } catch {
                await conversation.returnUnstarted(submission, reason: error.localizedDescription)
            }

        case .supersedingSubmissionRequested(let submission):
            // Host-owned supersession settles whatever occupies the session
            // (actively executing or suspended) before admitting the
            // replacement. The work coordinator simply routes the confirmed
            // replacement through the Host policy; it does not decide whether
            // an active or suspended run needs interruption.
            await conversation.setActivity(
                "Replacing current run · stopping previous work before next message"
            )
            try await start(
                .supersedingSubmission(
                    submission,
                    expectedRunID: await conversation.unsettledRunID()
                ),
                index: index,
                pending: submission
            )

        case .stopRequested:
            await work.stop(reason: "Stopped from the conversation (Ctrl-G).")

        case .programInvocationRequested(let invocation, let submission):
            guard !running else {
                await conversation.setActivity("conversation work already pending")
                break
            }
            await conversation.setActivity("invoking program")
            try await start(.program(invocation, submission), index: index, pending: submission)

        case .userInputReplyRequested(let interactionID, let runID, let reply):
            guard !running else {
                await conversation.setActivity("conversation work already pending")
                break
            }
            await conversation.setActivity("submitting user input")
            try await start(
                .userInput(interactionID: interactionID, runID: runID, reply: reply),
                index: index,
                userInputID: interactionID
            )

        case .modelPreferenceChanged(let identifier):
            if !running { await conversation.preferModel(identifier) }
        case .responseDeliverySelectionChanged(let delivery):
            if !running { await conversation.selectResponseDelivery(delivery) }
        case .invocationOptionsSelectionChanged(let options):
            if !running { await conversation.selectInvocationOptions(options) }
        case .autonomySelectionChanged(let mode):
            if !running { await conversation.selectAutonomy(mode) }
        case .capabilitySelectionChanged(let available, let visible):
            if !running {
                await conversation.selectCapabilities(available: available, visible: visible)
            }
        case .instructionSelectionChanged(let identifiers):
            if !running { await conversation.selectInstructions(identifiers) }
        case .feedbackRequested(let message):
            await conversation.setActivity(message)

        case .copyRequested(let text, let title):
            let copied = Clipboard.system.write(text)
            await conversation.setActivity(copied ? "Copied \(title)." : "Clipboard write failed.")

        case .voiceStartRequested:
            guard let voiceInput else {
                await conversation.setVoiceAvailability(.unconfigured)
                await conversation.setVoiceState(.idle)
                await conversation.setActivity("Voice input unavailable — no transcription provider configured.")
                break
            }
            do {
                try await voiceInput.start()
                await conversation.setVoiceStatus(await voiceInput.status())
                await conversation.setVoiceState(.recording)
                await conversation.setActivity("recording voice input")
            } catch {
                let message = String(describing: error)
                await conversation.setVoiceState(.failed(message))
                await conversation.setActivity("Voice input failed: \(message)")
            }

        case .voiceStopRequested:
            guard let voiceInput else {
                await conversation.setVoiceAvailability(.unconfigured)
                await conversation.setVoiceState(.idle)
                await conversation.setActivity("Voice input unavailable — no transcription provider configured.")
                break
            }
            await conversation.setVoiceStatus(nil)
            await conversation.setVoiceState(.transcribing)
            await conversation.setActivity("transcribing voice input")
            do {
                let transcription = try await voiceInput.stop()
                let target = conversations[index].control.voiceTarget
                _ = conversations[index].control.applyTranscription(transcription)
                await conversation.setVoiceState(.idle)
                await conversation.setActivity(
                    target == .userInput ? "transcription added to answer" : "transcription ready"
                )
            } catch {
                let message = String(describing: error)
                await conversation.setVoiceState(.failed(message))
                await conversation.setActivity("Voice input failed: \(message)")
            }

        case .voiceCancelRequested:
            if let voiceInput { await voiceInput.cancel() }
            await conversation.setVoiceStatus(nil)
            await conversation.setVoiceState(.idle)
            await conversation.setActivity("voice input cancelled")

        case .run(let workflowEvent):
            if case .runControlRequested(
                runID: let runID,
                control: let runControl
            ) = workflowEvent {
                let mode: Run.Interruption.Mode?
                switch runControl {
                case .stop_after_iteration: mode = .graceful
                case .stop_urgent: mode = .urgent
                case .execute_run, .execute_step_and_wait, .pause: mode = nil
                }
                if let mode {
                    do {
                        try await work.interrupt(
                            runID: runID,
                            mode: mode,
                            reason: "Requested from the conversation Run Actions panel."
                        )
                    } catch {
                        await conversation.setActivity("Stop failed: \(error.localizedDescription)")
                    }
                    break
                }
            }
            if case .actionRequested(
                interruptionID: let interruptionID,
                runID: let runID,
                stepID: let stepID,
                action: let action
            ) = workflowEvent {
                guard !running else {
                    await conversation.setActivity("model response already pending")
                    break
                }
                await conversation.setActivity("applying \(action.title.lowercased())")
                try await start(
                    .action(
                        interruptionID: interruptionID,
                        runID: runID,
                        stepID: stepID,
                        action: action
                    ),
                    index: index
                )
                break
            }
            await serviceWorkflow(workflowEvent, conversation: conversation)

        case .contentPinned, .attachmentOpened, .attachmentClosed,
             .runOpened, .runClosed:
            break
        }
        conversations[index].control.update(await conversation.presentationSnapshot())
    }

    private func serviceWorkflow(
        _ event: AgenticHostConsole.Workflow.Event,
        conversation: AgenticConversationSession
    ) async {
        let copied: Bool
        let success: String
        let failure: String
        switch event {
        case .copyRequested(text: let text, title: let title):
            copied = Clipboard.system.write(text)
            success = "Copied \(title.lowercased())."
            failure = "Clipboard write failed."
        case .runInputCopyRequested(runID: let runID):
            guard let text = await conversation.input(for: runID) else {
                await conversation.setActivity("Run input is not available.")
                return
            }
            copied = Clipboard.system.write(text)
            success = "Copied run input."
            failure = "Could not copy run input."
        case .runOutputCopyRequested(runID: let runID):
            guard let text = await conversation.output(for: runID) else {
                await conversation.setActivity("Run output is not available.")
                return
            }
            copied = Clipboard.system.write(text)
            success = "Copied run output."
            failure = "Could not copy run output."
        case .feedbackRequested(message: let message):
            await conversation.setActivity(message)
            return
        default:
            return
        }
        await conversation.setActivity(copied ? success : failure)
    }
}

/// `:review`, `:publish` and `:discard` on the dashboard act on a
/// conversation's staged changes; in a conversation they run in its work.
extension AgenticWorkConsole {
    /// On the dashboard: `:review` opens the conversation that has staged
    /// changes; `:publish` and `:discard` act when exactly one has them.
    func runDashboardStagedCommand(
        _ command: String
    ) async {
        var staged: [Int] = []
        for index in conversations.indices where conversations[index].lifecycle != .closing {
            if await conversations[index].session.stagedReview() != nil {
                staged.append(index)
            }
        }
        guard let first = staged.first else {
            commandLine.setStatus("No staged changes to review.")
            return
        }
        guard command == ":review" || staged.count == 1 else {
            commandLine.setStatus(
                "\(staged.count) conversations have staged changes; :review opens one, then :publish or :discard there."
            )
            return
        }
        do {
            try select(conversations[first].id)
            if command == ":review" {
                conversations[first].control.update(
                    await conversations[first].session.presentationSnapshot()
                )
                _ = conversations[first].control.openStagedReview()
            } else {
                try await applyCommandOutcome(
                    await conversations[first].work.runCommand(String(command.dropFirst())),
                    index: first
                )
            }
        } catch {
            commandLine.setStatus("Staged changes unavailable: \(error.localizedDescription)")
        }
    }
}

/// `:path` and `:cd` change one conversation's workspace: the open one, or
/// on the dashboard the conversation under the cursor.
extension AgenticWorkConsole {
    func runDashboardWorkspaceCommand(
        _ command: String
    ) async {
        guard case .conversation(let id)? = dashboardList.cursor,
              let index = conversations.firstIndex(where: { $0.id == id }) else {
            commandLine.setStatus("Select a conversation; :path and :cd change its workspace.")
            return
        }
        let session = conversations[index].session
        await session.runWorkspaceCommand(command)
        conversations[index].control.update(await session.presentationSnapshot())
        commandLine.setStatus(await session.presentationSnapshot().activity)
    }
}

/// `:interrupt` and `:queue` act on one conversation: the open one, or on
/// the dashboard the conversation under the cursor.
extension AgenticWorkConsole {
    func runDashboardControlCommand(
        _ command: String
    ) async {
        guard case .conversation(let id)? = dashboardList.cursor,
              let index = conversations.firstIndex(where: { $0.id == id }) else {
            commandLine.setStatus("Select a conversation; :interrupt and :queue act on it.")
            return
        }
        let item = conversations[index]
        do {
            _ = try await item.work.runCommand(command)
        } catch {
            await item.session.setActivity("Command failed: \(error.localizedDescription)")
        }
        conversations[index].control.update(await item.session.presentationSnapshot())
        commandLine.setStatus(await item.session.presentationSnapshot().activity)
    }
}

extension AgenticWorkConsole {
    /// Conversations by Agent, each a row with its state, latest activity
    /// and model.
    func dashboardTree() -> Tree<TerminalTreeListItem<AgenticWorkEntry>> {
        AgenticWorkTree.conversations(
            conversations.enumerated().map { number, item in
                let snapshot = item.control.snapshot
                let isRunning = item.lastWorkState?.isRunning == true
                let model = snapshot.models.first(where: {
                    $0.id == snapshot.preferredModelProfileID
                })?.title ?? snapshot.preferredModelProfileID.rawValue
                let latest = (snapshot.messages.last?.body ?? "ready for a message")
                    .split(whereSeparator: \.isNewline).joined(separator: " ")
                let mark: String
                let headline: String
                let tone: TerminalStyle
                switch item.lifecycle {
                case .active:
                    mark = isRunning ? "●" : "○"
                    headline = isRunning ? (snapshot.activity ?? "working") : latest
                    tone = isRunning ? TerminalStyle(.green) : .none
                case .closing:
                    mark = "◐"
                    headline = "closing · interrupting current operation"
                    tone = TerminalStyle(.yellow)
                case .archived:
                    mark = "◇"
                    headline = item.unreviewedChanges > 0
                        ? "archived · \(item.unreviewedChanges) written \(item.unreviewedChanges == 1 ? "change" : "changes") unreviewed · Enter reopens"
                        : attached
                            ? "held by the host · " + latest + " · Enter opens"
                            : "archived · Enter reopens"
                    tone = .dim
                }
                return .init(
                    id: item.id,
                    agent: item.agent.rawValue,
                    number: number + 1,
                    mark: mark,
                    headline: headline,
                    detail: "\(snapshot.messages.count) msgs · \(model)"
                        + (viewCounts[item.id].map {
                            " · \($0) \($0 == 1 ? "view" : "views")"
                        } ?? ""),
                    tone: tone
                )
            }
        )
    }
}

extension AgenticWorkConsole.Failure: LocalizedError {
    package var errorDescription: String? {
        switch self {
        case .noHost(let workspace, let reason):
            "No host is serving \(workspace) (\(reason)) Start one there with `agentic host serve`."
        case .duplicateSession, .unknownSession, .noInstalledAgents, .closingSession:
            nil
        }
    }
}
