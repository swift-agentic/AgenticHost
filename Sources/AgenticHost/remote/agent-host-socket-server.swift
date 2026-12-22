import Agentic
import AgenticRuntime
import Foundation
import JSONRPC
import Primitives

public extension AgentHost {
    /// Offers one `AgentHost.Service` to every client that connects to a
    /// Unix socket. The clients share the service: a session one of them
    /// starts is there for the others, which is what lets several views
    /// show one conversation.
    ///
    /// Whoever can open the socket has the owner's authority over the
    /// service; the socket file is the owner's alone.
    struct SocketServer: Sendable {
        public let service: any Service
        public let listener: JSONRPCUnixSocket.Listener
        private let presences = Presences()

        public init(
            service: any Service,
            path: String
        ) throws {
            self.service = service
            self.listener = try .init(path: path)
        }

        /// Serves connections until the listener closes or the task is
        /// cancelled. A connection that fails ends alone.
        public func run() async {
            await withTaskCancellationHandler {
                await withTaskGroup(of: Void.self) { group in
                    do {
                        for try await connection in listener.connections() {
                            group.addTask {
                                await Self.serve(connection, with: service, presences: presences)
                            }
                        }
                    } catch {
                        // Accepting ended; open connections finish below.
                    }
                }
            } onCancel: {
                listener.close()
            }
        }

        public func close() {
            listener.close()
        }
    }
}

private extension AgentHost.SocketServer {
    /// The streams one connection has open, ended with it.
    actor Subscriptions {
        private var tasks: [String: Task<Void, Never>] = [:]

        func add(
            _ id: String,
            _ task: Task<Void, Never>
        ) {
            tasks[id]?.cancel()
            tasks[id] = task
        }

        func remove(
            _ id: String
        ) {
            tasks.removeValue(forKey: id)?.cancel()
        }

        func cancelAll() {
            for task in tasks.values {
                task.cancel()
            }
            tasks = [:]
        }
    }

    /// What each connection says it shows; gone with the connection.
    actor Presences {
        private var byConnection: [UUID: AgentHost.Presence] = [:]

        func set(
            _ presence: AgentHost.Presence,
            for connection: UUID
        ) {
            byConnection[connection] = presence
        }

        func remove(
            _ connection: UUID
        ) {
            byConnection.removeValue(forKey: connection)
        }

        var all: [AgentHost.Presence] {
            Array(byConnection.values)
        }
    }

    static func serve(
        _ connection: JSONRPCUnixSocket.Connection,
        with service: any AgentHost.Service,
        presences: Presences
    ) async {
        let peer = JSONRPCPeer(transport: connection)
        let subscriptions = Subscriptions()
        let identity = UUID()

        try? await peer.run(
            requests: { request in
                try await answer(
                    request,
                    service: service,
                    peer: peer,
                    subscriptions: subscriptions,
                    presences: presences,
                    identity: identity
                )
            }
        )
        await presences.remove(identity)
        await subscriptions.cancelAll()
        connection.close()
    }

    typealias Wire = AgentHostWire

    static func box<Value: Codable>(
        _ value: Value?
    ) throws -> JSONValue {
        try Wire.value(Wire.Box(value: value))
    }

    static let nothing: Wire.Nothing? = nil

