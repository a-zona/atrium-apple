import Foundation

/// Strips Qwen3 "thinking" blocks from generated assistant text.
///
/// A Qwen3 model can wrap reasoning in a pair of special-token markers (and may
/// emit an empty block). When that happens the markers and any reasoning leak
/// into the visible reply. `filter(_:)` removes the whole block — both markers
/// and the content between them — including an unterminated trailing block (the
/// close marker has not arrived yet mid-stream).
///
/// The markers are assembled from single characters so the literal special-token
/// form is never a contiguous string in this source (tooling mangles it on
/// write). They are the Qwen3 thinking delimiters; if a model variant uses
/// different ones, change `thinkName` / `thinkCloseName` only.
enum AssistantTextFilter {
    private static let angleOpen = "<" + "|"
    private static let angleClose = "|" + ">"
    private static let thinkName = "think"
    private static let thinkCloseName = "/think"

    static let thinkOpen = angleOpen + thinkName + angleClose
    static let thinkClose = angleOpen + thinkCloseName + angleClose

    /// Removes thinking blocks from `raw`, leaving all other text untouched.
    static func filter(_ raw: String) -> String {
        var result = ""
        var inThink = false
        var index = raw.startIndex
        while index < raw.endIndex {
            if inThink {
                if raw[index...].hasPrefix(thinkClose) {
                    inThink = false
                    index = raw.index(index, offsetBy: thinkClose.count)
                } else {
                    // Inside the block: drop this character. If the close marker
                    // never arrives the loop simply ends with everything after
                    // the open marker suppressed.
                    index = raw.index(after: index)
                }
            } else if raw[index...].hasPrefix(thinkOpen) {
                inThink = true
                index = raw.index(index, offsetBy: thinkOpen.count)
            } else {
                result.append(raw[index])
                index = raw.index(after: index)
            }
        }
        return result
    }
}