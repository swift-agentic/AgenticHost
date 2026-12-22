import Agentic
import AgenticRuntime
import Difference
import Foundation

/// What a host holds, flattened for a client that draws on files and asks
/// simple questions: an editor. The same facts as the review and the
/// sessions' interactions, without their presentation structures.
public extension AgentHost {
    /// One line of a staged or unreviewed change, placed on the file as it
    /// is on disk now.
    struct ChangeMark: Sendable, Codable, Hashable {
        public enum Kind: String, Sendable, Codable, Hashable {
            /// Written: this line is new.
            case added
            /// Written: `text` was removed after this line.
            case removed
            /// Staged: `text` will be added after this line.
            case pending_add
            /// Staged: this line will be removed.
            case pending_remove
        }

        /// As the review names it: relative to the workspace root where possible.
        public var path: String
        /// 1-based, in the file on disk.
        public var line: Int
        public var kind: Kind
        public var text: String
        public var run: String?
    }

    /// Something a session waits on its owner for.
    struct Waiting: Sendable, Codable, Hashable {
        public var session: Session.ID
        /// The request to name when answering.
        public var request: String
        public var kind: Run.Interaction.Kind
        /// For an approval: the tool that asks.
        public var tool: String?
        public var summary: String
    }
}

public extension AgentHost.ChangeMark {
    static func marks(
        of review: AgentHost.CoordinatedMutationReview?
    ) -> [Self] {
        guard let review else { return [] }
        var marks: [Self] = []

        for origin in review.origins {
            guard let difference = origin.difference else { continue }
            var path = origin.paths.first ?? ""
            var old = 0
            var new = 0

            for line in difference.layout.lines {
                switch line.role {
                case .headerOld, .headerNew:
                    // A difference over several files names each in its headers.
                    if let named = origin.paths.first(where: { line.text.hasSuffix($0) }) {
                        path = named
                    }
                    old = 0
                    new = 0

                case .equal:
                    old = line.coordinate.old ?? old + 1
                    new = line.coordinate.new ?? new + 1

                case .insert:
                    new = line.coordinate.new ?? new + 1
                    marks.append(
                        origin.isPublished
                            ? .init(path: path, line: new, kind: .added, text: line.text, run: origin.runID)
                            : .init(path: path, line: max(old, 1), kind: .pending_add, text: line.text, run: origin.runID)
                    )

                case .delete:
                    old = line.coordinate.old ?? old + 1
                    marks.append(
                        origin.isPublished
                            ? .init(path: path, line: max(new, 1), kind: .removed, text: line.text, run: origin.runID)
                            : .init(path: path, line: old, kind: .pending_remove, text: line.text, run: origin.runID)
                    )

                case .separator, .endOfFile:
                    continue
                }
            }
        }
        return marks
    }
}

public extension AgentHost.Waiting {
    static func waiting(
        in sessions: [AgentHost.Session.Summary]
    ) -> [Self] {
        sessions.compactMap { summary in
            guard let request = summary.interaction else { return nil }
            let tool: String?
            let text: String
            switch request.requirement {
            case .approval(let approval):
                tool = approval.functionCall.name
                text = approval.preflight.summary
            case .user_input(let input):
                tool = nil
                text = input.prompt
            case .workspace_access:
                tool = nil
                text = "asks for access to a path"
            case .run_limit(let exhaustion):
                tool = nil
                text = exhaustion.summary
            }
            return .init(
                session: summary.id,
                request: request.id,
                kind: request.kind,
                tool: tool,
                summary: text
            )
        }
    }
}