    static func answer(
        _ request: JSONRPCRequest,
        service: any AgentHost.Service,
        peer: JSONRPCPeer,
        subscriptions: Subscriptions,
        presences: Presences,
        identity: UUID
    ) async throws -> JSONValue {
        guard let method = Wire.Method(rawValue: request.method) else {
            throw JSONRPCError(code: -32601, message: "Unknown method '\(request.method)'.")
        }
        func arguments<Value: Decodable>(
            _ type: Value.Type
        ) throws -> Value {
            do {
                return try Wire.decode(type, from: request.params)
            } catch {
                throw JSONRPCError(
                    code: -32602,
                    message: "Invalid arguments for \(request.method): \(error.localizedDescription)"
                )
            }
        }

        switch method {
        case .sessions:
            return try box(try await service.sessions())

        case .delegatedSessions:
            return try box(
                try await service.delegatedSessions(arguments(Wire.SessionOnly.self).session)
            )

        case .delegatedWorkers:
            return try box(
                try await service.delegatedWorkers(arguments(Wire.SessionOnly.self).session)
            )

        case .interruptWorker:
            let worker = try arguments(Wire.Worker.self)
            guard let mode = worker.mode else {
                throw JSONRPCError(code: -32602, message: "interruptWorker needs a mode.")
            }
            return try box(
                try await service.interruptWorker(
                    worker.session,
                    workerID: worker.workerID,
                    mode: mode,
                    reason: worker.reason
                )
            )

        case .resumeWorker:
            let worker = try arguments(Wire.Worker.self)
            guard let resolution = worker.resolution else {
                throw JSONRPCError(code: -32602, message: "resumeWorker needs a resolution.")
            }
            return try box(
                try await service.resumeWorker(
                    worker.session,
                    workerID: worker.workerID,
                    resolution: resolution
                )
            )

        case .continueAfterWorkerInterruption:
            let worker = try arguments(Wire.Worker.self)
            return try box(
                try await service.continueAfterWorkerInterruption(
                    worker.session,
                    workerID: worker.workerID
                )
            )

        case .withdrawWorkerMutations:
            let worker = try arguments(Wire.Worker.self)
            try await service.withdrawWorkerMutations(worker.session, workerID: worker.workerID)
            return try box(nothing)

        case .reviewCoordinatedMutations:
            let review = try arguments(Wire.Review.self)
            return try box(
                try await service.reviewCoordinatedMutations(
                    session: review.session,
                    includingPublished: review.includingPublished
                )
            )

        case .publishCoordinatedMutations:
            let publish = try arguments(Wire.Publish.self)
            return try box(
                try await service.publishCoordinatedMutations(
                    reviewID: publish.reviewID,
                    decision: publish.decision
                )
            )

        case .decideCoordinatedMutations:
            let decide = try arguments(Wire.Decide.self)
            return try box(
                try await service.decideCoordinatedMutations(
                    reviewID: decide.reviewID,
                    decisions: Dictionary(
                        decide.decisions.map { ($0.submission, $0.decision) },
                        uniquingKeysWith: { _, last in last }
                    )
                )
            )

        case .workspace:
            return try box(try await service.workspace(arguments(Wire.SessionOnly.self).session))

        case .changeWorkspace:
            let change = try arguments(Wire.ChangeWorkspace.self)
            return try box(
                try await service.changeWorkspace(
                    change.session,
                    change.change,
                    command: change.command
                )
            )

        case .operatorTrace:
            let trace = try arguments(Wire.Trace.self)
            return try box(try await service.operatorTrace(trace.session, from: trace.index))

        case .compact:
            return try box(try await service.compact(arguments(Wire.SessionOnly.self).session))

        case .refreshDefinitions:
            return try box(
                try await service.refreshDefinitions(arguments(Wire.SessionOnly.self).session)
            )

        case .unreviewedChanges:
            return try box(
                try await service.unreviewedChanges(arguments(Wire.SessionOnly.self).session)
            )

        case .steer:
            let steer = try arguments(Wire.Steer.self)
            try await service.steer(steer.session, text: steer.text)
            return try box(nothing)

        case .start:
            return try box(try await service.start(arguments(AgentHost.Session.Start.self)))

        case .submit:
            return try box(
                try await service.submit(arguments(AgentHost.Session.Submission.self))
            )

        case .invokeProgram:
            return try box(
                try await service.invokeProgram(arguments(AgentHost.ProgramInvocation.self))
            )

        case .invokeInference:
            return try box(
                try await service.invokeInference(
                    arguments(AgentHost.InferenceInvocationRequest.self)
                )
            )

        case .resumeProgram:
            return try box(
                try await service.resumeProgram(arguments(Run.Interaction.Response.self))
            )

        case .observe:
            let subscribe = try arguments(Wire.Subscribe.self)
            await subscriptions.add(
                subscribe.subscription,
                forward(
                    service.observe(subscribe.session),
                    as: subscribe.subscription,
                    to: peer
                )
            )
            return try box(nothing)

        case .observeState:
            let subscribe = try arguments(Wire.Subscribe.self)
            await subscriptions.add(
                subscribe.subscription,
                forward(
                    service.observeState(subscribe.session),
                    as: subscribe.subscription,
                    to: peer,
                    latestOnly: true
                )
            )
            return try box(nothing)

        case .unobserve:
            await subscriptions.remove(try arguments(Wire.Unsubscribe.self).subscription)
            return try box(nothing)

        case .resume:
            return try box(try await service.resume(arguments(Run.Interaction.Response.self)))

        case .interrupt:
            try await service.interrupt(arguments(AgentHost.Session.Interruption.self))
            return try box(nothing)

        case .cancel:
            try await service.cancel(arguments(Wire.SessionOnly.self).session)
            return try box(nothing)

        case .transcript:
            return try box(
                try await service.transcript(arguments(Wire.SessionOnly.self).session)
            )

        case .capabilities:
            return try box(try await service.capabilities())

        case .present:
            let present = try arguments(Wire.Present.self)
            await presences.set(
                .init(session: present.session, view: present.view),
                for: identity
            )
            return try box(nothing)

        case .presences:
            return try box(await presences.all)

        case .changeMarks:
            return try box(
                AgentHost.ChangeMark.marks(
                    of: try await service.reviewCoordinatedMutations(
                        session: arguments(Wire.Marks.self).session,
                        includingPublished: true
                    )
                )
            )

        case .waiting:
            return try box(AgentHost.Waiting.waiting(in: try await service.sessions()))

        case .answer:
            let answer = try arguments(Wire.Answer.self)
            guard let request = try await service.sessions()
                .first(where: { $0.id == answer.session })?.interaction,
                request.id == answer.request,
                request.kind == .approval
            else {
                throw JSONRPCError(
                    code: -32000,
                    message: "That approval is no longer waiting."
                )
            }
            // `resume` returns when the run settles; the answer does not wait for that.
            Task {
                _ = try? await service.resume(
                    .init(
                        request: request,
                        resolution: .approval(answer.approve ? .approved : .denied)
                    )
                )
            }
            return try box(nothing)

        case .resolveModel:
            return try box(
                try await service.resolveModel(for: arguments(Wire.ResolveModel.self).agent)
            )
        }
    }

