import Foundation
import llama

/// Applies a GGUF chat template via llama.cpp's official C API.
/// The vendored `llama_chat_apply_template` is not a jinja parser: it detects a
/// built-in template from the string (or accepts a built-in name) and formats
/// with that template's layout; anything unrecognized fails.
/// Two-pass: size query, then fill. All C buffers are freed before return.
enum ChatTemplate {
    static func apply(template: String, systemPrompt: String?, history: [ChatTurn]) throws -> String {
        var messages: [llama_chat_message] = []
        var allocations: [UnsafeMutablePointer<CChar>] = []
        defer {
            for pointer in allocations { pointer.deallocate() }
        }

        func cstring(_ value: String) -> UnsafeMutablePointer<CChar> {
            let count = value.utf8.count
            let pointer = UnsafeMutablePointer<CChar>.allocate(capacity: count + 1)
            allocations.append(pointer)
            value.withCString { src in
                if count > 0 {
                    pointer.initialize(from: src, count: count)
                }
                pointer[count] = 0
            }
            return pointer
        }

        if let systemPrompt, !systemPrompt.isEmpty {
            messages.append(llama_chat_message(role: cstring("system"), content: cstring(systemPrompt)))
        }
        for turn in history {
            let role = turn.role == .user ? "user" : "assistant"
            messages.append(llama_chat_message(role: cstring(role), content: cstring(turn.content)))
        }

        let needed = llama_chat_apply_template(template, messages, messages.count, true, nil, 0)
        guard needed > 0 else { throw LlamaEngineError.chatTemplateFailed }
        let capacity = needed + 1

        let resultPointer = UnsafeMutablePointer<CChar>.allocate(capacity: Int(capacity))
        defer { resultPointer.deallocate() }
        let written = llama_chat_apply_template(template, messages, messages.count, true, resultPointer, capacity)
        guard written > 0 else { throw LlamaEngineError.chatTemplateFailed }
        let bytes = UnsafeBufferPointer(start: resultPointer, count: Int(written)).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
