import Agentic
import AgenticCommandLine
import AgenticConfiguration
import AgenticHost
import AgenticRuntime
import Arguments
import Foundation
import IO

/// Interactive host command group; headless manifest, bridge and mcp reuse their
/// original command implementations and authorization contracts.
public enum AgenticTUIHostCommand<
    Application: AgenticApplicationProviding
>: ArgumentCommand {
    public static var name: String { "host" }
    public static var defaultChild: Console.Type { Console.self }

    public static var children: [ArgumentCommandType] {
        [
            Console.self,
            Help.self,
            Serve.self,
            Status.self,
            AgenticHostCommand<Application>.Manifest.self,
            AgenticHostCommand<Application>.Bridge.self,
            AgenticHostCommand<Application>.MCPServe.self,
        ]
    }

    public enum Console:
        ParsedArgumentCommand
    {
        public typealias Options = HostOptions

        public static var name: String {
            "console"
        }

        public static func run(
            _ options: Options,
            invocation: ParsedInvocation
        ) async throws {
            _ = invocation

            let runtime = try await AgenticRuntime.resolve(
                Application.self
            )
            let host = try runtime.host(
                workspace: options.workspace,
                sessionID: options.sessionID
            )

            try await HostConsole.run(
                host: host,
                context: options.workspace.path
            )
        }
    }

    /// Hosts a workspace's sessions for consoles that attach
    /// (`agentic conversation --attach`). Runs until it is stopped; the
    /// sessions live as long as it does and continue from their logs after.
    public enum Serve:
        ParsedArgumentCommand
    {
        public typealias Options = HostOptions

        public static var name: String {
            "serve"
        }

        public static func run(
            _ options: Options,
            invocation: ParsedInvocation
        ) async throws {
            _ = invocation

            let runtime = try await AgenticRuntime.resolve(
                Application.self
            )
            let (local, workspace) = try AgenticWorkConsole.localService(
                Application.self,
                runtime: runtime,
                workspace: options.workspace
            )
            let path = AgentHost.SocketPath.path(
                home: AgentHomeLocator().resolveHome(),
                workspace: workspace
            )
            try FileSystem.default.directory.create(
                URL(fileURLWithPath: path).deletingLastPathComponent()
            )
            let server = try AgentHost.SocketServer(
                service: local(),
                path: path
            )

            print("serving \(workspace)")
            print("on \(path)")
            await server.run()
        }
    }

    /// What the host serving a workspace holds: its sessions, as an
    /// attached console would see them.
    public enum Status:
        ParsedArgumentCommand
    {
        public typealias Options = HostOptions

        public static var name: String {
            "status"
        }

        public static func run(
            _ options: Options,
            invocation: ParsedInvocation
        ) async throws {
            _ = invocation

            let workspace = try AgenticRuntimeWorkspace.resolve(options.workspace)
            let root = workspace
                .root(identifier: workspace.defaultRootIdentifier ?? workspace.roots[0].id)
                .map(\.rootPath)
                ?? options.workspace.path
            let path = AgentHost.SocketPath.path(
                home: AgentHomeLocator().resolveHome(),
                workspace: root
            )
            let host = try AgentHost.Remote(path: path)
            defer { host.close() }

            let sessions = try await host.sessions()
            let capabilities = try await host.capabilities()
            print("host  \(path)")
            print("models  \(capabilities.models.count)")
            print("sessions  \(sessions.count)")
            for session in sessions {
                let messages = try await host.transcript(session.id).messages.count
                print(
                    "  \(session.id.rawValue)  \(session.agent?.rawValue ?? "-")  "
                        + "\(messages) messages"
                        + (session.interaction == nil ? "" : "  waiting on the owner")
                )
            }
        }
    }

    public enum Help: RunnableArgumentCommand {
        public static var name: String { "help" }

        public static func run(
            _ invocation: ParsedInvocation
        ) async throws {
            _ = invocation
            print(
                ArgumentHelpRenderer().render(
                    command: try AgenticTUIHostCommand<Application>.spec()
                )
            )
        }
    }
}
