import Agentic
import AgenticCommandLine
import AgenticConfiguration
import AgenticHost
import AgenticInterfaces
import AgenticRuntime
import Arguments
import Foundation
import IO
import Readers
import Surface
import Terminal

/// Views of what a serving host holds (`agentic host serve`), each its own
/// pane: the file changes and what waits on the owner, the activity of a
/// run, the Loa pages. A view shows; the host runs. Any number may be open
/// on one session, beside the chat or without it.
///
/// Without `--session` a view follows: the session that waits on the owner,
/// else the one a chat view has on screen, else the newest.
public enum AgenticViewCommand<
    Application: AgenticApplicationProviding
>: ArgumentCommand {
    public static var name: String { "view" }
    public static var defaultChild: Help.Type { Help.self }

    public static var children: [ArgumentCommandType] {
        [
            Help.self,
            Changes.self,
            Activity.self,
            Loa.self,
            Open.self,
        ]
    }

    public enum Help: RunnableArgumentCommand {
        public static var name: String { "help" }

        public static func run(
            _ invocation: ParsedInvocation
        ) async throws {
            _ = invocation
            print(
                ArgumentHelpRenderer().render(
                    command: try AgenticViewCommand<Application>.spec()
                )
            )
        }
    }

    /// Staged and unreviewed file changes as diffs, and what waits on the
    /// owner. Approvals are answered here as well as in the chat.
    public enum Changes: ParsedArgumentCommand {
        public typealias Options = HostOptions
        public static var name: String { "changes" }

        public static func run(
            _ options: Options,
            invocation: ParsedInvocation
        ) async throws {
            _ = invocation
            let host = try AgenticViews.host(options)
            defer { host.close() }
            try await AgenticViews.changes(host: host, pinned: options.sessionID)
        }
    }

    /// What a session's runs are doing, as it happens.
    public enum Activity: ParsedArgumentCommand {
        public typealias Options = HostOptions
        public static var name: String { "activity" }

        public static func run(
            _ options: Options,
            invocation: ParsedInvocation
        ) async throws {
            _ = invocation
            let host = try AgenticViews.host(options)
            defer { host.close() }
            try await AgenticViews.activity(host: host, pinned: options.sessionID)
        }
    }

    /// The Loa pages of this workspace's newest goal, as files.
    public enum Loa: ParsedArgumentCommand {
        public typealias Options = HostOptions
        public static var name: String { "loa" }

        public static func run(
            _ options: Options,
            invocation: ParsedInvocation
        ) async throws {
            _ = invocation
            // Pages are files in the home: no host is needed to read them,
            // but one that is serving learns this view is open.
            let host = try? AgenticViews.host(options)
            defer { host?.close() }
            try await AgenticViews.loa(
                host: host,
                workspace: try AgenticViews.root(options)
            )
        }
    }

    /// Opens the changes and activity views beside this pane, in a terminal
    /// multiplexer that can split (Rex).
    public enum Open: ParsedArgumentCommand {
        public typealias Options = HostOptions
        public static var name: String { "open" }

        public static func run(
            _ options: Options,
            invocation: ParsedInvocation
        ) async throws {
            _ = invocation
            try AgenticViews.open(
                workspace: try AgenticViews.root(options),
                session: options.sessionID
            )
        }
    }
}

@MainActor
enum AgenticViews {
    enum Failure: Error, LocalizedError {
        case noMultiplexer
        case split(String)

        var errorDescription: String? {
            switch self {
            case .noMultiplexer:
                "Splitting panes needs Rex (REX_BLOCK is not set). Run `agentic view changes` and `agentic view activity` in panes of your own."
            case .split(let detail):
                "Opening a pane failed: \(detail)"
            }
        }
    }

    nonisolated static func root(
        _ options: HostOptions
    ) throws -> String {
        let workspace = try AgenticRuntimeWorkspace.resolve(options.workspace)
        return workspace
            .root(identifier: workspace.defaultRootIdentifier ?? workspace.roots[0].id)
            .map(\.rootPath)
            ?? options.workspace.path
    }

    nonisolated static func host(
        _ options: HostOptions
    ) throws -> AgentHost.Remote {
        try AgentHost.Remote(
            path: AgentHost.SocketPath.path(
                home: AgentHomeLocator().resolveHome(),
                workspace: try root(options)
            )
        )
    }

    /// The session a view shows: the pinned one, else the one that waits on
    /// the owner, else the one a chat view has on screen, else the newest.
    static func followed(
        host: AgentHost.Remote,
        pinned: String?,
        view: String
    ) async -> AgentHost.Session.Summary? {
        let sessions = (try? await host.sessions()) ?? []
        let chosen: AgentHost.Session.Summary?
        if let pinned {
            chosen = sessions.first { $0.id.rawValue == pinned }
        } else if let waiting = sessions.first(where: { $0.interaction != nil }) {
            chosen = waiting
        } else {
            let chat = ((try? await host.presences()) ?? [])
                .first { $0.view == "chat" && $0.session != nil }?.session
            chosen = sessions.first { $0.id == chat } ?? sessions.last
        }
        // An older host does not know presence; the view works without it.
        try? await host.present(session: chosen?.id, view: view)
        return chosen
    }

