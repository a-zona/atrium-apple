import Testing
@testable import Atrium

struct AssistantTextFilterTests {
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