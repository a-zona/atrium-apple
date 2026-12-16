/// The sampling knobs for one generation, carried from the engine into
/// `LlamaContext.completionInit` so the sampler chain is built from a single
/// value. `topK <= 0` and `topP >= 1.0` are llama.cpp's "off" values, so the
/// defaults reproduce the pre-sampler behavior (temperature → dist) exactly.
struct SamplerParams: Sendable, Equatable {
    var temperature: Double
    var topK: Int
    var topP: Double
    var seed: UInt32
}