    static func short(
        _ session: AgentHost.Session.ID
    ) -> String {
        String(session.rawValue.prefix(8))
    }

    // MARK: changes

    static func changes(
        host: AgentHost.Remote,
        pinned: String?
    ) async throws {
        var review: AgentHost.CoordinatedMutationReview?
        var waiting: [AgentHost.Session.Summary] = []

        try await AgenticViewPane.run(
            content: { columns in
                let session = await followed(host: host, pinned: pinned, view: "changes")
                let sessions = (try? await host.sessions()) ?? []
                waiting = sessions.filter {
                    $0.interaction != nil && (pinned == nil || $0.id.rawValue == pinned)
                }
                review = try? await host.reviewCoordinatedMutations(
                    session: pinned.map { AgentHost.Session.ID($0) },
                    includingPublished: true
                )

                var lines: [String] = []
                for summary in waiting {
                    guard let request = summary.interaction else { continue }
                    lines.append("\u{1B}[33m▲ waits on you\u{1B}[0m · session \(short(summary.id))")
                    switch request.requirement {
                    case .approval(let approval):
                        lines.append("  \(approval.functionCall.name): \(approval.preflight.summary)")
                        lines.append("  \u{1B}[2ma approve · d deny\u{1B}[0m")
                    case .user_input(let input):
                        lines.append("  question: \(input.prompt)")
                        lines.append("  \u{1B}[2manswer it in the chat view\u{1B}[0m")
                    case .workspace_access:
                        lines.append("  asks for access to a path")
                        lines.append("  \u{1B}[2manswer it in the chat view\u{1B}[0m")
                    case .run_limit(let exhaustion):
                        lines.append("  \(exhaustion.summary)")
                        lines.append("  \u{1B}[2mcontinue or stop in the chat view\u{1B}[0m")
                    }
                    lines.append("")
                }

                if let review {
                    for origin in review.origins {
                        let state = origin.isPublished ? "written, not reviewed" : "staged"
                        lines.append(
                            "\u{1B}[36m● \(state)\u{1B}[0m · "
                                + (origin.runID ?? "run unknown") + " · "
                                + origin.paths.joined(separator: ", ")
                        )
                        if let difference = origin.difference {
                            lines += AgenticMutationDifferenceRenderer.rows(
                                difference,
                                columns: max(20, columns)
                            )
                        }
                        lines.append("")
                    }
                    if review.origins.isEmpty, let difference = review.difference {
                        lines += AgenticMutationDifferenceRenderer.rows(
                            difference,
                            columns: max(20, columns)
                        )
                    }
                } else if waiting.isEmpty {
                    lines.append("No staged or unreviewed changes, and nothing waits on you.")
                }

                return .init(
                    title: "changes · "
                        + (session.map { "session \(short($0.id))" } ?? "no session")
                        + (pinned == nil ? " · following" : ""),
                    lines: lines,
                    footer: "j/k scroll · a approve · d deny · P publish staged · X discard staged · q close"
                )
            },
            key: { key in
                switch key {
                case .char("a"), .char("d"):
                    guard let summary = waiting.first(where: {
                        $0.interaction?.kind == .approval
                    }), let request = summary.interaction else {
                        return "No approval is waiting."
                    }
                    let decision: ApprovalDecision = key == .char("a") ? .approved : .denied
                    // The answer returns when the run settles; the pane goes on.
                    Task {
                        _ = try? await host.resume(
                            .init(request: request, resolution: .approval(decision))
                        )
                    }
                    return decision == .approved
                        ? "Approved; the run continues."
                        : "Denied; the run is told."

                case .char("P"), .char("X"):
                    guard let review else {
                        return "Nothing is staged."
                    }
                    let decision: ApprovalDecision = key == .char("P") ? .approved : .denied
                    do {
                        _ = try await host.publishCoordinatedMutations(
                            reviewID: review.id,
                            decision: decision
                        )
                        return decision == .approved ? "Published." : "Discarded."
                    } catch {
                        return "Refused: \(error.localizedDescription)"
                    }

                default:
                    return nil
                }
            }
        )
    }

    // MARK: activity

    /// Kinds that say nothing a reader follows a run by.
    static let quiet: Set<Run.Event.State.Kind> = [
        .assistant_delta, .context_usage, .model_stream_started,
    ]

