import Foundation
import UIKit
import UniformTypeIdentifiers

/// The kind of feedback a user is sending (#26). Maps to a GitHub label + title prefix.
enum FeedbackType: String, CaseIterable, Sendable, Identifiable {
    case bug
    case feature
    var id: String { rawValue }
    /// GitHub label applied to the pre-filled issue.
    var label: String { self == .bug ? "bug" : "enhancement" }
    /// Title prefix.
    var titlePrefix: String { self == .bug ? "[Bug] " : "[Feature] " }
    var displayName: String { self == .bug ? "Bug" : "Feature" }
}

/// Chat-scoped context captured automatically when the feedback sheet opens
/// (#38): the visible chat error, the resolved model, and memory utilization.
/// Every field is optional — when nothing is captured, the issue body is
/// byte-identical to the plain composer output.
struct FeedbackContext: Sendable, Equatable {
    /// The chat's visible error, verbatim. The composer caps it at
    /// `FeedbackReporter.errorTextCap`, so a pathological engine dump can't
    /// blow the pre-filled URL's length budget.
    var errorText: String?
    /// Pre-formatted model line (e.g. "**Model:** Qwen3-4B"); nil for a
    /// mock-resolved chat — the mock's "Mock Model" displayName is a dev
    /// placeholder, so the model is omitted (same convention as export).
    var modelLine: String?
    /// Pre-formatted memory line (e.g. "Memory: 6.0 GB used · 2.4 GB available
    /// to app").
    var memoryLine: String?

    static var empty: FeedbackContext { FeedbackContext() }

    /// Pure factory (unit-testable): builds the context from the chat error,
    /// the resolved model's display name (nil for the mock), and a fresh
    /// device snapshot. The memory line uses decimal GB with one fraction
    /// digit, matching the RAM badge and the resident-model readouts.
    static func make(errorText: String?, modelDisplayName: String?,
                     deviceInfo: DeviceInfo) -> FeedbackContext {
        FeedbackContext(
            errorText: errorText,
            modelLine: modelDisplayName.map { "**Model:** \($0)" },
            memoryLine: "Memory: \(formatResidentGB(deviceInfo.systemRamUsed)) used · \(formatResidentGB(deviceInfo.ramAvailable)) available to app"
        )
    }
}

/// Composes a pre-filled GitHub "new issue" URL + body for in-app feedback (#26).
///
/// The app holds NO GitHub credentials: the user reviews and submits the issue in
/// the browser with their own login, and pastes any screenshots (which the app
/// copies to the clipboard). This keeps feedback local-first while still landing
/// as a real issue on the public repo.
enum FeedbackReporter {
    static let repoURL = "https://github.com/a-zona/atrium-apple"
    /// Whole-title cap so a long summary can't produce an unwieldy URL/title.
    static let titleCap = 120
    /// Description cap for the pre-filled body. Percent-encoding can triple the
    /// byte count (space/newline → %XX), so 4,000 chars stays under typical
    /// ~16 KB server URI limits even for pathological input; the user can paste
    /// the remainder into the issue once it opens in the browser (review I-2).
    static let descriptionCap = 4000
    /// Cap for the auto-captured chat error (#38): engine error strings can be
    /// long, and the body must stay within the URL-length budget (see
    /// `descriptionCap`). The cap lives in the composer — the single rendering
    /// point — so every path that builds a context stays bounded, and it never
    /// touches the user's own description (which keeps its own cap).
    static let errorTextCap = 1000

    /// "[Bug] <summary>", falling back to the description's first line, then a
    /// generic title; capped at `titleCap`.
    static func composeTitle(type: FeedbackType, summary: String, description: String) -> String {
        let trimmedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: String
        if !trimmedSummary.isEmpty {
            base = trimmedSummary
        } else {
            base = description.split(whereSeparator: \.isNewline).first
                .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        }
        let title = base.isEmpty
            ? (type == .bug ? "Bug report" : "Feature request")
            : type.titlePrefix + base
        return String(title.prefix(titleCap))
    }

    /// The issue body: the captured chat error (first — maintainers see it
    /// before anything else), type, optional summary, the description, the
    /// device/model/memory context, and a paste hint when screenshots were
    /// attached.
    static func composeBody(type: FeedbackType, summary: String, description: String,
                            deviceInfo: String, screenshotCount: Int,
                            context: FeedbackContext = .empty) -> String {
        var lines: [String] = []
        // Error section first (#38): it explains the report before the user's
        // own words. Capped here — the single rendering point — at
        // `errorTextCap`; the description below keeps its own independent cap.
        if let error = context.errorText {
            let capped = error.count > errorTextCap
                ? String(error.prefix(errorTextCap)) + "…" // grapheme-safe
                : error
            lines.append("**Error:** \(capped)")
            lines.append("")
        }
        lines.append("**Type:** \(type == .bug ? "🐛 Bug report" : "✨ Feature request")")
        let trimmedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSummary.isEmpty {
            lines.append("**Summary:** \(trimmedSummary)")
        }
        lines.append("")
        if description.count > descriptionCap {
            lines.append(String(description.prefix(descriptionCap))) // grapheme-safe
            lines.append("")
            lines.append("…(truncated at \(descriptionCap) characters — paste the rest into the issue after it opens)")
        } else {
            lines.append(description)
        }
        lines.append("")
        lines.append("---")
        if !deviceInfo.isEmpty {
            lines.append(deviceInfo)
        }
        // Model + memory context (#38), right under the device line.
        if let modelLine = context.modelLine, !modelLine.isEmpty {
            lines.append(modelLine)
        }
        if let memoryLine = context.memoryLine, !memoryLine.isEmpty {
            lines.append(memoryLine)
        }
        if screenshotCount > 0 {
            let plural = screenshotCount == 1 ? "" : "s"
            lines.append("")
            lines.append("📎 \(screenshotCount) screenshot\(plural) copied to your clipboard — paste \(screenshotCount == 1 ? "it" : "them") into this description (GitHub hosts the upload).")
        }
        return lines.joined(separator: "\n")
    }

    /// `https://github.com/<repo>/issues/new?title=…&body=…&labels=…` (percent-encoded).
    static func composeIssueURL(type: FeedbackType, summary: String, description: String,
                                deviceInfo: String, screenshotCount: Int,
                                context: FeedbackContext = .empty) -> URL? {
        var components = URLComponents(string: "\(repoURL)/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "title",
                         value: composeTitle(type: type, summary: summary, description: description)),
            URLQueryItem(name: "body",
                         value: composeBody(type: type, summary: summary, description: description,
                                            deviceInfo: deviceInfo, screenshotCount: screenshotCount,
                                            context: context)),
            URLQueryItem(name: "labels", value: type.label),
        ]
        return components?.url
    }

    /// JPEG pasteboard entries for decodable image data; undecodable/unencodable
    /// bytes are skipped. Callers pass `entries.count` — not their selection
    /// count — to `composeBody`, so the issue never claims screenshots that
    /// weren't actually copied (review I-1).
    static func jpegPasteboardEntries(from data: [Data]) -> [[String: Any]] {
        data.compactMap { bytes in
            guard let image = UIImage(data: bytes),
                  let jpeg = image.jpegData(compressionQuality: 0.92) else { return nil }
            return [UTType.jpeg.identifier: jpeg]
        }
    }
}
