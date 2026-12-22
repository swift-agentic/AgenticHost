import Agentic

extension ContextWindow.Policy {
    /// Context budget of an interactive conversation. History is
    /// append-only: nothing sent is rewritten, so the provider's prompt
    /// cache keeps hitting. Past 60% of the input limit the conversation is
    /// advised to `:compact`; a request that would not fit pauses before it
    /// is sent. Compaction replaces older results with pointers that the
    /// session readers resolve. Schemas are advertised in core form when the
    /// Agent can inspect capabilities for the rest.
    ///
    /// The input limit is the model's own where it is known, up to a
    /// ceiling: a window of a million tokens is allowed by some models, but
    /// every request pays for what it carries and long histories dilute
    /// attention. A model with no recorded limit gets the conservative one.
    static func conversation(
        inputLimit: Int?
    ) -> ContextWindow.Policy {
        .init(
        preferredInputTokens: 16_000,
        maximumInputTokens: min(inputLimit ?? unknownModelInputTokens, inputTokenCeiling),
        reservedOutputTokens: 8_000,
        history: .init(
            maximumTurns: 4,
            maximumTokens: 32_000,
            elideResultsOver: 512,
            elisionBatch: 4,
            mode: .append_only,
            softLimit: 0.6
        ),
        schemas: .core
        )
    }

    static let unknownModelInputTokens = 96_000
    static let inputTokenCeiling = 400_000
}
