import Agentic
import AgenticHost
import AgenticInterfaces
import AgenticLoa
import AgenticRuntime
import Arguments
import Foundation
import Primitives
import Readers
import Terminal

/// Loa goals from the terminal: `agentic loa run <goal>` writes a page (from `--file`) and
/// runs the goal through the same program the model calls (`LoaLang.Programs.Run`), with the
/// same goal store, so a run here and a run in a conversation share pages and ledger.
public enum AgenticLoaCommand<
    Application: AgenticApplicationProviding
>:
    ArgumentCommand
{
    public static var name: String {
        "loa"
    }

    public static var defaultChild: Help.Type {
        Help.self
    }

    public static var children: [ArgumentCommandType] {
        [
            Help.self,
            Run.self,
        ]
    }

    public enum Help:
        RunnableArgumentCommand
    {
        public static var name: String {
            "help"
        }

        public static func run(
            _ invocation: ParsedInvocation
        ) async throws {
            _ = invocation
            print(
                ArgumentHelpRenderer().render(
                    command: try AgenticLoaCommand<Application>.spec()
                )
            )
        }
    }

    public enum Run:
        ParsedArgumentCommand
    {
        public typealias Options = AgenticLoaRunOptions

        public static var name: String {
            "run"
        }

        public static func run(
            _ options: Options,
            invocation: ParsedInvocation
        ) async throws {
            _ = invocation

            var input: [String: JSONValue] = [
                "goal": .string(options.goal),
            ]
            if let file = options.file {
                let source = try TextFileReader(URL(fileURLWithPath: file)).read().text
                input["source"] = .string(source)
            }
            if let page = options.page {
                input["page"] = .string(page)
            }

            let approvalPicker: TerminalApprovalPicker?
            if Terminal.io.stdin.reconnect(to: .terminal) {
                approvalPicker = TerminalApprovalPicker()
            } else {
                approvalPicker = nil
            }

            let runtime = try await AgenticRuntime.resolve(Application.self)
            let workspace = try AgenticRuntimeWorkspace.resolve(options.workspace)
                .context(execution: .init(io: .blocking, mutations: .immediate))
            // Run from the terminal by Levi: trusted like a host-run program, so it may
            // invoke what is installed; reviews still go to the approval picker.
            let capability = CapabilityContext(
                workspace: workspace,
                catalog: runtime.catalog,
                inspections: runtime.installed.capabilityInspections(),
                services: try AgenticSessionServices.resolve(
                    Application.self,
                    sessionID: options.sessionID
                )
            )
            let record = try await runtime.executeProgram(
                identifiedBy: LoaLang.Programs.Run.definition.identifier,
                input: .object(input),
                services: .init(
                    program: .init(
                        tools: GovernedProgramToolExecutor(
                            scope: .host,
                            registry: runtime.tools,
                            policy: .init(autonomyMode: .auto_observe),
                            context: capability,
                            approvalHandler: AgenticHostApprovalHandler.wrapping(
                                chooser: approvalPicker
                            )
                        ),
                        capability: capability
                    )
                ),
                metadata: [
                    "source": "agentic-loa-run",
                    // Pages written from the terminal are the person's, not the agent's.
                    LoaGoals.authorMetadataKey: ProcessInfo.processInfo.userName,
                ]
            )

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            if let output = record.output {
                print(String(decoding: try encoder.encode(output), as: UTF8.self))
            } else {
                print("\(record.outcome.rawValue): \(record.failure?.message ?? record.suspension.map { "\($0)" } ?? "")")
            }
        }
    }
}

public struct AgenticLoaRunOptions:
    Sendable,
    ArgumentParsed
{
    public typealias ArgumentPayload = Payload

    public let workspace: AgenticRuntimeWorkspaceConfiguration
    public let sessionID: String?
    public let goal: String
    public let page: String?
    public let file: String?

    public init(
        arguments: Payload
    ) throws {
        let goal = arguments.goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goal.isEmpty else {
            throw AgenticLoaCommandError.missingGoal
        }
        self.workspace = try arguments.workspace.configuration()
        self.sessionID = arguments.sessionID.flatMap { $0.isEmpty ? nil : $0 }
        self.goal = goal
        self.page = arguments.page
        self.file = arguments.file
    }

    public struct Payload:
        ArgumentGroup
    {
        @Group("workspace")
        public var workspace: AgenticRuntimeWorkspaceArguments

        @Arg(
            "goal",
            help: "The goal's title; a new title starts a new goal.",
            default: ""
        )
        public var goal: String

        @Opt(
            "file",
            help: "A page file (`page <name> { … }`) to write into the goal before it runs."
        )
        public var file: String?

        @Opt(
            "page",
            help: "The page to run (with --file: the page it holds). Only that page runs; earlier pages' bindings come from their last runs. Without it the whole goal runs."
        )
        public var page: String?

        @Opt(
            "session",
            help: "Session whose services the run uses."
        )
        public var sessionID: String?

        public init() {}
    }
}

public enum AgenticLoaCommandError:
    Error,
    LocalizedError,
    Sendable
{
    case missingGoal

    public var errorDescription: String? {
        switch self {
        case .missingGoal:
            "agentic loa run needs a goal: agentic loa run <goal> [--file page.loa]"
        }
    }
}
