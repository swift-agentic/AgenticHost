import AgenticPresentation
import AgenticRuntime

public extension AgenticRun {
    init(
        _ result: AgentExecutor.Result
    ) {
        if let pendingApproval = result.pendingApproval {
            self.init(
                sessionID: result.sessionID,
                state: .awaiting_approval,
                toolName: pendingApproval.functionCall.name,
                summary: pendingApproval.preflight.summary
            )
            return
        }

        if result.isAwaitingUserInput {
            self.init(
                sessionID: result.sessionID,
                state: .awaiting_user_input
            )
            return
        }

        if let runLimit = result.pendingRunLimit {
            self.init(
                sessionID: result.sessionID,
                state: .awaiting_run_limit,
                summary: runLimit.summary
            )
            return
        }

        if result.isInterrupted {
            self.init(
                sessionID: result.sessionID,
                state: .interrupted,
                summary: "The run was stopped."
            )
            return
        }

        if result.isCompleted {
            self.init(
                sessionID: result.sessionID,
                state: .completed,
                body: result.response?.message.content.text
            )
            return
        }

        self.init(
            sessionID: result.sessionID,
            state: .active
        )
    }
}


public extension AgenticRunPresenter {
    func present(
        _ result: AgentExecutor.Result
    ) async throws {
        try await present(
            AgenticRun(
                result
            )
        )
    }
}
