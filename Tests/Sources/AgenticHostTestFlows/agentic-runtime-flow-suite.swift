import TestFlows
import AgenticIO

enum AgenticRuntimeFlowSuite {
    static let suite = TestSuite("agentic-runtime", title: "AgenticRuntime flow tests", tests: [
        Test(
            "interaction-contract",
            tags: [
                "agentic-runtime",
                "interaction",
                "suspension",
                "resume",
                "headless",
            ]
        ) {
            try await AgentInteractionContractFlowTesting
                .run()

            return []
        },
        Test(
            "tool-host-invocation",
            tags: [
                "agentic-host",
                "tool-host",
                "headless",
            ]
        ) {
            try AgenticToolHostInvocationRegression.run()

            return []
        },
        // Test(
        //     "application-realization",
        //     tags: [
        //         "agentic-runtime",
        //         "application",
        //         "realization",
        //     ]
        // ) {
        //     try await AgenticRuntimeFlowTesting
        //         .runApplicationRealization()
        // },
        Test(
            "application-tool-presentation",
            tags: [
                "agentic-runtime",
                "application",
                "tools",
                "inventory",
            ]
        ) {
            try await AgenticRuntimeFlowTesting
                .runToolPresentationRealization()
        },
        Test(
            "host-voice-input-provider",
            tags: [
                "agentic-host",
                "conversation",
                "voice",
                "provider",
                "composition",
            ]
        ) {
            try await AgenticRuntimeFlowTesting
                .runVoiceInputProvider()
        },
        Test(
            "command-shell-parser",
            tags: ["agentic-command-line", "shell", "headless"]
        ) {
            try AgenticRunShellFlowTesting.run()
            return []
        },
        Test(
            "host-session-services",
            tags: ["agentic-host", "session", "services", "dependency-injection"]
        ) {
            try await AgenticHostSessionServicesFlow.run()
        },
        Test(
            "host-parity",
            tags: [
                "agentic-runtime",
                "host",
                "parity",
            ]
        ) {
            try await AgenticRuntimeFlowTesting
                .runHostParity()
        },
        Test(
            "host-program-invocation",
            tags: [
                "agentic-host",
                "program",
                "capabilities",
                "invocation",
                "transport",
                "realization",
            ]
        ) {
            try await AgenticRuntimeFlowTesting
                .runHostProgramInvocation()
        },
        Test(
            "host-program-coordinated-mutations",
            tags: ["agentic-host", "program", "mutations", "coordinated"]
        ) {
            try await AgenticRuntimeFlowTesting
                .runCoordinatedProgramMutations()
        },
        Test(
            "workspace-selection-ingress",
            tags: [
                "agentic-runtime",
                "workspace",
                "selection",
                "arguments",
                "authority",
            ]
        ) {
            try AgenticRuntimeFlowTesting
                .runWorkspaceSelectionIngress()
        },
        Test(
            "workspace-resource-resolution",
            tags: [
                "agentic-runtime",
                "resource",
                "resolution",
                "workspace",
            ]
        ) {
            try await AgenticRuntimeFlowTesting
                .runWorkspaceResourceResolution()
        },
        Test(
            "host-output-documents",
            tags: [
                "agentic-runtime",
                "host",
                "projection",
                "stdout",
                "stderr",
            ]
        ) {
            try AgenticRuntimeHostProjectionFlowTesting
                .runOutputDocuments()
        },
        Test(
            "host-delegated-approval-documents",
            tags: [
                "agentic-runtime",
                "host",
                "projection",
                "approval",
            ]
        ) {
            try AgenticRuntimeHostProjectionFlowTesting
                .runDelegatedApprovalDocuments()
        },
        Test(
            "host-delegation-tree",
            tags: [
                "agentic-runtime",
                "host",
                "projection",
                "delegation",
            ]
        ) {
            try AgenticRuntimeHostProjectionFlowTesting
                .runDelegationTree()
        },
        Test(
            "host-suspension-state-projection",
            tags: [
                "agentic-runtime",
                "host",
                "projection",
                "suspension",
                "recovery",
                "resume",
            ]
        ) {
            try AgenticRuntimeHostProjectionFlowTesting
                .runSuspensionStateProjection()
        },
        Test(
            "host-empty-output-documents",
            tags: [
                "agentic-runtime",
                "host",
                "projection",
                "stdout",
                "stderr",
                "empty",
            ]
        ) {
            try AgenticRuntimeHostProjectionFlowTesting
                .runEmptyOutputDocuments()
        },
        Test(
            "host-ready-documents",
            tags: [
                "agentic-runtime",
                "host",
                "pending",
                "preflight",
                "diff",
                "safety",
            ]
        ) {
            try await AgenticRuntimePendingDocumentFlowTesting
                .runReadyDocuments()
        },
        Test(
            "host-authored-timeline",
            tags: [
                "agentic-runtime",
                "host",
                "projection",
                "tool-plan",
                "single-step",
                "paused",
            ]
        ) {
            try AgenticRuntimeHostAuthoredTimelineFlowTesting
                .runPausedFutureStepProjection()
        },
        Test(
            "host-authored-branch-timeline",
            tags: [
                "agentic-runtime",
                "host",
                "projection",
                "tool-plan",
                "branch",
                "timeline",
                "history",
            ]
        ) {
            try AgenticRuntimeHostAuthoredTimelineFlowTesting
                .runActivatedFailureBranchProjection()
        },
        Test(
            "host-authored-resume",
            tags: [
                "agentic-runtime",
                "host",
                "tool-plan",
                "single-step",
                "resume",
                "selection",
            ]
        ) {
            try await AgenticRuntimeHostAuthoredResumeFlowTesting
                .runResumeNextAuthoredOperation()
        },
        Test(
            "host-review-boundary",
            tags: [
                "agentic-runtime",
                "host",
                "approval",
                "preflight",
                "diff",
                "single-step",
                "safety",
                "end-to-end",
            ]
        ) {
            try await AgenticRuntimePendingDocumentFlowTesting
                .runReviewBoundary()
        },
        Test(
            "host-status-diagnostics",
            tags: [
                "agentic-runtime",
                "host",
                "status",
                "diagnostic",
                "persistence",
            ]
        ) {
            try await AgenticRuntimeHostStatusFlowTesting
                .runPersistentFailureStatus()
        },
        Test(
            "host-run-copy",
            tags: [
                "agentic-runtime",
                "host",
                "copy",
                "input",
                "output",
                "bridge",
                "retention",
            ]
        ) {
            try await AgenticRuntimeHostRunCopyFlowTesting
                .runRetainedInputAndBridgeOutput()
        },
        Test(
            "tool-plan-deferred-pause",
            tags: [
                "agentic-runtime",
                "tool-plan",
                "execution-policy",
                "continuous",
                "pause",
                "boundary",
            ]
        ) {
            try await AgenticRuntimeToolPlanFlowTesting
                .runDeferredPause()
        },
        Test(
            "tool-plan-single-step-resolution-policy",
            tags: [
                "agentic-runtime",
                "tool-plan",
                "execution-policy",
                "single-step",
                "recovery",
                "boundary",
            ]
        ) {
            try await AgenticRuntimeToolPlanFlowTesting
                .runSingleStepResolutionPolicy()
        },
        Test(
            "tool-plan-recovery-retry",
            tags: [
                "agentic-runtime",
                "tool-plan",
                "recovery",
                "retry",
                "memory",
            ]
        ) {
            try await AgenticRuntimeToolPlanFlowTesting
                .runRecoveryThenRetry()
        },
        Test(
            "tool-plan-recovery-skip",
            tags: [
                "agentic-runtime",
                "tool-plan",
                "recovery",
                "skip",
                "memory",
            ]
        ) {
            try await AgenticRuntimeToolPlanFlowTesting
                .runRecoveryThenSkip()
        },
        Test(
            "tool-plan-recovery-hierarchy",
            tags: [
                "agentic-runtime",
                "tool-plan",
                "recovery",
                "hierarchy",
                "gating",
            ]
        ) {
            try await AgenticRuntimeToolPlanFlowTesting
                .runRecoveryHierarchyAndGating()
        },
        Test(
            "adapter-stream-supported",
            tags: ["agentic-runtime", "adapter", "stream", "offline"]
        ) {
            try await AgenticRuntimeGatewayFlowTesting
                .runGatewayStreamSupported()
        },
        Test(
            "adapter-tool-loop",
            tags: ["agentic-runtime", "adapter", "tool-use", "stream", "offline"]
        ) {
            try await AgenticRuntimeGatewayFlowTesting
                .runGatewayToolLoop()
        },
        Test(
            "adapter-scratchpad-tool",
            tags: ["agentic-runtime", "adapter", "tool-use", "scratchpad", "offline"]
        ) {
            try await AgenticRuntimeGatewayFlowTesting
                .runGatewayScratchpadTool()
        },
        Test(
            "adapter-scratchpad-read-write-loop",
            tags: ["agentic-runtime", "adapter", "tool-use", "scratchpad", "loop", "offline"]
        ) {
            try await AgenticRuntimeGatewayFlowTesting
                .runGatewayScratchpadReadWriteLoop()
        },



        Test(
            "native-tool-invocation-lifecycle",
            tags: [
                "agentic-runtime",
                "tools",
                "resolver",
                "native",
                "approval",
                "discovery",
                "checkpoint",
            ]
        ) {
            try await AgenticRuntimeFlowTesting
                .runNativeToolInvocationLifecycle()
        },
        Test(
            "tool-exposure-resolver",
            tags: [
                "agentic-runtime",
                "tools",
                "exposure",
                "resolver",
                "visibility",
                "selection",
                "discovery",
            ]
        ) {
            try await AgenticRuntimeToolExposureFlowTesting
                .runResolverSemantics()
        },
        Test(
            "tool-exposure-runtime-explicit",
            tags: [
                "agentic-runtime",
                "tools",
                "exposure",
                "explicit",
                "enforcement",
            ]
        ) {
            try await AgenticRuntimeToolExposureFlowTesting
                .runExplicitEnforcement()
        },
        Test(
            "tool-exposure-runtime-visible-discovery",
            tags: [
                "agentic-runtime",
                "tools",
                "exposure",
                "visibility",
                "discovery",
            ]
        ) {
            try await AgenticRuntimeToolExposureFlowTesting
                .runVisibleDiscovery()
        },
        Test(
            "tool-exposure-runtime-obligatory-discovery",
            tags: [
                "agentic-runtime",
                "tools",
                "exposure",
                "visibility",
                "discovery",
            ]
        ) {
            try await AgenticRuntimeToolExposureFlowTesting
                .runObligatoryDiscovery()
        },
        Test(
            "tool-exposure-runtime-approval-resume",
            tags: [
                "agentic-runtime",
                "tools",
                "exposure",
                "discovery",
                "approval",
                "checkpoint",
                "resume",
            ]
        ) {
            try await AgenticRuntimeToolExposureFlowTesting
                .runApprovalResumePersistence()
        },
        Test(
            "conversation-snapshot-stream",
            tags: ["agentic-runtime", "conversation"]
        ) {
            try await AgenticRuntimeConversationFlowTesting.runSnapshotStream()
        },
        Test(
            "conversation-runtime-session",
            tags: ["agentic-runtime", "conversation", "agent-runner", "tool-use", "host-console", "discovery"]
        ) {
            try await AgenticRuntimeConversationFlowTesting.run()
        },
        Test(
            "conversation-program-invocation",
            tags: [
                "agentic-host",
                "conversation",
                "program",
                "invocation",
                "presentation",
            ]
        ) {
            try await AgenticRuntimeConversationFlowTesting
                .runProgramInvocation()
        },
        Test(
            "conversation-program-approval-resume",
            tags: [
                "agentic-host",
                "conversation",
                "program",
                "approval",
                "suspension",
                "resume",
                "presentation",
            ]
        ) {
            try await AgenticRuntimeConversationFlowTesting
                .runProgramApprovalResume()
        },
        Test(
            "conversation-queued-submissions",
            tags: ["agentic-host", "conversation", "queue", "interrupt"]
        ) {
            try await AgenticRuntimeConversationFlowTesting
                .runQueuedSubmissions()
        },
        Test(
            "conversation-runtime-user-input-resume",
            tags: [
                "agentic-host",
                "conversation",
                "user-input",
                "suspension",
                "resume",
                "stale-interaction",
            ]
        ) {
            try await AgenticRuntimeConversationFlowTesting
                .runOrdinaryUserInputResume()
        },
        Test(
            "conversation-program-user-input-resume",
            tags: [
                "agentic-host",
                "conversation",
                "program",
                "user-input",
                "suspension",
                "resume",
                "presentation",
                "stale-interaction",
            ]
        ) {
            try await AgenticRuntimeConversationFlowTesting
                .runProgramUserInputResume()
        },
        Test(
            "conversation-runtime-recovered-tool-error",
            tags: [
                "agentic-runtime",
                "conversation",
                "agent-runner",
                "tools",
                "exposure",
                "recovery",
                "host-console",
                "observability",
            ]
        ) {
            try await AgenticRuntimeConversationFlowTesting
                .runRecoveredToolErrorProjection()
        },
        Test(
            "conversation-runtime-failed-run",
            tags: [
                "agentic-runtime",
                "conversation",
                "agent-runner",
                "failure",
                "checkpoint",
                "host-console",
                "observability",
            ]
        ) {
            try await AgenticRuntimeConversationFlowTesting
                .runFailureObservability()
        },
        Test(
            "conversation-runtime-live-state",
            tags: [
                "agentic-runtime",
                "conversation",
                "agent-runner",
                "streaming",
                "observability",
                "live-state",
            ]
        ) {
            try await AgenticRuntimeConversationFlowTesting
                .runLiveStateObservation()
        },




        Test(
            "agent-host-local-coordinated-session-ownership",
            tags: ["agentic-host", "mutation", "coordination", "session", "participant"]
        ) {
            try await AgentHostLocalFlowTesting.runCoordinatedSessionOwnership()
        },
        Test(
            "agent-host-local-coordinated-publication-units",
            tags: ["agentic-host", "mutation", "coordination", "publication", "log"]
        ) {
            try await AgentHostLocalFlowTesting.runCoordinatedPublicationUnits()
        },
        Test(
            "agent-host-local-workspace-commands",
            tags: ["agentic-host", "workspace", "operator", "log"]
        ) {
            try await AgentHostLocalFlowTesting.runWorkspaceCommands()
        },
        Test(
            "agent-host-local-ask-access",
            tags: ["agentic-host", "workspace", "ask", "interaction"]
        ) {
            try await AgentHostLocalFlowTesting.runAskAccess()
        },
        Test(
            "agent-host-local-direct-inference",
            tags: ["agentic-host", "inference", "adapters", "operator"]
        ) {
            try await AgentHostLocalFlowTesting.runDirectInference()
        },
        Test(
            "agent-host-local-immediate-mutation-policy",
            tags: ["agentic-host", "mutation", "immediate", "session"]
        ) {
            try await AgentHostLocalFlowTesting.runImmediateMutationPolicy()
        },
        Test(
            "agent-host-local-service",
            tags: [
                "agentic-host",
                "local",
                "service",
                "headless",
                "observe",
                "transcript",
            ]
        ) {
            try await AgentHostLocalFlowTesting
                .runService()
        },
        Test(
            "agent-host-local-primary-agent-defaults",
            tags: [
                "agentic-host",
                "agent",
                "capabilities",
                "local",
                "model-selection",
                "launch",
            ]
        ) {
            try await AgentHostLocalFlowTesting
                .runPrimaryAgentDefaults()
        },
        Test(
            "agent-host-local-selected-agent-sessions",
            tags: [
                "agentic-host", "agent", "session", "selection",
                "authorization", "model-selection", "concurrency",
            ]
        ) {
            try await AgentHostLocalFlowTesting.runSelectedAgentSessions()
        },
        Test(
            "agent-host-interruption-settles-active-tool",
            tags: ["agentic-host", "interruption", "tool", "settlement", "concurrency"]
        ) {
            try await AgentHostLocalFlowTesting.runUrgentInterruptionSettlesActiveTool()
        },
        Test(
            "agent-host-interruption-settles-direct-program",
            tags: ["agentic-host", "interruption", "program", "settlement"]
        ) {
            try await AgentHostLocalFlowTesting.runUrgentInterruptionSettlesDirectProgram()
        },
        Test(
            "agent-host-conversation-work-ownership",
            tags: [
                "agentic-host", "conversation", "work", "concurrency",
                "selection", "lifetime",
            ]
        ) {
            try await AgentHostLocalFlowTesting.runConversationWorkOwnership()
        },
        Test(
            "agentic-work-console-sessions",
            tags: ["agentic-host", "work", "conversation", "concurrency", "selection"]
        ) {
            try await AgentHostLocalFlowTesting.runWorkConsoleSessions()
        },
        Test(
            "conversation-reveal",
            tags: ["agentic-host", "conversation", "sensitivity"]
        ) {
            try await AgentHostLocalFlowTesting.runConversationReveal()
        },
        Test(
            "conversation-change-projection",
            tags: ["agentic-host", "context", "conversation"]
        ) {
            try await AgentHostLocalFlowTesting.runConversationChangeProjection()
        },
        Test(
            "agent-host-local-semantic-model-selection",
            tags: [
                "agentic-host",
                "agentic-models",
                "constraints",
                "local",
                "model-selection",
                "preferences",
                "routing",
            ]
        ) {
            try await AgentHostLocalFlowTesting
                .runSemanticModelSelection()
        },
        Test(
            "agent-host-local-approval-resume",
            tags: [
                "agentic-host",
                "local",
                "service",
                "approval",
                "interaction",
                "resume",
                "headless",
            ]
        ) {
            try await AgentHostLocalFlowTesting
                .runApprovalResume()
        },
        Test(
            "agent-host-local-conversation-definitions",
            tags: [
                "agentic-host",
                "local",
                "capabilities",
                "discovery",
                "cache",
            ]
        ) {
            try await AgentHostLocalFlowTesting
                .runConversationDefinitions()
        },
        Test(
            "agent-host-local-reviewing-session",
            tags: [
                "agentic-host",
                "local",
                "sessions",
                "retrospective",
            ]
        ) {
            try await AgentHostLocalFlowTesting
                .runReviewingSession()
        },
        Test(
            "agent-host-local-supersede-approval",
            tags: ["agentic-host", "supersession", "approval", "regression"]
        ) {
            try await AgentHostLocalFlowTesting.runSuspendedApprovalSupersession()
        },
        Test(
            "agent-host-local-exclusive-admission",
            tags: ["agentic-host", "submission", "concurrency", "regression"]
        ) {
            try await AgentHostLocalFlowTesting.runConcurrentSubmissionAdmission()
        },
        Test(
            "agent-host-local-workspace-access-activation",
            tags: [
                "agentic-host",
                "local",
                "workspace",
                "path-grant",
                "lease",
                "approval",
                "resume",
                "turn",
            ]
        ) {
            try await AgentHostLocalFlowTesting
                .runWorkspaceAccessActivation()
        },
    ])
}
