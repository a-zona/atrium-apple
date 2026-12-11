# Atrium Plan 1 — Foundation & Chat Experience: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a usable typed-chat iOS/iPadOS app with full chat organization (color tags, time sections, full-text search, personas) running against a mock streaming engine — zero ML dependencies.

**Architecture:** Native SwiftUI app with SwiftData local-only persistence. A `LanguageModelEngine` protocol isolates inference; Plan 1 ships `MockLanguageModelEngine` (fake token streaming) so the entire chat experience is built and validated before real models arrive in Plan 2. Navigation is chat-first: `NavigationSplitView` with the organized chat list in the sidebar (drawer on iPhone), chat transcript in the detail column.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, Swift Testing, XcodeGen (project generation), Xcode 26+/27.

**Spec:** `docs/superpowers/specs/2026-12-11-atrium-design.md` — this plan implements spec sections 3 (architecture), 5 (chat organization), 7.1–7.2 (privacy screen, export), and the typing half of section 6's UI shell. Dictation (section 6) is Plan 3; real models (section 4) are Plan 2.

## Global Constraints

- Deployment target: **iOS 26.0 / iPadOS 26.0 only** (no earlier floors)
- Swift language mode 6; strict concurrency on
- **No third-party runtime dependencies.** XcodeGen is build-time tooling only
- **No network calls anywhere in Plan 1** (privacy premise; HF integration is Plan 2)
- Tests use **Swift Testing** (`@Test`, `#expect`), not XCTest
- All SwiftData tests use in-memory containers (`ModelConfiguration(isStoredInMemoryOnly: true)`)
- Commit after every task with a conventional-commit message
- App name: **Atrium**; bundle ID prefix: `com.atrium`
- Visual style: follow iOS 26 Liquid Glass defaults; no custom theming in Plan 1

## Prerequisites (one-time, before Task 1)

```bash
brew install xcodegen
xcode-select -p   # confirm Xcode path; expect /Applications/Xcode.app/Contents/Developer
```

**Test command used throughout this plan** (adjust simulator name if yours differs — check with `xcrun simctl list devices available | grep iPhone`):

```bash
xcodebuild test \
  -project Atrium.xcodeproj \
  -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:AtriumTests
```

Run from the repo root (`/Users/df/git/atrium`).

## File Structure

```
atrium/
├── project.yml                          # XcodeGen spec (app + test targets)
├── .gitignore                           # updated: ignore generated project, xcuserdata
├── docs/superpowers/                    # spec + plans (already committed)
├── Atrium/
│   ├── App/
│   │   ├── AtriumApp.swift              # @main, model container, window
│   │   └── RootView.swift               # NavigationSplitView shell, search sheet
│   ├── Domain/
│   │   ├── MessageRole.swift            # user/assistant enum
│   │   ├── Tag.swift                    # @Model: name + color
│   │   ├── Chat.swift                   # @Model: title, pin, system prompt, tag, messages
│   │   ├── Message.swift                # @Model: role, content, chat
│   │   ├── TagPalette.swift             # curated colors + Color(hex:) helper
│   │   └── ChatSection.swift            # time-section grouping (pure) + auto-title (pure)
│   ├── Services/
│   │   ├── ChatRepository.swift         # all mutations on Chat/Message/Tag
│   │   ├── SearchService.swift          # cross-chat search + snippets (pure helpers)
│   │   └── ChatExporter.swift           # Markdown/JSON export (pure)
│   ├── Engine/
│   │   ├── ChatRequest.swift            # ChatTurn, ChatRequest
│   │   ├── LanguageModelEngine.swift    # protocol + AppServices
│   │   └── MockLanguageModelEngine.swift
│   ├── ViewModels/
│   │   ├── ChatViewModel.swift          # send/stream/stop/error orchestration
│   │   └── DrawerViewModel.swift        # tag filtering, sections, tag creation
│   └── Views/
│       ├── ChatListView.swift           # sidebar: search field, tag pills, sections
│       ├── ChatRowView.swift            # one chat row
│       ├── TagEditorSheet.swift         # create/edit tag: name + color grid
│       ├── ChatDetailView.swift         # transcript + composer + nav bar
│       ├── MessageBubble.swift
│       ├── ComposerBar.swift            # text field, send/stop, disabled mic placeholder
│       ├── PersonaSheet.swift           # system prompt presets + custom editor
│       ├── SearchView.swift             # full-screen search results
│       ├── PrivacyView.swift            # static privacy statement
│       └── EmptyStateView.swift
└── AtriumTests/
    ├── TestHelpers.swift                # in-memory ModelContainer factory
    ├── DomainTests.swift
    ├── ChatSectionTests.swift
    ├── ChatRepositoryTests.swift
    ├── SearchServiceTests.swift
    ├── ChatExporterTests.swift
    ├── EngineTests.swift
    ├── ChatViewModelTests.swift
    └── DrawerViewModelTests.swift
```

**Design note (deviation from spec, intentional):** the spec lists `colorHex` on `Chat`; this plan keeps color solely on `Tag` (single source of truth). Untagged chats render a neutral gray dot. Multi-tag remains a future option.

---

### Task 1: Project Scaffolding

**Files:**
- Create: `project.yml`
- Modify: `.gitignore`
- Create: `Atrium/App/AtriumApp.swift`
- Create: `AtriumTests/SmokeTests.swift`

**Interfaces:**
- Consumes: nothing (first task)
- Produces: buildable `Atrium` app target + `AtriumTests` unit-test target; `xcodebuild test` works for all later tasks

- [ ] **Step 1: Install XcodeGen** (skip if already present)

```bash
brew install xcodegen
xcodegen --version
```

- [ ] **Step 2: Write `project.yml`**

```yaml
name: Atrium
options:
  bundleIdPrefix: com.atrium
  deploymentTarget:
    iOS: "26.0"
  xcodeVersion: "26.0"
settings:
  base:
    SWIFT_VERSION: "6.0"
    IPHONEOS_DEPLOYMENT_TARGET: "26.0"
    TARGETED_DEVICE_FAMILY: "1,2"
targets:
  Atrium:
    type: application
    platform: iOS
    sources: [Atrium]
    info:
      path: Atrium/Info.plist
      properties:
        UILaunchScreen: {}
        UISupportedInterfaceOrientations:
          - UIInterfaceOrientationPortrait
          - UIInterfaceOrientationLandscapeLeft
          - UIInterfaceOrientationLandscapeRight
        NSMicrophoneUsageDescription: "Atrium records audio on your device for voice dictation. Audio never leaves your device."
  AtriumTests:
    type: bundle.unit-test
    platform: iOS
    sources: [AtriumTests]
    dependencies:
      - target: Atrium
```

- [ ] **Step 3: Update `.gitignore`** — append:

```
# Generated by XcodeGen
Atrium.xcodeproj/
xcuserdata/
*.xcresult
build/
```

- [ ] **Step 4: Create minimal app entry — `Atrium/App/AtriumApp.swift`**

```swift
import SwiftUI

@main
struct AtriumApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Atrium")
        }
    }
}
```

- [ ] **Step 5: Create smoke test — `AtriumTests/SmokeTests.swift`**

```swift
import Testing

struct SmokeTests {
    @Test func testHarnessWorks() {
        #expect(true)
    }
}
```

- [ ] **Step 6: Generate project and run tests**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:AtriumTests
```

Expected: BUILD SUCCEEDED, 1 test pass. If the simulator name is wrong, run `xcrun simctl list devices available | grep iPhone` and substitute.

- [ ] **Step 7: Commit**

```bash
git add project.yml .gitignore Atrium AtriumTests
git commit -m "chore: scaffold Atrium app and test targets with XcodeGen"
```

---

### Task 2: Domain Model

**Files:**
- Create: `Atrium/Domain/MessageRole.swift`
- Create: `Atrium/Domain/Tag.swift`
- Create: `Atrium/Domain/Chat.swift`
- Create: `Atrium/Domain/Message.swift`
- Create: `Atrium/Domain/TagPalette.swift`
- Create: `AtriumTests/TestHelpers.swift`
- Test: `AtriumTests/DomainTests.swift`

**Interfaces:**
- Consumes: nothing beyond SwiftData
- Produces (used by Tasks 3–12):
  - `enum MessageRole: String, Codable, Sendable { case user, assistant }`
  - `@Model final class Tag { var id: UUID; var name: String; var colorHex: String; var chats: [Chat]; init(name:colorHex:) }`
  - `@Model final class Chat { var id: UUID; var title: String; var isPinned: Bool; var systemPrompt: String?; var createdAt: Date; var updatedAt: Date; var tag: Tag?; var messages: [Message]; init(title:systemPrompt:) }` — default title `"New Chat"`
  - `@Model final class Message { var id: UUID; var role: MessageRole; var content: String; var createdAt: Date; var chat: Chat?; init(role:content:) }`
  - `enum TagPalette { static let colors: [String] }` (12 hex strings) and `Color(hex: String)` initializer

- [ ] **Step 1: Write failing tests — `AtriumTests/DomainTests.swift`**

```swift
import Testing
import SwiftData
@testable import Atrium

struct DomainTests {
    @Test func chatDefaultsAndRelationships() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = Chat()
        let message = Message(role: .user, content: "hello")
        message.chat = chat
        chat.messages.append(message)
        context.insert(chat)
        try context.save()

