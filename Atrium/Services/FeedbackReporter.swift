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

    /// The issue body: type, optional summary, the description, device context,
    /// and a paste hint when screenshots were attached.
    static func composeBody(type: FeedbackType, summary: String, description: String,
                            deviceInfo: String, screenshotCount: Int) -> String {
        var lines: [String] = []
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
        if screenshotCount > 0 {
            let plural = screenshotCount == 1 ? "" : "s"
            lines.append("")
            lines.append("📎 \(screenshotCount) screenshot\(plural) copied to your clipboard — paste \(screenshotCount == 1 ? "it" : "them") into this description (GitHub hosts the upload).")
        }
        return lines.joined(separator: "\n")
    }

    /// `https://github.com/<repo>/issues/new?title=…&body=…&labels=…` (percent-encoded).
    static func composeIssueURL(type: FeedbackType, summary: String, description: String,
                                deviceInfo: String, screenshotCount: Int) -> URL? {
        var components = URLComponents(string: "\(repoURL)/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "title",
                         value: composeTitle(type: type, summary: summary, description: description)),
            URLQueryItem(name: "body",
                         value: composeBody(type: type, summary: summary, description: description,
                                            deviceInfo: deviceInfo, screenshotCount: screenshotCount)),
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