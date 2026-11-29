import Agentic
import AgenticConfiguration
@_spi(Testing) import AgenticConversation
@_spi(Testing) import AgenticHost
@_spi(Testing) import AgenticCommandLine
import AgenticPresentation
@_spi(Testing) import AgenticTUI
import AgenticIO
import AgenticModels
import AgenticRuntime
import Workspace
import Writers
import Foundation
import Primitives
import AgenticInterfaces
import Terminal
import TestFlows

private struct AgentHostLocalProfileProvider:
    AgentModelProfileProvider
{
    let gatewayIdentifier: AgentModelGatewayIdentifier

    func profiles() throws -> [AgentModelProfile] {
        [
            .init(
                identifier: "agent-host-local-scripted",
                gatewayIdentifier: gatewayIdentifier,
                model: "scripted",
                title: "Agent Host Local Scripted",
                capabilities: [
                    .text,
                ],
                cost: .free,
                latency: .low,
                privacy: .local_private
            ),
        ]
    }
}

struct AgentHostLocalModelProvider:
    AgentModelProvider
{
    let modelGateway: GatewayFlowScriptedModelGateway

    let descriptor = AgentModelProviderDescriptor(
        source: "agent-host-local-scripted",
        displayName: "Agent Host Local Scripted"
    )

    var gateways: [AgentModelGatewayFactory] {
        [
            .init(
                identifier: modelGateway.identifier
            ) {
                modelGateway
            },
        ]
    }

    var profileProviders: [any AgentModelProfileProvider] {
        [
            AgentHostLocalProfileProvider(
                gatewayIdentifier: modelGateway.identifier
            ),
        ]
    }
}

private struct AgentHostLocalSelectionProfileProvider:
    AgentModelProfileProvider
{
    func profiles() throws -> [AgentModelProfile] {
        [
            .init(
                identifier: "agent-host-local-preferred",
                gatewayIdentifier: "agent-host-local-selection",
                model: "preferred",
                title: "Agent Host Local Preferred",
                capabilities: [
                    .text,
                ],
                cost: .free,
                latency: .low,
                privacy: .local_private
            ),
            .init(
                identifier: "agent-host-local-eligible",
                gatewayIdentifier: "agent-host-local-selection",
                model: "eligible",
                title: "Agent Host Local Eligible",
                purposes: [.executor, .planner],
                capabilities: [
                    .text,
                ],
                cost: .free,
                latency: .low,
                privacy: .local_private
            ),
        ]
    }
}

private struct AgentHostLocalSelectionModelProvider:
    AgentModelProvider
{
    var gate: AgentHostLocalResponseGate? = nil

    let descriptor = AgentModelProviderDescriptor(
        source: "agent-host-local-selection",
        displayName: "Agent Host Local Selection"
    )

    var gateways: [AgentModelGatewayFactory] {
        [
            .init(
                identifier: "agent-host-local-selection"
            ) {
                AgentHostLocalSelectionModelGateway(gate: gate)
            },
        ]
    }

    var profileProviders: [any AgentModelProfileProvider] {
        [
            AgentHostLocalSelectionProfileProvider(),
        ]
    }
}

private struct AgentHostLocalSelectionModelGateway:
    AgentModelGateway
{
    var gate: AgentHostLocalResponseGate? = nil

    let identifier: AgentModelGatewayIdentifier = "agent-host-local-selection"

    var response: AgentModelResponseProviding {
        AgentHostLocalSelectionResponseProvider(gate: gate)
    }
}

private struct AgentHostLocalSelectionResponseProvider:
    AgentModelResponseProviding
{
    var gate: AgentHostLocalResponseGate? = nil

    func buffered(
        request: AgentRequest,
        route: AgentModelRoute,
        context _: AgentModelInvocationContext
    ) async throws -> AgentResponse {
        if let gate { await gate.park() }

        return AgentResponse(
            message: .init(
                role: .assistant,
                text: "semantic selection ok"
            ),
            stopReason: .end_turn,
            metadata: [
                "routed_profile_id": route.profile.identifier.rawValue,
                "routed_model": route.profile.model,
                "preferred_profile_id":
                    request.metadata["preferred_model_profile_id"]
                    ?? "<nil>",
                "visible_tool_count": String(request.tools.count),
                "system_message":
                    request.messages.first(where: {
                        $0.role == .system
                    })?.content.text
                    ?? "<nil>",
            ]
        )
    }

    func stream(
        request _: AgentRequest,
        route _: AgentModelRoute,
        context _: AgentModelInvocationContext
    ) -> AsyncThrowingStream<AgentStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }
}

private actor AgentHostLocalResponseGate {
    private var count = 0
    private var released = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var firstArrivalWaiters: [CheckedContinuation<Void, Never>] = []

    func park() async {
        count += 1
        if count == 1 {
            for waiter in firstArrivalWaiters { waiter.resume() }
            firstArrivalWaiters.removeAll()
        }
        guard !released else { return }
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                waiting.append(continuation)
            }
        }
    }

    func arrivals() -> Int { count }

    func awaitFirstArrival() async {
        guard count == 0 else { return }
        await withCheckedContinuation { firstArrivalWaiters.append($0) }
    }

    func releaseAll() {
        released = true
        let pending = waiting
        waiting = []
        for continuation in pending {
            continuation.resume()
        }
    }
}

private actor AgentHostLocalApprovalProbe {
    private var invocationCount = 0

    func recordInvocation() {
        invocationCount += 1
    }

    func count() -> Int {
        invocationCount
    }
}

private struct AgentHostLocalApprovalTool: Tool {
    typealias Input = GatewayFlowEchoToolInput
    typealias Output = GatewayFlowEchoToolOutput

    static let definition = ToolDefinition(
        identifier: .init(rawValue: "agent_host_local_approval_tool"),
        purpose: "Bounded mutation fixture for AgentHost.Local typed resume.",
        risk: .boundedmutate
    )

    static var identifier: ToolIdentifier {
        definition.identifier
    }

    let probe: AgentHostLocalApprovalProbe

    func preflight(
        _ input: Input,
        in _: CapabilityContext
    ) async throws -> ToolPreflight {
        _ = input

        return ToolPreflight(
            tool: Self.definition.identifier,
            risk: Self.definition.risk,
            summary: Self.definition.purpose
        )
    }

    func call(
        _ input: Input,
        in _: CapabilityContext
    ) async throws -> Output {
        await probe.recordInvocation()

        return .init(
            text: input.text
        )
    }
}

private actor AgentHostLocalWorkspaceAccessProbe {
    private var rootIDsByInvocation: [[String]] = []
    private var participantIDsByInvocation: [UUID?] = []
    private var publicationGrants: [Bool] = []

    func record(
        rootIDs: [String],
        participantID: UUID?,
        publishesOnSubmit: Bool = false
    ) {
        rootIDsByInvocation.append(rootIDs)
        participantIDsByInvocation.append(participantID)
        publicationGrants.append(publishesOnSubmit)
    }

    func grantSnapshot() -> [Bool] {
        publicationGrants
    }

    func snapshot() -> [[String]] {
        rootIDsByInvocation
    }

    func participantSnapshot() -> [UUID?] {
        participantIDsByInvocation
    }
}

private struct AgentHostLocalWorkspaceProbeTool: Tool {
    typealias Input = GatewayFlowEchoToolInput
    typealias Output = GatewayFlowEchoToolOutput

    static let definition = ToolDefinition(
        identifier: .init(rawValue: "agent_host_local_workspace_probe"),
        purpose: "Observe the effective workspace roots for one Host turn.",
        risk: .observe
    )

    static var identifier: ToolIdentifier {
        definition.identifier
    }

    let probe: AgentHostLocalWorkspaceAccessProbe

    func preflight(
        _ input: Input,
        in _: CapabilityContext
    ) async throws -> ToolPreflight {
        _ = input

        return ToolPreflight(
            tool: Self.definition.identifier,
            risk: Self.definition.risk,
            summary: Self.definition.purpose
        )
    }

    func call(
        _ input: Input,
        in context: CapabilityContext
    ) async throws -> Output {
        let rootIDs = context.workspace?
            .roots
            .map(\.id.rawValue)
            .sorted()
            ?? []

        let participantID: UUID?
        let publishesOnSubmit: Bool
        if let workspace = context.workspace,
           case .coordinated(let capability) = workspace.execution.mutations {
            participantID = capability.id
            publishesOnSubmit = capability.publishesOnSubmit
        } else {
            participantID = nil
            publishesOnSubmit = false
        }
        await probe.record(
            rootIDs: rootIDs,
            participantID: participantID,
            publishesOnSubmit: publishesOnSubmit
        )

        return .init(
            text: input.text
        )
    }
}

private enum AgentHostLocalWorkspaceAccessFixtureError:
    Error
{
    case missingSuspension
    case invalidFirstTurn
    case missingWorkspaceProbe
    case turnGrantLeaked(String)
    case sessionGrantMissing(String)
}

enum AgentHostLocalFlowTesting {
    static func runCoordinatedSessionOwnership() async throws -> [TestDiagnostic] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("host-mutation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try AgenticRuntimeWorkspace.resolve(root.path)
        let probe = AgentHostLocalWorkspaceAccessProbe()
        let callA = FunctionCall(
            id: "host-coordinated-probe-A",
            name: AgentHostLocalWorkspaceProbeTool.identifier.rawValue,
            input: .object(["arguments": try JSONValue.encoding(GatewayFlowEchoToolInput(text: "A"))])
        )
        let callB = FunctionCall(
            id: "host-coordinated-probe-B",
            name: AgentHostLocalWorkspaceProbeTool.identifier.rawValue,
            input: .object(["arguments": try JSONValue.encoding(GatewayFlowEchoToolInput(text: "B"))])
        )
        let gateway = GatewayFlowScriptedModelGateway(bufferedResponses: [
            .init(message: .init(role: .assistant, content: .init(blocks: [.call(callA)])), stopReason: .tool_use),
            .init(message: .init(role: .assistant, text: "A done"), stopReason: .end_turn),
            .init(message: .init(role: .assistant, content: .init(blocks: [.call(callB)])), stopReason: .tool_use),
            .init(message: .init(role: .assistant, text: "B done"), stopReason: .end_turn),
        ])
        let application = Agentic.application("host-mutation-coordinator-fixture") {
            tools {
                AgentHostLocalWorkspaceProbeTool(probe: probe)
            }
            modelProvider(AgentHostLocalModelProvider(modelGateway: gateway))
        }
        let runtime = try await AgenticRuntime(application: application)
        let coordinator = StandardMutationCoordinator()
        let host = AgentHost.Local(
            runtime: runtime,
            workspace: workspace,
            io: .blocking,
            mutations: .coordinated(coordinator)
        )
        let sessionA: AgentHost.Session.ID = "coordinated-A"
        let sessionB: AgentHost.Session.ID = "coordinated-B"
        _ = try await host.start(.init(id: sessionA))
        _ = try await host.start(.init(id: sessionB))
        let resultA = try await host.submit(.init(session: sessionA, prompt: "Probe A."))
        let resultB = try await host.submit(.init(session: sessionB, prompt: "Probe B."))
        let observed = (await probe.participantSnapshot()).compactMap { $0 }
        let grants = await probe.grantSnapshot()
        let pending = await host.pendingCoordinatedMutationIDs()
        let emptyPublication = try await host.publishCoordinatedMutations()
        let review = try await host.reviewCoordinatedMutations()
        guard resultA.isCompleted, resultB.isCompleted,
              observed.count == 2, observed[0] != observed[1],
              // Root agents publish their own approved plans on admission.
              grants == [true, true],
              review == nil,
              pending.isEmpty, emptyPublication == nil
        else {
            throw AgentHostLocalFlowError.invalidServiceLifecycle
        }
        return [.field("distinct_participants", "\(observed.count)")]
    }

