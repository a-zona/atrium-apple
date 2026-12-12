import Testing
import Foundation
@testable import Atrium

struct FileChecksumTests {
    @Test func knownVector() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("checksum-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("abc.txt")
        try Data("abc".utf8).write(to: file)
        // echo -n abc | shasum -a 256
        #expect(try FileChecksum.sha256(of: file) ==
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func missingFileThrows() {
        #expect(throws: (any Error).self) {
            _ = try FileChecksum.sha256(of: URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)"))
        }
    }
}
