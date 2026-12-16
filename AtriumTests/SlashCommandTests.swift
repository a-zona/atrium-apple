import Testing
@testable import Atrium

struct SlashCommandTests {
    @Test func parsesExactCommands() {
        #expect(SlashCommand.parse("/help") == .help)
        #expect(SlashCommand.parse("/status") == .status)
        #expect(SlashCommand.parse("/clear") == .clear)
        #expect(SlashCommand.parse("/retry") == .retry)
        #expect(SlashCommand.parse("/copy") == .copy)
        #expect(SlashCommand.parse("/compact") == .compact)
    }

    @Test func parsesCaseInsensitivelyAndIgnoresArgs() {
        #expect(SlashCommand.parse("/STATUS") == .status)
        #expect(SlashCommand.parse("/status now") == .status)
    }

    @Test func nonCommandsReturnNil() {
        // Review Focus 3: a message that merely begins with "/" must reach the
        // model. Only exact command matches are intercepted.
        #expect(SlashCommand.parse("hello") == nil)
        #expect(SlashCommand.parse("/usr/bin") == nil) // a path, not a command
        #expect(SlashCommand.parse("/stats") == nil)    // a typo → reaches the model
        #expect(SlashCommand.parse("") == nil)
        #expect(SlashCommand.parse("status") == nil)    // no leading slash
    }

    @Test func everyCommandHasAnInvocationAndSummary() {
        for command in SlashCommand.allCases {
            #expect(command.invocation == "/" + command.rawValue)
            #expect(!command.summary.isEmpty)
        }
    }

    @Test func matchingCommandsFiltersByDraftPrefix() {
        // #24: the "/" popup lists the commands the current draft prefixes.
        #expect(SlashCommand.matchingCommands(for: "/").count == SlashCommand.allCases.count)
        #expect(SlashCommand.matchingCommands(for: "/st").map(\.rawValue) == ["status"])
        #expect(SlashCommand.matchingCommands(for: "/c").map(\.rawValue).sorted() == ["clear", "compact", "copy"])
        #expect(SlashCommand.matchingCommands(for: "hello").isEmpty)   // no leading slash
        #expect(SlashCommand.matchingCommands(for: "/zzz").isEmpty)    // prefix matches nothing
    }

    @Test func showsCommandPopupHidesForCompleteCommand() {
        #expect(SlashCommand.showsCommandPopup(for: "/"))        // bare slash → show all
        #expect(SlashCommand.showsCommandPopup(for: "/st"))      // partial → show
        #expect(!SlashCommand.showsCommandPopup(for: "/status")) // complete command → hide
        #expect(!SlashCommand.showsCommandPopup(for: "hello"))   // not a command → hide
    }
}
