import Agentic
import AgenticPresentation
import AgenticRuntime
import AgenticSessions
import Foundation
import MCP
import Primitives

/// Asks for a tool approval through the MCP client (elicitation), so Agentic's
/// own gate decides and the person answers in the client's dialog. A client
/// without form elicitation gets no question and no approval: the call is denied.
///
/// Every decision is appended to the session's approval events when the
/// session stores them, as the conversation's approvals are.
public struct AgenticMCPApprovalChooser:
    AgenticApprovalChoosing
{
    public static let decisionField = "decision"

    public let session: MCPServerSession
    public let sessionID: String?
    public let approvals: (any AgentApprovalEventStore)?

    public init(
        session: MCPServerSession,
        sessionID: String?,
        approvals: (any AgentApprovalEventStore)?
    ) {
        self.session = session
        self.sessionID = sessionID
        self.approvals = approvals
    }

    public func choose(
        _ prompt: AgenticApprovalPrompt
    ) async throws -> AgenticHostConsole.Action {
        guard await session.supportsFormElicitation else {
            try await record(
                prompt,
                decision: .denied,
                summary: "Denied: the MCP client does not support elicitation."
            )

            return .deny
        }

        let answer = try await session.elicit(
            .init(
                message: Self.message(prompt),
                requestedSchema: Self.schema
            )
        )

        let action: AgenticHostConsole.Action
        let summary: String

        switch answer.action {
        case .accept where answer.content[Self.decisionField] == .string("approve"):
            action = .approve
            summary = "Approved through MCP elicitation."

        case .accept, .decline:
            action = .deny
            summary = "Denied through MCP elicitation."

        case .cancel:
            action = .stop_run
            summary = "Dismissed through MCP elicitation; the call stops."
        }

        try await record(
            prompt,
            decision: action == .approve ? .approved : .denied,
            summary: summary
        )

        return action
    }
}

public extension AgenticMCPApprovalChooser {
    /// One required choice with no default: accepting the form is not enough,
    /// the person picks approve or deny.
    static var schema: JSONValue {
        .object([
            "type": .string("object"),
            "properties": .object([
                decisionField: .object([
                    "type": .string("string"),
                    "title": .string("Decision"),
                    "enum": .array([.string("approve"), .string("deny")]),
                    "enumNames": .array([.string("Approve this call"), .string("Deny")]),
                ]),
            ]),
            "required": .array([.string(decisionField)]),
        ])
    }

    static func message(
        _ prompt: AgenticApprovalPrompt
    ) -> String {
        let preflight = prompt.preflight
        var lines = [
            "Agentic asks to run \(prompt.toolName) (risk: \(preflight.risk.rawValue)).",
            preflight.summary,
        ]

        if !preflight.sideEffects.isEmpty {
            lines.append(
                "Side effects: " + preflight.sideEffects.joined(separator: "; ")
            )
        }

        if !preflight.warnings.isEmpty {
            lines.append(
                "Warnings: " + preflight.warnings.joined(separator: "; ")
            )
        }

        if let input = prompt.functionCall?.input {
            lines.append(
                "Arguments: " + arguments(input)
            )
        }

        return lines
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    static func arguments(
        _ input: JSONValue,
        limit: Int = 2_000
    ) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        guard let data = try? encoder.encode(input),
              let text = String(data: data, encoding: .utf8)
        else {
            return "(unreadable)"
        }

        guard text.count > limit else {
            return text
        }

        return String(text.prefix(limit)) + "… (\(text.count) characters)"
    }
}

private extension AgenticMCPApprovalChooser {
    func record(
        _ prompt: AgenticApprovalPrompt,
        decision: ApprovalDecision,
        summary: String
    ) async throws {
        guard let approvals, let sessionID else {
            return
        }

        try await approvals.append(
            .init(
                sessionID: sessionID,
                kind: .approval_decision,
                iteration: 0,
                callID: prompt.functionCall?.id,
                toolName: prompt.toolName,
                decision: decision,
                summary: summary
            )
        )
    }
}
