import Agentic
import AgenticModels
import AgenticRuntime
import Foundation
import JSONRPC
import Primitives
import Writers

public extension AgentHost {
    /// An `AgentHost.Service` that lives in another process: every call
    /// goes to the host listening on a Unix socket (`AgentHost.SocketServer`).
    /// Sessions, runs and logs are the host's; this side holds none.
    ///
    /// `submit` and `resume` return when the run settles, as they do in
    /// process: the request stays open for that long.
    struct Remote: Service {
        public enum Failure:
            Error,
            Sendable,
            LocalizedError
        {
            /// The host refused or failed the call; its own description.
            case host(String)
            /// The host answered without the value the call returns.
            case emptyAnswer(String)
            case disconnected

            public var errorDescription: String? {
                switch self {
                case .host(let message):
                    message

                case .emptyAnswer(let method):
                    "The host answered \(method) without a value."

                case .disconnected:
                    "The connection to the host ended."
                }
            }
        }

        private let connection: JSONRPCUnixSocket.Connection
        private let peer: JSONRPCPeer
        private let streams: Streams
        private let receiving: Task<Void, Never>

        /// Connects to the host listening on `path`.
        public init(
            path: String
        ) throws {
            let connection = try JSONRPCUnixSocket.connect(path: path)
            let peer = JSONRPCPeer(transport: connection)
            let streams = Streams()

            self.connection = connection
            self.peer = peer
            self.streams = streams
            self.receiving = Task {
                try? await peer.run(
                    requests: { request in
                        throw JSONRPCError(
                            code: -32601,
                            message: "A host client answers no requests ('\(request.method)')."
                        )
                    },
                    notifications: { notification in
                        await streams.receive(notification)
                    }
                )
                await streams.end(Failure.disconnected)
            }
        }

        /// Ends the connection; the host keeps its sessions.
        public func close() {
            connection.close()
            receiving.cancel()
        }
    }
}

private extension AgentHost.Remote {
    typealias Wire = AgentHostWire

    /// The open `observe` streams, by the subscription the client chose.
    actor Streams {
        struct Sink: Sendable {
            /// One element, as the JSON text it travelled in.
            let element: @Sendable (String) -> Void
            let end: @Sendable ((any Error)?) -> Void
        }

        private var sinks: [String: Sink] = [:]
        private var ended: (any Error)?

        func add(
            _ id: String,
            _ sink: Sink
        ) {
            if let ended {
                sink.end(ended)
                return
            }
            sinks[id] = sink
        }

        func remove(
            _ id: String
        ) {
            sinks.removeValue(forKey: id)
        }

        func receive(
            _ notification: JSONRPCNotification
        ) {
            switch Wire.Notification(rawValue: notification.method) {
            case .element:
                guard let element = Wire.Element.read(notification.params) else { return }
                sinks[element.subscription]?.element(element.payload)

            case .end:
                guard let end = try? Wire.decode(Wire.End.self, from: notification.params)
                else { return }
                sinks.removeValue(forKey: end.subscription)?.end(
                    end.failure.map { AgentHost.Remote.Failure.host($0) }
                )

            case nil:
                return
            }
        }

        /// The connection ended: every stream ends with it.
        func end(
            _ error: any Error
        ) {
            ended = error
            let open = sinks
            sinks = [:]
            for sink in open.values {
                sink.end(error)
            }
        }
    }

    func send<Arguments: Encodable>(
        _ method: Wire.Method,
        _ arguments: Arguments
    ) async throws -> JSONValue {
        do {
            return try await peer.request(
                method.rawValue,
                params: Wire.value(arguments)
            )
        } catch let error as JSONRPCError {
            throw Failure.host(error.message)
        } catch is JSONRPCTransportError {
            throw Failure.disconnected
        }
    }

    func optional<Arguments: Encodable, Value: Codable>(
        _ method: Wire.Method,
        _ arguments: Arguments,
        as type: Value.Type = Value.self
    ) async throws -> Value? {
        try Wire.decode(
            Wire.Box<Value>.self,
            from: try await send(method, arguments)
        ).value
    }

    func call<Arguments: Encodable, Value: Codable>(
        _ method: Wire.Method,
        _ arguments: Arguments,
        as type: Value.Type = Value.self
    ) async throws -> Value {
        guard let value = try await optional(method, arguments, as: type) else {
            throw Failure.emptyAnswer(method.rawValue)
        }
        return value
    }

