import AVFoundation
import Foundation

/// AVAudioEngine capture: taps the input node at its NATIVE format and converts
/// each buffer to 16 kHz mono Float32 via AVAudioConverter (spec §6.1). Audio
/// is accumulated in memory only — it never leaves the device (spec §7.1).
/// One instance per recording session (start → stop), used from one task at a
/// time.
///
/// Concurrency notes:
/// - `@unchecked Sendable` is justified: every mutable property is confined to
///   `lock`, except `converter`, which `start()` writes once BEFORE the tap is
///   installed (the install/start calls order the write ahead of any tap
///   callback) and nothing else touches.
/// - The tap callback runs on Core Audio's real-time thread: it only converts,
///   appends under the lock, and yields to the (thread-safe) level stream.
final class AVAudioCapturer: NSObject, AudioCapturing, @unchecked Sendable {
    static let targetSampleRate: Double = 16_000

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var accumulated: [Float] = []
    private var startDate: Date?
    private let levelStream: AsyncStream<CapturedLevel>
    private let levelContinuation: AsyncStream<CapturedLevel>.Continuation
    let levels: AsyncStream<CapturedLevel>

    override init() {
        // AsyncStream's building body runs synchronously before the initializer
        // returns, so `cont` is always set by the time it is read here.
        var cont: AsyncStream<CapturedLevel>.Continuation!
        levelStream = AsyncStream { cont = $0 }
        levelContinuation = cont
        levels = levelStream
        super.init()
    }

    func start() throws {
        let input = engine.inputNode
        let native = input.outputFormat(forBus: 0)
        guard native.sampleRate > 0, native.channelCount > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: Self.targetSampleRate,
                                         channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: native, to: target)
        else { throw AudioCapturerError.formatUnsupported }
        converter = conv
        lock.withLock { accumulated = []; startDate = Date() }

        input.installTap(onBus: 0, bufferSize: 1024, format: native) { [weak self] buffer, _ in
            self?.handle(buffer: buffer, native: native)
        }
        engine.prepare()
        do { try engine.start() } catch {
            throw AudioCapturerError.engineStartFailed(error.localizedDescription)
        }
    }

    func stop() async -> CapturedAudio {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        levelContinuation.finish()
        let (samples, elapsed) = lock.withLock {
            let e = startDate.map { Date().timeIntervalSince($0) } ?? 0
            startDate = nil
            return (accumulated, e)
        }
        return CapturedAudio(samples: samples, sampleRate: Self.targetSampleRate, elapsed: elapsed)
    }

    private func handle(buffer: AVAudioPCMBuffer, native: AVAudioFormat) {
        guard let conv = converter else { return }
        // Convert native → 16 kHz mono. Single input buffer per tap callback:
        // one-shot converter request into a target-format buffer sized for the
        // whole input (ratio-bounded). If real devices ever interleave a
        // .noDataNow mid-tap, switch to a small ring-buffer drain loop here.
        let ratio = Self.targetSampleRate / native.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: conv.outputFormat, frameCapacity: capacity) else { return }
        var converted = false
        var convError: NSError?
        conv.convert(to: out, error: &convError) { _, status in
            if converted { status.pointee = .noDataNow; return nil }
            converted = true
            status.pointee = .haveData
            return buffer
        }
        guard convError == nil, let data = out.floatChannelData?[0] else { return }
        let frames = Int(out.frameLength)
        guard frames > 0 else { return }
        let chunk = Array(UnsafeBufferPointer(start: data, count: frames))
        let sum = chunk.reduce(Float(0)) { $0 + $1 * $1 }
        // RMS over the converted chunk (0...1, clamped)
        let rms = min(1, (sum / Float(frames)).squareRoot() * 4) // modest gain for UI visibility
        var elapsed: TimeInterval = 0
        lock.withLock {
            accumulated.append(contentsOf: chunk)
            elapsed = startDate.map { Date().timeIntervalSince($0) } ?? 0
        }
        levelContinuation.yield(CapturedLevel(rms: rms, elapsed: elapsed))
    }
}
