import AgenticPresentation
import Primitives
import Agentic

public struct HostPendingCall: Sendable {
    public let runID: String
    package let path: String
    package let call: FunctionCall
    package let execution: ToolInvocation.Target?

    public init(
        runID: String,
        path: String,
        call: FunctionCall,
        execution: ToolInvocation.Target?
    ) {
        self.runID = runID
        self.path = path
        self.call = call
        self.execution = execution
    }
}

public actor HostPendingPlans {
    private var plansByRunID: [String: ToolPlan] = [:]
    private var runOrder: [String] = []
    private var documentsByRunID:
        [String: [AgenticHostConsole.Document]] = [:]

    public init() {}

    public func insert(
        _ plan: ToolPlan,
        runID: String
    ) {
        if plansByRunID[runID] == nil {
            runOrder.append(
                runID
            )
            documentsByRunID[runID] = []
        }

        plansByRunID[runID] = plan
    }

    package func plan(
        runID: String
    ) -> ToolPlan? {
        plansByRunID[runID]
    }

    package func call(
        runID: String,
        stepID: String
    ) -> HostPendingCall? {
        guard let plan = plansByRunID[runID] else {
            return nil
        }

        return Self.call(
            plan.root,
            runID: runID,
            stepID: stepID,
            path: "root"
        )
    }

    package func store(
        _ document: AgenticHostConsole.Document
    ) {
        guard plansByRunID[document.runID] != nil else {
            return
        }

        var documents = documentsByRunID[document.runID] ?? []

        if let index = documents.firstIndex(
            where: {
                $0.stepID == document.stepID
                    && $0.kind == document.kind
            }
        ) {
            documents[index] = document
        } else {
            documents.append(
                document
            )
        }

        documentsByRunID[document.runID] = documents
    }

    package func documents() -> [AgenticHostConsole.Document] {
        runOrder.flatMap { runID in
            documentsByRunID[runID] ?? []
        }
    }

    public func take(
        runID: String
    ) -> ToolPlan? {
        guard let plan = plansByRunID.removeValue(
            forKey: runID
        ) else {
            return nil
        }

        runOrder.removeAll {
            $0 == runID
        }
        documentsByRunID.removeValue(
            forKey: runID
        )

        return plan
    }

    package func restore(
        _ plan: ToolPlan,
        runID: String
    ) {
        insert(
            plan,
            runID: runID
        )
    }

    package func presentations() -> [AgenticHostConsole.Run] {
        runOrder.compactMap { runID in
            guard let plan = plansByRunID[runID] else {
                return nil
            }

            return Self.presentation(
                plan,
                runID: runID
            )
        }
    }
}

private extension HostPendingPlans {
    static func call(
        _ node: ToolPlan.Node,
        runID: String,
        stepID: String,
        path: String
    ) -> HostPendingCall? {
        switch node {
        case .call(
            let call,
            let execution,
            let onSuccess,
            let onFailure,
            let onDenied
        ):
            if call.id == stepID {
                return HostPendingCall(
                    runID: runID,
                    path: path,
                    call: call,
                    execution: execution
                )
            }

            return Self.call(
                onSuccess,
                runID: runID,
                stepID: stepID,
                path: "\(path).onSuccess"
            )
                ?? Self.call(
                    onFailure,
                    runID: runID,
                    stepID: stepID,
                    path: "\(path).onFailure"
                )
                ?? Self.call(
                    onDenied,
                    runID: runID,
                    stepID: stepID,
                    path: "\(path).onDenied"
                )

        case .sequence(let children):
            return Self.call(
                children,
                runID: runID,
                stepID: stepID,
                path: "\(path).sequence"
            )

        case .batch(let children):
            return Self.call(
                children,
                runID: runID,
                stepID: stepID,
                path: "\(path).batch"
            )
        }
    }

    static func call(
        _ nodes: [ToolPlan.Node],
        runID: String,
        stepID: String,
        path: String
    ) -> HostPendingCall? {
        for (index, node) in nodes.enumerated() {
            if let pending = Self.call(
                node,
                runID: runID,
                stepID: stepID,
                path: "\(path)[\(index)]"
            ) {
                return pending
            }
        }

        return nil
    }

    static func presentation(
        _ plan: ToolPlan,
        runID: String
    ) -> AgenticHostConsole.Run {
        AgenticHostConsole.Run(
            id: runID,
            title: plan.id,
            summary: "Awaiting execution policy.",
            state: .ready,
            steps: steps(
                plan.root,
                path: "root"
            )
        )
    }

    static func steps(
        _ node: ToolPlan.Node,
        path: String
    ) -> [AgenticHostConsole.Step] {
        switch node {
        case .call(
            let call,
            _,
            let onSuccess,
            let onFailure,
            let onDenied
        ):
            var result = [
                AgenticHostConsole.Step(
                    id: call.id,
                    title: call.name,
                    state: .pending
                ),
            ]

            result.append(
                contentsOf: steps(
                    onSuccess,
                    path: "\(path).onSuccess"
                )
            )
            result.append(
                contentsOf: steps(
                    onFailure,
                    path: "\(path).onFailure"
                )
            )
            result.append(
                contentsOf: steps(
                    onDenied,
                    path: "\(path).onDenied"
                )
            )

            return result

        case .sequence(let children):
            return steps(
                children,
                path: "\(path).sequence"
            )

        case .batch(let children):
            return steps(
                children,
                path: "\(path).batch"
            )
        }
    }

    static func steps(
        _ nodes: [ToolPlan.Node],
        path: String
    ) -> [AgenticHostConsole.Step] {
        nodes.enumerated().flatMap { index, node in
            steps(
                node,
                path: "\(path)[\(index)]"
            )
        }
    }
}
