import Foundation
import llama

/// One-time llama.cpp backend bootstrap. The backend is process-lifetime:
/// `llama_backend_free` is deliberately never called (freeing it while any
/// context may exist is undefined; the process exit reclaims it).
enum LlamaBackend {
    private static let initialized: Void = {
        llama_backend_init()
    }()

    static func ensureInitialized() {
        _ = initialized
    }
}
