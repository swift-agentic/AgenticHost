import Agentic
import AgenticConfiguration
import AgenticRuntime
import Foundation
import Primitives
import Writers

/// What `AgentHost.Service` looks like on a connection: one JSON-RPC method
/// per protocol method, its arguments as one object, its result in a box.
/// `AgentHost.SocketServer` answers these; `AgentHost.Remote` sends them.
enum AgentHostWire {
    enum Method: String, CaseIterable {
        case sessions = "host/sessions"
        case delegatedSessions = "host/delegatedSessions"
        case delegatedWorkers = "host/delegatedWorkers"
        case interruptWorker = "host/interruptWorker"
        case resumeWorker = "host/resumeWorker"
        case continueAfterWorkerInterruption = "host/continueAfterWorkerInterruption"
        case withdrawWorkerMutations = "host/withdrawWorkerMutations"
        case reviewCoordinatedMutations = "host/reviewCoordinatedMutations"
        case publishCoordinatedMutations = "host/publishCoordinatedMutations"
        case decideCoordinatedMutations = "host/decideCoordinatedMutations"
        case workspace = "host/workspace"
        case changeWorkspace = "host/changeWorkspace"
        case operatorTrace = "host/operatorTrace"
        case compact = "host/compact"
        case refreshDefinitions = "host/refreshDefinitions"
        case unreviewedChanges = "host/unreviewedChanges"
        case steer = "host/steer"
        case start = "host/start"
        case submit = "host/submit"
        case invokeProgram = "host/invokeProgram"
        case invokeInference = "host/invokeInference"
        case resumeProgram = "host/resumeProgram"
        case observe = "host/observe"
        case observeState = "host/observeState"
        case unobserve = "host/unobserve"
        case resume = "host/resume"
        case interrupt = "host/interrupt"
        case cancel = "host/cancel"
        case transcript = "host/transcript"
        case capabilities = "host/capabilities"
        case resolveModel = "host/resolveModel"
        /// Not of `AgentHost.Service`: what this connection is showing.
        case present = "host/present"
        /// Not of `AgentHost.Service`: what every connection is showing.
        case presences = "host/presences"
        /// Not of `AgentHost.Service`: the review as marks on files.
        case changeMarks = "host/changeMarks"
        /// Not of `AgentHost.Service`: what the sessions wait on the owner for.
        case waiting = "host/waiting"
        /// Not of `AgentHost.Service`: approves or denies a waiting approval.
        case answer = "host/answer"
    }

    /// Server to client, for a subscription the client opened.
    enum Notification: String {
        /// One element of an `observe` or `observeState` stream.
        case element = "host/element"
        /// The stream ended, with the failure's description if it failed.
        case end = "host/end"
    }

    /// A result travels as JSON text in `payload`, absent when there is no
    /// value: a run's result holds the whole conversation, and text is
    /// encoded once and decoded once where a nested value would be rebuilt
    /// as a tree on both sides.
    enum Box {
        static func make<Value: Encodable>(
            _ value: Value?
        ) throws -> JSONValue {
            guard let value else { return .object([:]) }
            return .object([
                "payload": .string(String(decoding: try JSONEncoder().encode(value), as: UTF8.self)),
            ])
        }

        static func read<Value: Decodable>(
            _ type: Value.Type,
            from result: JSONValue
        ) throws -> Value? {
            guard case .object(let fields) = result,
                  case .string(let payload)? = fields["payload"]
            else { return nil }
            return try JSONDecoder().decode(type, from: Data(payload.utf8))
        }
    }

    struct Nothing: Codable {}

    struct SessionOnly: Codable {
        var session: AgentHost.Session.ID
    }

    struct Worker: Codable {
        var session: AgentHost.Session.ID
        var workerID: String
        var mode: Run.Interruption.Mode?
        var reason: String?
        var resolution: Run.Interaction.Resolution?
    }

    struct Review: Codable {
        var session: AgentHost.Session.ID?
        var includingPublished: Bool
    }

    struct Publish: Codable {
        var reviewID: UUID
        var decision: ApprovalDecision
    }

    /// The decisions as a list: a dictionary keyed by UUID does not encode
    /// as a JSON object.
    struct Decide: Codable {
        struct Decision: Codable {
            var submission: UUID
            var decision: ApprovalDecision
        }

        var reviewID: UUID
        var decisions: [Decision]
    }

    struct ChangeWorkspace: Codable {
        var session: AgentHost.Session.ID
        var change: AgentHost.WorkspaceChange
        var command: String
    }

    struct Trace: Codable {
        var session: AgentHost.Session.ID
        var index: Int
    }

    struct Steer: Codable {
        var session: AgentHost.Session.ID
        var text: String
    }

    struct Subscribe: Codable {
        var session: AgentHost.Session.ID
        /// Chosen by the client, so it listens before the first element.
        var subscription: String
    }

    struct Unsubscribe: Codable {
        var subscription: String
    }

    /// A stream element travels as JSON text in `payload`: a run's state is
    /// large and frequent, and text is encoded once and decoded once, where
    /// a nested value would be rebuilt as a tree on both sides.
    enum Element {
        static func params(
            subscription: String,
            payload: String
        ) -> JSONValue {
            .object([
                "subscription": .string(subscription),
                "payload": .string(payload),
            ])
        }

        static func read(
            _ params: JSONValue?
        ) -> (subscription: String, payload: String)? {
            guard case .object(let fields)? = params,
                  case .string(let subscription)? = fields["subscription"],
                  case .string(let payload)? = fields["payload"]
            else { return nil }
            return (subscription, payload)
        }
    }

    struct End: Codable {
        var subscription: String
        var failure: String?
    }

    struct Present: Codable {
        /// The session on screen; nil when the view shows none.
        var session: AgentHost.Session.ID?
        /// What kind of view it is: `chat`, `changes`, `activity`, `loa`, an editor.
        var view: String
    }

    struct Marks: Codable {
        var session: AgentHost.Session.ID?
    }

    struct Answer: Codable {
        var session: AgentHost.Session.ID
        var request: String
        var approve: Bool
    }

    struct ResolveModel: Codable {
        var agent: AgentIdentifier?
    }

    static func value<Value: Encodable>(
        _ value: Value
    ) throws -> JSONValue {
        try JSONDecoder().decode(
            JSONValue.self,
            from: JSONEncoder().encode(value)
        )
    }

    static func decode<Value: Decodable>(
        _ type: Value.Type,
        from value: JSONValue?
    ) throws -> Value {
        try JSONDecoder().decode(
            type,
            from: JSONEncoder().encode(value ?? .object([:]))
        )
    }
}

public extension AgentHost {
    /// One attached view and the session it has on screen. Presence is the
    /// views' own word about themselves: it grants and gates nothing.
    struct Presence: Sendable, Codable, Hashable {
        public var session: Session.ID?
        public var view: String

        public init(
            session: Session.ID?,
            view: String
        ) {
            self.session = session
            self.view = view
        }
    }
}

public extension AgentHost {
    /// Where the host of a workspace listens: one socket per workspace under
    /// the home's `hosts/`, named by the workspace's path.
    enum SocketPath {
        public static func path(
            home: AgentHome,
            workspace: String
        ) -> String {
            // FNV-1a: stable across runs and platforms, unlike `Hasher`.
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in URL(fileURLWithPath: workspace).standardizedFileURL.path.utf8 {
                hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
            }
            let name = String(hash, radix: 16)

            return home.root
                .appendingPathComponent("hosts", isDirectory: true)
                .appendingPathComponent(name + ".sock")
                .path
        }
    }
}
