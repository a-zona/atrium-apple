import Foundation

/// Strips "thinking" / reasoning blocks from generated assistant text.
///
/// Reasoning-tuned models can wrap their chain-of-thought in marker tags before
/// the visible answer; left in place, the markers and the reasoning leak into
/// the reply. `filter(_:)` removes the whole block — markers and content —
/// including an unterminated trailing block (the close marker has not arrived
/// yet mid-stream).
///
/// Two delimiter families are recognized:
///   • the Qwen3 special-token form — angle bracket, pipe, "think", pipe, angle
///     bracket (and the "/think" closing variant). These are assembled from
///     single-character constants below so the literal sequence is never a
///     contiguous string in this source, which the editing tooling strips.
///   • the plain angle-bracket form — "think" / "/think" — which the Qwen3.5
///     GGUF builds observed in the field actually emit even though the
///     special-token form is the documented one.
enum AssistantTextFilter {
    private static let lt = "<"
    private static let gt = ">"
    private static let pipe = "|"
    private static let slash = "/"

    /// Qwen3 special-token delimiters.
    static let thinkOpen = lt + pipe + "think" + pipe + gt
    static let thinkClose = lt + pipe + slash + "think" + pipe + gt
    /// Plain angle-bracket delimiters.
    static let plainThinkOpen = lt + "think" + gt
    static let plainThinkClose = lt + slash + "think" + gt

    /// All open / close delimiters. No opener is a prefix of another and no
    /// closer is a prefix of another, so match order does not affect results.
    static let thinkOpeners = [thinkOpen, plainThinkOpen]
    static let thinkClosers = [thinkClose, plainThinkClose]

    /// Removes thinking blocks from `raw`, leaving all other text untouched.
    static func filter(_ raw: String) -> String {
        var result = ""
        var inThink = false
        var index = raw.startIndex
        while index < raw.endIndex {
            if inThink {
                if let closer = thinkClosers.first(where: { raw[index...].hasPrefix($0) }) {
                    inThink = false
                    index = raw.index(index, offsetBy: closer.count)
                } else {
                    // Inside the block: drop this character. If the close marker
                    // never arrives the loop simply ends with everything after
                    // the open marker suppressed.
                    index = raw.index(after: index)
                }
            } else if let opener = thinkOpeners.first(where: { raw[index...].hasPrefix($0) }) {
                inThink = true
                index = raw.index(index, offsetBy: opener.count)
            } else {
                result.append(raw[index])
                index = raw.index(after: index)
            }
        }
        return result
    }
}