    func perform<Arguments: Encodable>(
        _ method: Wire.Method,
        _ arguments: Arguments
    ) async throws {
        _ = try await send(method, arguments)
    }

    func stream<Element: Decodable & Sendable>(
        _ method: Wire.Method,
        session: AgentHost.Session.ID,
        of type: Element.Type
    ) -> AsyncThrowingStream<Element, any Error> {
        let subscription = UUID().uuidString
        let (stream, continuation) = AsyncThrowingStream<Element, any Error>.makeStream()
        let streams = streams
        let peer = peer

        Task {
            // Listening starts before the host is asked, so no element is missed.
            await streams.add(
                subscription,
                .init(
                    element: { payload in
                        if let element = try? JSONDecoder().decode(
                            Element.self,
                            from: Data(payload.utf8)
                        ) {
                            continuation.yield(element)
                        }
                    },
                    end: { error in
                        continuation.finish(throwing: error)
                    }
                )
            )
            do {
                try await perform(
                    method,
                    Wire.Subscribe(session: session, subscription: subscription)
                )
            } catch {
                await streams.remove(subscription)
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in
            Task {
                await streams.remove(subscription)
                _ = try? await peer.request(
                    Wire.Method.unobserve.rawValue,
                    params: Wire.value(Wire.Unsubscribe(subscription: subscription))
                )
            }
        }

        return stream
    }
}

public extension AgentHost.Remote {
    /// Tells the host what this connection shows, for the other views.
    func present(
        session: AgentHost.Session.ID?,
        view: String
    ) async throws {
        try await perform(.present, Wire.Present(session: session, view: view))
    }

    /// What every connection to the host says it shows, this one included.
    func presences() async throws -> [AgentHost.Presence] {
        try await call(.presences, Wire.Nothing())
    }

    /// The host's staged and unreviewed changes as marks on files.
    func changeMarks(
        session: AgentHost.Session.ID? = nil
    ) async throws -> [AgentHost.ChangeMark] {
        try await call(.changeMarks, Wire.Marks(session: session))
    }

    /// What the host's sessions wait on the owner for.
    func waiting() async throws -> [AgentHost.Waiting] {
        try await call(.waiting, Wire.Nothing())
    }

    func sessions() async throws -> [AgentHost.Session.Summary] {
        try await call(.sessions, Wire.Nothing())
    }

    func delegatedSessions(
        _ session: AgentHost.Session.ID
    ) async throws -> [AgentDelegation.Session] {
        try await call(.delegatedSessions, Wire.SessionOnly(session: session))
    }

    func delegatedWorkers(
        _ session: AgentHost.Session.ID
    ) async throws -> [AgentDelegation.Snapshot] {
        try await call(.delegatedWorkers, Wire.SessionOnly(session: session))
    }

    func interruptWorker(
        _ session: AgentHost.Session.ID,
        workerID: String,
        mode: Run.Interruption.Mode,
        reason: String?
    ) async throws -> AgentExecutor.Result? {
        try await optional(
            .interruptWorker,
            Wire.Worker(session: session, workerID: workerID, mode: mode, reason: reason)
        )
    }

    func resumeWorker(
        _ session: AgentHost.Session.ID,
        workerID: String,
        resolution: Run.Interaction.Resolution
    ) async throws -> AgentExecutor.Result {
        try await call(
            .resumeWorker,
            Wire.Worker(session: session, workerID: workerID, resolution: resolution)
        )
    }

    func continueAfterWorkerInterruption(
        _ session: AgentHost.Session.ID,
        workerID: String
    ) async throws -> AgentExecutor.Result {
        try await call(
            .continueAfterWorkerInterruption,
            Wire.Worker(session: session, workerID: workerID)
        )
    }

    func withdrawWorkerMutations(
        _ session: AgentHost.Session.ID,
        workerID: String
    ) async throws {
        try await perform(
            .withdrawWorkerMutations,
            Wire.Worker(session: session, workerID: workerID)
        )
    }

    func reviewCoordinatedMutations(
        session: AgentHost.Session.ID?,
        includingPublished: Bool
    ) async throws -> AgentHost.CoordinatedMutationReview? {
        try await optional(
            .reviewCoordinatedMutations,
            Wire.Review(session: session, includingPublished: includingPublished)
        )
    }

