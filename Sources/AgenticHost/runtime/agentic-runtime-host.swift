import Agentic
import AgenticPresentation
import AgenticRuntime
import Workspace
import Foundation
import IO

public extension AgenticRuntime {
    func host(
        workspace:
            AgenticRuntimeWorkspaceConfiguration,
        sessionID: String? = nil,
        workspaceExecution: WorkspaceExecution = .init(io: .blocking, mutations: .immediate),
        metadata: [String: String] = [:],
        approvalHandler: (any ToolApprovalHandler)? = nil,
        services: CapabilityServices = .init()
    ) throws -> AgenticToolHost {
        try makeHost(
            workspace: AgenticRuntimeWorkspace.resolve(
                workspace
            ),
            sessionID: sessionID,
            workspaceExecution: workspaceExecution,
            metadata: metadata,
            approvalHandler: approvalHandler,
            services: services
        )
    }

    func host(
        workspacePath: String? = nil,
        sessionID: String? = nil,
        workspaceExecution: WorkspaceExecution = .init(io: .blocking, mutations: .immediate),
        metadata: [String: String] = [:],
        approvalHandler: (any ToolApprovalHandler)? = nil,
        services: CapabilityServices = .init()
    ) throws -> AgenticToolHost {
        let workspace: Workspace?

        if let workspacePath {
            workspace = try AgenticRuntimeWorkspace.resolve(
                workspacePath
            )
        } else {
            workspace = nil
        }

        return try makeHost(
            workspace: workspace,
            sessionID: sessionID,
            workspaceExecution: workspaceExecution,
            metadata: metadata,
            approvalHandler: approvalHandler,
            services: services
        )
    }
}

private extension AgenticRuntime {
    func makeHost(
        workspace: Workspace?,
        sessionID: String?,
        workspaceExecution: WorkspaceExecution,
        metadata: [String: String],
        approvalHandler: (any ToolApprovalHandler)?,
        services: CapabilityServices
    ) throws -> AgenticToolHost {
        return AgenticToolHost(
            registry: tools.using(services: services),
            policy: ToolExecutionPolicy(
                autonomyMode: .auto_observe
            ),
            workspace: try workspace?.context(execution: workspaceExecution),
            sessionID: sessionID,
            approvalHandler: approvalHandler
        )
    }
}

public enum AgenticHostApprovalError:
    Error,
    Sendable,
    LocalizedError
{
    case stoppedRun

    public var errorDescription: String? {
        switch self {
        case .stoppedRun:
            return "The run was stopped from the approval picker."
        }
    }
}

public struct AgenticHostApprovalHandler:
    ToolApprovalHandler
{
    public let chooser: any AgenticApprovalChoosing

    public init(
        chooser: any AgenticApprovalChoosing
    ) {
        self.chooser = chooser
    }

    public static func wrapping(
        chooser: (any AgenticApprovalChoosing)?
    ) -> (any ToolApprovalHandler)? {
        guard let chooser else {
            return nil
        }

        return Self(
            chooser: chooser
        )
    }

    public func decide(
        on review: ToolInvocation.Review
    ) async throws -> ApprovalDecision {
        try await decide(
            AgenticApprovalPrompt(
                review: review
            )
        )
    }

    public func decide(
        on preflight: ToolPreflight,
        requirement: ApprovalRequirement
    ) async throws -> ApprovalDecision {
        try await decide(
            AgenticApprovalPrompt(
                preflight: preflight,
                requirement: requirement
            )
        )
    }

    private func decide(
        _ prompt: AgenticApprovalPrompt
    ) async throws -> ApprovalDecision {
        if prompt.requirement.isDenied {
            return .denied
        }

        if !prompt.requirement.requiresHumanReview {
            return .approved
        }

        switch try await chooser.choose(
            prompt
        ) {
        case .approve:
            return .approved

        case .deny:
            return .denied

        case .skip:
            return .skipped

        case .stop_run:
            throw AgenticHostApprovalError.stoppedRun

        default:
            // Inspecting and actions outside an approval leave it to a person.
            return .needs_human
        }
    }
}
