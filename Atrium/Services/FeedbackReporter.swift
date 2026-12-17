import Foundation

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
        lines.append(description)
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
}