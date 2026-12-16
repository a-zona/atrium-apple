import Foundation

/// A client-side chat command, intercepted in the composer before the text ever
/// reaches the model. The engine does not need to "support" these — the app
/// parses and dispatches them locally.
///
/// Only exact matches are intercepted. Anything else — ordinary text, an
/// unknown `/foo`, a path like `/usr/bin`, a typo — returns `nil` from `parse`
/// so the message is sent to the model as a normal turn (Review Focus 3: a
/// message that merely begins with "/" must never silently vanish).
enum SlashCommand: String, CaseIterable, Sendable {
    case help
    case status
    case clear
    case retry
    case copy
    case compact

    /// The text the user types, e.g. "/status".
    var invocation: String { "/" + rawValue }

    /// One-line description surfaced by `/help`.
    var summary: String {
        switch self {
        case .help: return "List available commands"
        case .status: return "Show model, context usage, and memory"
        case .clear: return "Delete all messages in this chat"
        case .retry: return "Re-run the last prompt"
        case .copy: return "Copy the last assistant reply"
        case .compact: return "Summarize older messages into a compact context"
        }
    }

    /// Parses the first whitespace-delimited token of `text`. Returns a command
    /// only for an exact (case-insensitive) match; trailing arguments are
    /// accepted and ignored (e.g. "/status now" → `.status`). Everything else —
    /// ordinary text, unknown commands, paths — returns `nil`.
    static func parse(_ text: String) -> SlashCommand? {
        guard let first = text.split(whereSeparator: { $0.isWhitespace }).first,
              first.hasPrefix("/") else { return nil }
        let name = String(first.dropFirst()).lowercased()
        return SlashCommand(rawValue: name)
    }
}
