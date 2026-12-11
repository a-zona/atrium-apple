import SwiftUI
import SwiftData

@main
struct AtriumApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: [Chat.self, Message.self, Tag.self])
    }
}
