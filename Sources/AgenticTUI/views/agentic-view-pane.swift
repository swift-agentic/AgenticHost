import Foundation
import Surface
import Terminal

/// One pane that shows text which changes underneath it: a title, a body the
/// owner scrolls, and a footer of keys. Each view of a host's session
/// (`agentic view …`) is this pane with its own content.
@MainActor
enum AgenticViewPane {
    struct Content: Equatable {
        var title: String
        /// Already fitted to the columns given; may carry terminal styling.
        var lines: [String]
        var footer: String
    }

    /// Runs until the owner closes the pane (`q` or ctrl-c).
    /// - content: the pane's text for a width; asked about twice a second.
    /// - key: a key the pane does not use itself; returns a notice to show.
    /// - followsEnd: keep the newest lines on screen until the owner scrolls up.
    static func run(
        followsEnd: Bool = false,
        content: @escaping @MainActor (Int) async -> Content,
        key: @escaping @MainActor (SurfaceInput.Key) async -> String? = { _ in nil }
    ) async throws {
        let stream = TerminalStream.standardError
        let session = try TerminalSession(
            options: TerminalSession.Options(
                useAlternateScreen: true,
                hideCursor: true,
                useRawMode: true,
                useBracketedPaste: false,
                useMouseTracking: false,
                keyboardProtocol: .kitty,
                controlSignalBehavior: .input,
                restoreOnInterrupt: true,
                outputStream: stream
            )
        )
        // Long lines are cut at the edge, not wrapped into the next row.
        Terminal.write("\u{1B}[?7l", to: stream)
        defer {
            Terminal.write("\u{1B}[?7h", to: stream)
            session.restore()
        }

        let reader = TerminalKeyReader()
        var shown: Content?
        var drawn: (Content, Int, Int, Int, String?)?
        var offset = 0
        var pinnedToEnd = followsEnd
        var notice: String?
        var tick = 0

        while true {
            let size = Terminal.size(for: stream)
            let body = max(1, size.rows - 2)
            if tick % 5 == 0 || shown == nil {
                shown = await content(size.columns)
            }
            tick += 1
            let current = shown ?? .init(title: "", lines: [], footer: "")
            let last = max(0, current.lines.count - body)
            if pinnedToEnd { offset = last }
            offset = min(max(0, offset), last)

            if drawn?.0 != current || drawn?.1 != offset || drawn?.2 != size.rows
                || drawn?.3 != size.columns || drawn?.4 != notice {
                var frame = "\u{1B}[H\u{1B}[1m" + current.title + "\u{1B}[0m\u{1B}[K\r\n"
                let visible = current.lines.dropFirst(offset).prefix(body)
                for line in visible {
                    frame += line + "\u{1B}[0m\u{1B}[K\r\n"
                }
                for _ in visible.count..<body {
                    frame += "\u{1B}[K\r\n"
                }
                frame += "\u{1B}[2m" + (notice ?? current.footer) + "\u{1B}[0m\u{1B}[K"
                Terminal.write(frame, to: stream)
                drawn = (current, offset, size.rows, size.columns, notice)
            }

            for event in reader.readEvents(timeoutMilliseconds: 100, maximumCount: 32) {
                let pressed: SurfaceInput.Key
                switch event {
                case .key(let value): pressed = value
                case .stroke(let stroke): pressed = stroke.key
                case .paste, .pointer: continue
                }
                notice = nil
                switch pressed {
                case .char("q"), .control("C"):
                    return
                case .char("j"), .down:
                    offset += 1
                    pinnedToEnd = followsEnd && offset >= last
                case .char("k"), .up:
                    offset -= 1
                    pinnedToEnd = false
                case .control("D"):
                    offset += body / 2
                    pinnedToEnd = followsEnd && offset >= last
                case .control("U"):
                    offset -= body / 2
                    pinnedToEnd = false
                case .char("g"):
                    offset = 0
                    pinnedToEnd = false
                case .char("G"):
                    offset = last
                    pinnedToEnd = followsEnd
                default:
                    notice = await key(pressed)
                    // A key may have changed what there is to show.
                    shown = await content(size.columns)
                }
            }
        }
    }
}
