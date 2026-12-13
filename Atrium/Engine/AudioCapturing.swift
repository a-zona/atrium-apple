import AVFoundation
import Foundation

/// One level tick from the capturer: RMS loudness (0...1) and elapsed recording
/// time. Elapsed rides the level stream so the 2-minute cap (spec §6.2) is
/// enforced on capturer-reported time — no wall-clock dependency, deterministic
/// in tests.
struct CapturedLevel: Sendable, Equatable {
    let rms: Float
    let elapsed: TimeInterval
}

/// One completed recording: mono PCM normalized -1...1 at `sampleRate`
/// (16 kHz from AVAudioCapturer), plus the elapsed recording time.
struct CapturedAudio: Sendable, Equatable {
    let samples: [Float]
    let sampleRate: Double
    let elapsed: TimeInterval
}

enum MicPermissionState: Sendable, Equatable {
    case notDetermined, authorized, denied, restricted
}

/// Capture seam (spec §6.1: AVAudioEngine at 16 kHz mono, buffer in memory).
/// One capturer instance per recording session — `levels` is a single-consumer
/// stream owned by the session.
protocol AudioCapturing: AnyObject, Sendable {
    func start() throws
    func stop() async -> CapturedAudio
    var levels: AsyncStream<CapturedLevel> { get }
}

enum AudioCapturerError: Error, Equatable {
    case formatUnsupported
    case engineStartFailed(String)
}

/// Mic-permission seam (spec §6.3). denied vs restricted collapse in the UI
/// copy (inline explanation + Settings button either way).
protocol MicPermissionProviding: Sendable {
    var state: MicPermissionState { get }
    @discardableResult func request() async -> MicPermissionState
}

struct MicPermissionProvider: MicPermissionProviding {
    var state: MicPermissionState {
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined: return .notDetermined
        case .granted: return .authorized
        case .denied: return .denied
        @unknown default: return .denied
        }
    }

    func request() async -> MicPermissionState {
        // AVAudioApplication.requestRecordPermission() is the iOS 17+ API
        // (ObjC completion-handler form, auto-bridged to async by Swift);
        // the iOS 26 floor makes it safe. Returns Bool (granted/not) — denied
        // vs restricted is not distinguishable here; both map to .denied.
        let granted = await AVAudioApplication.requestRecordPermission()
        return granted ? .authorized : .denied
    }
}
