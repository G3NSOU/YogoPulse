import Foundation
import os
import Testing
import YogoCore
import YogoHID

private final class MockInputMonitor: DeviceInputMonitoring, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: [UUID: AsyncStream<YogoInputEvent>.Continuation]())
    private(set) var started = false

    func start(transports: [YogoTransport]) throws {
        started = true
    }

    func stop() {
        started = false
        let all = state.withLock { s -> [AsyncStream<YogoInputEvent>.Continuation] in
            let list = Array(s.values)
            s.removeAll()
            return list
        }
        for c in all { c.finish() }
    }

    func events() -> AsyncStream<YogoInputEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            state.withLock { $0[id] = continuation }
            continuation.onTermination = { [weak self] _ in
                self?.state.withLock { _ = $0.removeValue(forKey: id) }
            }
        }
    }
}

private actor RecordingActionExecutor: ActionExecuting {
    var executed: [KeyboardAction] = []

    func execute(_ action: KeyboardAction) async throws {
        executed.append(action)
    }

    func snapshot() -> [KeyboardAction] { executed }
}

private struct MockAudioReader: SystemLevelReading {
    let level: SystemAudioLevel?
    func readAudioLevel() -> SystemAudioLevel? { level }
}

private actor RecordingFeedbackSink: FeedbackLayerSink {
    var layers: [EngineLayerSpec] = []

    func upsertFeedbackLayer(_ spec: EngineLayerSpec, forceRefresh: Bool) async {
        layers.append(spec)
    }

    func lastLayer() -> EngineLayerSpec? { layers.last }
}

@Suite("M2 Transport FPS & InputActionPipeline Tests")
struct TransportFPSAndInputPipelineTests {
    @Test func wiredAllowsHigherFPSAndWirelessProtectsBacklightBandwidth() async throws {
        let clock = MockTimeClock()
        let sleepClock = MockSleepClock()
        let monitor = MockDeviceTransportMonitor(initialTransports: [.wired, .wireless])
        let store = InMemoryRecoveryStore()
        let lock = MockDeviceLock()
        let lifecycle = MockSystemLifecycleObserver()
        let registry = MockHIDSessionRegistry()
        let engine = LightingEngine(
            initialTransport: .wired,
            initialPolicy: .dotMatrixWithUrgentBacklight,
            transportMonitor: monitor,
            recoveryStore: store,
            deviceLock: lock,
            lifecycleObserver: lifecycle,
            diagnosticsLog: YogoDiagnosticsLog(maxEntries: 50),
            sessionFactory: registry.makeFactory(),
            nowProvider: { clock.now },
            uptimeProvider: { clock.uptime },
            sleepClock: { try await sleepClock.sleep(for: $0) }
        )

        let stream = await engine.statusStream()
        var iterator = stream.makeAsyncIterator()
        _ = await iterator.next()
        await engine.start()
        _ = await iterator.next()
        _ = await iterator.next()

        let anim = try MockLightingFixtures.stepAnimation(
            colors: [RGBColor(red: 10, green: 20, blue: 30), RGBColor(red: 40, green: 50, blue: 60)],
            duration: 2.0,
            loops: true,
            pixels: true,
            keys: true
        )

        // Wired allows 12 FPS and clamps 30 FPS to 15 FPS.
        await engine.upsertLayer(EngineLayerSpec(
            id: "fps",
            priority: .aiWorking,
            content: .animation(anim, framesPerSecond: 12.0),
            startedAt: clock.now
        ))
        let wired12 = try await sleepClock.waitUntilScheduled()
        #expect(abs(wired12 - (1.0 / 12.0)) < 0.001)

        // Wired allows 30 FPS and clamps 60 FPS to 30 FPS.
        await engine.upsertLayer(EngineLayerSpec(
            id: "fps",
            priority: .aiWorking,
            content: .animation(anim, framesPerSecond: 30.0),
            startedAt: clock.now
        ))
        let wired30 = try await sleepClock.waitUntilScheduled()
        #expect(abs(wired30 - (1.0 / 30.0)) < 0.001)

        await engine.upsertLayer(EngineLayerSpec(
            id: "fps",
            priority: .aiWorking,
            content: .animation(anim, framesPerSecond: 60.0),
            startedAt: clock.now
        ))
        let wired60 = try await sleepClock.waitUntilScheduled()
        #expect(abs(wired60 - (1.0 / 30.0)) < 0.001)

        // Wireless pixels-only clamps 12 FPS to 6 FPS.
        await engine.setSelectedTransport(.wireless)
        let wirelessPixelsOnly = try await sleepClock.waitUntilScheduled()
        #expect(abs(wirelessPixelsOnly - (1.0 / 6.0)) < 0.001)

        // Wireless with backlight active clamps to 3 FPS.
        await engine.setPolicy(.bothChannels)
        let wirelessWithBacklight = try await sleepClock.waitUntilScheduled()
        #expect(abs(wirelessWithBacklight - (1.0 / 3.0)) < 0.001)

        await engine.stop()
    }

