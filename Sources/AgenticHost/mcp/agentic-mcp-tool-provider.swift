import Agentic
import AgenticRuntime
import Foundation
import JSONRPC
import MCP
import Primitives

/// Offers an Agentic tool host's model-facing tools to an MCP client. Calls go
/// through the host's governed invocation (preflight, policy, approval), with
/// approvals asked through the client by `AgenticMCPApprovalChooser`.
public struct AgenticMCPToolProvider:
    MCPToolProvider
{
    public let host: AgenticToolHost
    /// Domain names whose tools are offered (`mail` offers `mail_…`); empty offers all.
    public let domains: [String]
    public let approvals: (any AgentApprovalEventStore)?

    public init(
        host: AgenticToolHost,
        domains: [String] = [],
        approvals: (any AgentApprovalEventStore)? = nil
    ) {
        self.host = host
        self.domains = domains
        self.approvals = approvals
    }

    public func tools(
        in session: MCPServerSession
    ) async throws -> [MCPTool] {
        offered.compactMap { entry in
            guard let schema = entry.semanticInputSchema else {
                return nil
            }

            return MCPTool(
                name: entry.identifier.rawValue,
                description: entry.description,
                inputSchema: schema.jsonvalue,
                annotations: .init(
                    readOnlyHint: !entry.risk.isMutating,
                    destructiveHint: entry.risk.isMutating ? true : nil
                )
            )
        }
    }

    public func call(
        _ name: String,
        arguments: [String: JSONValue],
        in session: MCPServerSession
    ) async throws -> MCPCallToolResult {
        guard offered.contains(where: { $0.identifier.rawValue == name }) else {
            throw JSONRPCError.invalidParams(
                "Unknown or unoffered tool '\(name)'."
            )
        }

        let approving = host.approving(
            with: AgenticHostApprovalHandler(
                chooser: AgenticMCPApprovalChooser(
                    session: session,
                    sessionID: host.sessionID,
                    approvals: approvals
                )
            )
        )

        let envelope: AgenticToolHostEnvelope

        do {
            envelope = try await approving.invoke(
                FunctionCall(
                    id: "mcp-" + UUID().uuidString,
                    name: name,
                    input: .object(arguments)
                )
            )
        } catch AgenticHostApprovalError.stoppedRun {
            return .text(
                "The approval was dismissed in the client; the call did not run.",
                isError: true
            )
        } catch {
            return .text(
                "Agentic refused or failed the call: \(error.localizedDescription)",
                isError: true
            )
        }

        guard let invocation = envelope.invocation else {
            return .text("Agentic returned no invocation result.", isError: true)
        }

        return Self.result(invocation)
    }
}

public extension AgenticMCPToolProvider {
    /// Model-facing, not forbidden, and within the domain filter.
    var offered: [ToolRegistryInspectionEntry] {
        host.registry.inspect().tools.filter { entry in
            guard entry.isModelFacing, entry.risk != .forbidden else {
                return false
            }

            guard !domains.isEmpty else {
                return true
            }

            let identifier = entry.identifier.rawValue

            return domains.contains { identifier.hasPrefix($0 + "_") }
        }
    }

    static func result(
        _ invocation: ToolInvocation.Result
    ) -> MCPCallToolResult {
        switch invocation.outcome {
        case .executed(let execution):
            let response = execution.result

            return .text(
                response.text ?? text(response.output),
                isError: response.isError
            )

        case .denied:
            return .text(
                "Denied by Agentic's approval gate: \(invocation.review.preflight.summary)",
                isError: true
            )

        case .skipped:
            return .text("Skipped.", isError: true)

        case .interrupted(let interruption):
            return .text("Interrupted: \(interruption)", isError: true)
        }
    }

    static func text(
        _ value: JSONValue
    ) -> String {
        if case .string(let text) = value {
            return text
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        guard let data = try? encoder.encode(value),
              let text = String(data: data, encoding: .utf8)
        else {
            return ""
        }

        return text
    }
}