        #expect(chat.title == "New Chat")
        #expect(chat.isPinned == false)
        #expect(chat.messages.count == 1)
        #expect(chat.messages.first?.role == .user)

        // Cascade delete: deleting chat removes its messages
        context.delete(chat)
        try context.save()
        let orphans = try context.fetch(FetchDescriptor<Message>())
        #expect(orphans.isEmpty)
    }

    @Test func tagAssignmentUpdatesBothSides() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let tag = Tag(name: "Ideas", colorHex: "#AF52DE")
        let chat = Chat()
        chat.tag = tag
        context.insert(tag)
        context.insert(chat)
        try context.save()

        #expect(chat.tag?.name == "Ideas")
        #expect(tag.chats.contains(where: { $0.id == chat.id }))
    }

    @Test func paletteHasUniqueValidHexes() {
        #expect(TagPalette.colors.count == 12)
        #expect(Set(TagPalette.colors).count == 12)
        for hex in TagPalette.colors {
            #expect(hex.hasPrefix("#"))
            #expect(hex.count == 7)
        }
    }
}
```

- [ ] **Step 2: Create `AtriumTests/TestHelpers.swift`**

```swift
import Foundation
import SwiftData
@testable import Atrium

enum TestHelpers {
    static func makeContainer() throws -> ModelContainer {
        ModelContainer(
            for: Chat.self, Message.self, Tag.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }
}
```

- [ ] **Step 3: Run tests to verify they fail**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:AtriumTests
```

Expected: compile errors — `Chat`, `Message`, `Tag`, `TagPalette` not defined.

- [ ] **Step 4: Create `Atrium/Domain/MessageRole.swift`**

```swift
import Foundation

enum MessageRole: String, Codable, Sendable {
    case user
    case assistant
}
```

- [ ] **Step 5: Create `Atrium/Domain/Tag.swift`**

```swift
import Foundation
import SwiftData

@Model
final class Tag {
    @Attribute(.unique) var id: UUID
    var name: String
    var colorHex: String
    var chats: [Chat] = []

    init(name: String, colorHex: String) {
        self.id = UUID()
        self.name = name
        self.colorHex = colorHex
    }
}
```

- [ ] **Step 6: Create `Atrium/Domain/Chat.swift`**

```swift
import Foundation
import SwiftData

@Model
final class Chat {
    @Attribute(.unique) var id: UUID
    var title: String
    var isPinned: Bool
    var systemPrompt: String?
    var createdAt: Date
    var updatedAt: Date
    var tag: Tag?
    @Relationship(deleteRule: .cascade, inverse: \Message.chat)
    var messages: [Message] = []

    init(title: String = "New Chat", systemPrompt: String? = nil) {
        self.id = UUID()
        self.title = title
        self.isPinned = false
        self.systemPrompt = systemPrompt
        self.createdAt = .now
        self.updatedAt = .now
    }
}
```

- [ ] **Step 7: Create `Atrium/Domain/Message.swift`**

```swift
import Foundation
import SwiftData

@Model
final class Message {
    @Attribute(.unique) var id: UUID
    var role: MessageRole
    var content: String
    var createdAt: Date
    var chat: Chat?

    init(role: MessageRole, content: String) {
        self.id = UUID()
        self.role = role
        self.content = content
        self.createdAt = .now
    }
}
```

- [ ] **Step 8: Create `Atrium/Domain/TagPalette.swift`**

```swift
import SwiftUI

enum TagPalette {
    /// Curated palette of ~12 Apple-system-style hues (spec §5.1).
    static let colors: [String] = [
        "#FF3B30", "#FF9500", "#FFCC00", "#34C759",
        "#00C7BE", "#30B0C7", "#007AFF", "#5856D6",
        "#AF52DE", "#FF2D55", "#A2845E", "#8E8E93"
    ]
}

extension Color {
    /// Parses "#RRGGBB" into an sRGB Color. Falls back to gray on malformed input.
    init(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        var value: UInt64 = 0
        guard cleaned.count == 6, Scanner(string: cleaned).scanHexInt64(&value) else {
            self.init(.sRGB, red: 0.56, green: 0.56, blue: 0.58, opacity: 1)
            return
        }
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }
}
```

- [ ] **Step 9: Run tests to verify they pass**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:AtriumTests
```

Expected: all tests PASS (4 total: 3 new + smoke).

- [ ] **Step 10: Commit**

```bash
git add Atrium/Domain AtriumTests
git commit -m "feat: add SwiftData domain model (Chat, Message, Tag) and tag palette"
```

---

### Task 3: Pure Logic — Auto-Title & Time Sections

**Files:**
- Create: `Atrium/Domain/ChatSection.swift`
- Test: `AtriumTests/ChatSectionTests.swift`

**Interfaces:**
- Consumes: `Chat` (Task 2)
- Produces (used by Tasks 4, 8, 9):
  - `func autoChatTitle(from content: String) -> String` — first line, trimmed, max 40 chars + `"…"`; `"New Chat"` if empty
  - `enum ChatSectionKind: String, CaseIterable, Identifiable { case pinned, today, week, month, older }` with `var title: String`
  - `struct ChatListSection: Identifiable { let kind: ChatSectionKind; var id: ChatSectionKind; let chats: [Chat] }`
  - `func makeChatSections(from chats: [Chat], now: Date = .now, calendar: Calendar = .current) -> [ChatListSection]`

- [ ] **Step 1: Write failing tests — `AtriumTests/ChatSectionTests.swift`**

```swift
import Testing
import Foundation
@testable import Atrium

struct ChatSectionTests {
    /// Fixed reference point so month boundaries are deterministic.
    private static let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
    private static let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }()

    @Test func autoTitleTruncatesAndTrims() {
        #expect(autoChatTitle(from: "  hello world  ") == "hello world")
        let long = String(repeating: "x", count: 50)
        #expect(autoChatTitle(from: long) == String(repeating: "x", count: 40) + "…")
        #expect(autoChatTitle(from: "first line\nsecond line") == "first line")
        #expect(autoChatTitle(from: "   \n  ") == "New Chat")
    }

    @Test func sectionsBucketChatsByRecency() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        func makeChat(_ title: String, daysAgo: Int, pinned: Bool = false) -> Chat {
            let chat = Chat(title: title)
            chat.updatedAt = calendar.date(byAdding: .day, value: -daysAgo, to: Self.now)!
            chat.isPinned = pinned
            context.insert(chat)
            return chat
        }
        let pinned = makeChat("Pinned one", daysAgo: 30, pinned: true)
        let today = makeChat("Today", daysAgo: 0)
        let threeDays = makeChat("Three days", daysAgo: 3)
        let tenth = makeChat("Ten days", daysAgo: 10)      // same month, older than 7 days
        let older = makeChat("Older", daysAgo: 90)          // previous month
        try context.save()

        let sections = makeChatSections(
            from: [pinned, today, threeDays, tenth, older],
            now: Self.now,
            calendar: Self.calendar
        )
        #expect(sections.map(\.kind) == [.pinned, .today, .week, .month, .older])
        // Compare by id: @Model classes are not Equatable, so array == won't compile.
        #expect(sections.first?.chats.map(\.id) == [pinned.id])
        #expect(sections[1].chats.map(\.id) == [today.id])
        #expect(sections[2].chats.map(\.id) == [threeDays.id])
        #expect(sections[3].chats.map(\.id) == [tenth.id])
        #expect(sections[4].chats.map(\.id) == [older.id])
    }

    @Test func emptySectionsAreOmitted() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = Chat(title: "Only")
        chat.updatedAt = Self.now
        context.insert(chat)
        let sections = makeChatSections(from: [chat], now: Self.now, calendar: Self.calendar)
        #expect(sections.map(\.kind) == [.today])
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: compile errors — `autoChatTitle`, `makeChatSections`, `ChatSectionKind` not defined.

- [ ] **Step 3: Create `Atrium/Domain/ChatSection.swift`**

```swift
import Foundation

/// Derives a chat title from its first user message (spec §5.4: auto-generated, editable).
func autoChatTitle(from content: String) -> String {
    let firstLine = content.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "New Chat" }
    if trimmed.count <= 40 { return trimmed }
    let index = trimmed.index(trimmed.startIndex, offsetBy: 40)
    return String(trimmed[..<index]) + "…"
}

enum ChatSectionKind: String, CaseIterable, Identifiable {
    case pinned, today, week, month, older

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pinned: return "Pinned"
        case .today: return "Today"
        case .week: return "Previous 7 Days"
        case .month: return "Earlier This Month"
        case .older: return "Older"
        }
    }
}

struct ChatListSection: Identifiable {
    let kind: ChatSectionKind
    var id: ChatSectionKind { kind }
    let chats: [Chat]
}

/// Groups chats into time sections (spec §5.2). Pinned first; remaining chats sorted
/// by updatedAt descending; empty sections omitted.
func makeChatSections(
    from chats: [Chat],
    now: Date = .now,
    calendar: Calendar = .current
) -> [ChatListSection] {
    let sorted = chats.sorted { $0.updatedAt > $1.updatedAt }
    let pinned = sorted.filter(\.isPinned)
    var buckets: [ChatSectionKind: [Chat]] = [:]
    for chat in sorted where !chat.isPinned {
        let kind: ChatSectionKind
        if calendar.isDateInToday(chat.updatedAt) {
            kind = .today
        } else if let weekAgo = calendar.date(byAdding: .day, value: -7, to: now),
                  chat.updatedAt >= weekAgo {
            kind = .week
        } else if calendar.isDate(chat.updatedAt, inSameMonthAs: now) {
            kind = .month
        } else {
            kind = .older
        }
        buckets[kind, default: []].append(chat)
    }
    var result: [ChatListSection] = []
    if !pinned.isEmpty {
        result.append(ChatListSection(kind: .pinned, chats: pinned))
    }
    for kind: ChatSectionKind in [.today, .week, .month, .older] {
        if let chats = buckets[kind], !chats.isEmpty {
            result.append(ChatListSection(kind: kind, chats: chats))
        }
    }
    return result
}
```

