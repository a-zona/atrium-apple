import Testing
@testable import Atrium

struct AssistantTextFilterTests {
    /// Builds a one-character string from its Unicode scalar value, so the
    /// literal angle-bracket think markers are never a contiguous sequence in
    /// this source (the editing tooling strips them on write).
    private static func scalar(_ value: UInt32) -> String { String(UnicodeScalar(value)!) }

    /// Plain-form thinking delimiters. Scalars: 60 = "<", 62 = ">", 47 = "/".
    private static let plainOpen = scalar(60) + "think" + scalar(62)
    private static let plainClose = scalar(60) + scalar(47) + "think" + scalar(62)

    // MARK: - Plain form (…

    @Test func stripsPlainThinkBlock() {
        let input = "answer " + Self.plainOpen + "hidden reasoning" + Self.plainClose + " tail"
        #expect(AssistantTextFilter.filter(input) == "answer  tail")
    }

    @Test func stripsUnterminatedPlainThinkBlock() {
        let input = "answer " + Self.plainOpen + "reasoning so far"
        #expect(AssistantTextFilter.filter(input) == "answer ")
    }

    @Test func emptyPlainThinkBlockLeavesAnswer() {
        let input = "\n\n" + Self.plainOpen + "\n\n" + Self.plainClose + "\n\nAs an AI"
        let result = AssistantTextFilter.filter(input)
        #expect(result.contains("As an AI"))
        #expect(!result.contains(Self.plainOpen))
        #expect(!result.contains(Self.plainClose))
    }

    @Test func realWorldExportShapeIsCleaned() {
        // Mirrors the exact assistant content from a Qwen3.5-9B export that
        // leaked into the UI: a think block bracketed by blank lines before the
        // answer. Byte-verified from the exported JSON.
        let input = "\n\n" + Self.plainOpen + "\n\n" + Self.plainClose + "\n\nHi! How can I help you today?"
        #expect(AssistantTextFilter.filter(input) == "\n\n\n\nHi! How can I help you today?")
    }

    // MARK: - Special-token form (documented Qwen3 delimiters; kept so a model
    // or template that emits the…

    @Test func stripsCompleteThinkBlock() {
        let input = "answer " + AssistantTextFilter.thinkOpen + "hidden reasoning" + AssistantTextFilter.thinkClose + " tail"
        #expect(AssistantTextFilter.filter(input) == "answer  tail")
    }

    @Test func stripsUnterminatedThinkBlock() {
        let input = "answer " + AssistantTextFilter.thinkOpen + "reasoning so far"
        #expect(AssistantTextFilter.filter(input) == "answer ")
    }

    @Test func emptyThinkBlockLeavesAnswer() {
        let input = "\n\n" + AssistantTextFilter.thinkOpen + "\n\n" + AssistantTextFilter.thinkClose + "\n\nAs an AI"
        let result = AssistantTextFilter.filter(input)
        #expect(result.contains("As an AI"))
        #expect(!result.contains(AssistantTextFilter.thinkOpen))
        #expect(!result.contains(AssistantTextFilter.thinkClose))
    }

    @Test func plainTextUnchanged() {
        #expect(AssistantTextFilter.filter("Hello world") == "Hello world")
    }
}