    static func runImmediateMutationPolicy() async throws -> [TestDiagnostic] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("host-immediate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try AgenticRuntimeWorkspace.resolve(root.path)
        let probe = AgentHostLocalWorkspaceAccessProbe()
        let call = FunctionCall(
            id: "host-immediate-probe",
            name: AgentHostLocalWorkspaceProbeTool.identifier.rawValue,
            input: .object(["arguments": try JSONValue.encoding(GatewayFlowEchoToolInput(text: "immediate"))])
        )
        let gateway = GatewayFlowScriptedModelGateway(bufferedResponses: [
            .init(message: .init(role: .assistant, content: .init(blocks: [.call(call)])), stopReason: .tool_use),
            .init(message: .init(role: .assistant, text: "done"), stopReason: .end_turn),
        ])
        let application = Agentic.application("host-immediate-mutation-policy-fixture") {
            tools { AgentHostLocalWorkspaceProbeTool(probe: probe) }
            modelProvider(AgentHostLocalModelProvider(modelGateway: gateway))
        }
        let runtime = try await AgenticRuntime(application: application)
        let host = AgentHost.Local(
            runtime: runtime,
            workspace: workspace,
            io: .blocking,
            mutations: .immediate
        )
        let session: AgentHost.Session.ID = "immediate-policy"
        _ = try await host.start(.init(id: session))
        let result = try await host.submit(.init(session: session, prompt: "Probe immediate."))
        let observed = await probe.participantSnapshot()
        guard result.isCompleted, observed.count == 1, observed[0] == nil else {
            throw AgentHostLocalFlowError.invalidServiceLifecycle
        }
        guard await host.pendingCoordinatedMutationIDs().isEmpty else {
            throw AgentHostLocalFlowError.invalidServiceLifecycle
        }
        do {
            _ = try await host.publishCoordinatedMutations()
            throw AgentHostLocalFlowError.invalidServiceLifecycle
        } catch AgentHost.Local.Failure.mutationCoordinatorUnavailable {
            // Immediate mode has no coordinator or publication capability.
        }
        return [.field("immediate_policy", "without_participant")]
    }

