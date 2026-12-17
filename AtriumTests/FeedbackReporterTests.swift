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
}

private extension URL {
    func queryValue(_ name: String) -> String? {
        URLComponents(url: self, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == name }?.value
    }
}