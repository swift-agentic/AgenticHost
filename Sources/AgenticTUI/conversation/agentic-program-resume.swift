import CryptoKit
import Foundation
import Terminal

/// Tells the terminal how to bring the open conversation back after the
/// terminal restarts, as Program Resume Protocol reports (OSC 7577):
/// `agentic conversation --session <id> --agent <agent>` in the workspace.
/// The terminal decides whether it trusts and runs that.
///
/// The protocol's token (`OSC7577_TOKEN`) is its feature detection: without
/// one nothing is written. A report goes out when the command changes.
struct AgenticProgramResume {
    static let tokenName = "OSC7577_TOKEN"
    static let program = "agentic"

    private let token: String?
    private let write: (String) -> Void
    private var reported: [String]?

    init(
        stream: TerminalStream,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.token = environment[Self.tokenName].flatMap { $0.isEmpty ? nil : $0 }
        self.write = { Terminal.write($0, to: stream) }
    }

    /// The conversation to come back to, in `directory`.
    mutating func update(
        session: String,
        agent: String,
        directory: String
    ) {
        let command = [Self.program, "conversation", "--session", session, "--agent", agent]
        guard let token, command + [directory] != reported else { return }
        // A report with a control character would be rejected whole, and
        // a rejected report removes the record: say nothing instead.
        guard directory.hasPrefix("/"),
              (command + [directory]).allSatisfy(Self.isReportable)
        else { return }
        reported = command + [directory]
        write(Self.sequence(
            pairs: [
                "argv=" + command.map(Self.encoded).joined(separator: ","),
                "cwd=" + Self.encoded(directory),
            ],
            token: token
        ))
    }

    /// The owner ended the console: nothing to bring back. Not for an exit
    /// the terminal caused, which is when the record is needed.
    mutating func clear() {
        guard let token, reported != nil else { return }
        reported = nil
        write(Self.sequence(pairs: ["clear=1"], token: token))
    }

    /// One report: the pairs after `pid` and `time`, closed by the hash of
    /// that body, a `:` and the token.
    static func sequence(
        pairs: [String],
        token: String,
        pid: Int32 = ProcessInfo.processInfo.processIdentifier,
        time: Date = Date()
    ) -> String {
        let body = (["pid=\(pid)", "time=\(Int(time.timeIntervalSince1970))"] + pairs)
            .joined(separator: ":")
        let mac = SHA256.hash(data: Data((body + ":" + token).utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return "\u{1B}]7577;" + body + ":mac=" + mac + "\u{1B}\\"
    }

    private static func encoded(_ text: String) -> String {
        Data(text.utf8).base64EncodedString()
    }

    private static func isReportable(_ text: String) -> Bool {
        !text.unicodeScalars.contains { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) }
    }
}