    static func activity(
        host: AgentHost.Remote,
        pinned: String?
    ) async throws {
        let log = ActivityLog()
        var shown: AgentHost.Session.ID?
        var feed: Task<Void, Never>?
        defer { feed?.cancel() }

        try await AgenticViewPane.run(
            followsEnd: true,
            content: { columns in
                let session = await followed(host: host, pinned: pinned, view: "activity")
                if session?.id != shown {
                    feed?.cancel()
                    shown = session?.id
                    if let id = session?.id {
                        log.lines.append("\u{1B}[2m── session \(short(id)) ──\u{1B}[0m")
                        let events = host.observe(id)
                        feed = Task { @MainActor in
                            do {
                                for try await event in events where !quiet.contains(event.kind) {
                                    log.record(event)
                                }
                            } catch {
                                log.lines.append("\u{1B}[31mthe feed ended: \(error.localizedDescription)\u{1B}[0m")
                            }
                        }
                    }
                }
                _ = columns
                return .init(
                    title: "activity · "
                        + (session.map { "session \(short($0.id))" } ?? "no session")
                        + (pinned == nil ? " · following" : ""),
                    lines: log.lines.isEmpty ? ["Waiting for a run."] : log.lines,
                    footer: "j/k scroll · G newest · q close"
                )
            }
        )
    }

    /// The lines of an activity view; the feed's task and the pane share it.
    final class ActivityLog {
        var lines: [String] = []
        private let clock: DateFormatter = {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm:ss"
            return formatter
        }()

        func record(
            _ event: Run.Event.State
        ) {
            let summary = event.summary
                .split(whereSeparator: \.isNewline)
                .joined(separator: " ")
            lines.append(
                "\u{1B}[2m\(clock.string(from: Date()))\u{1B}[0m "
                    + "\u{1B}[36m\(event.kind.rawValue)\u{1B}[0m  "
                    + summary
            )
            if lines.count > 5000 { lines.removeFirst(1000) }
        }
    }

    // MARK: loa

    static func loa(
        host: AgentHost.Remote?,
        workspace: String
    ) async throws {
        let workspaces = AgentHomeLocator().resolveHome().layout.runtimeStorage.workspacesdir
        let name = URL(fileURLWithPath: workspace).lastPathComponent

        try await AgenticViewPane.run(
            content: { _ in
                try? await host?.present(session: nil, view: "loa")
                func entries(_ url: URL) -> [FileMetadataSnapshot] {
                    ((try? DirectoryInspector(url).entries()) ?? [])
                        .filter { !$0.url.lastPathComponent.hasPrefix(".") }
                }
                func newest(_ items: [FileMetadataSnapshot]) -> [FileMetadataSnapshot] {
                    items.sorted { ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast) }
                }
                // `<workspace name>-<hash>`: this workspace's goals.
                let mine = entries(workspaces).filter {
                    $0.url.lastPathComponent.hasPrefix(name + "-")
                }
                guard let directory = newest(mine).first?.url else {
                    return .init(
                        title: "loa · \(name)",
                        lines: ["No Loa goals for this workspace yet."],
                        footer: "q close"
                    )
                }
                // The goal whose pages changed last.
                let goals = entries(directory)
                let pages = goals.flatMap { entries($0.url.appendingPathComponent("sources")) }
                    .filter { $0.url.pathExtension == "loa" }
                guard let latest = newest(pages).first else {
                    return .init(
                        title: "loa · \(name)",
                        lines: ["No pages written yet."],
                        footer: "q close"
                    )
                }
                let goal = latest.url.deletingLastPathComponent()
                var lines: [String] = []
                for page in newest(entries(goal)).filter({ $0.url.pathExtension == "loa" }) {
                    lines.append("\u{1B}[36m── \(page.url.lastPathComponent)\u{1B}[0m  \u{1B}[2m\(page.url.path)\u{1B}[0m")
                    let text = (try? TextFileReader(page.url).read(
                        options: .init(missingFilePolicy: .returnEmpty)
                    ))?.text ?? ""
                    lines += text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                    lines.append("")
                }
                return .init(
                    title: "loa · \(name) · goal \(goal.deletingLastPathComponent().lastPathComponent)",
                    lines: lines,
                    footer: "j/k scroll · the pages are files: open them in an editor · q close"
                )
            }
        )
    }

    // MARK: open

    /// Splits the pane this runs in: changes to its right, activity below it.
    nonisolated static func open(
        workspace: String,
        session: String?
    ) throws {
        guard let block = ProcessInfo.processInfo.environment["REX_BLOCK"], !block.isEmpty else {
            throw Failure.noMultiplexer
        }
        let agentic = Bundle.main.executablePath ?? "agentic"
        let pin = session.map { ["--session", $0] } ?? []

        // Both beside this pane: changes to its right, activity below it.
        func split(
            direction: String,
            ratio: String,
            view: String
        ) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [
                "rex", "run", "--focus=false",
                "-b", block, "--split=\(direction)", "--ratio", ratio,
                "--cwd", workspace, "--label", "agentic \(view)",
                "--", agentic, "view", view,
            ] + pin
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw Failure.split("rex run ended with status \(process.terminationStatus)")
            }
        }

        try split(direction: "right", ratio: "42", view: "changes")
        try split(direction: "below", ratio: "30", view: "activity")
        print("opened changes and activity beside this pane")
    }
}