    static func runService() async throws -> [TestDiagnostic] {
        let adapter = GatewayFlowScriptedModelGateway(
            bufferedResponses: [
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        text: "local service ok"
                    ),
                    stopReason: .end_turn
                ),
            ]
        )
        let application = Agentic.application(
            "agent-host-local-service-fixture"
        ) {
            modelProvider(
                AgentHostLocalModelProvider(
                    modelGateway: adapter
                )
            )
        }
        let runtime = try await AgenticRuntime(
            application: application
        )
        let host = AgentHost.Local(
            runtime: runtime
        )
        let sessionID: AgentHost.Session.ID = "agent-host-local-service"
        let started = try await host.start(
            .init(
                id: sessionID,
                title: "Local service",
                metadata: [
                    "fixture": "service",
                ]
            )
        )
        let eventStream = host.observe(
            sessionID
        )
        let firstEvent = Task<Run.Event.State?, Error> {
            for try await event in eventStream {
                return event
            }

            return nil
        }
        let stateStream = host.observeState(
            sessionID
        )
        let firstState = Task<AgentRunStateSnapshot?, Error> {
            for try await state in stateStream {
                return state
            }

            return nil
        }
        let result = try await host.submit(
            .init(
                session: sessionID,
                prompt: "Return the scripted local response.",
                execution: .init(
                    modelSelection: .init(
                        purpose: .executor,
                        preferences: .init(
                            preferredProfileIdentifier: "agent-host-local-scripted"
                        )
                    ),
                    system: "Local service system.",
                    configuration: .init(
                        runLimits: .init(iterations: 4),
                        autonomyMode: .auto_observe
                    )
                ),
                metadata: [
                    "turn": "1",
                ]
            )
        )
        let observedEvent = try await firstEvent.value
        let observedState = try await firstState.value
        let requests = await adapter.recordedRequests()
        let sessions = try await host.sessions()
        let capabilities = try await host.capabilities()
        let transcript = try await host.transcript(
            sessionID
        )

        guard started.id == sessionID,
              started.title == "Local service",
              sessions.count == 1,
              sessions.first?.interaction == nil,
              capabilities.models.map(\.id.rawValue) == [
                "agent-host-local-scripted",
              ],
              capabilities.installedCapabilities.tools.isEmpty,
              result.isCompleted,
              result.response?.message.content.text == "local service ok",
              observedEvent != nil,
              observedState?.sessionID == result.sessionID,
              requests.count == 1,
              requests.first?.metadata["preferred_model_profile_id"] == "agent-host-local-scripted",
              requests.first?.messages.first?.role == .system,
              requests.first?.messages.first?.content.text == "Local service system.",
              transcript.session == sessionID,
              transcript.messages.first?.role == .user,
              transcript.messages.first?.content.text == "Return the scripted local response.",
              transcript.messages.last?.role == .assistant,
              transcript.messages.last?.content.text == "local service ok"
        else {
            throw AgentHostLocalFlowError.invalidServiceLifecycle
        }

        return [
            .field(
                "session",
                sessionID.rawValue
            ),
            .field(
                "models",
                String(capabilities.models.count)
            ),
            .field(
                "runtime_states",
                observedState == nil ? "0" : "1"
            ),
            .field(
                "transcript_messages",
                String(transcript.messages.count)
            ),
        ]
    }

    static func runPrimaryAgentDefaults() async throws -> [TestDiagnostic] {
        let primaryAgent = HostLocalPrimaryAgent.definition
        let application = Agentic.application(
            "agent-host-local-primary-agent-fixture"
        ) {
            tools {
                GatewayFlowEchoTool()
            }
            install(
                HostLocalPrimaryAgent.self
            )
            AgenticApplicationComponent.launches(
                [
                    .init(
                        identifier: .init(
                            rawValue: "primary_agent"
                        ),
                        title: "Primary Agent",
                        launch: .agent(
                            primaryAgent.identifier
                        )
                    ),
                ]
            )
            modelProvider(
                AgentHostLocalSelectionModelProvider()
            )
        }
        let runtime = try await AgenticRuntime(
            application: application
        )
        let host = AgentHost.Local(
            runtime: runtime
        )
        let capabilities = try await host.capabilities()
        let sessionID: AgentHost.Session.ID =
            "agent-host-local-primary-agent"

        _ = try await host.start(
            .init(
                id: sessionID
            )
        )

        let result = try await host.submit(
            .init(
                session: sessionID,
                prompt: "Use the primary Agent defaults.",
                execution: .init(
                    configuration: .init(
                        runLimits: .init(iterations: 1),
                        autonomyMode: .auto_observe,
                        responseDelivery: .buffered
                    )
                )
            )
        )

        guard capabilities
                .defaultExecution
                .modelSelection?
                .preferences
                .preferredProfileIdentifier?
                .rawValue
                == "agent-host-local-preferred",
              capabilities
                .defaultExecution
                .availableCapabilities?
                .tools
                == [
                    GatewayFlowEchoTool.identifier,
                ],
              capabilities
                .defaultExecution
                .visibleCapabilities?
                .tools
                .isEmpty
                == true,
              result.isCompleted,
              result.response?.metadata["routed_profile_id"]
                == "agent-host-local-preferred",
              result.response?.metadata["routed_model"]
                == "preferred",
              result.response?.metadata["system_message"]
                == "Primary Agent system."
        else {
            throw AgentHostLocalFlowError
                .invalidPrimaryAgentDefaults
        }

        return [
            .field(
                "preferred_profile",
                result.response?.metadata["routed_profile_id"]
                    ?? "<nil>"
            ),
            .field(
                "available_tools",
                String(
                    capabilities
                        .defaultExecution
                        .availableCapabilities?
                        .tools
                        .count
                    ?? 0
                )
            ),
            .field(
                "visible_tools",
                String(
                    capabilities
                        .defaultExecution
                        .visibleCapabilities?
                        .tools
                        .count
                    ?? 0
                )
            ),
        ]
    }

    static func runSelectedAgentSessions() async throws -> [TestDiagnostic] {
        let application = Agentic.application("host-selected-agents-fixture") {
            tools {
                GatewayFlowEchoTool()
            }
            install(HostLocalPrimaryAgent.self)
            install(HostLocalSecondaryAgent.self)
            modelProvider(AgentHostLocalSelectionModelProvider())
        }
        let runtime = try await AgenticRuntime(application: application)
        let host = AgentHost.Local(runtime: runtime)
        let sessionA: AgentHost.Session.ID = "selected-agent-A"
        let sessionB: AgentHost.Session.ID = "selected-agent-B"
        let agentA = HostLocalPrimaryAgent.definition.identifier
        let agentB = HostLocalSecondaryAgent.definition.identifier
        let routeA = try await host.resolveModel(for: agentA)
        let routeB = try await host.resolveModel(for: agentB)

        let startedA = try await host.start(.init(id: sessionA, agent: agentA))
        let startedB = try await host.start(.init(id: sessionB, agent: agentB))

        let echo = AgentCapabilitySet(
            tools: [GatewayFlowEchoTool.identifier]
        )
        let executionA = AgentHost.Session.Execution(
            visibleCapabilities: echo,
            configuration: .init(
                runLimits: .init(iterations: 1),
                autonomyMode: .auto_observe,
                responseDelivery: .buffered
            )
        )
        let executionB = AgentHost.Session.Execution(
            availableCapabilities: echo,
            visibleCapabilities: echo,
            configuration: .init(
                runLimits: .init(iterations: 1),
                autonomyMode: .auto_observe,
                responseDelivery: .buffered
            )
        )
        async let pendingA = host.submit(.init(
            session: sessionA,
            prompt: "Only A.",
            execution: executionA
        ))
        async let pendingB = host.submit(.init(
            session: sessionB,
            prompt: "Only B.",
            execution: executionB
        ))
        let (resultA, resultB) = try await (pendingA, pendingB)

        // An explicitly granted installed Tool is usable even when the
        // secondary Agent's authored availability was initially empty.
        let unavailableResult = try await host.submit(.init(
            session: sessionB,
            prompt: "Visible but unavailable must remain denied.",
            execution: .init(
                availableCapabilities: AgentCapabilitySet.none,
                visibleCapabilities: echo,
                configuration: .init(
                    runLimits: .init(iterations: 1),
                    autonomyMode: .auto_observe,
                    responseDelivery: .buffered
                )
            )
        ))

        let missingCapability = AgentCapabilitySet(
            tools: [ToolIdentifier(rawValue: "not_installed_capability_fixture")]
        )
        let uninstalledResult = try await host.submit(.init(
            session: sessionB,
            prompt: "An uninstalled capability must never be exposed.",
            execution: .init(
                availableCapabilities: missingCapability,
                visibleCapabilities: missingCapability,
                configuration: .init(
                    runLimits: .init(iterations: 1),
                    autonomyMode: .auto_observe,
                    responseDelivery: .buffered
                )
            )
        ))

        let transcriptA = try await host.transcript(sessionA)
        let transcriptB = try await host.transcript(sessionB)

        var rejectedUninstalled = false
        do {
            _ = try await host.start(.init(
                id: "selected-agent-invalid",
                agent: "agent_host_local_not_installed"
            ))
        } catch {
            rejectedUninstalled = true
        }
        let sessions = try await host.sessions()

        guard routeA.route.profile.identifier == "agent-host-local-preferred",
              routeB.route.profile.identifier == "agent-host-local-eligible",
              startedA.agent == agentA,
              startedB.agent == agentB,
              sessions.count == 2,
              sessions.first(where: { $0.id == sessionA })?.agent == agentA,
              sessions.first(where: { $0.id == sessionB })?.agent == agentB,
              rejectedUninstalled,
              resultA.isCompleted, resultB.isCompleted,
              resultA.response?.metadata["system_message"] == "Primary Agent system.",
              resultB.response?.metadata["system_message"] == "Secondary Agent system.",
              resultA.response?.metadata["routed_profile_id"] == "agent-host-local-preferred",
              resultB.response?.metadata["routed_profile_id"] == "agent-host-local-eligible",
              resultA.response?.metadata["visible_tool_count"] == "1",
              resultB.response?.metadata["visible_tool_count"] == "1",
              // Later turns of session B keep its definitions, so the cache
              // holds; the withdrawn echo stays declared and calls to it
              // are refused. Nothing uninstalled is ever declared.
              unavailableResult.response?.metadata["visible_tool_count"] == "1",
              uninstalledResult.response?.metadata["visible_tool_count"] == "1",
              transcriptA.messages.first?.content.text == "Only A.",
              transcriptB.messages.first?.content.text == "Only B.",
              !transcriptA.messages.contains(where: { $0.content.text == "Only B." }),
              !transcriptB.messages.contains(where: { $0.content.text == "Only A." })
        else {
            throw AgentHostLocalFlowError.invalidSelectedAgentSessions
        }

        // Exercise the actual conversation selection path, not only direct
        // Host submissions. The selected Agent starts with no availability.
        let conversation = try await AgenticConversationSession(
            workspace: FileManager.default.temporaryDirectory.path,
            service: host,
            capabilities: try await host.capabilities(),
            sessionID: "selected-agent-user-capabilities",
            primaryAgent: try runtime.realizeAgent(identifiedBy: agentB),
            textRendering: TerminalConversationTextRendering()
        )
        await conversation.selectCapabilities(available: echo, visible: echo)
        let selected = await conversation.presentationSnapshot()
        guard selected.availableCapabilities == echo,
              selected.visibleCapabilities == echo else {
            throw AgentHostLocalFlowError.invalidSelectedAgentSessions
        }
        let conversationResult = try await conversation.submit(.init(
            body: "Use the user-selected installed capability.",
            contents: [],
            preferredModelProfileID: selected.preferredModelProfileID,
            instructionIDs: [],
            availableCapabilities: selected.availableCapabilities,
            visibleCapabilities: selected.visibleCapabilities,
            responseDelivery: .buffered
        ))
        guard conversationResult.response?.metadata["visible_tool_count"] == "1" else {
            throw AgentHostLocalFlowError.invalidSelectedAgentSessions
        }

        return [
            .field("installed_agents_selected", "2"),
            .field("uninstalled_agent_rejected", String(rejectedUninstalled)),
            .field("primary_visible_tools", resultA.response?.metadata["visible_tool_count"] ?? "unknown"),
            .field("secondary_visible_tools", resultB.response?.metadata["visible_tool_count"] ?? "unknown"),
        ]
    }

    static func runConversationWorkOwnership() async throws -> [TestDiagnostic] {
        let gate = AgentHostLocalResponseGate()
        let application = Agentic.application("host-conversation-work-fixture") {
            tools { GatewayFlowEchoTool() }
            install(HostLocalPrimaryAgent.self)
            install(HostLocalSecondaryAgent.self)
            modelProvider(AgentHostLocalSelectionModelProvider(gate: gate))
        }
        let runtime = try await AgenticRuntime(application: application)
        let service: any AgentHost.Service = AgentHost.Local(runtime: runtime)
        let capabilities = try await service.capabilities()
        let workspace = FileManager.default.temporaryDirectory.path

        let conversationA = try await AgenticConversationSession(
            workspace: workspace,
            service: service,
            capabilities: capabilities,
            sessionID: "work-ownership-A",
            primaryAgent: try runtime.realizeAgent(
                identifiedBy: HostLocalPrimaryAgent.definition.identifier
            ),
            textRendering: TerminalConversationTextRendering()
        )
        let conversationB = try await AgenticConversationSession(
            workspace: workspace,
            service: service,
            capabilities: capabilities,
            sessionID: "work-ownership-B",
            primaryAgent: try runtime.realizeAgent(
                identifiedBy: HostLocalSecondaryAgent.definition.identifier
            ),
            textRendering: TerminalConversationTextRendering()
        )
        let workA = AgenticConversationWork(conversation: conversationA)
        let workB = AgenticConversationWork(conversation: conversationB)
        let settingsA = await conversationA.presentationSnapshot()
        let settingsB = await conversationB.presentationSnapshot()
        let submissionA = AgenticConversationSubmission(
            body: "Work A.",
            contents: [],
            preferredModelProfileID: settingsA.preferredModelProfileID,
            instructionIDs: [],
            availableCapabilities: settingsA.availableCapabilities,
            visibleCapabilities: settingsA.visibleCapabilities,
            responseDelivery: .buffered
        )
        let submissionB = AgenticConversationSubmission(
            body: "Work B.",
            contents: [],
            preferredModelProfileID: settingsB.preferredModelProfileID,
            instructionIDs: [],
            availableCapabilities: settingsB.availableCapabilities,
            visibleCapabilities: settingsB.visibleCapabilities,
            responseDelivery: .buffered
        )

        _ = try await workA.start(.submission(submissionA))
        _ = try await workB.start(.submission(submissionB))

        var rejectedOverlappingSubmission = false
        do {
            _ = try await workA.start(.submission(submissionA))
        } catch AgenticConversationWork.Failure.busy {
            rejectedOverlappingSubmission = true
        }

        // The model fixtures are parked until both independent submissions
        // reach the provider. Switching which controller is observed cannot
        // cancel either task: their ownership is not tied to terminal focus.
        for _ in 0..<200 {
            if await gate.arrivals() == 2 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let arrivals = await gate.arrivals()
        let activeA = await workA.snapshot()
        let activeB = await workB.snapshot()
        await gate.releaseAll()
        await workA.waitUntilIdle()
        await workB.waitUntilIdle()

        let finalA = await workA.snapshot()
        let finalB = await workB.snapshot()
        let transcriptA = await conversationA.presentationSnapshot()
        let transcriptB = await conversationB.presentationSnapshot()
        let sessions = try await service.sessions()
        guard arrivals == 2,
              activeA.isRunning,
              activeB.isRunning,
              rejectedOverlappingSubmission,
              finalA.generation == 1,
              finalB.generation == 1,
              finalA.completedGeneration == 1,
              finalB.completedGeneration == 1,
              !finalA.isRunning, !finalB.isRunning,
              finalA.lastError == nil, finalB.lastError == nil,
              sessions.count == 2,
              transcriptA.messages.contains(where: { $0.body == "Work A." }),
              transcriptB.messages.contains(where: { $0.body == "Work B." }),
              !transcriptA.messages.contains(where: { $0.body == "Work B." }),
              !transcriptB.messages.contains(where: { $0.body == "Work A." })
        else {
            throw AgentHostLocalFlowError.invalidConversationWorkOwnership
        }

        return [
            .field("parallel_model_arrivals", String(arrivals)),
            .field("same_conversation_overlap_rejected", String(rejectedOverlappingSubmission)),
            .field("work_a_settled", String(finalA.completedGeneration == 1)),
            .field("work_b_settled", String(finalB.completedGeneration == 1)),
        ]
    }

    static func runWorkConsoleSessions() async throws -> [TestDiagnostic] {
        let gate = AgentHostLocalResponseGate()
        let application = Agentic.application("work-console-fixture") {
            tools { GatewayFlowEchoTool() }
            install(HostLocalPrimaryAgent.self)
            install(HostLocalSecondaryAgent.self)
            modelProvider(AgentHostLocalSelectionModelProvider(gate: gate))
        }
        let runtime = try await AgenticRuntime(application: application)
        let service: any AgentHost.Service = AgentHost.Local(runtime: runtime)
        let capabilities = try await service.capabilities()
        let console = await AgenticWorkConsole(
            runtime: runtime,
            service: service,
            capabilities: capabilities,
            workspace: FileManager.default.temporaryDirectory.path
        )
        guard await console.sessionIDs.isEmpty,
              await console.selectedSessionID == nil,
              await console.installedAgents.count == 2,
              try await AgenticWorkConsole.entryAgent(runtime: runtime) == nil,
              try await AgenticWorkConsole.entryAgent(
                  runtime: runtime,
                  explicit: HostLocalSecondaryAgent.definition.identifier
              ) == HostLocalSecondaryAgent.definition.identifier
        else { throw AgentHostLocalFlowError.invalidWorkConsoleSessions }

        // A declared launch Agent is the conversation default, even with several installed.
        let launching = try await AgenticRuntime(application: Agentic.application("work-console-launch-fixture") {
            install(HostLocalPrimaryAgent.self)
            install(HostLocalSecondaryAgent.self)
            launches { agent(HostLocalSecondaryAgent.self, title: "Secondary") }
            modelProvider(AgentHostLocalSelectionModelProvider(gate: gate))
        })
        guard try await AgenticWorkConsole.entryAgent(runtime: launching)
                == HostLocalSecondaryAgent.definition.identifier
        else { throw AgentHostLocalFlowError.invalidWorkConsoleSessions }

        let a = try await console.create(
            agent: HostLocalPrimaryAgent.definition.identifier,
            sessionID: "work-console-A"
        )
        let b = try await console.create(
            agent: HostLocalSecondaryAgent.definition.identifier,
            sessionID: "work-console-B"
        )
        // The navigation projection must match the renderer's centered canvas:
        // 85 terminal columns -> 81 canvas columns (one); 86 -> 82 (two).
        let single = AgenticWorkSurface.galleryLayout(viewportColumns: 85, itemCount: 5)
        let double = AgenticWorkSurface.galleryLayout(viewportColumns: 86, itemCount: 5)
        let empty = AgenticWorkSurface.galleryLayout(viewportColumns: 106, itemCount: 0)
        guard single.columnCount == 1,
              single.neighbor(of: 0, toward: .down) == 1,
              single.neighbor(of: 1, toward: .up) == 0,
              single.neighbor(of: 1, toward: .left) == nil,
              single.neighbor(of: 1, toward: .right) == nil,
              double.columnCount == 2,
              double.neighbor(of: 0, toward: .right) == 1,
              double.neighbor(of: 0, toward: .down) == 2,
              double.neighbor(of: 1, toward: .down) == 3,
              double.neighbor(of: 2, toward: .right) == 3,
              double.neighbor(of: 3, toward: .down) == nil,
              double.neighbor(of: 4, toward: .right) == nil,
              double.neighbor(of: 4, toward: .up) == 2,
              double.neighbor(of: 2, toward: .left) == nil,
              double.neighbor(of: 1, toward: .left) == 0,
              double.neighbor(of: 5, toward: .up) == nil,
              empty.neighbor(of: 0, toward: .down) == nil
        else { throw AgentHostLocalFlowError.invalidWorkConsoleSessions }

        // Integration: the dashboard is a tree: new conversation, then each
        // Agent's conversations under its name.
        await console.showDashboard()
        var navFrame = TerminalFrame(rows: 27, columns: 106)
        await console.render(into: &navFrame, rows: 27, columns: 106)
        let navText = navFrame.spans.map(\.content).joined(separator: "\n")
        _ = try await console.handle(.key(.char("j"))) // primary Agent's group
        _ = try await console.handle(.key(.char("j"))) // its conversation A
        _ = try await console.handle(.key(.enter))
        let treeSelectsA = await console.selectedSessionID == a

        // ctrl-n / ctrl-p belong to the conversation (command-line
        // completion), never to Work navigation.
        _ = try await console.handle(.key(.escape)) // normal mode
        for character in ":path add ~/" {
            _ = try await console.handle(.key(.char(String(character))))
        }
        _ = try await console.handle(.key(.control("N")))
        _ = try await console.handle(.key(.control("P")))
        _ = try await console.handle(.key(.escape)) // cancels the command line
        _ = try await console.handle(.key(.char("i"))) // back to insert, as created
        let controlKeysStay = await console.selectedSessionID == a
        guard controlKeysStay else { throw AgentHostLocalFlowError.invalidControlKeyNavigation }

        // / filters by what a row shows, including the session ID.
        await console.showDashboard()
        _ = try await console.handle(.key(.char("/")))
        for character in "console-B" {
            _ = try await console.handle(.key(.char(String(character))))
        }
        _ = try await console.handle(.key(.enter)) // ends the query
        _ = try await console.handle(.key(.enter)) // opens the first match
        let filterSelectsB = await console.selectedSessionID == b
        await console.showDashboard()
        _ = try await console.handle(.key(.escape)) // clears the filter

        // Counts and gg/G work in the dashboard: gg, 2j lands on A.
        for character in "G" + "gg" + "2j" {
            _ = try await console.handle(.key(.char(String(character))))
        }
        _ = try await console.handle(.key(.enter))
        let countedSelectsA = await console.selectedSessionID == a
        await console.showDashboard()
        let agentTree = AgenticWorkTree.agents([
            AgentDefinition(identifier: "swift_lang.agents.implementer", purpose: "Implements."),
            AgentDefinition(identifier: "swift_lang.agents.reviewer", purpose: "Reviews."),
            AgentDefinition(identifier: "main_worker", purpose: "Works."),
        ])
        let namespaces = agentTree.roots.first { $0.value.id == .namespace("swift_lang") }
        let grouped = namespaces?.children.first?.value.id == .namespace("swift_lang.agents")
            && namespaces?.children.first?.children.map(\.value.title) == ["implementer", "reviewer"]
            && agentTree.roots.contains { $0.value.id == .agent("main_worker") }
        guard treeSelectsA, controlKeysStay, filterSelectsB, countedSelectsA, grouped,
              navText.contains(HostLocalPrimaryAgent.definition.identifier.rawValue),
              navText.contains("new conversation"),
              !navText.contains("╭")
        else { throw AgentHostLocalFlowError.invalidWorkConsoleSessions }

        let sessionA = try await console.session(for: a)
        let sessionB = try await console.session(for: b)
        let workA = try await console.work(for: a)
        let workB = try await console.work(for: b)
        let settingsA = await sessionA.presentationSnapshot()
        let settingsB = await sessionB.presentationSnapshot()
        let submissionA = AgenticConversationSubmission(
            body: "Console A.",
            contents: [],
            preferredModelProfileID: settingsA.preferredModelProfileID,
            instructionIDs: [],
            availableCapabilities: settingsA.availableCapabilities,
            visibleCapabilities: settingsA.visibleCapabilities,
            responseDelivery: .buffered
        )
        let submissionB = AgenticConversationSubmission(
            body: "Console B.",
            contents: [],
            preferredModelProfileID: settingsB.preferredModelProfileID,
            instructionIDs: [],
            availableCapabilities: settingsB.availableCapabilities,
            visibleCapabilities: settingsB.visibleCapabilities,
            responseDelivery: .buffered
        )
        _ = try await workA.start(.submission(submissionA))
        _ = try await workB.start(.submission(submissionB))
        for _ in 0..<200 {
            if await gate.arrivals() == 2 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let arrivals = await gate.arrivals()
        try await console.select(a)
        let selectedA = await console.selectedSessionID == a
        await console.showDashboard()
        let emptySelection = await console.selectedSessionID == nil
        let prematureExit = await console.requestExit()
        let exitConfirmationPresented = await console.isExitConfirmationPresented
        await console.showDashboard()
        try await console.select(b)
        let selectedB = await console.selectedSessionID == b
        let activeA = await workA.snapshot()
        let activeB = await workB.snapshot()
        try await console.select(a)
        _ = try await console.handle(.key(.control("C")))
        _ = try await console.handle(.key(.space))
        _ = try await console.handle(.key(.char("p")))
        _ = try await console.handle(.key(.char("v")))
        let leaderToDashboard = await console.selectedSessionID == nil
        let bStillRunningAfterLeader = await workB.snapshot().isRunning
        try await console.select(a)
        _ = try await console.handle(.key(.char(":")))
        _ = try await console.handle(.key(.char("E")))
        _ = try await console.handle(.key(.char("x")))
        _ = try await console.handle(.key(.enter))
        let exploreToDashboard = await console.selectedSessionID == nil
        let bStillRunningAfterExplore = await workB.snapshot().isRunning
        await gate.releaseAll()
        await workA.waitUntilIdle()
        await workB.waitUntilIdle()
        let finalA = await workA.snapshot()
        let finalB = await workB.snapshot()
        await console.showDashboard()
        // Neither bare q nor Escape quits the dashboard.
        let escapeExited = try await console.handle(.key(.escape))
        let bareQExited = try await console.handle(.key(.char("q")))
        let commandStartedExit = try await console.handle(.key(.char(":")))
        let commandTypedExit = try await console.handle(.key(.char("q")))
        let commandSubmittedExit = try await console.handle(.key(.enter))
        let idleQuitConfirms = await console.isExitConfirmationPresented
        // Confirmation starts with Cancel; Enter must return, never quit.
        let defaultEnterExited = try await console.handle(.key(.enter))
        let selectionAfterCancel = await console.selectedSessionID
        let modalAfterCancel = await console.isExitConfirmationPresented
        let returnedToDashboard = selectionAfterCancel == nil && !modalAfterCancel
        // Confirmation's destructive option needs explicit selection.
        _ = try await console.handle(.key(.char(":")))
        _ = try await console.handle(.key(.char("q")))
        _ = try await console.handle(.key(.enter))
        _ = try await console.handle(.key(.right))
        let confirmedExit = try await console.handle(.key(.enter))

        // Conversation :q is a Cancel-first archive confirmation, not an
        // application exit. The archive must retain history for later reopening.
        // The composer is already in normal mode after <leader>pv and :Ex.
        // Another Ctrl-C would move compact-composer focus to the transcript.
        await console.showDashboard()
        try await console.select(a)
        _ = try await console.handle(.key(.char(":")))
        _ = try await console.handle(.key(.char("q")))
        let conversationCommandExited = try await console.handle(.key(.enter))
        let conversationDefaultExited = try await console.handle(.key(.enter))
        _ = try await console.handle(.key(.char(":")))
        _ = try await console.handle(.key(.char("q")))
        _ = try await console.handle(.key(.enter))
        _ = try await console.handle(.key(.down))
        let conversationArchiveExitedApplication = try await console.handle(.key(.enter))
        let firstArchiveSucceeded = await console.archivedSessionIDs.contains(a)
        let firstArchiveReturnedToWork = await console.selectedSessionID == nil

        var wideFrame = TerminalFrame(rows: 27, columns: 106)
        AgenticWorkSurface.renderGallery(
            into: &wideFrame,
            in: TerminalRegion(rows: 27, columns: 106),
            section: "Conversations",
            subtitle: "Independent sessions",
            summary: "2 active",
            pads: [
                .init(title: "New conversation", primary: "Choose Agent", secondary: "Independent session", hint: "Enter create", tone: .active),
                .init(title: "Agent A", primary: "Running", secondary: "Model A", hint: "Enter open", tone: .active),
                .init(title: "Agent B", primary: "Idle", secondary: "Model B", hint: "Enter open")
            ],
            selectedIndex: 2,
            footer: "Enter select :q quit",
            commandLine: TerminalCommandLine()
        )
        let wideText = wideFrame.spans.map(\.content).joined(separator: "\n")
        var narrowFrame = TerminalFrame(rows: 27, columns: 48)
        AgenticWorkSurface.renderGallery(
            into: &narrowFrame,
            in: TerminalRegion(rows: 27, columns: 48),
            section: "Agents",
            subtitle: "Available",
            summary: "3 installed",
            pads: [
                .init(title: "Agent 1", primary: "Ready", secondary: "Model", hint: "Enter"),
                .init(title: "Agent 2", primary: "Ready", secondary: "Model", hint: "Enter"),
                .init(title: "Agent 3", primary: "Ready", secondary: "Model", hint: "Enter")
            ],
            selectedIndex: 2,
            footer: "Enter select",
            commandLine: TerminalCommandLine()
        )
        let narrowText = narrowFrame.spans.map(\.content).joined(separator: "\n")
        var confirmationFrame = TerminalFrame(rows: 27, columns: 90)
        AgenticWorkSurface.renderQuit(
            into: &confirmationFrame,
            in: TerminalRegion(rows: 27, columns: 90),
            activeOperations: 1,
            confirms: false
        )
        let confirmationText = confirmationFrame.spans.map(\.content).joined(separator: "\n")
        let transcriptA = await sessionA.presentationSnapshot()
        let transcriptB = await sessionB.presentationSnapshot()
        try await console.select(a)
        // Composer is already in normal mode following the earlier mapping.
        _ = try await console.handle(.key(.char(":")))
        _ = try await console.handle(.key(.char("q")))
        _ = try await console.handle(.key(.enter))
        _ = try await console.handle(.key(.down))
        let archiveExitedApplication = try await console.handle(.key(.enter))
        let archived = await console.archivedSessionIDs.contains(a)
        let storedAfterArchive = try await console.session(for: a)
        let preservedHistory = (await storedAfterArchive.presentationSnapshot()).messages
            .contains(where: { $0.body == "Console A." })
        let otherStillOpen = try await console.lifecycle(for: b) == .active
        try await console.select(a)
        let reopened = try await console.lifecycle(for: a) == .active
        guard arrivals == 2,
              selectedA, selectedB, emptySelection,
              !prematureExit, exitConfirmationPresented,
              !escapeExited, !bareQExited,
              !commandStartedExit, !commandTypedExit, !commandSubmittedExit,
              idleQuitConfirms, !defaultEnterExited, returnedToDashboard,
              confirmedExit,
              !conversationCommandExited, !conversationDefaultExited,
              !conversationArchiveExitedApplication, firstArchiveSucceeded, firstArchiveReturnedToWork,
              wideText.contains("╭"), wideText.contains("╰"),
              wideText.contains("Agent A"), wideText.contains("Agent B"),
              narrowText.contains("Agent 3"),
              confirmationText.contains("Quit application"),
              activeA.isRunning, activeB.isRunning,
              leaderToDashboard, bStillRunningAfterLeader,
              exploreToDashboard, bStillRunningAfterExplore,
              !archiveExitedApplication, archived, preservedHistory,
              otherStillOpen, reopened,
              !finalA.isRunning, !finalB.isRunning,
              finalA.lastError == nil, finalB.lastError == nil,
              transcriptA.messages.contains(where: { $0.body == "Console A." }),
              transcriptB.messages.contains(where: { $0.body == "Console B." }),
              !transcriptA.messages.contains(where: { $0.body == "Console B." }),
              !transcriptB.messages.contains(where: { $0.body == "Console A." })
        else { throw AgentHostLocalFlowError.invalidWorkConsoleSessions }
        return [
            .field("installed_agents", "2"),
            .field("parallel_model_arrivals", String(arrivals)),
            .field("switch_without_cancel", String(selectedA && selectedB)),
            .field("dashboard_without_cancel", String(emptySelection)),
            .field("leader_pv_without_cancel", String(leaderToDashboard && bStillRunningAfterLeader)),
            .field("explore_without_cancel", String(exploreToDashboard && bStillRunningAfterExplore)),
            .field("archive_preserves_history", String(archived && preservedHistory && reopened)),
            .field("quit_while_active_requires_confirmation", String(!prematureExit && exitConfirmationPresented)),
            .field("idle_quit_requires_confirmation", String(idleQuitConfirms)),
            .field("quit_default_cancels", String(!defaultEnterExited && returnedToDashboard)),
            .field("explicit_quit_confirms", String(confirmedExit)),
            .field("conversation_quit_archives", String(!conversationCommandExited && !conversationDefaultExited && !conversationArchiveExitedApplication && firstArchiveSucceeded && firstArchiveReturnedToWork)),
            .field("rounded_responsive_pads", String(wideText.contains("╭") && narrowText.contains("╭"))),
            .field("tree_navigation_and_filter", String(treeSelectsA && filterSelectsB)),
            .field("ambiguous_agent_requires_selection", "true"),
        ]
    }

    static func runSemanticModelSelection() async throws -> [TestDiagnostic] {
        let application = Agentic.application(
            "agent-host-local-model-selection-fixture"
        ) {
            modelSelection(
                default: .init(
                    preferredProfileIdentifier: "agent-host-local-preferred"
                )
            )
            modelProvider(
                AgentHostLocalSelectionModelProvider()
            )
        }
        let runtime = try await AgenticRuntime(
            application: application
        )
        let host = AgentHost.Local(
            runtime: runtime
        )
        let preview = try await host.resolveModel(for: nil)
        let sessionID: AgentHost.Session.ID =
            "agent-host-local-model-selection"

        _ = try await host.start(
            .init(
                id: sessionID
            )
        )

        let result = try await host.submit(
            .init(
                session: sessionID,
                prompt: "Resolve the semantic model selection.",
                execution: .init(
                    modelSelection: .init(
                        purpose: .executor,
                        // Rerouting a constrained preference is opt-in.
                        preferences: .init(
                            preferredProfileIdentifier:
                                "agent-host-local-preferred",
                            allowsFallback: true
                        ),
                        constraints: .init(
                            allowedProfileIdentifiers: [
                                "agent-host-local-eligible",
                            ]
                        )
                    ),
                    configuration: .init(
                        runLimits: .init(iterations: 1),
                        autonomyMode: .auto_observe,
                        responseDelivery: .buffered
                    )
                )
            )
        )

        guard preview.route.profile.identifier == "agent-host-local-preferred",
              result.isCompleted,
              result.response?.message.content.text
                == "semantic selection ok",
              result.response?.metadata["routed_profile_id"]
                == "agent-host-local-eligible",
              result.response?.metadata["routed_model"]
                == "eligible",
              result.response?.metadata["preferred_profile_id"]
                == "agent-host-local-preferred"
        else {
            throw AgentHostLocalFlowError.invalidSemanticModelSelection
        }

        return [
            .field(
                "preferred_profile",
                "agent-host-local-preferred"
            ),
            .field(
                "allowed_profile",
                "agent-host-local-eligible"
            ),
            .field(
                "routed_profile",
                result.response?.metadata["routed_profile_id"]
                    ?? "<nil>"
            ),
        ]
    }

    static func runApprovalResume() async throws -> [TestDiagnostic] {
        let probe = AgentHostLocalApprovalProbe()
        let functionCall = FunctionCall(
            id: "agent-host-local-approval-call",
            name: AgentHostLocalApprovalTool.identifier.rawValue,
            input: .object([
                "arguments": try JSONValue.encoding(
                    GatewayFlowEchoToolInput(
                        text: "approved payload"
                    )
                ),
            ])
        )
        let adapter = GatewayFlowScriptedModelGateway(
            bufferedResponses: [
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        content: .init(
                            blocks: [
                                .call(
                                    functionCall
                                ),
                            ]
                        )
                    ),
                    stopReason: .tool_use
                ),
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        text: "local approval ok"
                    ),
                    stopReason: .end_turn
                ),
            ]
        )
        let application = Agentic.application(
            "agent-host-local-approval-fixture"
        ) {
            tools {
                AgentHostLocalApprovalTool(
                    probe: probe
                )
            }
            modelProvider(
                AgentHostLocalModelProvider(
                    modelGateway: adapter
                )
            )
        }
        let runtime = try await AgenticRuntime(
            application: application
        )
        let host = AgentHost.Local(
            runtime: runtime
        )
        let sessionID: AgentHost.Session.ID = "agent-host-local-approval"
        _ = try await host.start(
            .init(
                id: sessionID
            )
        )

        let suspended = try await host.submit(
            .init(
                session: sessionID,
                prompt: "Invoke the approval tool."
            )
        )
        guard suspended.isAwaitingApproval,
              let request = suspended.interactionRequest,
              request.kind == .approval
        else {
            throw AgentHostLocalFlowError.missingApprovalSuspension
        }

        let suspendedSessions = try await host.sessions()
        guard suspendedSessions.first?.interaction?.id == request.id else {
            throw AgentHostLocalFlowError.missingSessionInteraction
        }

        let resumed = try await host.resume(
            .init(
                request: request,
                resolution: .approval(
                    .approved
                ),
                metadata: [
                    "fixture": "agent-host-local",
                ]
            )
        )
        let invocationCount = await probe.count()
        let completedSessions = try await host.sessions()
        let transcript = try await host.transcript(
            sessionID
        )

        guard resumed.isCompleted,
              resumed.response?.message.content.text == "local approval ok",
              invocationCount == 1,
              completedSessions.first?.interaction == nil,
              transcript.messages.last?.content.text == "local approval ok"
        else {
            throw AgentHostLocalFlowError.invalidApprovalResume
        }

        return [
            .field(
                "runtime_run",
                resumed.sessionID
            ),
            .field(
                "tool_invocations",
                String(invocationCount)
            ),
        ]
    }

    static func runSuspendedApprovalSupersession() async throws -> [TestDiagnostic] {
        enum Failure: Error {
            case missingSuspension
            case invalidReplacement
        }

        let probe = AgentHostLocalApprovalProbe()
        let call = FunctionCall(
            id: "supersession-approval-call",
            name: AgentHostLocalApprovalTool.identifier.rawValue,
            input: .object([
                "arguments": try JSONValue.encoding(
                    GatewayFlowEchoToolInput(text: "must not execute")
                )
            ])
        )
        let gateway = GatewayFlowScriptedModelGateway(bufferedResponses: [
            AgentResponse(
                message: .init(
                    role: .assistant,
                    content: .init(blocks: [.call(call)])
                ),
                stopReason: .tool_use
            ),
            AgentResponse(
                message: .init(role: .assistant, text: "replacement completed"),
                stopReason: .end_turn
            )
        ])
        let application = Agentic.application("host-supersession-approval") {
            tools { AgentHostLocalApprovalTool(probe: probe) }
            modelProvider(AgentHostLocalModelProvider(modelGateway: gateway))
        }
        let runtime = try await AgenticRuntime(application: application)
        let host = AgentHost.Local(runtime: runtime)
        let sessionID: AgentHost.Session.ID = "host-supersession-approval"
        _ = try await host.start(.init(id: sessionID))

        let old = try await host.submit(.init(
            session: sessionID,
            prompt: "First run awaiting approval."
        ))
        guard old.isAwaitingApproval, let request = old.interactionRequest else {
            throw Failure.missingSuspension
        }
        let replacement = try await host.submit(.init(
            session: sessionID,
            prompt: "Replacement run.",
            existingRunPolicy: .supersede(expectedRunID: old.sessionID)
        ))
        let transcript = try await host.transcript(sessionID)
        let sessions = try await host.sessions()
        let executed = await probe.count()
        let requests = await gateway.recordedRequests()

        var oldResumeRejected = false
        do {
            _ = try await host.resume(.init(
                request: request,
                resolution: .approval(.approved)
            ))
        } catch AgentHost.Local.Failure.runNotFound {
            oldResumeRejected = true
        }
        guard replacement.isCompleted,
              replacement.response?.message.content.text == "replacement completed",
              transcript.messages.contains(where: {
                  $0.role == .user && $0.content.text == "Replacement run."
              }),
              sessions.first?.interaction == nil,
              executed == 0,
              requests.count == 2,
              oldResumeRejected
        else {
            throw Failure.invalidReplacement
        }
        return [
            .field("old_tool_executed", String(executed)),
            .field("replacement_completed", String(replacement.isCompleted)),
            .field("stale_resume_rejected", String(oldResumeRejected))
        ]
    }

    static func runConcurrentSubmissionAdmission() async throws -> [TestDiagnostic] {
        enum Failure: Error {
            case duplicateAdmission
        }

        let gate = AgentHostLocalResponseGate()
        let application = Agentic.application("host-admission-exclusive") {
            modelProvider(AgentHostLocalSelectionModelProvider(gate: gate))
        }
        let runtime = try await AgenticRuntime(application: application)
        let host = AgentHost.Local(runtime: runtime)
        let sessionID: AgentHost.Session.ID = "host-admission-exclusive"
        _ = try await host.start(.init(id: sessionID))

        let first = Task {
            try await host.submit(.init(
                session: sessionID,
                prompt: "First run.",
                execution: .init(configuration: .init(responseDelivery: .buffered))
            ))
        }
        await gate.awaitFirstArrival()
        var duplicateRejected = false
        do {
            _ = try await host.submit(.init(session: sessionID, prompt: "Duplicate run."))
        } catch AgentHost.Local.Failure.sessionBusy {
            duplicateRejected = true
        }
        await gate.releaseAll()
        let completed = try await first.value
        let transcript = try await host.transcript(sessionID)
        let arrivals = await gate.arrivals()
        guard duplicateRejected,
              completed.isCompleted,
              arrivals == 1,
              !transcript.messages.contains(where: {
                  $0.role == .user && $0.content.text == "Duplicate run."
              })
        else {
            throw Failure.duplicateAdmission
        }
        return [
            .field("duplicate_rejected", String(duplicateRejected)),
            .field("model_arrivals", String(arrivals))
        ]
    }

    static func runWorkspaceAccessActivation()
        async throws
        -> [TestDiagnostic]
    {
        let fixtureRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "agent-host-local-workspace-access-\(UUID().uuidString)",
                isDirectory: true
            )
        let projectRoot = fixtureRoot.appendingPathComponent(
            "project",
            isDirectory: true
        )
        let externalRoot = fixtureRoot.appendingPathComponent(
            "external",
            isDirectory: true
        )

        try FileManager.default.createDirectory(
            at: projectRoot,
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: externalRoot,
            withIntermediateDirectories: true
        )

        defer {
            try? FileManager.default.removeItem(
                at: fixtureRoot
            )
        }

        let workspace = try AgenticRuntimeWorkspace.resolve(
            projectRoot.path
        )
        let grantedRootID = "agent_host_local_temporary"
        let workspaceProbe = AgentHostLocalWorkspaceAccessProbe()
        let turnRequestCall = FunctionCall(
            id: "agent-host-local-turn-workspace-request",
            name: SystemIO.Tools.RequestAccess.definition.identifier.rawValue,
            input: .object([
                "arguments": try JSONValue.encoding(
                    SystemIO.Tools.RequestAccess.Input(
                        requestedRootPath: externalRoot.path,
                        suggestedRootID: grantedRootID,
                        reason: "Exercise Host turn-scoped workspace authority resolution."
                    )
                ),
            ])
        )
        let turnProbeCall = FunctionCall(
            id: "agent-host-local-turn-workspace-probe",
            name: AgentHostLocalWorkspaceProbeTool.identifier.rawValue,
            input: .object([
                "arguments": try JSONValue.encoding(
                    GatewayFlowEchoToolInput(
                        text: "probe granted turn"
                    )
                ),
            ])
        )
        let cleanupProbeCall = FunctionCall(
            id: "agent-host-local-cleanup-workspace-probe",
            name: AgentHostLocalWorkspaceProbeTool.identifier.rawValue,
            input: .object([
                "arguments": try JSONValue.encoding(
                    GatewayFlowEchoToolInput(
                        text: "probe next turn"
                    )
                ),
            ])
        )
        let sessionRequestCall = FunctionCall(
            id: "agent-host-local-session-workspace-request",
            name: SystemIO.Tools.RequestAccess.definition.identifier.rawValue,
            input: .object([
                "arguments": try JSONValue.encoding(
                    SystemIO.Tools.RequestAccess.Input(
                        requestedRootPath: externalRoot.path,
                        suggestedRootID: grantedRootID,
                        reason: "Exercise Host session-scoped workspace authority resolution."
                    )
                ),
            ])
        )
        let sessionProbeCall = FunctionCall(
            id: "agent-host-local-session-workspace-probe",
            name: AgentHostLocalWorkspaceProbeTool.identifier.rawValue,
            input: .object([
                "arguments": try JSONValue.encoding(
                    GatewayFlowEchoToolInput(
                        text: "probe granted session"
                    )
                ),
            ])
        )
        let persistedSessionProbeCall = FunctionCall(
            id: "agent-host-local-persisted-session-workspace-probe",
            name: AgentHostLocalWorkspaceProbeTool.identifier.rawValue,
            input: .object([
                "arguments": try JSONValue.encoding(
                    GatewayFlowEchoToolInput(
                        text: "probe persisted session"
                    )
                ),
            ])
        )
        let adapter = GatewayFlowScriptedModelGateway(
            bufferedResponses: [
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        content: .init(
                            blocks: [
                                .call(
                                    turnRequestCall
                                ),
                            ]
                        )
                    ),
                    stopReason: .tool_use
                ),
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        content: .init(
                            blocks: [
                                .call(
                                    turnProbeCall
                                ),
                            ]
                        )
                    ),
                    stopReason: .tool_use
                ),
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        text: "workspace turn grant ok"
                    ),
                    stopReason: .end_turn
                ),
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        content: .init(
                            blocks: [
                                .call(
                                    cleanupProbeCall
                                ),
                            ]
                        )
                    ),
                    stopReason: .tool_use
                ),
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        text: "workspace turn cleanup ok"
                    ),
                    stopReason: .end_turn
                ),
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        content: .init(
                            blocks: [
                                .call(
                                    sessionRequestCall
                                ),
                            ]
                        )
                    ),
                    stopReason: .tool_use
                ),
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        content: .init(
                            blocks: [
                                .call(
                                    sessionProbeCall
                                ),
                            ]
                        )
                    ),
                    stopReason: .tool_use
                ),
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        text: "workspace session grant ok"
                    ),
                    stopReason: .end_turn
                ),
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        content: .init(
                            blocks: [
                                .call(
                                    persistedSessionProbeCall
                                ),
                            ]
                        )
                    ),
                    stopReason: .tool_use
                ),
                AgentResponse(
                    message: .init(
                        role: .assistant,
                        text: "workspace session persistence ok"
                    ),
                    stopReason: .end_turn
                ),
            ]
        )
        let application = Agentic.application(
            "agent-host-local-workspace-access-fixture"
        ) {
            tools {
                SystemIO.Tools.InspectWorkspace()
                SystemIO.Tools.ExplainAccess()
                SystemIO.Tools.Find()
                SystemIO.Tools.RequestAccess()
                AgentHostLocalWorkspaceProbeTool(
                    probe: workspaceProbe
                )
            }
            modelProvider(
                AgentHostLocalModelProvider(
                    modelGateway: adapter
                )
            )
        }
        let runtime = try await AgenticRuntime(
            application: application
        )
        let host = AgentHost.Local(
            runtime: runtime,
            workspace: workspace
        )
        let sessionID: AgentHost.Session.ID =
            "agent-host-local-workspace-access"

        _ = try await host.start(
            .init(
                id: sessionID
            )
        )

        let turnSuspended = try await host.submit(
            .init(
                session: sessionID,
                prompt: "Request temporary turn workspace access."
            )
        )

        guard let turnRequest = turnSuspended.interactionRequest,
              turnRequest.kind == .workspace_access,
              case .workspace_access(let turnWorkspaceRequest) =
                turnRequest.requirement,
              turnWorkspaceRequest.rootID
                == grantedRootID
        else {
            throw AgentHostLocalWorkspaceAccessFixtureError
                .missingSuspension
        }

        let turnResumed = try await host.resume(
            .init(
                request: turnRequest,
                resolution: .workspace_access(
                    .grant_for_turn
                )
            )
        )
        let afterTurnGrantSnapshots = await workspaceProbe.snapshot()

        guard turnResumed.isCompleted,
              turnResumed.response?.message.content.text
                == "workspace turn grant ok",
              let turnGrantedRoots = afterTurnGrantSnapshots.last,
              turnGrantedRoots.contains(
                grantedRootID
              )
        else {
            throw AgentHostLocalWorkspaceAccessFixtureError
                .invalidFirstTurn
        }

        let secondTurn = try await host.submit(
            .init(
                session: sessionID,
                prompt: "Probe workspace after turn-scoped authority ended."
            )
        )
        let afterCleanupSnapshots = await workspaceProbe.snapshot()

        guard secondTurn.isCompleted,
              secondTurn.response?.message.content.text
                == "workspace turn cleanup ok",
              let cleanupRoots = afterCleanupSnapshots.last
        else {
            throw AgentHostLocalWorkspaceAccessFixtureError
                .missingWorkspaceProbe
        }
        guard !cleanupRoots.contains(
            grantedRootID
        ) else {
            throw AgentHostLocalWorkspaceAccessFixtureError
                .turnGrantLeaked(
                    grantedRootID
                )
        }

        let sessionSuspended = try await host.submit(
            .init(
                session: sessionID,
                prompt: "Request temporary session workspace access."
            )
        )

        guard let sessionRequest = sessionSuspended.interactionRequest,
              sessionRequest.kind == .workspace_access
        else {
            throw AgentHostLocalWorkspaceAccessFixtureError
                .missingSuspension
        }

        let sessionResumed = try await host.resume(
            .init(
                request: sessionRequest,
                resolution: .workspace_access(
                    .grant_for_session
                )
            )
        )
        let afterSessionGrantSnapshots = await workspaceProbe.snapshot()

        guard sessionResumed.isCompleted,
              sessionResumed.response?.message.content.text
                == "workspace session grant ok",
              let sessionGrantedRoots = afterSessionGrantSnapshots.last,
              sessionGrantedRoots.contains(
                grantedRootID
              )
        else {
            throw AgentHostLocalWorkspaceAccessFixtureError
                .sessionGrantMissing(
                    grantedRootID
                )
        }

        let fourthTurn = try await host.submit(
            .init(
                session: sessionID,
                prompt: "Probe workspace after session-scoped authority persisted."
            )
        )
        let persistedSnapshots = await workspaceProbe.snapshot()

        guard fourthTurn.isCompleted,
              fourthTurn.response?.message.content.text
                == "workspace session persistence ok",
              let persistedRoots = persistedSnapshots.last,
              persistedRoots.contains(
                grantedRootID
              )
        else {
            throw AgentHostLocalWorkspaceAccessFixtureError
                .sessionGrantMissing(
                    grantedRootID
                )
        }

        return [
            .field(
                "turn_resolution",
                WorkspaceAccessResolution.grant_for_turn.rawValue
            ),
            .field(
                "turn_grant_removed",
                String(
                    !cleanupRoots.contains(
                        grantedRootID
                    )
                )
            ),
            .field(
                "session_resolution",
                WorkspaceAccessResolution.grant_for_session.rawValue
            ),
            .field(
                "session_grant_persisted",
                String(
                    persistedRoots.contains(
                        grantedRootID
                    )
                )
            ),
        ]
    }
}

