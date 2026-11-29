import Agentic
import AgenticInterfaces
import AgenticPresentation
import Foundation
import TestFlows
import Terminal

struct TestFlowApprovalPicker: Sendable {
    var interaction: any TestFlowInteraction
    var presenter: (any AgenticRunPresenter)?

    init(
        interaction: any TestFlowInteraction,
        presenter: (any AgenticRunPresenter)? = nil
    ) {
        self.interaction = interaction
        self.presenter = presenter
    }

    func pick(
        _ prompt: AgenticApprovalPrompt
    ) async throws -> AgenticHostConsole.Action {
        try await presenter?.present(
            .approvalRequested(
                prompt
            )
        )

        while true {
            let choice = try await pickChoice(
                prompt
            )

            try await presenter?.present(
                .approvalChoice(
                    choice
                )
            )

            switch choice {
            case .inspect_details:
                renderDetails(
                    prompt
                )

            case .show_diff:
                renderDiff(
                    prompt
                )

            case .approve,
                 .deny,
                 .skip,
                 .stop_run:
                return choice
            }
        }
    }
}

private extension TestFlowApprovalPicker {
    func pickChoice(
        _ prompt: AgenticApprovalPrompt
    ) async throws -> AgenticHostConsole.Action {
        let choice: TestFlowChoice

        do {
            choice = try await interaction.choose(
                .init(
                    key: "approval-choice",
                    title: "\(prompt.title): \(prompt.toolName)",
                    summary: prompt.preflight.summary,
                    choices: AgenticHostConsole.Action.approval.map { choice in
                        TestFlowChoice(
                            id: choice.title,
                            title: choice.title,
                            summary: choice.summary
                        )
                    },
                    allowsCancel: true
                )
            )
        } catch let error as TestFlowInteractionError {
            if case .cancelled = error {
                return .stop_run
            }

            throw error
        }

        if let approvalChoice = AgenticHostConsole.Action.approval.first(where: { $0.title == choice.id }) {
            return approvalChoice
        }

        if let approvalChoice = AgenticHostConsole.Action.approval.first(where: { $0.id == choice.id }) {
            return approvalChoice
        }

        throw TestFlowInteractionError.unknown_choice(
            key: "approval-choice",
            value: choice.id,
            available: AgenticHostConsole.Action.approval.map(\.title)
        )
    }

    func renderDetails(
        _ prompt: AgenticApprovalPrompt
    ) {
        let document = prompt.preflight.inspectionDocument(
            title: "Staged intent details",
            toolName: prompt.toolName,
            callID: prompt.functionCall?.id,
            requirement: prompt.requirement
        )

        Terminal.write(
            AgenticTerminalInspectionRenderer.render(
                document,
                stream: .standardError,
                theme: .agentic,
                layout: .agentic
            ),
            to: .standardError
        )
    }

    func renderDiff(
        _ prompt: AgenticApprovalPrompt
    ) {
        guard let difference = prompt.preflight.preview.differences.first,
              !difference.isEmpty
        else {
            write(
                """

                no diff preview available

                """
            )

            return
        }

        let renderedDiff = AgenticMutationDifferenceRenderer.render(difference)

        guard !renderedDiff.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).isEmpty else {
            write(
                """

                \(difference.title ?? "diff preview")

                diff preview body was empty even though preflight reported a diff preview

                """
            )

            return
        }

        write(
            """

            \(difference.title ?? "diff preview")

            \(renderedDiff)

            """
        )
    }

    func write(
        _ text: String
    ) {
        fputs(
            text,
            stderr
        )
    }
}
