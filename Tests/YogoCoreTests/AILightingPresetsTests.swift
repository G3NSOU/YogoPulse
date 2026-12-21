import Foundation
import Testing
import YogoCore

@Test func idleAndCancelledReturnNilToRestoreHardwareLighting() throws {
    for mode in AILightingChannelMode.allCases {
        #expect(try AILightingPresetLibrary.animation(for: nil, channels: mode) == nil)
        #expect(try AILightingPresetLibrary.animation(for: .cancelled, source: .codex, channels: mode) == nil)
        #expect(try AILightingPresetLibrary.animation(for: .cancelled, source: .antigravity, channels: mode) == nil)
        #expect(try AILightingPresetLibrary.animation(for: .cancelled, source: .custom, channels: mode) == nil)
        #expect(try AILightingPresetLibrary.animation(forSceneIdentifier: "ai.idle", channels: mode) == nil)
        #expect(try AILightingPresetLibrary.animation(forSceneIdentifier: "ai.cancelled.codex", channels: mode) == nil)
    }
}

@Test func allActivePresetsProduceValidRoundTrippableAnimations() throws {
    let states: [AITaskState] = [.working, .awaitingUser, .completed, .failed]
    let sources: [AIEventSource?] = [nil, .codex, .antigravity, .custom]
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
    let customCandidate = try AILightingPresetLibrary.animation(for: .working, source: .custom)
    let customWorking = try #require(customCandidate)
    #expect(codexWorking.keyframes[0].frame != agyWorking.keyframes[0].frame)
    #expect(customWorking.keyframes[0].frame != codexWorking.keyframes[0].frame)
    #expect(customWorking.keyframes[0].frame != agyWorking.keyframes[0].frame)
    #expect(customWorking.name == "ai.working.custom")
    #expect(try AILightingPresetLibrary.animation(forSceneIdentifier: "ai.working.custom") == customWorking)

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

@Test func loopingPresetsCloseSeamlesslyAtCycleBoundary() throws {
    let loopingStates: [AITaskState] = [.working, .awaitingUser, .failed]
    let sources: [AIEventSource?] = [nil, .codex, .antigravity, .custom]

    for state in loopingStates {
        for source in sources {
            for mode in AILightingChannelMode.allCases {
                let candidate = try AILightingPresetLibrary.animation(for: state, source: source, channels: mode)
                let animation = try #require(candidate)
                #expect(animation.loops == true)
                #expect(animation.keyframes.first?.time == 0)
                #expect(animation.keyframes.last?.time == animation.duration)
                #expect(animation.keyframes.first?.frame == animation.keyframes.last?.frame)
            }
        }
    }

    let workingCandidate = try AILightingPresetLibrary.animation(for: .working, source: .codex, channels: .pixelsOnly)
    let working = try #require(workingCandidate)
    #expect(working.keyframes.count == 21)
    let f00 = try working.frame(at: 0.0)
    let f20 = try working.frame(at: 2.0)
    #expect(f00 == f20)

    let f15 = try working.frame(at: 1.5)
    let f16 = try working.frame(at: 1.6)
    let f17 = try working.frame(at: 1.7)
    let f18 = try working.frame(at: 1.8)
    let f19 = try working.frame(at: 1.9)
    #expect(f15 != f16)
    #expect(f16 != f17)
    #expect(f17 != f18)
    #expect(f18 != f19)
    #expect(f19 != f00)
}
