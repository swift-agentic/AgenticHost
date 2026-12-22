import Foundation
import Terminal

/// Reports what the console is doing to the terminal, as Program Status
/// Protocol reports (OSC 7501): working, blocked on the owner, done, idle.
/// A multiplexer shows it on the pane, so an unfocused console says when it
/// needs its owner.
///
/// Reports go out only where the environment names a terminal that reads
/// them; elsewhere nothing is written. A report is sent when the state
/// changes, never repeated.
struct AgenticProgramStatus {
    enum State: Equatable {
        case idle
        case working
        /// The owner has to approve or review something.
        case permission(String)
        /// The owner has to answer a question.
        case question(String)
        /// A run settled and the owner has not come back yet.
        case done
    }

    /// Environment names set by terminals that read OSC 7501.
    static let terminals = ["REX_BLOCK", "OSC7577_TOKEN"]
    static let application = "agentic"
    /// Decoded bytes of `msg`; the protocol allows 2048.
    static let messageLimit = 200

    private let write: ((String) -> Void)?
    private var reported: State?

    init(
        stream: TerminalStream,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        let supported = Self.terminals.contains { environment[$0]?.isEmpty == false }
        self.write = supported ? { Terminal.write($0, to: stream) } : nil
    }

    init(write: @escaping (String) -> Void) {
        self.write = write
    }

    /// What to report now. `settled`: a run ended since the last call;
    /// `attended`: the owner pressed a key since the last call.
    mutating func update(
        blocked: State?,
        running: Bool,
        settled: Bool,
        attended: Bool
    ) {
        let next: State
        if let blocked {
            next = blocked
        } else if running {
            next = .working
        } else if settled, !attended {
            next = .done
        } else if reported == .done, !attended {
            next = .done
        } else {
            next = .idle
        }
        report(next)
    }

    /// The console is leaving: no record stays behind.
    mutating func clear() {
        guard reported != nil else { return }
        reported = nil
        write?("\u{1B}]7501;state=clear\u{1B}\\")
    }

    private mutating func report(_ state: State) {
        guard state != reported else { return }
        reported = state
        write?(Self.sequence(for: state))
    }

    /// One report. Every report repeats `app`: a report replaces its record.
    static func sequence(for state: State) -> String {
        var pairs: [String]
        switch state {
        case .idle:
            pairs = ["state=idle"]
        case .working:
            pairs = ["state=working"]
        case .permission(let message):
            pairs = ["state=blocked", "kind=permission"] + Self.message(message)
        case .question(let message):
            pairs = ["state=blocked", "kind=question"] + Self.message(message)
        case .done:
            pairs = ["state=done"]
        }
        pairs.append("app=\(application)")
        return "\u{1B}]7501;" + pairs.joined(separator: ":") + "\u{1B}\\"
    }

    /// `msg` as base64 of one line without control characters; a report
    /// that carried one would be discarded whole.
    private static func message(_ text: String) -> [String] {
        let line = String(
            String.UnicodeScalarView(
                text.unicodeScalars.map { scalar in
                    let value = scalar.value
                    let control = value < 0x20 || (0x7F...0x9F).contains(value)
                    return control ? " " : scalar
                }
            )
        ).trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return [] }
        var bytes = Array(line.utf8.prefix(messageLimit))
        // A cut inside a character would not decode as UTF-8.
        while String(bytes: bytes, encoding: .utf8) == nil, !bytes.isEmpty {
            bytes.removeLast()
        }
        return ["msg=" + Data(bytes).base64EncodedString()]
    }
}
