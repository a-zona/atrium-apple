import Testing
@testable import Atrium

struct CapabilityBadgesTests {
    @Test func mapsKnownPipelineTag() {
        #expect(CapabilityBadges.badges(pipelineTag: "text-generation", tags: ["gguf", "llama"])
                == ["Text generation", "GGUF"])
    }

    @Test func mapsMultimodalPipelineTag() {
        #expect(CapabilityBadges.badges(pipelineTag: "image-text-to-text", tags: ["vision"])
                == ["Multimodal", "Vision"])
    }

    @Test func chipsWorkWithoutPipelineTag() {
        #expect(CapabilityBadges.badges(pipelineTag: nil, tags: ["audio", "tool-use"])
                == ["Audio", "Tools"])
    }

    @Test func capsAtThreeBadges() {
        #expect(CapabilityBadges.badges(pipelineTag: "text-to-image",
                                        tags: ["gguf", "vision", "audio", "tool"])
                == ["Image generation", "GGUF", "Vision"])
    }

    @Test func deduplicatesChipCollidingWithHumanizedPipelineBadge() {
        // "vision" is not in the pipeline dictionary, so it humanizes to the
        // "Vision" badge; the tag ["vision"] also yields a Vision chip. Without
        // the dedup guard the result would be ["Vision", "Vision"].
        #expect(CapabilityBadges.badges(pipelineTag: "vision", tags: ["vision"])
                == ["Vision"])
    }

    @Test func returnsEmptyWithoutAnySignal() {
        #expect(CapabilityBadges.badges(pipelineTag: nil, tags: []) == [])
    }

    @Test func humanizesUnknownPipelineTag() {
        #expect(CapabilityBadges.badges(pipelineTag: "unknown-pipeline-xyz", tags: [])
                == ["Unknown pipeline xyz"])
    }
}