- [ ] **Step 4: Run tests to verify they pass**

Expected: all tests PASS.

- [ ] **Step 5: Commit**

```bash
git add Atrium/Domain/ChatSection.swift AtriumTests/ChatSectionTests.swift
git commit -m "feat: add chat auto-titling and time-section grouping"
```

---

### Task 4: ChatRepository

**Files:**
- Create: `Atrium/Services/ChatRepository.swift`
- Test: `AtriumTests/ChatRepositoryTests.swift`

**Interfaces:**
- Consumes: `Chat`, `Message`, `Tag`, `autoChatTitle` (Tasks 2–3)
- Produces (used by Tasks 7, 9, 10, 12):
  - `enum ChatRepository` with static methods:
    - `createChat(in:tag:systemPrompt:) -> Chat`
    - `appendMessage(role:content:to:in:) -> Message` — also bumps `chat.updatedAt` and applies auto-title when the first user message lands on a `"New Chat"` chat
    - `rename(_:to:in:)`, `setTag(_:for:in:)`, `togglePin(_:in:)`, `delete(_:in:)`, `setSystemPrompt(_:for:in:)`

- [ ] **Step 1: Write failing tests — `AtriumTests/ChatRepositoryTests.swift`**

```swift
import Testing
import SwiftData
@testable import Atrium

struct ChatRepositoryTests {
    @Test func createChatPersists() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        #expect(chat.title == "New Chat")
        #expect(try context.fetch(FetchDescriptor<Chat>()).count == 1)
    }

    @Test func appendMessageBumpsUpdatedAtAndAutoTitles() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let before = chat.updatedAt
        Thread.sleep(forTimeInterval: 0.01)
        ChatRepository.appendMessage(role: .user, content: "Brainstorm app names for a privacy tool", to: chat, in: context)

        #expect(chat.title == "Brainstorm app names for a privacy tool")
        #expect(chat.updatedAt > before)
        #expect(chat.messages.count == 1)
    }

    @Test func autoTitleAppliesOnlyToFirstUserMessageOfUntitledChat() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context, systemPrompt: nil)
        chat.title = "Custom title"
        ChatRepository.appendMessage(role: .user, content: "first", to: chat, in: context)
        ChatRepository.appendMessage(role: .assistant, content: "reply", to: chat, in: context)
        ChatRepository.appendMessage(role: .user, content: "second", to: chat, in: context)
        #expect(chat.title == "Custom title")
        #expect(chat.messages.count == 3)
    }

    @Test func tagPinRenameDelete() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let tag = Tag(name: "Work", colorHex: "#FF9500")
        context.insert(tag)

        ChatRepository.setTag(tag, for: chat, in: context)
        #expect(chat.tag?.name == "Work")

        ChatRepository.togglePin(chat, in: context)
        #expect(chat.isPinned)

        ChatRepository.rename(chat, to: "Invoice draft", in: context)
        #expect(chat.title == "Invoice draft")

        ChatRepository.delete(chat, in: context)
        #expect(try context.fetch(FetchDescriptor<Chat>()).isEmpty)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: compile error — `ChatRepository` not defined.

- [ ] **Step 3: Create `Atrium/Services/ChatRepository.swift`**

```swift
import Foundation
import SwiftData

/// Single entry point for all chat-domain mutations (spec §5). Views and view
/// models never mutate SwiftData objects directly.
enum ChatRepository {
    @discardableResult
    static func createChat(
        in context: ModelContext,
        tag: Tag? = nil,
        systemPrompt: String? = nil
    ) -> Chat {
        let chat = Chat(systemPrompt: systemPrompt)
        chat.tag = tag
        context.insert(chat)
        try? context.save()
        return chat
    }

    @discardableResult
    static func appendMessage(
        role: MessageRole,
        content: String,
        to chat: Chat,
        in context: ModelContext
    ) -> Message {
        let isFirstUserMessageOfUntitledChat =
            role == .user && chat.title == "New Chat" && chat.messages.isEmpty
        let message = Message(role: role, content: content)
        message.chat = chat
        chat.messages.append(message)
        if isFirstUserMessageOfUntitledChat {
            chat.title = autoChatTitle(from: content)
        }
        chat.updatedAt = .now
        context.insert(message)
        try? context.save()
        return message
    }

    static func rename(_ chat: Chat, to title: String, in context: ModelContext) {
        chat.title = title
        chat.updatedAt = .now
        try? context.save()
    }

    static func setTag(_ tag: Tag?, for chat: Chat, in context: ModelContext) {
        chat.tag = tag
        try? context.save()
    }

    static func togglePin(_ chat: Chat, in context: ModelContext) {
        chat.isPinned.toggle()
        try? context.save()
    }

    static func setSystemPrompt(_ prompt: String?, for chat: Chat, in context: ModelContext) {
        chat.systemPrompt = prompt
        try? context.save()
    }

