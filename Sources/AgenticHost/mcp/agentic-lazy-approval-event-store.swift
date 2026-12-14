import AgenticRuntime
import AgenticSessions

/// An approval event store resolved on first use. A host that starts often
/// without deciding anything (an MCP server Claude Code launches for every
/// conversation and health check) then leaves no empty session behind.
///
/// When resolving fails, or yields no store, events are dropped and `onFailure`
/// hears why, once.
public actor AgenticLazyApprovalEventStore:
    AgentApprovalEventStore
{
    public typealias Resolve =
        @Sendable () throws -> (any AgentApprovalEventStore)?

    private let resolve: Resolve
    private let onFailure: @Sendable (any Error) -> Void
    private var resolved: (any AgentApprovalEventStore)??

    public init(
        resolve: @escaping Resolve,
        onFailure: @escaping @Sendable (any Error) -> Void = { _ in }
    ) {
        self.resolve = resolve
        self.onFailure = onFailure
    }

    public func loadEvents() async throws -> [Sessions.ApprovalEvent] {
        guard let store = store() else {
            return []
        }

        return try await store.loadEvents()
    }

    public func append(
        _ event: Sessions.ApprovalEvent
    ) async throws {
        try await store()?.append(event)
    }

    private func store() -> (any AgentApprovalEventStore)? {
        if let resolved {
            return resolved
        }

        let store: (any AgentApprovalEventStore)?

        do {
            store = try resolve()
        } catch {
            onFailure(error)
            store = nil
        }

        resolved = .some(store)

        return store
    }
}