    func publishCoordinatedMutations(
        reviewID: UUID,
        decision: ApprovalDecision
    ) async throws -> StandardMutationPublication? {
        try await optional(
            .publishCoordinatedMutations,
            Wire.Publish(reviewID: reviewID, decision: decision)
        )
    }

    func decideCoordinatedMutations(
        reviewID: UUID,
        decisions: [UUID: ApprovalDecision]
    ) async throws -> StandardMutationPublication? {
        try await optional(
            .decideCoordinatedMutations,
            Wire.Decide(
                reviewID: reviewID,
                decisions: decisions.map { .init(submission: $0.key, decision: $0.value) }
            )
        )
    }

    func workspace(
        _ session: AgentHost.Session.ID
    ) async throws -> AgentHost.WorkspaceState {
        try await call(.workspace, Wire.SessionOnly(session: session))
    }

    func changeWorkspace(
        _ session: AgentHost.Session.ID,
        _ change: AgentHost.WorkspaceChange,
        command: String
    ) async throws -> AgentHost.WorkspaceChangeResult {
        try await call(
            .changeWorkspace,
            Wire.ChangeWorkspace(session: session, change: change, command: command)
        )
    }

    func operatorTrace(
        _ session: AgentHost.Session.ID,
        from index: Int
    ) async throws -> [AgentHost.OperatorTraceEntry] {
        try await call(.operatorTrace, Wire.Trace(session: session, index: index))
    }

    func compact(
        _ session: AgentHost.Session.ID
    ) async throws -> AgentHost.CompactionResult {
        try await call(.compact, Wire.SessionOnly(session: session))
    }

    func refreshDefinitions(
        _ session: AgentHost.Session.ID
    ) async throws -> String {
        try await call(.refreshDefinitions, Wire.SessionOnly(session: session))
    }

    func unreviewedChanges(
        _ session: AgentHost.Session.ID
    ) async throws -> Int {
        try await call(.unreviewedChanges, Wire.SessionOnly(session: session))
    }

    func steer(
        _ session: AgentHost.Session.ID,
        text: String
    ) async throws {
        try await perform(.steer, Wire.Steer(session: session, text: text))
    }

    func start(
        _ request: AgentHost.Session.Start
    ) async throws -> AgentHost.Session.Summary {
        try await call(.start, request)
    }

    func submit(
        _ submission: AgentHost.Session.Submission
    ) async throws -> AgentExecutor.Result {
        try await call(.submit, submission)
    }

    func invokeProgram(
        _ invocation: AgentHost.ProgramInvocation
    ) async throws -> ProgramExecutionRecord {
        try await call(.invokeProgram, invocation)
    }

    func invokeInference(
        _ request: AgentHost.InferenceInvocationRequest
    ) async throws -> AgentHost.InferenceInvocationResult {
        try await call(.invokeInference, request)
    }

    func resumeProgram(
        _ response: Run.Interaction.Response
    ) async throws -> ProgramExecutionRecord {
        try await call(.resumeProgram, response)
    }

    func observe(
        _ session: AgentHost.Session.ID
    ) -> AsyncThrowingStream<Run.Event.State, any Error> {
        stream(.observe, session: session, of: Run.Event.State.self)
    }

    func observeState(
        _ session: AgentHost.Session.ID
    ) -> AsyncThrowingStream<AgentRunStateSnapshot, any Error> {
        stream(.observeState, session: session, of: AgentRunStateSnapshot.self)
    }

    func resume(
        _ response: Run.Interaction.Response
    ) async throws -> AgentExecutor.Result {
        try await call(.resume, response)
    }

    func interrupt(
        _ interruption: AgentHost.Session.Interruption
    ) async throws {
        try await perform(.interrupt, interruption)
    }

    func cancel(
        _ session: AgentHost.Session.ID
    ) async throws {
        try await perform(.cancel, Wire.SessionOnly(session: session))
    }

    func transcript(
        _ session: AgentHost.Session.ID
    ) async throws -> AgentHost.Transcript {
        try await call(.transcript, Wire.SessionOnly(session: session))
    }

    func capabilities() async throws -> AgentHost.Capabilities {
        try await call(.capabilities, Wire.Nothing())
    }

    func resolveModel(
        for agent: AgentIdentifier?
    ) async throws -> AgentModelRouteResult {
        try await call(.resolveModel, Wire.ResolveModel(agent: agent))
    }
}
