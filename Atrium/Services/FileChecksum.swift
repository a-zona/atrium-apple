import Foundation
import CryptoKit

enum FileChecksum {
    /// Streams the file in 1 MB chunks (models are multi-GB) and returns the
    /// lowercase hex SHA-256.
    static func sha256(of url: URL) throws -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 1_045_760 // 1 MB + 64 (SHA block size)
        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
