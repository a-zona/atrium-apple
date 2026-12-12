import Testing
import Foundation
@testable import Atrium

struct ChatTemplateTests {
    // The vendored llama_chat_apply_template does not substitute {{ role }} /
    // {{ content }} placeholders; it detects a built-in template from the string
    // and formats with that template's hardcoded layout. A template containing
    // <|im_start|> (without <|im_sep|> or <end_of_utterance>) is detected as
    // ChatML, whose per-message output is "<|im_start|>{role}\n{content}<|im_end|>\n".
    // The original assertions' intent is preserved: roles and content present,
    // ordering preserved, system included.
    private let template = "<|im_start|>{{ role }}\n{{ content }}<|im_end|>\n"

    @Test func appliesRolesAndContent() throws {
        let history = [
            ChatTurn(role: .user, content: "Hello"),
            ChatTurn(role: .assistant, content: "Hi there"),
            ChatTurn(role: .user, content: "Brainstorm names")
        ]
        let result = try ChatTemplate.apply(template: template, systemPrompt: nil, history: history)
        #expect(result.contains("Hello"))
        #expect(result.contains("Brainstorm names"))
        #expect(result.contains("<|im_start|>user"))
        #expect(result.contains("<|im_start|>assistant"))
        // Ordering: user content appears before the following assistant content
        if let hello = result.range(of: "Hello"), let brainstorm = result.range(of: "Brainstorm names") {
            #expect(hello.lowerBound < brainstorm.lowerBound)
        } else {
            #expect(Bool(false))
        }
    }

    @Test func systemPromptIsIncludedWhenPresent() throws {
        let history = [ChatTurn(role: .user, content: "hi")]
        let withSystem = try ChatTemplate.apply(template: template, systemPrompt: "You are a teacher.", history: history)
        let withoutSystem = try ChatTemplate.apply(template: template, systemPrompt: nil, history: history)
        #expect(withSystem.contains("You are a teacher."))
        #expect(!withoutSystem.contains("teacher"))
    }
}
