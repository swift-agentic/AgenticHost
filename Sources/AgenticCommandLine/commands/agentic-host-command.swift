import Agentic
import AgenticHost
import AgenticInterfaces
import AgenticRuntime
import Arguments
import Clipboard
import Foundation
import JSONRPC
import MCP
import Terminal

public enum AgenticHostCommand<
    Application: AgenticApplicationProviding
>:
    ArgumentCommand
{
    public static var name: String {
        "host"
    }

    public static var defaultChild: Help.Type {
        Help.self
    }

    public static var children: [ArgumentCommandType] {
        [
            Help.self,
            Manifest.self,
            Bridge.self,
            MCPServe.self,
        ]
    }

    static func runtime() async throws -> AgenticRuntime {
        try await .resolve(
            Application.self
        )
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
                    command:
                        try AgenticHostCommand<Application>.spec()
                )
            )
        }
    }

    public enum Manifest:
        ParsedArgumentCommand
    {
        public typealias Options =
            AgenticRuntimeHostManifestOptions

        public static var name: String {
            "manifest"
        }

        public static func run(
            _ options: Options,
            invocation: ParsedInvocation
        ) async throws {
            _ = invocation

            let runtime = try await AgenticHostCommand<Application>
                .runtime()
            let host = try runtime.host(
                workspace: options.workspace,
                sessionID: options.sessionID
            )
            let text = try host
                .capabilityManifestText()

            if options.copy {
                guard Clipboard.system.write(
                    text
                ) else {
                    throw AgenticCommandLineError
                        .clipboardWriteFailed
                }

                return
            }

            print(
                text
            )
        }
    }

    public enum Bridge:
        ParsedArgumentCommand
    {
        public typealias Options =
            AgenticRuntimeHostBridgeOptions

        public static var name: String {
            "bridge"
        }

        public static func run(
            _ options: Options,
            invocation: ParsedInvocation
        ) async throws {
            _ = invocation

            let inputData: Data

            if options.standardInput {
                inputData =
                    try AgenticCommandLineIO
                        .readStandardInput()
            } else {
                guard let text = Clipboard.system.read(),
                      !text.trimmingCharacters(
                        in: .whitespacesAndNewlines
                      ).isEmpty
                else {
                    throw AgenticCommandLineError
                        .missingClipboardInput
                }

                inputData =
                    Data(
                        text.utf8
                    )
            }

            let approvalPicker: TerminalApprovalPicker?

            if Terminal.io.stdin.reconnect(
                to: .terminal
            ) {
                approvalPicker = TerminalApprovalPicker()
            } else {
                approvalPicker = nil
            }

            let runtime = try await AgenticHostCommand<Application>
                .runtime()
            let host = try runtime.host(
                workspace: options.workspace,
                sessionID: options.sessionID,
                approvalHandler: AgenticHostApprovalHandler.wrapping(
                    chooser: approvalPicker
                ),
                services: try AgenticSessionServices.resolve(
                    Application.self,
                    sessionID: options.sessionID
                )
            )
            let request =
                try host.decodeInvocationRequest(
                    inputData
                )
            let recoveryPicker: AgenticRuntimeToolPlanRecoveryPicker?

            if approvalPicker == nil {
                recoveryPicker = nil
            } else {
                recoveryPicker =
                    AgenticRuntimeToolPlanRecoveryPicker()
            }

            let envelope =
                try await AgenticRuntimeBridgeRecovery.execute(
                    request,
                    host: host,
                    picker: recoveryPicker
                )

            if options.standardInput {
                try AgenticCommandLineIO.write(
                    envelope
                )

                return
            }

            let text = try AgenticCommandLineIO.text(
                envelope
            )

            guard Clipboard.system.write(
                text
            ) else {
                throw AgenticCommandLineError
                    .clipboardWriteFailed
            }

            print(
                TerminalToolHostReceiptRenderer()
                    .render(
                        envelope,
                        copiedToClipboard: true
                    )
            )
        }
    }

    /// Serves the installed tools over MCP on standard input and output.
    /// Approvals are asked through the client's elicitation dialog; a client
    /// without it gets observe-only behaviour (anything needing approval is denied).
    public enum MCPServe:
        ParsedArgumentCommand
    {
        public typealias Options =
            AgenticRuntimeHostMCPOptions

        public static var name: String {
            "mcp"
        }

        public static func run(
            _ options: Options,
            invocation: ParsedInvocation
        ) async throws {
            _ = invocation

            let sessionID = options.sessionID
                ?? "mcp-" + UUID().uuidString.prefix(8).lowercased()
            let runtime = try await AgenticHostCommand<Application>
                .runtime()
            let host = try runtime.host(
                workspace: options.workspace,
                sessionID: sessionID,
                services: try AgenticSessionServices.resolve(
                    Application.self,
                    sessionID: sessionID
                )
            )

            let server = MCPServer(
                info: .init(
                    name: "agentic",
                    version: "1",
                    title: "Agentic"
                ),
                instructions: """
                Agentic's domain tools. Every call passes Agentic's own gate \
                (preflight, policy, approval); calls that need approval ask \
                the user through an elicitation dialog and are denied when \
                it is refused or unavailable.
                """,
                tools: AgenticMCPToolProvider(
                    host: host,
                    domains: options.domains,
                    approvals: approvalStore(
                        sessionID: sessionID
                    )
                )
            )

            try await server.run(
                transport: StandardIOTransport()
            )
        }

        /// Resolved at the first recorded decision, so a launch that decides
        /// nothing creates no session.
        static func approvalStore(
            sessionID: String
        ) -> any AgentApprovalEventStore {
            AgenticLazyApprovalEventStore(
                resolve: {
                    let bootstrap = Agentic.RuntimeBootstrapAPI()

                    return try bootstrap.stores(
                        for: try bootstrap.environment(),
                        sessionID: sessionID
                    ).approvalEventStore
                },
                onFailure: { error in
                    // Standard output carries only MCP frames.
                    fputs(
                        "agentic mcp: approvals are not recorded: \(error.localizedDescription)\n",
                        stderr
                    )
                }
            )
        }
    }
}
