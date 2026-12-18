import Testing
import Foundation
@testable import Atrium

/// AppInfo surface (#40): version strings, llama.cpp runtime version, and the
/// repo URL surfaced in Manage Models' "Device & App Info" section.
struct AppInfoTests {
    @Test func appVersionMatchesBundle() {
        // The app bundle always carries CFBundleShortVersionString, so AppInfo
        // must read the same non-empty value Bundle.main exposes.
        let expected = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        #expect(expected != nil)
        #expect(!expected!.isEmpty)
        #expect(AppInfo.appVersion == expected)
    }

    @Test func llamaVersionIsNonEmpty() {
        // llama_version() is a static C getter — no model loaded, works on the
        // simulator too, so this is an unconditional smoke.
        #expect(!AppInfo.llamaVersion.isEmpty)
        #expect(AppInfo.llamaVersion != "unknown")
    }

    @Test func versionLineFormatsShortAndBuild() {
        #expect(AppInfo.versionLine(short: "1.0", build: "1") == "1.0 (build 1)")
        #expect(AppInfo.versionLine(short: "1.0", build: "") == "1.0")
    }

    @Test func githubURLIsRepo() {
        #expect(AppInfo.githubURL == URL(string: "https://github.com/a-zona/atrium-apple"))
    }
}
