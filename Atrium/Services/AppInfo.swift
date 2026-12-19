import Foundation
import llama

/// Read-only identity surface (#40): app version, llama.cpp runtime version,
/// and the repo link. Surfaced in Settings' About App section (#49); the
/// production consumer is SettingsView, plus the AppInfoTests unit tests.
enum AppInfo {
    /// CFBundleShortVersionString (e.g. "1.0"). The app bundle always carries
    /// it; the "?" fallback only fires for exotic bundle configurations.
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// CFBundleVersion (e.g. "1"). Same fallback rationale as `appVersion`.
    static var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }

    /// llama.cpp runtime version from the vendored framework's `llama_version()`.
    /// Pure static C getter — no model or context needed, safe on the simulator,
    /// and strict-concurrency-clean (the returned C string is copied immediately
    /// via `String(cString:)`; nothing escapes the call).
    static var llamaVersion: String {
        guard let cString = llama_version() else { return "unknown" }
        let version = String(cString: cString)
        return version.isEmpty ? "unknown" : version
    }

    /// "1.0 (build 1)" shape — pure formatting of the two bundle values.
    static var versionLine: String {
        versionLine(short: appVersion, build: buildNumber)
    }

    /// Pure inner formatter (injectable for tests): empty build degrades to
    /// just the short
    /// version, so a missing CFBundleVersion never yields "1.0 (build )".
    static func versionLine(short: String, build: String) -> String {
        build.isEmpty ? short : "\(short) (build \(build))"
    }

    /// The project's GitHub repository.
    static var githubURL: URL {
        URL(string: "https://github.com/a-zona/atrium-apple")!
    }
}