private actor HostInterruptionEffectGate {
    private var entered = 0
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func park() async {
        entered += 1
        guard !released else { return }
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                waiters.append(continuation)
            }
        }
    }

    func entries() -> Int { entered }

    func releaseAll() {
        released = true
        let pending = waiters
        waiters.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }
}

private struct HostInterruptionEffectTool: Tool {
    typealias Input = GatewayFlowEchoToolInput
    typealias Output = GatewayFlowEchoToolOutput

    static let definition = ToolDefinition(
        identifier: .init(rawValue: "host_interruption_effect_probe"),
        purpose: "Deterministic in-flight effect settlement probe.",
        risk: .observe
    )

    static var identifier: ToolIdentifier { definition.identifier }

    let gate: HostInterruptionEffectGate

    func preflight(
        _ input: Input,
        in _: CapabilityContext
    ) async throws -> ToolPreflight {
        _ = input
        return ToolPreflight(
            tool: Self.definition.identifier,
            risk: Self.definition.risk,
            summary: Self.definition.purpose
        )
    }

    func call(
        _ input: Input,
        in _: CapabilityContext
    ) async throws -> Output {
        await gate.park()
        return .init(text: input.text)
    }
}

extension AgentHostLocalFlowTesting {
    static func runUrgentInterruptionSettlesActiveTool() async throws -> [TestDiagnostic] {
        enum Failure: Error {
            case firstEffectDidNotStart
            case interruptionDidNotSettle
        }

        let gate = HostInterruptionEffectGate()
        let first = FunctionCall(
            id: "host-interrupt-effect-first",
            name: HostInterruptionEffectTool.definition.identifier.rawValue,
            input: .object([
                "arguments": try JSONValue.encoding(
                    GatewayFlowEchoToolInput(text: "first")
                )
            ])
        )
        let second = FunctionCall(
            id: "host-interrupt-effect-second",
            name: HostInterruptionEffectTool.definition.identifier.rawValue,
            input: .object([
                "arguments": try JSONValue.encoding(
                    GatewayFlowEchoToolInput(text: "second")
                )
            ])
        )
        let gateway = GatewayFlowScriptedModelGateway(bufferedResponses: [
            AgentResponse(
                message: .init(
                    role: .assistant,
                    content: .init(blocks: [
                        .call(first),
                        .call(second)
                    ])
                ),
                stopReason: .tool_use
            ),
            AgentResponse(
                message: .init(role: .assistant, text: "unexpected next turn"),
                stopReason: .end_turn
            )
        ])
        let application = Agentic.application("host-interruption-settlement") {
            tools { HostInterruptionEffectTool(gate: gate) }
            modelProvider(AgentHostLocalModelProvider(modelGateway: gateway))
        }
        let runtime = try await AgenticRuntime(application: application)
        let host = AgentHost.Local(runtime: runtime)
        let sessionID: AgentHost.Session.ID = "host-interruption-settlement"
        _ = try await host.start(.init(id: sessionID))

        let active = Task {
            try await host.submit(
                .init(
                    session: sessionID,
                    prompt: "Invoke both tool calls.",
                    execution: .init(
                        configuration: .init(
                            runLimits: .init(iterations: 4),
                            autonomyMode: .auto_observe,
                            responseDelivery: .buffered
                        )
                    )
                )
            )
        }

        var started = false
        for _ in 0..<200 {
            if await gate.entries() == 1 {
                started = true
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        guard started else {
            await gate.releaseAll()
            _ = try? await active.value
            throw Failure.firstEffectDidNotStart
        }

        // The Host must request interruption without cancelling this active
        // tool, and the following sibling must never be admitted afterward.
        try await host.interrupt(
            .init(
                session: sessionID,
                mode: .urgent,
                reason: "Gated effect settlement regression."
            )
        )
        await gate.releaseAll()
        let result = try await active.value
        let invocations = await gate.entries()
        let toolUses = result.toolUses

        guard result.isInterrupted,
              !result.isFailed,
              invocations == 1,
              toolUses.count == 2,
              toolUses[0].disposition == .executed,
              toolUses[0].result?.isError == false,
              toolUses[1].disposition == .skipped_by_user,
              toolUses[1].result?.isError == true,
              result.events.contains(where: { $0.kind == .run_interrupted }),
              result.events.contains(where: {
                  $0.kind == .tool_skipped && $0.callID == second.id
              }),
              result.invocations.first(where: {
                  $0.source_record_id == first.id
              })?.state == .completed,
              result.invocations.first(where: {
                  $0.source_record_id == second.id
              })?.state == .interrupted
        else {
            throw Failure.interruptionDidNotSettle
        }

        return [
            .field("effect_completed", String(toolUses[0].disposition == .executed)),
            .field("next_effect_skipped", String(toolUses[1].disposition == .skipped_by_user)),
            .field("run_interrupted", String(result.isInterrupted))
        ]
    }
}

private struct HostInterruptionProgram: Program {
    typealias Input = GatewayFlowEchoToolInput
    typealias Output = GatewayFlowEchoToolOutput

    static let definition = ProgramDefinition(
        identifier: "host_interruption_program",
        purpose: "Verify direct Program interruption across Host and Runtime.",
        title: "Interruption Program"
    )

    func run(_ input: Input, in context: ProgramContext) async throws -> Output {
        _ = try await context.invoke(
            HostInterruptionEffectTool.definition.identifier,
            input: input,
            as: GatewayFlowEchoToolOutput.self
        )
        return try await context.invoke(
            HostInterruptionEffectTool.definition.identifier,
            input: input,
            as: GatewayFlowEchoToolOutput.self
        )
    }
}

extension AgentHostLocalFlowTesting {
    static func runUrgentInterruptionSettlesDirectProgram() async throws -> [TestDiagnostic] {
        enum Failure: Error {
            case firstEffectDidNotStart
            case interruptionDidNotSettle
            case submissionBesideProgram
        }

        let gate = HostInterruptionEffectGate()
        let application = Agentic.application("host-program-interruption") {
            tools { HostInterruptionEffectTool(gate: gate) }
            programs { HostInterruptionProgram() }
        }
        let runtime = try await AgenticRuntime(application: application)
        let host = AgentHost.Local(runtime: runtime)
        let session: AgentHost.Session.ID = "host-program-interruption"
        _ = try await host.start(.init(id: session))

        let active = Task {
            try await host.invokeProgram(
                .init(
                    program: HostInterruptionProgram.definition.identifier,
                    input: try JSONValue.encoding(
                        GatewayFlowEchoToolInput(text: "run")
                    ),
                    metadata: ["conversation_session_id": session.rawValue]
                )
            )
        }
        var started = false
        for _ in 0..<1000 {
            if await gate.entries() == 1 {
                started = true
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        guard started else {
            await gate.releaseAll()
            _ = try? await active.value
            throw Failure.firstEffectDidNotStart
        }

        // One admission rule: a submission is refused while a direct
        // Program holds the session.
        do {
            _ = try await host.submit(.init(session: session, prompt: "beside the program"))
            throw Failure.submissionBesideProgram
        } catch AgentHost.Local.Failure.sessionBusy {}

        try await host.interrupt(.init(session: session, mode: .urgent))
        await gate.releaseAll()
        let record = try await active.value
        let entered = await gate.entries()
        guard record.outcome == .interrupted,
              record.interruption?.mode == .urgent,
              record.failure == nil,
              record.steps.count == 1,
              record.steps[0].failure == nil,
              entered == 1
        else {
            throw Failure.interruptionDidNotSettle
        }
        return [
            .field("program_interrupted", String(record.isInterrupted)),
            .field("effects_admitted", String(record.steps.count))
        ]
    }
}

private enum AgentHostLocalFlowError: Error {
    case invalidServiceLifecycle
    case invalidPrimaryAgentDefaults
    case invalidSelectedAgentSessions
    case invalidConversationWorkOwnership
    case invalidWorkConsoleSessions
    case invalidControlKeyNavigation
    case invalidSemanticModelSelection
    case missingApprovalSuspension
    case missingSessionInteraction
    case invalidApprovalResume
}

private enum HostLocalSecondaryAgent: Agent {
    typealias Input = JSONValue
    typealias Output = JSONValue

    static let purpose = "Prove explicit secondary Agent selection."
    static let instructions: String? = "Secondary Agent system."
    static let capabilities = AgentCapabilities(
        available: .none,
        visible: .none
    )
    // Not .executor: a conversation's model pick must keep the agent's purpose.
    static let modelSelection = AgentModelSelection(
        purpose: .planner,
        preferences: .init(
            preferredProfileIdentifier: "agent-host-local-eligible"
        )
    )
    static let definition = AgentDefinition(
        identifier: .init(rawValue: "agent_host_local_secondary"),
        purpose: purpose,
        instructions: instructions,
        capabilities: capabilities,
        modelSelection: modelSelection
    )
}

private enum HostLocalPrimaryAgent: Agent {
    typealias Input = JSONValue
    typealias Output = JSONValue

    static let purpose = "Prove Host inheritance from a launched primary Agent."
    static let instructions: String? = "Primary Agent system."
    static let capabilities = AgentCapabilities(
        available: .init(
            tools: .init(
                members: [GatewayFlowEchoTool.identifier]
            )
        ),
        visible: .none
    )
    static let modelSelection = AgentModelSelection(
        purpose: .executor,
        preferences: .init(
            preferredProfileIdentifier: "agent-host-local-preferred"
        )
    )
    static let definition = AgentDefinition(
        identifier: .init(rawValue: "agent_host_local_primary"),
        purpose: purpose,
        instructions: instructions,
        capabilities: capabilities,
        modelSelection: modelSelection
    )
}

extension AgentHostLocalFlowTesting {
    /// A unit's lifecycle: review-only staging, discard, and publication on
    /// approval, each recorded in the session log.
    static func runCoordinatedPublicationUnits() async throws -> [TestDiagnostic] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("host-units-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fileA = root.appendingPathComponent("a.txt")
        let fileB = root.appendingPathComponent("b.txt")
        try "a\n".write(to: fileA, atomically: true, encoding: .utf8)
        try "b\n".write(to: fileB, atomically: true, encoding: .utf8)
        let workspace = try AgenticRuntimeWorkspace.resolve(root.path)
        let logs = Run.Log.Store(storage: .init(root: root.appendingPathComponent(".agentic")))

        func host(
            replacing path: String,
            with content: String,
            publication: AgenticSettings.Mutations.Publication
        ) async throws -> AgentHost.Local {
            let call = FunctionCall(
                id: "units-\(path)",
                name: SystemIO.Tools.Mutate.identifier.rawValue,
                input: .object(["arguments": .object(["entries": .array([.object([
                    "kind": .string("replace_text"),
                    "path": .string(path),
                    "content": .string(content),
                ])])])])
            )
            let gateway = GatewayFlowScriptedModelGateway(bufferedResponses: [
                .init(message: .init(role: .assistant, content: .init(blocks: [.call(call)])), stopReason: .tool_use),
                .init(message: .init(role: .assistant, text: "done"), stopReason: .end_turn),
            ])
            let application = Agentic.application(.init(rawValue: "host-units-\(path)")) {
                tools { SystemIO.Tools.Mutate() }
                modelProvider(AgentHostLocalModelProvider(modelGateway: gateway))
            }
            return AgentHost.Local(
                runtime: try await AgenticRuntime(application: application),
                workspace: workspace,
                io: .blocking,
                mutations: .coordinated(StandardMutationCoordinator()),
                logs: logs,
                publication: publication
            )
        }
        let execution = AgentHost.Session.Execution(configuration: .init(
            runLimits: .init(iterations: 4),
            autonomyMode: .auto_bounded_mutate,
            responseDelivery: .buffered
        ))
        func events(_ session: String) throws -> [Run.Event.State.Kind] {
            try logs.read(session: session).entries.compactMap {
                if case .state(let state) = $0.body { return state.kind }
                return nil
            }
        }
        func commands(_ session: String) throws -> [String] {
            try logs.read(session: session).entries.compactMap {
                if case .state(let state) = $0.body, state.kind == .operator_command { return state.summary }
                return nil
            }
        }

        // Review-only: the approved mutation stays staged until the owner decides.
        let reviewing = try await host(replacing: "a.txt", with: "A\n", publication: .review)
        let reviewSession: AgentHost.Session.ID = "units-review"
        _ = try await reviewing.start(.init(id: reviewSession))
        let staged = try await reviewing.submit(.init(
            session: reviewSession, prompt: "Change a.", execution: execution
        ))
        try Expect.true(staged.isCompleted, "review-only run completes")
        try Expect.equal(try String(contentsOf: fileA, encoding: .utf8), "a\n", "staged change is off disk")
        let review = try Expect.notNil(
            try await reviewing.reviewCoordinatedMutations(session: reviewSession),
            "the settled unit is reviewable"
        )
        let difference = try Expect.notNil(review.difference, "the review carries the staged diff")
        try Expect.true(!difference.isEmpty, "the staged diff is not empty")
        try Expect.equal(review.origins.flatMap(\.paths), ["a.txt"], "origins name the staged file")
        try Expect.true(review.origins.allSatisfy { $0.runID != nil }, "origins name the run that staged it")
        try Expect.true(
            try events(reviewSession.rawValue).contains(.mutation_staged),
            "staging is recorded in the session log"
        )
        _ = try await reviewing.publishCoordinatedMutations(reviewID: review.id, decision: .denied)
        try Expect.true(
            await reviewing.pendingCoordinatedMutationIDs().isEmpty,
            "discard withdraws the unit"
        )
        try Expect.equal(try String(contentsOf: fileA, encoding: .utf8), "a\n", "discarded change never lands")
        try Expect.true(
            try events(reviewSession.rawValue).contains(.mutation_withdrawn),
            "the withdrawal is recorded"
        )
        let reviewCommands = try commands(reviewSession.rawValue)
        try Expect.true(
            reviewCommands.first?.hasPrefix("settings: ") == true
                && reviewCommands.first?.contains("autonomy auto_bounded_mutate") == true,
            "a turn traces the settings it runs with: \(reviewCommands)"
        )
        try Expect.true(
            reviewCommands.contains("discard staged review (1 unit) → discarded"),
            "the owner's decision is traced: \(reviewCommands)"
        )

        // On approval: the root agent's approved mutation publishes at once.
        let approving = try await host(replacing: "b.txt", with: "B\n", publication: .approval)
        let approveSession: AgentHost.Session.ID = "units-approve"
        _ = try await approving.start(.init(id: approveSession))
        let published = try await approving.submit(.init(
            session: approveSession, prompt: "Change b.", execution: execution
        ))
        try Expect.true(published.isCompleted, "approval run completes")
        try Expect.equal(try String(contentsOf: fileB, encoding: .utf8), "B\n", "approved change is on disk")
        try Expect.true(
            try events(approveSession.rawValue).contains(.mutation_published),
            "the publication is recorded"
        )

        try Expect.equal(try await approving.unreviewedChanges(approveSession), 1, "the written change is counted as unreviewed")

        // Written, then reviewed: the change awaits review on disk, does not
        // pop up at the run's end, and rolls back from its recorded pre-image.
        try Expect.true(
            try await approving.reviewCoordinatedMutations(session: approveSession, includingPublished: false) == nil,
            "a written change does not pop up a review at the run's end"
        )
        let written = try Expect.notNil(
            try await approving.reviewCoordinatedMutations(session: approveSession, includingPublished: true),
            "a written change awaits review"
        )
        try Expect.true(
            written.origins.count == 1 && written.origins[0].isPublished && written.origins[0].paths == ["b.txt"]
                && written.origins[0].difference?.isEmpty == false,
            "it is reviewed by its diff, marked as written"
        )
        _ = try await approving.decideCoordinatedMutations(
            reviewID: written.id,
            decisions: [written.origins[0].submissionID: .denied]
        )
        try Expect.equal(try String(contentsOf: fileB, encoding: .utf8), "b\n", "roll back restores the file")
        try Expect.equal(try await approving.unreviewedChanges(approveSession), 0, "nothing left to review")
        try Expect.true(
            try await approving.reviewCoordinatedMutations(session: approveSession, includingPublished: true) == nil,
            "a rolled-back change is reviewed"
        )

        // A change edited since cannot be rolled back alone; keeping it ends
        // its review, and nothing is blocked.
        let drifting = try await host(replacing: "b.txt", with: "B2\n", publication: .approval)
        let driftSession: AgentHost.Session.ID = "units-drift"
        _ = try await drifting.start(.init(id: driftSession))
        _ = try await drifting.submit(.init(session: driftSession, prompt: "Change b.", execution: execution))
        try "edited by hand\n".write(to: fileB, atomically: true, encoding: .utf8)
        let drifted = try Expect.notNil(
            try await drifting.reviewCoordinatedMutations(session: driftSession, includingPublished: true),
            "the written change awaits review"
        )
        var refused = false
        do {
            _ = try await drifting.decideCoordinatedMutations(
                reviewID: drifted.id,
                decisions: [drifted.origins[0].submissionID: .denied]
            )
        } catch AgentHost.Local.Failure.rollbackRefused(let files) {
            refused = files == ["b.txt"]
        }
        try Expect.true(refused, "a rollback over a later edit is refused, naming the file")
        try Expect.equal(try String(contentsOf: fileB, encoding: .utf8), "edited by hand\n", "nothing was overwritten")
        let again = try Expect.notNil(
            try await drifting.reviewCoordinatedMutations(session: driftSession, includingPublished: true),
            "a refused rollback leaves the change awaiting review"
        )
        _ = try await drifting.decideCoordinatedMutations(
            reviewID: again.id,
            decisions: [again.origins[0].submissionID: .approved]
        )
        try Expect.true(
            try await drifting.reviewCoordinatedMutations(session: driftSession, includingPublished: true) == nil,
            "keeping it ends its review"
        )
        try "b\n".write(to: fileB, atomically: true, encoding: .utf8)
        // Judged one by one: of two staged units, one publishes and one is discarded.
        let fileC = root.appendingPathComponent("c.txt")
        let fileD = root.appendingPathComponent("d.txt")
        try "c\n".write(to: fileC, atomically: true, encoding: .utf8)
        try "d\n".write(to: fileD, atomically: true, encoding: .utf8)
        func mutate(_ path: String, _ content: String) -> AgentResponse {
            .init(message: .init(role: .assistant, content: .init(blocks: [.call(FunctionCall(
                id: "units-\(path)",
                name: SystemIO.Tools.Mutate.identifier.rawValue,
                input: .object(["arguments": .object(["entries": .array([.object([
                    "kind": .string("replace_text"),
                    "path": .string(path),
                    "content": .string(content),
                ])])])])
            ))])), stopReason: .tool_use)
        }
        let done = AgentResponse(message: .init(role: .assistant, text: "done"), stopReason: .end_turn)
        let gateway = GatewayFlowScriptedModelGateway(bufferedResponses: [
            mutate("c.txt", "C\n"), done, mutate("d.txt", "D\n"), done,
        ])
        let judging = AgentHost.Local(
            runtime: try await AgenticRuntime(application: Agentic.application(.init(rawValue: "host-units-judged")) {
                tools { SystemIO.Tools.Mutate() }
                modelProvider(AgentHostLocalModelProvider(modelGateway: gateway))
            }),
            workspace: workspace,
            io: .blocking,
            mutations: .coordinated(StandardMutationCoordinator()),
            logs: logs,
            publication: .review
        )
        for (id, prompt) in [("units-judge-c", "Change c."), ("units-judge-d", "Change d.")] {
            let session = AgentHost.Session.ID(id)
            _ = try await judging.start(.init(id: session))
            _ = try await judging.submit(.init(session: session, prompt: prompt, execution: execution))
        }
        let both = try Expect.notNil(
            try await judging.reviewCoordinatedMutations(session: nil),
            "both units are reviewable together"
        )
        try Expect.equal(both.origins.count, 2, "one origin per unit")
        try Expect.true(
            both.origins.allSatisfy { $0.difference.map { !$0.isEmpty } ?? false },
            "each origin carries its own diff"
        )
        let originC = try Expect.notNil(both.origins.first { $0.paths == ["c.txt"] }, "c's origin")
        let originD = try Expect.notNil(both.origins.first { $0.paths == ["d.txt"] }, "d's origin")
        _ = try await judging.decideCoordinatedMutations(
            reviewID: both.id,
            decisions: [originC.submissionID: .approved, originD.submissionID: .denied]
        )
        try Expect.equal(try String(contentsOf: fileC, encoding: .utf8), "C\n", "the accepted unit publishes")
        try Expect.equal(try String(contentsOf: fileD, encoding: .utf8), "d\n", "the rejected unit never lands")
        try Expect.true(
            await judging.pendingCoordinatedMutationIDs().isEmpty,
            "nothing stays staged"
        )
        for session in ["units-judge-c", "units-judge-d"] {
            try Expect.true(
                try commands(session).contains("decide staged review: publish 1, discard 1, keep 0 → published 1 change"),
                "a per-origin decision is traced in each session it touches"
            )
        }
        return [.field("units", "review-discard, approval-publish, judged one by one")]
    }
}
