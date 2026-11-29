import AgenticPresentation

package struct HostActivity:
    Sendable,
    Hashable
{
    package var runID: String?
    package var stepID: String?
    package var label: String

    package init(
        runID: String? = nil,
        stepID: String? = nil,
        label: String
    ) {
        self.runID = runID
        self.stepID = stepID
        self.label = label
    }

    package static let load = HostActivity(
        label: "loading ToolPlan"
    )

    package static func action(
        _ action: AgenticHostConsole.Action,
        runID: String,
        stepID: String
    ) -> HostActivity {
        let label: String

        switch action {
        case .approve:
            label = "applying approval"

        case .deny:
            label = "applying denial"

        case .skip:
            label = "skipping step"

        case .grant_for_turn:
            label = "granting workspace access for turn"

        case .grant_for_session:
            label = "granting workspace access for session"

        case .continue_run:
            label = "continuing run"

        case .stop_run:
            label = "stopping run"

        case .retry:
            label = "retrying step"

        case .create_fix_branch:
            label = "starting recovery"

        case .run_limit_continue:
            label = "continuing run with updated limit"

        case .run_limit_unlimited:
            label = "continuing run without iteration limit"

        case .run_limit_stop:
            label = "stopping run at limit"

        case .compact_and_continue:
            label = "compacting, then continuing"

        case .publish:
            label = "publishing staged changes"

        case .discard:
            label = "discarding staged changes"

        case .keep:
            label = "keeping written changes"

        case .roll_back:
            label = "rolling back written changes"

        case .inspect_details:
            label = "inspecting details"

        case .show_diff:
            label = "showing diff"
        }

        return HostActivity(
            runID: runID,
            stepID: stepID,
            label: label
        )
    }

    package func note(
        frame: Int
    ) -> String {
        let frames = [
            "⠋",
            "⠙",
            "⠹",
            "⠸",
            "⠼",
            "⠴",
            "⠦",
            "⠧",
            "⠇",
            "⠏",
        ]

        return "\(frames[frame % frames.count]) \(label)"
    }

    package func project(
        _ source: AgenticHostConsole.Snapshot
    ) -> AgenticHostConsole.Snapshot {
        guard let runID else {
            return source
        }

        var snapshot = source

        snapshot.interruptions.removeAll {
            $0.runID == runID
        }

        guard let runIndex = snapshot.runs.firstIndex(
            where: {
                $0.id == runID
            }
        ) else {
            return snapshot
        }

        snapshot.runs[runIndex].state = .active

        if let stepID,
           let stepIndex = snapshot.runs[runIndex].steps.firstIndex(
            where: {
                $0.id == stepID
            }
           ) {
            snapshot.runs[runIndex].steps[stepIndex].state = .active
        }

        return snapshot
    }
}

public actor HostWork {
    private var activity: HostActivity?
    private var completion: String?
    private var pausePendingRunIDs: Set<String> = []
    private var statuses: [AgenticHostConsole.Status] = []
    private var nextStatusID = 1

    public init() {
    }

    package func begin(
        _ activity: HostActivity
    ) -> Bool {
        guard self.activity == nil,
              completion == nil else {
            return false
        }

        self.activity = activity
        return true
    }

    public func begin(
        runID: String? = nil,
        stepID: String? = nil,
        label: String
    ) -> Bool {
        begin(
            HostActivity(
                runID: runID,
                stepID: stepID,
                label: label
            )
        )
    }

    package func current() -> HostActivity? {
        activity
    }

    package func markPausePending(
        runID: String
    ) -> Bool {
        guard activity?.runID == runID else {
            return false
        }

        pausePendingRunIDs.insert(
            runID
        )
        return true
    }

    public func project(
        _ source: AgenticHostConsole.Snapshot
    ) -> AgenticHostConsole.Snapshot {
        var snapshot = activity?.project(
            source
        ) ?? source

        for runID in pausePendingRunIDs {
            guard let runIndex = snapshot.runs.firstIndex(
                where: {
                    $0.id == runID
                }
            ) else {
                continue
            }

            snapshot.runs[runIndex].state = .pause_pending
        }

        snapshot.statuses.append(
            contentsOf: statuses
        )
        return snapshot
    }

    package func finish(
        _ note: String
    ) {
        if let runID = activity?.runID {
            pausePendingRunIDs.remove(
                runID
            )
        }

        activity = nil
        completion = note
    }

    public func recordStatus(
        _ body: String,
        title: String,
        summary: String = "host operation",
        runID: String? = nil,
        stepID: String? = nil
    ) -> String {
        let status = AgenticHostConsole.Status(
            id: "host-status-\(nextStatusID)",
            runID: runID,
            stepID: stepID,
            tone: .failure,
            title: title,
            summary: summary,
            body: body
        )

        nextStatusID += 1
        statuses.append(
            status
        )

        return "\(title) · Status available"
    }

    public func fail(
        _ body: String,
        title: String = "Execution attempt failed"
    ) {
        let failedActivity = activity
        let note = recordStatus(
            body,
            title: title,
            summary: failedActivity?.label ?? "host operation",
            runID: failedActivity?.runID,
            stepID: failedActivity?.stepID
        )

        finish(
            note
        )
    }

    public func takeCompletion() -> String? {
        guard let completion else {
            return nil
        }

        self.completion = nil
        return completion
    }
}