    /// What a stream last produced and how it ended, for a sender that may
    /// be slower than the stream.
    actor Latest<Element: Sendable> {
        private var value: Element?
        private var ended = false
        private var failure: String?

        func set(
            _ element: Element
        ) {
            value = element
        }

        func end(
            _ failure: String?
        ) {
            ended = true
            self.failure = failure
        }

        /// The newest element not yet taken, and whether the stream is over.
        func take() -> (element: Element?, ended: Bool, failure: String?) {
            defer { value = nil }
            return (value, ended, failure)
        }
    }

    /// Sends the elements of `stream` to the client as notifications, then
    /// how the stream ended.
    ///
    /// `latestOnly` is for snapshots, where a newer element makes the older
    /// ones worthless: while one is being sent, those that arrive replace
    /// each other and only the newest goes out next. A run's state is the
    /// whole conversation, produced at every token; sending each one would
    /// bury the client.
    static func forward<Element: Encodable & Sendable>(
        _ stream: AsyncThrowingStream<Element, any Error>,
        as subscription: String,
        to peer: JSONRPCPeer,
        latestOnly: Bool = false
    ) -> Task<Void, Never> {
        @Sendable func send(
            _ element: Element
        ) async throws {
            try await peer.notify(
                Wire.Notification.element.rawValue,
                params: Wire.Element.params(
                    subscription: subscription,
                    payload: String(decoding: try JSONEncoder().encode(element), as: UTF8.self)
                )
            )
        }
        @Sendable func end(
            _ failure: String?
        ) async {
            try? await peer.notify(
                Wire.Notification.end.rawValue,
                params: Wire.value(Wire.End(subscription: subscription, failure: failure))
            )
        }

        guard latestOnly else {
            return Task {
                var failure: String?
                do {
                    for try await element in stream {
                        try await send(element)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    failure = error.localizedDescription
                }
                guard !Task.isCancelled else { return }
                await end(failure)
            }
        }

        return Task {
            let latest = Latest<Element>()
            let reading = Task {
                do {
                    for try await element in stream {
                        await latest.set(element)
                    }
                    await latest.end(nil)
                } catch {
                    await latest.end(error.localizedDescription)
                }
            }
            defer { reading.cancel() }

            while !Task.isCancelled {
                let next = await latest.take()
                if let element = next.element {
                    do {
                        try await send(element)
                    } catch {
                        return
                    }
                }
                if next.ended {
                    await end(next.failure)
                    return
                }
                if next.element == nil {
                    try? await Task.sleep(for: .milliseconds(40))
                }
            }
        }
    }
}
