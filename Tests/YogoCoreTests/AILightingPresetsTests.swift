import Foundation
import Testing
import YogoCore

@Test func idleAndCancelledReturnNilToRestoreHardwareLighting() throws {
    for mode in AILightingChannelMode.allCases {
        #expect(try AILightingPresetLibrary.animation(for: nil, channels: mode) == nil)
        #expect(try AILightingPresetLibrary.animation(for: .cancelled, source: .codex, channels: mode) == nil)
        #expect(try AILightingPresetLibrary.animation(for: .cancelled, source: .antigravity, channels: mode) == nil)
        #expect(try AILightingPresetLibrary.animation(forSceneIdentifier: "ai.idle", channels: mode) == nil)
        #expect(try AILightingPresetLibrary.animation(forSceneIdentifier: "ai.cancelled.codex", channels: mode) == nil)
    }
}

@Test func allActivePresetsProduceValidRoundTrippableAnimations() throws {
    let states: [AITaskState] = [.working, .awaitingUser, .completed, .failed]
    let sources: [AIEventSource?] = [nil, .codex, .antigravity]
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()

    for state in states {
        for source in sources {
            for mode in AILightingChannelMode.allCases {
                let candidate = try AILightingPresetLibrary.animation(for: state, source: source, channels: mode)
                let animation = try #require(candidate)
                let playback = try animation.playback(framesPerSecond: 3)
                #expect(!playback.frames.isEmpty)

                for keyframe in animation.keyframes {
                    switch mode {
                    case .both:
                        #expect(keyframe.frame.pixels?.count == 36)
                        #expect(keyframe.frame.keys?.count == 84)
                    case .pixelsOnly:
                        #expect(keyframe.frame.pixels?.count == 36)
                        #expect(keyframe.frame.keys == nil)
                    case .keysOnly:
                        #expect(keyframe.frame.pixels == nil)
                        #expect(keyframe.frame.keys?.count == 84)
                    }
                }

                let decoded = try decoder.decode(LightingAnimation.self, from: encoder.encode(animation))
                #expect(decoded == animation)
            }
        }
    }
}

@Test func presetsDistinguishSourcesAndResolveFromAggregatorAndSceneIDs() throws {
    let codexCandidate = try AILightingPresetLibrary.animation(for: .working, source: .codex)
    let codexWorking = try #require(codexCandidate)
    let agyCandidate = try AILightingPresetLibrary.animation(for: .working, source: .antigravity)
    let agyWorking = try #require(agyCandidate)
    #expect(codexWorking.keyframes[0].frame != agyWorking.keyframes[0].frame)

    let completedCandidate = try AILightingPresetLibrary.animation(for: .completed)
    let completed = try #require(completedCandidate)
    #expect(completed.loops == false)

    let now = Date(timeIntervalSince1970: 1_797_768_010)
    var aggregator = AITaskAggregator()
    aggregator.ingest(
        AIEvent(
            id: "ev-working",
            task: AITaskID(source: .codex, identifier: "t1"),
            state: .working,
            occurredAt: now.addingTimeInterval(-2)
        ),
        now: now
    )
    aggregator.ingest(
        AIEvent(
            id: "ev-wait",
            task: AITaskID(source: .antigravity, identifier: "t2"),
            state: .awaitingUser,
            occurredAt: now.addingTimeInterval(-1)
        ),
        now: now
    )

    let prominent = aggregator.prominentTask(now: now)
    let presetCandidate = try AILightingPresetLibrary.animation(for: prominent)
    let preset = try #require(presetCandidate)
    #expect(preset.name == AILightingPresetLibrary.sceneIdentifier(for: .awaitingUser, source: .antigravity))
    #expect(try AILightingPresetLibrary.animation(forSceneIdentifier: preset.name) == preset)
    #expect(try AILightingPresetLibrary.animation(forSceneIdentifier: "custom.scene") == nil)
    #expect(try AILightingPresetLibrary.animation(forSceneIdentifier: "ai.working.unknown") == nil)
}
