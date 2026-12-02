import AgenticPresentation
import AgenticRuntime

/// An application whose structured attachments can open as live views
/// (a code explorer for a code neighbourhood). The terminal hands the
/// provider to every conversation.
public protocol AgenticInteractiveViewsProviding:
    AgenticApplicationProviding
{
    static var interactiveViews: (any AgenticInteractiveViewProviding)? {
        get
    }
}

public extension AgenticApplicationProviding {
    static var hostInteractiveViews: (any AgenticInteractiveViewProviding)? {
        (Self.self as? any AgenticInteractiveViewsProviding.Type)?
            .interactiveViews
    }
}