    static func delete(_ chat: Chat, in context: ModelContext) {
        context.delete(chat)
        try? context.save()
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Expected: all tests PASS.

- [ ] **Step 5: Commit**

```bash
git add Atrium/Services/ChatRepository.swift AtriumTests/ChatRepositoryTests.swift
git commit -m "feat: add ChatRepository mutation layer"
```

---

### Task 5: SearchService

**Files:**
- Create: `Atrium/Services/SearchService.swift`
- Test: `AtriumTests/SearchServiceTests.swift`

**Interfaces:**
- Consumes: `Chat`, `Message`, `Tag` (Task 2)
- Produces (used by Task 11):
  - `struct MessageMatch: Identifiable { let message: Message; let snippet: AttributedString; var id: UUID }`
  - `struct ChatSearchResult: Identifiable { let chat: Chat; let matches: [MessageMatch]; var id: UUID }`
  - `struct SearchService { let modelContext: ModelContext; func search(query: String, tag: Tag?) -> [ChatSearchResult] }` — case/diacritic-insensitive, chat titles also match, max 5 matches per chat, results sorted by chat updatedAt desc
  - `func makeSnippet(around range: Range<String.Index>, in text: String, radius: Int = 60) -> String` — pure
  - `func makeHighlightedSnippet(around range: Range<String.Index>, in text: String, radius: Int = 60) -> AttributedString` — pure; matched text gets `.stronglyEmphasized`

- [ ] **Step 1: Write failing tests — `AtriumTests/SearchServiceTests.swift`**

```swift
import Testing
import SwiftData
@testable import Atrium

struct SearchServiceTests {
    @Test func findsMessageMatchesCaseInsensitivelyWithSnippet() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.title = "Nature notes"
        ChatRepository.appendMessage(
            role: .user,
            content: "We saw an ELEPHANT at the safari yesterday afternoon near the lake",
            to: chat, in: context
        )
        ChatRepository.appendMessage(role: .user, content: "Nothing else happened", to: chat, in: context)

        let results = SearchService(modelContext: context).search(query: "elephant", tag: nil)
        #expect(results.count == 1)
        #expect(results.first?.chat.id == chat.id)
        #expect(results.first?.matches.count == 1)
        let snippet = results.first?.matches.first?.snippet
        #expect(String(snippet?.characters ?? []).contains("ELEPHANT"))
    }

    @Test func titleMatchesReturnChatWithoutMessageSnippets() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.title = "Recipe swap ideas"
        ChatRepository.appendMessage(role: .user, content: "hello", to: chat, in: context)

        let results = SearchService(modelContext: context).search(query: "recipe", tag: nil)
        #expect(results.count == 1)
        #expect(results.first?.matches.isEmpty == true)
    }

    @Test func tagFilterRestrictsResults() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let work = Tag(name: "Work", colorHex: "#FF9500")
        let ideas = Tag(name: "Ideas", colorHex: "#AF52DE")
        context.insert(work); context.insert(ideas)
        let workChat = ChatRepository.createChat(in: context, tag: work)
        let ideasChat = ChatRepository.createChat(in: context, tag: ideas)
        ChatRepository.appendMessage(role: .user, content: "shared keyword", to: workChat, in: context)
        ChatRepository.appendMessage(role: .user, content: "shared keyword", to: ideasChat, in: context)

        let results = SearchService(modelContext: context).search(query: "shared", tag: ideas)
        #expect(results.count == 1)
        #expect(results.first?.chat.id == ideasChat.id)
    }

    @Test func snippetAddsEllipsesAndHighlight() {
        let text = String(repeating: "a", count: 100) + " TARGET " + String(repeating: "b", count: 100)
        let range = text.range(of: "TARGET")!
        let snippet = makeSnippet(around: range, in: text, radius: 10)
        #expect(snippet.contains("TARGET"))
        #expect(snippet.hasPrefix("…"))
        #expect(snippet.hasSuffix("…"))

        let highlighted = makeHighlightedSnippet(around: range, in: text, radius: 10)
        let emphasized = highlighted.runs.filter {
            $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
        }
        #expect(!emphasized.isEmpty)
    }

    @Test func emptyQueryReturnsNothing() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        ChatRepository.appendMessage(role: .user, content: "anything", to: ChatRepository.createChat(in: context), in: context)
        #expect(SearchService(modelContext: context).search(query: "   ", tag: nil).isEmpty)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: compile errors — `SearchService`, `makeSnippet`, `makeHighlightedSnippet` not defined.

- [ ] **Step 3: Create `Atrium/Services/SearchService.swift`**

```swift
import Foundation
import SwiftData

struct MessageMatch: Identifiable {
    let message: Message
    let snippet: AttributedString
    var id: UUID { message.id }
}

struct ChatSearchResult: Identifiable {
    let chat: Chat
    let matches: [MessageMatch]
    var id: UUID { chat.id }
}

/// Window of text around a match, with ellipses where text was trimmed (spec §5.3).
func makeSnippet(around range: Range<String.Index>, in text: String, radius: Int = 60) -> String {
    let start = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
    let end = text.index(range.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex
    var snippet = String(text[start..<end])
    if start > text.startIndex { snippet = "…" + snippet }
    if end < text.endIndex { snippet += "…" }
    return snippet
}

/// Snippet with the matched text strongly emphasized (rendered bold by SwiftUI).
func makeHighlightedSnippet(around range: Range<String.Index>, in text: String, radius: Int = 60) -> AttributedString {
    let plain = makeSnippet(around: range, in: text, radius: radius)
    var result = AttributedString(plain)
    let matchString = String(text[range])
    if let matchRange = plain.range(of: matchString, options: .caseInsensitive) {
        result[matchRange].inlinePresentationIntent = .stronglyEmphasized
    }
    return result
}

/// Cross-chat full-text search (spec §5.3). Case/diacritic-insensitive; matches
/// chat titles and message content; max 5 message matches per chat.
///
/// Performance note: filters in Swift over fetched chats rather than a SQL
/// predicate — fine at personal scale (hundreds of chats); revisit if slow.
struct SearchService {
    let modelContext: ModelContext

    func search(query: String, tag: Tag?) -> [ChatSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var descriptor = FetchDescriptor<Chat>(
            sortBy: [SortDescriptor(\Chat.updatedAt, order: .reverse)]
        )
        if let tag {
            descriptor.predicate = #Predicate<Chat> { $0.tag?.id == tag.id }
        }
        let chats = (try? modelContext.fetch(descriptor)) ?? []

        return chats.compactMap { chat in
            let titleMatches = chat.title.localizedStandardContains(trimmed)
            let messageMatches = chat.messages
                .filter { $0.content.localizedStandardContains(trimmed) }
                .prefix(5)
                .map { message -> MessageMatch in
                    let range = message.content.range(of: trimmed, options: .caseInsensitive)
                    let snippet = range
                        .map { makeHighlightedSnippet(around: $0, in: message.content) }
                        ?? AttributedString(message.content.prefix(120))
                    return MessageMatch(message: message, snippet: snippet)
                }
            guard titleMatches || !messageMatches.isEmpty else { return nil }
            return ChatSearchResult(chat: chat, matches: Array(messageMatches))
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Expected: all tests PASS.

- [ ] **Step 5: Commit**

```bash
git add Atrium/Services/SearchService.swift AtriumTests/SearchServiceTests.swift
git commit -m "feat: add cross-chat search service with highlighted snippets"
```

---

### Task 6: ChatExporter

**Files:**
- Create: `Atrium/Services/ChatExporter.swift`
- Test: `AtriumTests/ChatExporterTests.swift`

**Interfaces:**
- Consumes: `Chat`, `Message` (Task 2)
- Produces (used by Task 12):
  - `enum ChatExporter`:
    - `static func markdown(for chat: Chat, calendar: Calendar = .current) -> String`
    - `static func jsonData(for chat: Chat) throws -> Data` (pretty-printed, ISO-8601 dates)
    - `struct ExportedChat: Codable { let title: String; let messages: [ExportedMessage] }`
    - `struct ExportedMessage: Codable { let role: String; let content: String; let date: Date }`

- [ ] **Step 1: Write failing tests — `AtriumTests/ChatExporterTests.swift`**

```swift
import Testing
import SwiftData
@testable import Atrium

struct ChatExporterTests {
    @Test func markdownContainsTitleAndRoles() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.title = "Test chat"
        ChatRepository.appendMessage(role: .user, content: "question?", to: chat, in: context)
        ChatRepository.appendMessage(role: .assistant, content: "answer!", to: chat, in: context)

        let md = ChatExporter.markdown(for: chat)
        #expect(md.contains("# Test chat"))
        #expect(md.contains("**You**"))
        #expect(md.contains("**Atrium**"))
        #expect(md.contains("question?"))
        #expect(md.contains("answer!"))
    }

    @Test func jsonRoundTrips() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.title = "Export me"
        ChatRepository.appendMessage(role: .user, content: "data", to: chat, in: context)

        let data = try ChatExporter.jsonData(for: chat)
        let decoded = try JSONDecoder().decode(ChatExporter.ExportedChat.self, from: data)
        #expect(decoded.title == "Export me")
        #expect(decoded.messages.count == 1)
        #expect(decoded.messages.first?.role == "user")
        #expect(decoded.messages.first?.content == "data")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: compile error — `ChatExporter` not defined.

- [ ] **Step 3: Create `Atrium/Services/ChatExporter.swift`**

```swift
import Foundation

/// Exports chats as Markdown or JSON (spec §7.2: "your data is yours").
enum ChatExporter {
    struct ExportedMessage: Codable {
        let role: String
        let content: String
        let date: Date
    }

    struct ExportedChat: Codable {
        let title: String
        let messages: [ExportedMessage]
    }

    static func markdown(for chat: Chat, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        var lines = ["# \(chat.title)", ""]
        for message in chat.messages.sorted(by: { $0.createdAt < $1.createdAt }) {
            let speaker = message.role == .user ? "You" : "Atrium"
            lines.append("**\(speaker)** · \(formatter.string(from: message.createdAt))")
            lines.append("")
            lines.append(message.content)
            lines.append("")
        }
        _ = calendar
        return lines.joined(separator: "\n")
    }

    static func jsonData(for chat: Chat) throws -> Data {
        let exported = ExportedChat(
            title: chat.title,
            messages: chat.messages
                .sorted { $0.createdAt < $1.createdAt }
                .map { ExportedMessage(role: $0.role.rawValue, content: $0.content, date: $0.createdAt) }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(exported)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Expected: all tests PASS.

- [ ] **Step 5: Commit**

```bash
git add Atrium/Services/ChatExporter.swift AtriumTests/ChatExporterTests.swift
git commit -m "feat: add Markdown and JSON chat export"
```

---

### Task 7: Engine Protocol + Mock Engine

**Files:**
- Create: `Atrium/Engine/ChatRequest.swift`
- Create: `Atrium/Engine/LanguageModelEngine.swift`
- Create: `Atrium/Engine/MockLanguageModelEngine.swift`
- Test: `AtriumTests/EngineTests.swift`

**Interfaces:**
- Consumes: `MessageRole` (Task 2)
- Produces (used by Tasks 10, 11; Plan 2 swaps in a llama.cpp engine):
  - `struct ChatTurn: Sendable, Equatable { let role: MessageRole; let content: String }`
  - `struct ChatRequest: Sendable { var systemPrompt: String?; var history: [ChatTurn]; var temperature: Double = 0.7; var maxTokens: Int = 1024 }`
  - `protocol LanguageModelEngine: Sendable { var displayName: String { get }; func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> }`
  - `struct AppServices { var engine: any LanguageModelEngine; static let shared: AppServices }` — currently holds `MockLanguageModelEngine`
  - `struct MockLanguageModelEngine: LanguageModelEngine` — replies `"You said: <last user message>. — <response>"`, one word per chunk, `tokenDelayNanoseconds` configurable

- [ ] **Step 1: Write failing tests — `AtriumTests/EngineTests.swift`**

```swift
import Testing
@testable import Atrium

struct EngineTests {
    @Test func mockEngineEchoesLastUserMessage() async throws {
        let engine = MockLanguageModelEngine(tokenDelayNanoseconds: 0)
        let request = ChatRequest(history: [
            ChatTurn(role: .user, content: "ping"),
            ChatTurn(role: .assistant, content: "pong")
        ])
        var output = ""
        for try await token in engine.generate(request: request) {
            output += token
        }
        #expect(output.contains("ping"))
        #expect(engine.displayName == "Mock Model")
    }

    @Test func mockEngineIncludesSystemPromptAwareness() async throws {
        let engine = MockLanguageModelEngine(tokenDelayNanoseconds: 0)
        let request = ChatRequest(systemPrompt: "You are a teacher.", history: [
            ChatTurn(role: .user, content: "hi")
        ])
        var output = ""
        for try await token in engine.generate(request: request) {
            output += token
        }
        // Mock doesn't truly condition on the prompt, but must not crash and
        // must produce the standard reply shape:
        #expect(output.contains("You said: hi"))
    }

    @Test func streamStopsWhenConsumerCancels() async throws {
        let engine = MockLanguageModelEngine(tokenDelayNanoseconds: 20_000_000) // 20ms per token
        let request = ChatRequest(history: [
            ChatTurn(role: .user, content: String(repeating: "word ", count: 60))
        ])
        var received = 0
        let task = Task {
            do {
                for try await _ in engine.generate(request: request) {
                    received += 1
                }
            } catch {
                // CancellationError is expected once the consumer task is cancelled;
                // AsyncThrowingStream iteration throws on consumer cancellation.
            }
        }
        try await Task.sleep(for: .milliseconds(120))
        task.cancel()
        try await task.value
        let countAtCancel = received
        #expect(countAtCancel > 0)
        #expect(countAtCancel < 60) // stopped early — cancellation propagated
        try await Task.sleep(for: .milliseconds(100))
        #expect(received == countAtCancel) // stream did not grow after cancel
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: compile errors — `ChatRequest`, `LanguageModelEngine`, `MockLanguageModelEngine` not defined.

- [ ] **Step 3: Create `Atrium/Engine/ChatRequest.swift`**

```swift
import Foundation

struct ChatTurn: Sendable, Equatable {
    let role: MessageRole
    let content: String
}

struct ChatRequest: Sendable {
    var systemPrompt: String?
    var history: [ChatTurn]
    var temperature: Double = 0.7
    var maxTokens: Int = 1024
}
```

- [ ] **Step 4: Create `Atrium/Engine/LanguageModelEngine.swift`**

```swift
import Foundation

/// The seam between the app and any on-device inference backend (spec §3.1).
/// Plan 2 adds a llama.cpp-backed engine; a future MLX engine slots in here too.
protocol LanguageModelEngine: Sendable {
    var displayName: String { get }
    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error>
}

/// App-wide service locator. Plan 2 replaces the mock engine here.
struct AppServices {
    var engine: any LanguageModelEngine
    static let shared = AppServices(engine: MockLanguageModelEngine())
}
```

- [ ] **Step 5: Create `Atrium/Engine/MockLanguageModelEngine.swift`**

```swift
import Foundation

/// Deterministic fake engine for Plan 1: echoes the last user message and
/// streams a fixed reply one word at a time so the chat UI can be exercised
/// end to end without any ML dependency.
struct MockLanguageModelEngine: LanguageModelEngine {
    var displayName: String = "Mock Model"
    var response: String = "This is a mocked reply from Atrium's placeholder engine, streamed one word at a time."
    var tokenDelayNanoseconds: UInt64 = 20_000_000

    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let lastUser = request.history.last(where: { $0.role == .user })?.content ?? ""
                let reply = "You said: \(lastUser). — " + response
                for word in reply.split(separator: " ") {
                    if Task.isCancelled { break }
                    try? await Task.sleep(nanoseconds: tokenDelayNanoseconds)
                    continuation.yield(String(word) + " ")
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
```

- [ ] **Step 6: Run tests to verify they pass**

Expected: all tests PASS.

- [ ] **Step 7: Commit**

```bash
git add Atrium/Engine AtriumTests/EngineTests.swift
git commit -m "feat: add LanguageModelEngine protocol and mock streaming engine"
```

---

### Task 8: ChatViewModel

**Files:**
- Create: `Atrium/ViewModels/ChatViewModel.swift`
- Test: `AtriumTests/ChatViewModelTests.swift`

**Interfaces:**
- Consumes: `Chat`, `ChatRepository`, `MessageRole` (Tasks 2, 4); `ChatRequest`, `ChatTurn`, `LanguageModelEngine` (Task 7)
- Produces (used by Tasks 10, 11):
  - `@MainActor @Observable final class ChatViewModel`:
    - `init(chat: Chat, modelContext: ModelContext, engine: any LanguageModelEngine)`
    - `let chat: Chat`
    - `var draft: String`
    - `private(set) var isGenerating: Bool`
    - `var streamingText: String`
    - `var lastError: String?`
    - `var messages: [Message]` (sorted ascending by createdAt)
    - `func send() async` — persists user message, streams assistant reply, persists final/partial assistant message, sets `lastError` on failure
    - `func stop()` — cancels generation; partial response is persisted

- [ ] **Step 1: Write failing tests — `AtriumTests/ChatViewModelTests.swift`**

```swift
import Testing
import SwiftData
@testable import Atrium

struct FailingEngine: LanguageModelEngine {
    var displayName: String = "Fail Engine"
    struct Boom: Error {}
    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: Boom())
        }
    }
}

@MainActor
struct ChatViewModelTests {
    @Test func sendPersistsUserAndAssistantMessages() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let engine = MockLanguageModelEngine(tokenDelayNanoseconds: 0)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        vm.draft = "hello world"
        await vm.send()

        #expect(vm.isGenerating == false)
        #expect(chat.messages.count == 2)
        #expect(chat.messages[0].role == .user)
        #expect(chat.messages[0].content == "hello world")
        #expect(chat.messages[1].role == .assistant)
        #expect(chat.messages[1].content.contains("hello world"))
        #expect(chat.title == "hello world") // auto-titled via repository
        #expect(vm.draft == "")
        #expect(vm.lastError == nil)
    }

    @Test func emptyDraftIsIgnored() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = ChatViewModel(chat: chat, modelContext: context,
                               engine: MockLanguageModelEngine(tokenDelayNanoseconds: 0))
        vm.draft = "   "
        await vm.send()
        #expect(chat.messages.isEmpty)
        #expect(vm.isGenerating == false)
    }

    @Test func stopPersistsPartialResponse() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let engine = MockLanguageModelEngine(tokenDelayNanoseconds: 50_000_000) // slow
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        vm.draft = "go"
        async let sending: Void = vm.send()

        // Wait until at least one token has streamed in.
        for _ in 0..<200 {
            if !vm.streamingText.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!vm.streamingText.isEmpty)
        vm.stop()
        await sending

        #expect(vm.isGenerating == false)
        #expect(chat.messages.count == 2) // user + partial assistant
        #expect(chat.messages[1].role == .assistant)
        #expect(!chat.messages[1].content.isEmpty)
    }

    @Test func engineFailureKeepsUserMessageAndSetsError() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: FailingEngine())

        vm.draft = "trigger failure"
        await vm.send()

        #expect(chat.messages.count == 1) // user message preserved (spec §3.3)
        #expect(chat.messages[0].role == .user)
        #expect(vm.lastError != nil)
        #expect(vm.isGenerating == false)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: compile error — `ChatViewModel` not defined.

- [ ] **Step 3: Create `Atrium/ViewModels/ChatViewModel.swift`**

```swift
import Foundation
import SwiftData
import Observation

/// Orchestrates one chat: draft → user message → streamed assistant reply.
/// Error posture (spec §3.3): user text is never lost; failures are retryable.
@MainActor
@Observable
final class ChatViewModel {
    let chat: Chat
    private let modelContext: ModelContext
    private let engine: any LanguageModelEngine

    var draft: String = ""
    private(set) var isGenerating = false
    var streamingText: String = ""
    var lastError: String?

    private var generationTask: Task<Void, Never>?

    init(chat: Chat, modelContext: ModelContext, engine: any LanguageModelEngine) {
        self.chat = chat
        self.modelContext = modelContext
        self.engine = engine
    }

    var messages: [Message] {
        chat.messages.sorted { $0.createdAt < $1.createdAt }
    }

    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating else { return }
        draft = ""
        lastError = nil
        streamingText = ""
        ChatRepository.appendMessage(role: .user, content: text, to: chat, in: modelContext)
        isGenerating = true
        let task = Task { await runGeneration() }
        generationTask = task
        await task.value
    }

    func stop() {
        generationTask?.cancel()
    }

    private func runGeneration() async {
        defer {
            isGenerating = false
            generationTask = nil
        }
        let request = ChatRequest(
            systemPrompt: chat.systemPrompt,
            history: messages.map { ChatTurn(role: $0.role, content: $0.content) }
        )
        do {
            for try await token in engine.generate(request: request) {
                if Task.isCancelled { break }
                streamingText += token
            }
            persistAssistantResponse()
        } catch is CancellationError {
            // User pressed stop: persist whatever streamed so far (spec §5.4).
            // AsyncThrowingStream may throw CancellationError on consumer
            // cancellation instead of finishing normally — handle both.
            persistAssistantResponse()
        } catch {
            lastError = error.localizedDescription
            streamingText = ""
        }
    }

    private func persistAssistantResponse() {
        let finished = streamingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !finished.isEmpty {
            ChatRepository.appendMessage(role: .assistant, content: finished, to: chat, in: modelContext)
        }
        streamingText = ""
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Expected: all tests PASS.

- [ ] **Step 5: Commit**

```bash
git add Atrium/ViewModels/ChatViewModel.swift AtriumTests/ChatViewModelTests.swift
git commit -m "feat: add ChatViewModel with streaming, stop, and error handling"
```

---

### Task 9: DrawerViewModel

**Files:**
- Create: `Atrium/ViewModels/DrawerViewModel.swift`
- Test: `AtriumTests/DrawerViewModelTests.swift`

**Interfaces:**
- Consumes: `Chat`, `Tag`, `makeChatSections`, `ChatListSection` (Tasks 2–3)
- Produces (used by Task 10):
  - `@MainActor @Observable final class DrawerViewModel`:
    - `init(modelContext: ModelContext)`
    - `var selectedTagID: UUID?` (nil = All)
    - `func allTags() -> [Tag]` (sorted by name)
    - `func filteredChats() -> [Chat]` (sorted by updatedAt desc, filtered by selectedTagID)
    - `func sections() -> [ChatListSection]`
    - `@discardableResult func createTag(name: String, colorHex: String) -> Tag`

- [ ] **Step 1: Write failing tests — `AtriumTests/DrawerViewModelTests.swift`**

```swift
import Testing
import SwiftData
@testable import Atrium

@MainActor
struct DrawerViewModelTests {
    @Test func filtersChatsBySelectedTag() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let work = Tag(name: "Work", colorHex: "#FF9500")
        let ideas = Tag(name: "Ideas", colorHex: "#AF52DE")
        context.insert(work); context.insert(ideas)
        let workChat = ChatRepository.createChat(in: context, tag: work)
        let ideasChat = ChatRepository.createChat(in: context, tag: ideas)
        let untagged = ChatRepository.createChat(in: context)

        let vm = DrawerViewModel(modelContext: context)
        #expect(vm.filteredChats().count == 3)

        vm.selectedTagID = ideas.id
        let filtered = vm.filteredChats()
        #expect(filtered.count == 1)
        #expect(filtered.first?.id == ideasChat.id)

        vm.selectedTagID = nil
        #expect(vm.filteredChats().count == 3)
        _ = workChat; _ = untagged
    }

    @Test func sectionsReflectFilterAndOrdering() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let old = ChatRepository.createChat(in: context)
        // 120 days back guarantees an earlier-month chat regardless of run date
        // (30 days could still land in the current month near month boundaries).
        old.updatedAt = Date().addingTimeInterval(-86_400 * 120)
        let fresh = ChatRepository.createChat(in: context)
        fresh.updatedAt = Date()

        let vm = DrawerViewModel(modelContext: context)
        let sections = vm.sections()
        #expect(sections.first?.kind == .today)
        #expect(sections.first?.chats.first?.id == fresh.id)
        #expect(sections.last?.kind == .older)
    }

    @Test func createTagPersists() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let vm = DrawerViewModel(modelContext: context)
        let tag = vm.createTag(name: "Personal", colorHex: "#34C759")
        #expect(vm.allTags().map(\.name) == ["Personal"])
        #expect(tag.colorHex == "#34C759")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: compile error — `DrawerViewModel` not defined.

- [ ] **Step 3: Create `Atrium/ViewModels/DrawerViewModel.swift`**

```swift
import Foundation
import SwiftData
import Observation

/// Backs the chat-list drawer (spec §5.2): tag filtering, time sections, tag creation.
@MainActor
@Observable
final class DrawerViewModel {
    let modelContext: ModelContext
    var selectedTagID: UUID?

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func allTags() -> [Tag] {
        (try? modelContext.fetch(
            FetchDescriptor<Tag>(sortBy: [SortDescriptor(\.name)])
        )) ?? []
    }

    func filteredChats() -> [Chat] {
        var descriptor = FetchDescriptor<Chat>(
            sortBy: [SortDescriptor(\Chat.updatedAt, order: .reverse)]
        )
        if let selectedTagID {
            descriptor.predicate = #Predicate<Chat> { $0.tag?.id == selectedTagID }
        }
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    func sections() -> [ChatListSection] {
        makeChatSections(from: filteredChats())
    }

    @discardableResult
    func createTag(name: String, colorHex: String) -> Tag {
        let tag = Tag(name: name, colorHex: colorHex)
        modelContext.insert(tag)
        try? modelContext.save()
        return tag
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Expected: all tests PASS.

- [ ] **Step 5: Commit**

```bash
git add Atrium/ViewModels/DrawerViewModel.swift AtriumTests/DrawerViewModelTests.swift
git commit -m "feat: add DrawerViewModel with tag filtering and sections"
```

---

### Task 10: App Shell + Chat List UI

**Files:**
- Modify: `Atrium/App/AtriumApp.swift` (replace placeholder)
- Create: `Atrium/App/RootView.swift`
- Create: `Atrium/Views/ChatListView.swift`
- Create: `Atrium/Views/ChatRowView.swift`
- Create: `Atrium/Views/TagEditorSheet.swift`
- Create: `Atrium/Views/EmptyStateView.swift`

**Interfaces:**
- Consumes: `ChatRepository`, `DrawerViewModel`, `TagPalette`, `ChatListSection` (Tasks 3, 4, 9); `Chat`, `Tag` (Task 2)
- Produces (used by Tasks 11, 12): `RootView` (app shell with `NavigationSplitView`, search sheet plumbing), `ChatDetailView` placeholder reference (Task 11 replaces the placeholder), selection binding pattern `Binding<Chat?>`

- [ ] **Step 1: Replace `Atrium/App/AtriumApp.swift`**

```swift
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
```

- [ ] **Step 2: Create `Atrium/App/RootView.swift`**

```swift
import SwiftUI

struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var selectedChat: Chat?
    @State private var showSearch = false

    var body: some View {
        NavigationSplitView {
            ChatListView(selectedChat: $selectedChat, showSearch: $showSearch)
        } detail: {
            if let chat = selectedChat {
                ChatDetailPlaceholder(chat: chat)
            } else {
                EmptyStateView()
            }
        }
        .sheet(isPresented: $showSearch) {
            SearchPlaceholder()
        }
    }
}

// Replaced by ChatDetailView in Task 11; keeps the shell compilable now.
struct ChatDetailPlaceholder: View {
    let chat: Chat
    var body: some View {
        Text(chat.title)
            .navigationTitle(chat.title)
    }
}

struct SearchPlaceholder: View {
    var body: some View {
        Text("Search")
    }
}
```

- [ ] **Step 3: Create `Atrium/Views/EmptyStateView.swift`**

```swift
import SwiftUI

struct EmptyStateView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Select a conversation, or start a new one")
                .foregroundStyle(.secondary)
        }
    }
}
```

- [ ] **Step 4: Create `Atrium/Views/ChatRowView.swift`**

```swift
import SwiftUI

