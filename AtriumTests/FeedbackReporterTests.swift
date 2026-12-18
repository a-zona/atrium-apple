import Testing
import Foundation
import UIKit
import UniformTypeIdentifiers
@testable import Atrium

/// The pre-filled-issue-link composer (#26). Pure string/URL logic, so it's
/// unit-testable; the sheet + browser handoff are device-verified.
@MainActor
struct FeedbackReporterTests {
    @Test func titleUsesTypePrefixAndSummary() {
        #expect(FeedbackReporter.composeTitle(type: .bug, summary: "Crash on launch", description: "")
                == "[Bug] Crash on launch")
        #expect(FeedbackReporter.composeTitle(type: .feature, summary: "Dark mode", description: "")
                == "[Feature] Dark mode")
    }

    @Test func titleFallsBackToDescriptionFirstLine() {
        #expect(FeedbackReporter.composeTitle(type: .bug, summary: "  ", description: "First line\nmore text")
                == "[Bug] First line")
    }

    @Test func titleHasGenericFallbackWhenBothBlank() {
        #expect(FeedbackReporter.composeTitle(type: .bug, summary: "", description: "") == "Bug report")
        #expect(FeedbackReporter.composeTitle(type: .feature, summary: "", description: "") == "Feature request")
    }

    @Test func titleIsLengthCapped() {
        let long = String(repeating: "x", count: 300)
        let title = FeedbackReporter.composeTitle(type: .bug, summary: long, description: "")
        #expect(title.count <= 130) // prefix + capped summary
    }

    @Test func bodyCarriesTypeDescriptionAndScreenshotNote() {
        let body = FeedbackReporter.composeBody(type: .bug, summary: "S", description: "It broke.",
                                                deviceInfo: "iPhone 15 · iOS 26.0 · Atrium 1.0",
                                                screenshotCount: 2)
        #expect(body.contains("It broke."))
        #expect(body.contains("Bug"))
        #expect(body.contains("2 screenshot"))
        #expect(body.contains("clipboard"))       // tells the user to paste
        #expect(body.contains("iPhone 15"))       // device context included
    }

    @Test func bodyOmitsScreenshotNoteWhenNone() {
        let body = FeedbackReporter.composeBody(type: .feature, summary: "", description: "Idea.",
                                                deviceInfo: "", screenshotCount: 0)
        #expect(body.contains("Idea."))
        #expect(!body.contains("clipboard"))
    }

    @Test func urlTargetsRepoWithEncodedTitleBodyLabels() throws {
        let url = try #require(FeedbackReporter.composeIssueURL(
            type: .bug, summary: "Crash & burn", description: "Line1\nLine2",
            deviceInfo: "dev", screenshotCount: 0))
        #expect(url.absoluteString.hasPrefix("https://github.com/a-zona/atrium-apple/issues/new?"))
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        #expect(value("title")?.contains("Crash & burn") == true)   // decoded back by URLComponents
        #expect(value("labels") == "bug")
        #expect(value("body")?.contains("Line1") == true)
        // The raw URL must percent-encode the ampersand/newline so the query stays intact.
        #expect(url.absoluteString.contains("Crash%20%26%20burn") || url.absoluteString.contains("%26"))
    }

    @Test func urlLabelsMatchType() throws {
        let bug = try #require(FeedbackReporter.composeIssueURL(
            type: .bug, summary: "a", description: "b", deviceInfo: "", screenshotCount: 0))
        let feature = try #require(FeedbackReporter.composeIssueURL(
            type: .feature, summary: "a", description: "b", deviceInfo: "", screenshotCount: 0))
        #expect(bug.queryValue("labels") == "bug")
        #expect(feature.queryValue("labels") == "enhancement")
    }

    @Test func jpegEntriesSkipUndecodableData() throws {
        // Review I-1: the issue body must only claim screenshots that were
        // actually placed, so undecodable bytes are skipped and the count
        // reflects what really lands on the pasteboard.
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2))
        let png = try #require(renderer.image { _ in }.pngData())
        let entries = FeedbackReporter.jpegPasteboardEntries(from: [png, Data([0x00, 0xFF])])
        #expect(entries.count == 1)
        #expect(entries[0][UTType.jpeg.identifier] != nil)
    }

    @Test func bodyCapsOverlongDescription() {
        // Review I-2: an unbounded description can push the pre-filled URL past
        // server URI limits — and the sheet is already dismissed by then, so
        // the user's draft would be lost.
        let long = String(repeating: "x", count: 20_000)
        let body = FeedbackReporter.composeBody(type: .bug, summary: "", description: long,
                                                deviceInfo: "", screenshotCount: 0)
        #expect(body.count < 5000)
        #expect(body.contains("truncated"))
        #expect(!body.contains(long))
    }

    // MARK: - Chat context (#38): error, model, memory

    @Test func composeBodyIncludesErrorSectionWhenPresent() {
        let context = FeedbackContext(errorText: "llama_decode failed: bad token",
                                      modelLine: nil, memoryLine: nil)
        let body = FeedbackReporter.composeBody(type: .bug, summary: "S", description: "It broke.",
                                                deviceInfo: "dev", screenshotCount: 0,
                                                context: context)
        #expect(body.contains("**Error:**"))
        #expect(body.contains("llama_decode failed: bad token"))
        // No error (default `.empty`) → no empty "Error:" section at all, so
        // the body stays byte-identical to the pre-#38 composer output.
        let without = FeedbackReporter.composeBody(type: .bug, summary: "S", description: "It broke.",
                                                   deviceInfo: "dev", screenshotCount: 0)
        #expect(!without.contains("Error:"))
    }

    @Test func composeBodyErrorCapped() {
        // The auto-captured chat error can be huge (engine dumps); it must not
        // push the pre-filled URL past server URI limits the way the description
        // cap exists for (review I-2) — but the user's OWN description must
        // survive untruncated by the error cap.
        let longError = String(repeating: "E", count: 10_000)
        let description = "What I was doing: sent a message. What happened: red error."
        let body = FeedbackReporter.composeBody(type: .bug, summary: "", description: description,
                                                deviceInfo: "", screenshotCount: 0,
                                                context: FeedbackContext(errorText: longError))
        #expect(!body.contains(longError))
        #expect(body.contains(String(longError.prefix(1000))))
        #expect(body.contains("…"))
        #expect(body.count < 1200) // 1,000-char cap + "…" + the usual boilerplate
        #expect(body.contains(description))
        // Exactly at the cap: passed through whole, no truncation marker.
        let atCap = String(repeating: "E", count: 1000)
        let bodyAtCap = FeedbackReporter.composeBody(type: .bug, summary: "", description: "d",
                                                     deviceInfo: "", screenshotCount: 0,
                                                     context: FeedbackContext(errorText: atCap))
        #expect(bodyAtCap.contains(atCap))
        #expect(!bodyAtCap.contains("…"))
    }

    @Test func composeBodyIncludesModelAndMemoryLines() throws {
        let context = FeedbackContext(errorText: "boom",
                                      modelLine: "**Model:** Qwen3-4B",
                                      memoryLine: "Memory: 6.0 GB used · 2.4 GB available to app")
        let body = FeedbackReporter.composeBody(type: .bug, summary: "", description: "It broke.",
                                                deviceInfo: "📱 A18 Pro · iOS 27.0 · Atrium 1.0",
                                                screenshotCount: 0, context: context)
        #expect(body.contains("**Model:** Qwen3-4B"))
        #expect(body.contains("Memory: 6.0 GB used · 2.4 GB available to app"))
        // The error section appears BEFORE the description — maintainers see it
        // first.
        let errorIndex = try #require(body.range(of: "**Error:**")).lowerBound
        let descriptionIndex = try #require(body.range(of: "It broke.")).lowerBound
        #expect(errorIndex < descriptionIndex)
    }

    @Test func feedbackContextMemoryLineFormatting() {
        // Pure formatting: decimal GB (one fraction digit), matching the RAM
        // badge / resident-model readouts (`String(format: "%.1f", bytes/1e9)`).
        let device = DeviceInfo(cpuType: "A18 Pro", gpuName: nil, coreCount: 6,
                                ramTotal: 8_000_000_000, systemRamUsed: 6_000_000_000,
                                ramAvailable: 2_400_000_000, diskFree: 0, diskTotal: 0)
        let context = FeedbackContext.make(errorText: "boom", modelDisplayName: "Qwen3-4B",
                                           deviceInfo: device)
        #expect(context.memoryLine == "Memory: 6.0 GB used · 2.4 GB available to app")
        #expect(context.errorText == "boom")
        #expect(context.modelLine == "**Model:** Qwen3-4B")
        // Mock resolution passes a nil display name — the mock's "Mock Model"
        // displayName is a dev placeholder (the export convention omits it too).
        let mock = FeedbackContext.make(errorText: nil, modelDisplayName: nil, deviceInfo: device)
        #expect(mock.modelLine == nil)
        #expect(mock.errorText == nil)
        #expect(FeedbackContext.empty == FeedbackContext())
    }
}

private extension URL {
    func queryValue(_ name: String) -> String? {
        URLComponents(url: self, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == name }?.value
    }
}
