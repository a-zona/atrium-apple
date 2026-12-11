import Foundation
import SwiftData
@testable import Atrium

enum TestHelpers {
    static func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Chat.self, Message.self, Tag.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }
}