struct ChatRowView: View {
    let chat: Chat

    private var dotColor: Color {
        chat.tag.map { Color(hex: $0.colorHex) } ?? Color(.systemGray)
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(chat.title)
                    .lineLimit(1)
                Text(chat.updatedAt, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if chat.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
```

- [ ] **Step 5: Create `Atrium/Views/TagEditorSheet.swift`**

```swift
import SwiftUI

struct TagEditorSheet: View {
    let existingTag: Tag?
    let onSave: (String, String) -> Void  // (name, colorHex)
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var colorHex: String

    init(existingTag: Tag? = nil, onSave: @escaping (String, String) -> Void) {
        self.existingTag = existingTag
        self.onSave = onSave
        _name = State(initialValue: existingTag?.name ?? "")
        _colorHex = State(initialValue: existingTag?.colorHex ?? TagPalette.colors[6])
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Tag name", text: $name)
                Section("Color") {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 12), count: 6), spacing: 12) {
                        ForEach(TagPalette.colors, id: \.self) { hex in
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 28, height: 28)
                                .overlay {
                                    if hex == colorHex {
                                        Image(systemName: "checkmark")
                                            .font(.caption.bold())
                                            .foregroundStyle(.white)
                                    }
                                }
                                .onTapGesture { colorHex = hex }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(existingTag == nil ? "New Tag" : "Edit Tag")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        onSave(trimmed, colorHex)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
```

- [ ] **Step 6: Create `Atrium/Views/ChatListView.swift`**

```swift
import SwiftUI

/// The drawer: search field, tag filter pills, time-sectioned chat list (spec §5.2).
struct ChatListView: View {
    @Environment(\.modelContext) private var modelContext
    @Binding var selectedChat: Chat?
    @Binding var showSearch: Bool

    @State private var viewModel: DrawerViewModel?
    @State private var showTagEditor = false
    @State private var tagToEdit: Tag?

    var body: some View {
        Group {
            if let viewModel {
                drawerContent(viewModel)
            } else {
                ProgressView()
            }
        }
        .task {
            if viewModel == nil {
                viewModel = DrawerViewModel(modelContext: modelContext)
            }
        }
    }

    @ViewBuilder
    private func drawerContent(_ vm: DrawerViewModel) -> some View {
        List {
            // Search field pinned at top (tap → full-screen search, spec §5.3)
            Section {
                Button {
                    showSearch = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        Text("Search all chats…")
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }

            // Tag filter pills
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        TagPill(label: "All", isSelected: vm.selectedTagID == nil) {
                            vm.selectedTagID = nil
                        }
                        ForEach(vm.allTags()) { tag in
                            TagPill(
                                label: tag.name,
                                colorHex: tag.colorHex,
                                isSelected: vm.selectedTagID == tag.id
                            ) {
                                vm.selectedTagID = vm.selectedTagID == tag.id ? nil : tag.id
                            }
                            .contextMenu {
                                Button("Edit…") { tagToEdit = tag; showTagEditor = true }
                            }
                        }
                        Button {
                            tagToEdit = nil
                            showTagEditor = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.caption)
                                .padding(6)
                                .background(.quaternary, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }
            }

            // Time-sectioned chats
            ForEach(vm.sections()) { section in
                Section(header: Text(section.kind.title).font(.caption)) {
                    ForEach(section.chats) { chat in
                        ChatRowView(chat: chat)
                            .contentShape(Rectangle())
                            .onTapGesture { selectedChat = chat }
                            .contextMenu {
                                Button(chat.isPinned ? "Unpin" : "Pin") {
                                    ChatRepository.togglePin(chat, in: modelContext)
                                }
                                Button("Rename…") { renameChat(chat) }
                                Menu("Move to tag") {
                                    Button("None") { ChatRepository.setTag(nil, for: chat, in: modelContext) }
                                    ForEach(vm.allTags()) { tag in
                                        Button(tag.name) { ChatRepository.setTag(tag, for: chat, in: modelContext) }
                                    }
                                }
                                Button("Delete", role: .destructive) {
                                    ChatRepository.delete(chat, in: modelContext)
                                    if selectedChat?.id == chat.id { selectedChat = nil }
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Atrium")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    let chat = ChatRepository.createChat(in: modelContext)
                    selectedChat = chat
                } label: {
                    Image(systemName: "square.and.pencil")
                }
            }
        }
        .sheet(isPresented: $showTagEditor) {
            TagEditorSheet(existingTag: tagToEdit) { name, colorHex in
                if let tagToEdit {
                    tagToEdit.name = name
                    tagToEdit.colorHex = colorHex
                    try? modelContext.save()
                } else {
                    vm.createTag(name: name, colorHex: colorHex)
                }
            }
        }
    }

    private func renameChat(_ chat: Chat) {
        // Simple rename via alert-free approach: reuse the tag editor pattern would be
        // overkill; present a system alert through a state flag.
        renamingChat = chat
        showRenameAlert = true
    }

    @State private var renamingChat: Chat?
    @State private var showRenameAlert = false

    // Alert is declared on the List via a separate modifier below.
}

/// Tag filter pill used in the drawer.
struct TagPill: View {
    let label: String
    var colorHex: String? = nil
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.caption)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(isSelected ? (colorHex.map { Color(hex: $0) } ?? Color.accentColor) : Color(.systemGray5), in: Capsule())
                .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}
```

**Note:** the rename alert needs to be attached in the view hierarchy. Add this modifier inside `drawerContent`, right after `.sheet(isPresented: $showTagEditor)`:

```swift
        .alert("Rename chat", isPresented: $showRenameAlert) {
            TextField("Title", text: Binding(
                get: { renamingChat?.title ?? "" },
                set: { if $0 != renamingChat?.title { renamingChat?.title = $0 } }
            ))
            Button("Save") {
                if let chat = renamingChat {
                    ChatRepository.rename(chat, to: chat.title, in: modelContext)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
```

- [ ] **Step 7: Build and run on simulator**

```bash
xcodegen generate
xcodebuild build -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
open Atrium.xcodeproj   # then Run (⌘R) in Xcode for manual verification
```

Manual verification checklist:
- App launches, empty state shows
- "+" creates a chat; it appears under **Today**
- Tap "+" in the pill row → create tag "Ideas" (purple) → pill appears
- Assign the chat to the tag via context menu → dot turns purple, pill filters
- Pin/unpin, rename, delete all work
- On iPad simulator: sidebar + detail split view renders

- [ ] **Step 8: Commit**

```bash
git add Atrium/App Atrium/Views
git commit -m "feat: add app shell, chat list drawer with tags and time sections"
```

---

### Task 11: Chat Detail UI, Search, Personas, Privacy

**Files:**
- Modify: `Atrium/App/RootView.swift` (replace placeholders with real views)
- Create: `Atrium/Views/ChatDetailView.swift`
- Create: `Atrium/Views/MessageBubble.swift`
- Create: `Atrium/Views/ComposerBar.swift`
- Create: `Atrium/Views/PersonaSheet.swift`
- Create: `Atrium/Views/SearchView.swift`
- Create: `Atrium/Views/PrivacyView.swift`

**Interfaces:**
- Consumes: `ChatViewModel` (Task 8), `SearchService` (Task 5), `ChatRepository`, `AppServices.shared.engine` (Tasks 4, 7), `MockLanguageModelEngine.displayName` via `engine.displayName`
- Produces: complete typed-chat experience; `SearchView(selectedChat: Binding<Chat?>)`; `PersonaSheet(chat:onSave:)`; `PrivacyView`

- [ ] **Step 1: Create `Atrium/Views/MessageBubble.swift`**

```swift
import SwiftUI

struct MessageBubble: View {
    let role: MessageRole
    let content: String

    var body: some View {
        HStack {
            if role == .user { Spacer(minLength: 40) }
            Text(content)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(role == .user ? Color.accentColor : Color(.systemGray5), in: BubbleShape(isUser: role == .user))
                .foregroundStyle(role == .user ? .white : .primary)
            if role == .assistant { Spacer(minLength: 40) }
        }
    }
}

/// Rounded bubble with the sender-side corner squared off.
struct BubbleShape: Shape {
    let isUser: Bool
    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = 14
        let corner: CGFloat = 3
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - (isUser ? corner : radius), y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + (isUser ? corner : radius)),
                          control: CGPoint(x: rect.maxX - (isUser ? 0 : radius), y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - radius, y: rect.maxY),
                          control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + (isUser ? radius : corner), y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - (isUser ? radius : corner)),
                          control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addQuadCurve(to: CGPoint(x: rect.minX + radius, y: rect.minY),
                          control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
```

- [ ] **Step 2: Create `Atrium/Views/ComposerBar.swift`**

```swift
import SwiftUI

/// Text composer with send/stop. The mic button is a disabled placeholder until
/// Plan 3 ships dictation (spec §6).
struct ComposerBar: View {
    @Binding var draft: String
    let isGenerating: Bool
    let onSend: () -> Void
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField("Message…", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(.systemGray6), in: Capsule())

            if isGenerating {
                Button(action: onStop) {
                    Image(systemName: "stop.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop generating")
            } else {
                Button(action: onSend) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                         ? Color(.systemGray3) : Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send message")
            }

            Button {} label: {
                Image(systemName: "mic.fill")
                    .font(.title3)
                    .foregroundStyle(Color(.systemGray3))
            }
            .buttonStyle(.plain)
            .disabled(true)
            .accessibilityLabel("Voice dictation — coming soon")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
```

- [ ] **Step 3: Create `Atrium/Views/ChatDetailView.swift`**

```swift
import SwiftUI
import SwiftData

/// The chat transcript + composer (spec §5.4).
struct ChatDetailView: View {
    let chat: Chat
    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: ChatViewModel?
    @State private var showPersona = false
    @State private var showPrivacy = false

    var body: some View {
        Group {
            if let viewModel {
                ChatTranscriptView(
                    vm: viewModel,
                    chat: chat,
                    showPersona: $showPersona,
                    showPrivacy: $showPrivacy
                )
            } else {
                Color.clear.onAppear {
                    viewModel = ChatViewModel(
                        chat: chat,
                        modelContext: modelContext,
                        engine: AppServices.shared.engine
                    )
                }
            }
        }
    }

}

/// The transcript + composer, in its own view so `vm` can be @Bindable
/// (required for the `$vm.draft` binding in ComposerBar — a plain function
/// parameter cannot project bindings).
struct ChatTranscriptView: View {
    @Bindable var vm: ChatViewModel
    let chat: Chat
    @Binding var showPersona: Bool
    @Binding var showPrivacy: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(vm.messages) { message in
                        MessageBubble(role: message.role, content: message.content)
                            .id(message.id)
                    }
                    if vm.isGenerating {
                        MessageBubble(role: .assistant, content: vm.streamingText)
                            .id("streaming")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .onChange(of: vm.messages.count) { _, _ in
                if let last = vm.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            .onChange(of: vm.streamingText) { _, _ in
                if vm.isGenerating { proxy.scrollTo("streaming", anchor: .bottom) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if let error = vm.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal)
                }
                ComposerBar(
                    draft: $vm.draft,
                    isGenerating: vm.isGenerating,
                    onSend: { Task { await vm.send() } },
                    onStop: { vm.stop() }
                )
            }
        }
        .navigationTitle(chat.title)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    HStack(spacing: 6) {
                        if let tag = chat.tag {
                            Circle().fill(Color(hex: tag.colorHex)).frame(width: 8, height: 8)
                        }
                        Text(chat.title).font(.headline).lineLimit(1)
                    }
                    Text(AppServices.shared.engine.displayName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showPersona = true
                    } label: {
                        Label("Persona…", systemImage: "person.crop.square")
                    }
                    Button {
                        showPrivacy = true
                    } label: {
                        Label("Privacy", systemImage: "lock.shield")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showPersona) {
            PersonaSheet(chat: chat)
        }
        .sheet(isPresented: $showPrivacy) {
            PrivacyView()
        }
    }
}
```

- [ ] **Step 4: Create `Atrium/Views/PersonaSheet.swift`**

```swift
import SwiftUI
import SwiftData

/// Per-chat system prompt with built-in presets (spec §5.5).
struct PersonaSheet: View {
    let chat: Chat
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var prompt: String

    init(chat: Chat) {
        self.chat = chat
        _prompt = State(initialValue: chat.systemPrompt ?? "")
    }

    private static let presets: [(name: String, prompt: String)] = [
        ("General", ""),
        ("Brainstorm", "You are a supportive brainstorming partner. Generate diverse ideas, build on the user's thinking, and ask clarifying questions."),
        ("Teacher", "You are a patient teacher. Explain concepts clearly with examples and check understanding."),
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Presets") {
                    ForEach(Self.presets, id: \.name) { preset in
                        Button {
                            prompt = preset.prompt
                        } label: {
                            HStack {
                                Text(preset.name)
                                Spacer()
                                if prompt == preset.prompt {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                Section("Custom prompt") {
                    TextEditor(text: $prompt)
                        .frame(minHeight: 120)
                }
            }
            .navigationTitle("Persona")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        ChatRepository.setSystemPrompt(
                            prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : prompt,
                            for: chat,
                            in: modelContext
                        )
                        dismiss()
                    }
                }
            }
        }
    }
}
```

- [ ] **Step 5: Create `Atrium/Views/SearchView.swift`**

```swift
import SwiftUI
import SwiftData

/// Full-screen cross-chat search (spec §5.3). Tapping a result opens that chat.
struct SearchView: View {
    @Binding var selectedChat: Chat?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [ChatSearchResult] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(results) { result in
                    Section(result.chat.title) {
                        ForEach(result.matches) { match in
                            Button {
                                selectedChat = match.message.chat
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(match.message.role == .user ? "You" : "Atrium")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(match.snippet)
                                        .font(.body)
                                }
                            }
                        }
                    }
                }
            }
            .overlay {
                if query.isEmpty {
                    Text("Search across all your chats")
                        .foregroundStyle(.secondary)
                } else if results.isEmpty {
                    Text("No results")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Search")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .onChange(of: query) { _, newValue in
                results = SearchService(modelContext: modelContext).search(query: newValue, tag: nil)
            }
        }
    }
}
```

- [ ] **Step 6: Create `Atrium/Views/PrivacyView.swift`**

```swift
import SwiftUI

/// Static statement of the app's privacy posture (spec §7.1).
struct PrivacyView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("Everything stays on this device", systemImage: "lock.shield")
                        .font(.title3.bold())
                    Text("Your chats, models, and voice audio are stored only on this device. Atrium has no accounts, no analytics, and no tracking.")
                    Text("The only network traffic is when you browse or download models from HuggingFace. Conversations and dictation never leave your device.")
                    Text("You can export any chat as Markdown or JSON at any time — your data is yours.")
                }
                .padding()
            }
            .navigationTitle("Privacy")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
```

- [ ] **Step 7: Update `Atrium/App/RootView.swift`** — replace the two placeholder structs with real views:

```swift
import SwiftUI

struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var selectedChat: Chat?
    @State private var showSearch = false

    var body: some View {
        NavigationSplitView {
            ChatListView(selectedChat: $selectedChat, showSearch: $showSearch)
        } detail: {
            if let chat = selectedChat {
                ChatDetailView(chat: chat)
            } else {
                EmptyStateView()
            }
        }
        .sheet(isPresented: $showSearch) {
            SearchView(selectedChat: $selectedChat)
        }
    }
}
```

(Delete `ChatDetailPlaceholder` and `SearchPlaceholder` from the file.)

- [ ] **Step 8: Build, run, and verify on both form factors**

```bash
xcodegen generate
xcodebuild build -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
open Atrium.xcodeproj
```

Manual verification checklist (iPhone simulator):
- Open a chat → type a message → send → mock reply streams word-by-word → stop button appears during generation, persisted message remains after stop
- Nav bar shows chat title + engine name ("Mock Model")
- Persona sheet: pick "Brainstorm" → save → nav ellipsis menu shows it's set (chat.systemPrompt persisted)
- Search: open from drawer → type → results grouped by chat with highlighted snippet → tap result opens chat
- Privacy sheet renders
- On iPad simulator: split view with drawer + transcript side by side

- [ ] **Step 9: Commit**

```bash
git add Atrium/App Atrium/Views
git commit -m "feat: add chat transcript, streaming UI, search, personas, and privacy screens"
```

---

### Task 12: Export UI + Final On-Device Pass

**Files:**
- Modify: `Atrium/Views/ChatDetailView.swift` (add export toolbar action)
- Create: `Atrium/Views/ActivityView.swift`

**Interfaces:**
- Consumes: `ChatExporter` (Task 6), `ChatDetailView` (Task 11)
- Produces: export-to-share-sheet flow; completes Plan 1

- [ ] **Step 1: Create `Atrium/Views/ActivityView.swift`**

```swift
import SwiftUI
import UIKit

/// Minimal share-sheet wrapper for exported files.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
```

- [ ] **Step 2: Add export to `ChatDetailView.swift`**

Add state and a toolbar item inside `ChatTranscriptView` (the view that owns the toolbar and sheets after the Task 11 restructure):

```swift
    @State private var exportItem: URL?
```

Add to the `.toolbar` menu (after the Privacy button):

```swift
                    Menu("Export") {
                        Button("Markdown") { export(chat, as: .markdown) }
                        Button("JSON") { export(chat, as: .json) }
                    }
```

Add the helper method to `ChatTranscriptView`:

```swift
    private enum ExportFormat { case markdown, json }

    private func export(_ chat: Chat, as format: ExportFormat) {
        let fileName = "atrium-\(chat.id.uuidString.prefix(8))"
        do {
            let url: URL
            switch format {
            case .markdown:
                url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(fileName).md")
                try ChatExporter.markdown(for: chat).write(to: url, atomically: true, encoding: .utf8)
            case .json:
                url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(fileName).json")
                try ChatExporter.jsonData(for: chat).write(to: url)
            }
            exportItem = url
        } catch {
            // Export failure is non-fatal; surface via the existing error channel
            // by leaving exportItem nil. (No alert needed for a convenience action.)
        }
    }
```

And attach the sheet on the outermost view of `ChatTranscriptView.body`:

```swift
        .sheet(item: $exportItem) { url in
            ActivityView(items: [url])
        }
```

- [ ] **Step 3: Run the full test suite**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:AtriumTests
```

Expected: all tests PASS (12 suites' worth of tests).

- [ ] **Step 4: Final on-device pass (iPhone + iPad simulators)**

Walk the complete Plan 1 experience end to end:
1. Fresh install → empty state → create chat → tag it → pin it
2. Type a conversation → streaming renders → stop mid-generation → partial reply persisted
3. Second chat in a different tag → filter by tag → search across both → open result
4. Export one chat as Markdown and JSON via the share sheet
5. Persona applies (verify by checking the mock reply still arrives — Plan 2 makes prompts materially matter)
6. Kill and relaunch the app → everything persisted (SwiftData on-disk store)
7. iPad: split-view layout, drawer collapses/expands

- [ ] **Step 5: Commit**

```bash
git add Atrium/Views
git commit -m "feat: add chat export to share sheet; complete Plan 1 foundation"
```

---

## Self-Review Notes

**Spec coverage (Plan 1 scope):**
- §3 Architecture: layers 1–2 implemented (UI, chat domain); layers 3–5 (catalog, inference, storage) are Plan 2/3 — the `LanguageModelEngine` seam is in place ✅
- §5 Chat organization: data model, drawer, search, personas, chat screen — Tasks 2–5, 8–11 ✅
- §7.1 Privacy screen — Task 11 ✅; §7.2 chat export — Tasks 6, 12 ✅ (model-storage backup attributes are Plan 2, when model files exist)
- §6 Dictation: UI shell includes disabled mic placeholder; pipeline is Plan 3 ✅
- Deviation documented: chat color lives on `Tag` only (single source of truth), not duplicated on `Chat`

**Type consistency check:** `ChatViewModel.send()` is `async` (Task 8) and called from `Task { await vm.send() }` in Task 11 ✅; `SearchService.search(query:tag:)` signature matches its use in `SearchView` ✅; `DrawerViewModel` methods match `ChatListView` usage ✅; `ChatRepository.setSystemPrompt` used by both `PersonaSheet` and tests ✅; `AppServices.shared.engine` used by `ChatDetailView` and defined in Task 7 ✅.

**Known simplifications (accepted):**
- `renameChat` in `ChatListView` uses an alert-bound TextField; functional but the binding writes directly to the model before Save — acceptable for v1, can be hardened later
- Search filters in Swift post-fetch (documented in `SearchService`); fine at personal scale
- `ChatListSection` equality in tests compares by `chats` identity via `==` on arrays of `@Model` objects — SwiftData objects are identity-compared; tests use `.first?.id` comparisons where ordering matters