    @Test func inputPipelineLearnsTriggersRoutesGesturesScenesAndKnobFeedback() async throws {
        let clock = MockTimeClock()
        let sleepClock = MockSleepClock()
        let inputMonitor = MockInputMonitor()
        let executor = RecordingActionExecutor()
        let sink = RecordingFeedbackSink()

        let trigger = ControlTrigger(control: .sideUpper, trigger: try ActionTrigger(usage: 0x68)) // F13
        let singleRule = GestureActionRule(control: .sideUpper, gesture: .singlePress, action: .openApplication(bundleIdentifier: "com.openai.codex"))
        let doubleRule = GestureActionRule(control: .sideUpper, gesture: .doublePress, action: .shortcut(keyCode: 21, modifiers: [.command, .shift]))
        let longRule = GestureActionRule(control: .sideUpper, gesture: .longPress, action: .switchScene(identifier: "coding"))
        let codingOverride = GestureActionRule(control: .sideUpper, gesture: .singlePress, action: .openApplication(bundleIdentifier: "com.google.antigravity"))

        let config = try YogoConfiguration(
            triggers: [trigger],
            scenes: [
                SceneProfile(id: "default", name: "默认", actionRules: [singleRule, doubleRule, longRule]),
                SceneProfile(id: "coding", name: "编码", appBundleIdentifiers: ["com.google.antigravity-ide"], actionRules: [codingOverride])
            ]
        )

        let learnedBox = OSAllocatedUnfairLock<(KeyboardControl, ActionTrigger)?>(initialState: nil)
        let pipeline = InputActionPipeline(
            configuration: config,
            inputMonitor: inputMonitor,
            executor: executor,
            levelReader: MockAudioReader(level: SystemAudioLevel(level: 0.65, isMuted: false)),
            feedbackSink: sink,
            nowProvider: { clock.now },
            uptimeProvider: { clock.uptime },
            sleepClock: { try await sleepClock.sleep(for: $0) },
            callbacks: InputPipelineCallbacks(onLearnedTrigger: { control, learned in
                learnedBox.withLock { $0 = (control, learned) }
            })
        )

        // 1. Trigger learning mode captures F14 (0x69) for sideLower.
        await pipeline.beginLearning(for: .sideLower)
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x69, pressed: true, transport: .wired, timestamp: 1.0))
        let captured = learnedBox.withLock { $0 }
        #expect(captured?.0 == .sideLower)
        #expect(captured?.1.label == "F14")

        // 2. Double press routes to shortcut.
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x68, pressed: true, transport: .wired, timestamp: 2.0))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x68, pressed: false, transport: .wired, timestamp: 2.06))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x68, pressed: true, transport: .wired, timestamp: 2.15))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x68, pressed: false, transport: .wired, timestamp: 2.22))
        #expect(await executor.snapshot() == [doubleRule.action])

        // 3. Long press routes to switchScene after threshold fires.
        clock.advance(by: 3.0 - clock.uptime)
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x68, pressed: true, transport: .wired, timestamp: 3.0))
        let longDelay = try await sleepClock.waitUntilScheduled()
        #expect(abs(longDelay - 0.45) < 0.001)
        clock.advance(by: 0.45)
        try sleepClock.fireNext()
        try await Task.sleep(for: .milliseconds(30))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x68, pressed: false, transport: .wired, timestamp: 3.6))
        #expect(await executor.snapshot() == [doubleRule.action, longRule.action])

        // 4. Foreground app change overrides singlePress rule cleanly via coding scene.
        await pipeline.updateForegroundBundleID("com.google.antigravity-ide")
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x68, pressed: true, transport: .wired, timestamp: 4.0))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x68, pressed: false, transport: .wired, timestamp: 4.06))
        let singleDelay = try await sleepClock.waitUntilScheduled()
        #expect(abs(singleDelay - 0.30) < 0.001)
        clock.advance(by: 4.36 - clock.uptime)
        try sleepClock.fireNext()
        try await Task.sleep(for: .milliseconds(30))
        #expect(await executor.snapshot() == [doubleRule.action, longRule.action, codingOverride.action])

        // 5. Rotary knob consumer control emits pixels-only transientFeedback layer expiring in 1.2s.
        await pipeline.process(YogoInputEvent(usagePage: 0x0C, usage: 0xE9, pressed: true, transport: .wired, timestamp: 5.0))
        let feedbackLayer = try #require(await sink.lastLayer())
        #expect(feedbackLayer.id == InputActionPipeline.knobLayerID)
        #expect(feedbackLayer.priority == .transientFeedback)
        #expect(abs((feedbackLayer.expiresAt?.timeIntervalSince(clock.now) ?? 0) - InputActionPipeline.knobFeedbackDuration) < 0.001)
        if case .staticFrame(let frame) = feedbackLayer.content {
            #expect(frame.pixels?.count == 36)
            #expect(frame.keys == nil)
        } else {
            Issue.record("Expected staticFrame for knob feedback")
        }
    }

    @Test func inputPipelineLearnsAndRoutesNumpadTriggers() async throws {
        let clock = MockTimeClock()
        let sleepClock = MockSleepClock()
        let inputMonitor = MockInputMonitor()
        let executor = RecordingActionExecutor()
        let learnedBox = OSAllocatedUnfairLock<(KeyboardControl, ActionTrigger)?>(initialState: nil)

        let singleRule = GestureActionRule(
            control: .sideUpper,
            gesture: .singlePress,
            action: .openApplication(bundleIdentifier: "com.openai.codex")
        )
        let doubleRule = GestureActionRule(
            control: .sideUpper,
            gesture: .doublePress,
            action: .switchScene(identifier: "coding")
        )
        let initialConfig = try YogoConfiguration(
            triggers: [],
            scenes: [
                SceneProfile(id: "default", name: "默认", actionRules: [singleRule, doubleRule]),
                SceneProfile(id: "coding", name: "编码")
            ]
        )

        let pipeline = InputActionPipeline(
            configuration: initialConfig,
            inputMonitor: inputMonitor,
            executor: executor,
            nowProvider: { clock.now },
            uptimeProvider: { clock.uptime },
            sleepClock: { try await sleepClock.sleep(for: $0) },
            callbacks: InputPipelineCallbacks(onLearnedTrigger: { control, learned in
                learnedBox.withLock { $0 = (control, learned) }
            })
        )

        // Learn Num 1 (0x59) for sideUpper.
        await pipeline.beginLearning(for: .sideUpper)
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x59, pressed: true, transport: .wired, timestamp: 1.0))
        let captured = try #require(learnedBox.withLock { $0 })
        #expect(captured.0 == .sideUpper)
        #expect(captured.1.label == "Num 1")
        #expect(captured.1.macOSVirtualKeyCodeToSuppress == 0x53)

        let boundConfig = try YogoConfiguration(
            triggers: [ControlTrigger(control: .sideUpper, trigger: captured.1)],
            scenes: initialConfig.scenes
        )
        await pipeline.updateConfiguration(boundConfig)

        // Single press fires after double-press disambiguation window.
        clock.advance(by: 2.0 - clock.uptime)
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x59, pressed: true, transport: .wired, timestamp: 2.0))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x59, pressed: false, transport: .wired, timestamp: 2.06))
        let singleDelay = try await sleepClock.waitUntilScheduled()
        #expect(abs(singleDelay - 0.30) < 0.001)
        clock.advance(by: 2.36 - clock.uptime)
        try sleepClock.fireNext()
        try await Task.sleep(for: .milliseconds(30))
        #expect(await executor.snapshot() == [singleRule.action])

        // Double press fires switchScene immediately on second release.
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x59, pressed: true, transport: .wired, timestamp: 3.0))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x59, pressed: false, transport: .wired, timestamp: 3.06))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x59, pressed: true, transport: .wired, timestamp: 3.14))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x59, pressed: false, transport: .wired, timestamp: 3.20))
        #expect(await executor.snapshot() == [singleRule.action, doubleRule.action])
    }

    @Test func remappedRotaryTriggersEmitDirectionalFeedbackAndRecognizedCallbacks() async throws {
        let clock = MockTimeClock()
        let inputMonitor = MockInputMonitor()
        let executor = RecordingActionExecutor()
        let sink = RecordingFeedbackSink()

        let pressRule = GestureActionRule(
            control: .rotaryPress,
            gesture: .singlePress,
            action: .switchScene(identifier: "coding")
        )
        let config = try YogoConfiguration(
            triggers: [
                ControlTrigger(control: .rotaryCounterclockwise, trigger: try ActionTrigger(usage: 0x5C)), // Num 4
                ControlTrigger(control: .rotaryPress, trigger: try ActionTrigger(usage: 0x5D)),            // Num 5
                ControlTrigger(control: .rotaryClockwise, trigger: try ActionTrigger(usage: 0x5E))         // Num 6
            ],
            scenes: [
                SceneProfile(id: "default", name: "默认", actionRules: [pressRule]),
                SceneProfile(id: "coding", name: "编码")
            ]
        )

        let recognizedBox = OSAllocatedUnfairLock<[RecognizedGesture]>(initialState: [])
        let feedbackBox = OSAllocatedUnfairLock<[KnobFeedbackKind]>(initialState: [])
        let pipeline = InputActionPipeline(
            configuration: config,
            inputMonitor: inputMonitor,
            executor: executor,
            feedbackSink: sink,
            nowProvider: { clock.now },
            uptimeProvider: { clock.uptime },
            callbacks: InputPipelineCallbacks(
                onRecognizedGesture: { gesture in
                    recognizedBox.withLock { $0.append(gesture) }
                },
                onKnobFeedback: { kind in
                    feedbackBox.withLock { $0.append(kind) }
                }
            )
        )

        // Rapid CW / CCW turns with no action rules still fire recognized callbacks and directional feedback.
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5E, pressed: true, transport: .wired, timestamp: 1.000))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5E, pressed: false, transport: .wired, timestamp: 1.005))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5C, pressed: true, transport: .wired, timestamp: 1.015))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5C, pressed: false, transport: .wired, timestamp: 1.020))

        // Press executes bound action rule and reports recognized gesture.
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: true, transport: .wired, timestamp: 1.100))
        await pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: false, transport: .wired, timestamp: 1.150))

        let recognized = recognizedBox.withLock { $0 }
        #expect(recognized.map(\.control) == [.rotaryClockwise, .rotaryCounterclockwise, .rotaryPress])
        #expect(recognized.allSatisfy { $0.gesture == .singlePress })
        #expect(feedbackBox.withLock { $0 } == [.step(clockwise: true), .step(clockwise: false)])
        #expect(await executor.snapshot() == [pressRule.action])

        let layer = try #require(await sink.lastLayer())
        #expect(layer.id == InputActionPipeline.knobLayerID)
        #expect(layer.priority == .transientFeedback)
        if case .staticFrame(let frame) = layer.content {
            #expect(frame.pixels?.count == 36)
            #expect(frame.keys == nil)
        } else {
            Issue.record("Expected staticFrame for remapped rotary feedback")
        }
    }
}
