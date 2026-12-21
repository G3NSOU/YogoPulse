import Foundation
import os
import Testing
import YogoCore
import YogoHID

private final class MockKnobInputMonitor: DeviceInputMonitoring, @unchecked Sendable {
    func start(transports: [YogoTransport]) throws {}
    func stop() {}
    func events() -> AsyncStream<YogoInputEvent> {
        AsyncStream { $0.finish() }
    }
}

private actor RecordingSceneActionExecutor: ActionExecuting {
    private(set) var executed: [KeyboardAction] = []
    func execute(_ action: KeyboardAction) async throws {
        executed.append(action)
    }
    func snapshot() -> [KeyboardAction] { executed }
}

private actor RecordingKnobFeedbackSink: FeedbackLayerSink {
    private(set) var layers: [EngineLayerSpec] = []
    func upsertFeedbackLayer(_ spec: EngineLayerSpec, forceRefresh: Bool) async {
        layers.append(spec)
    }
    func snapshot() -> [EngineLayerSpec] { layers }
}

private actor MockWindowActivator: AIWindowActivating {
    private(set) var activatedSources: [AIEventSource] = []

    func activateAIApplication(for source: AIEventSource) async throws {
        activatedSources.append(source)
    }

    func snapshot() -> [AIEventSource] { activatedSources }
}

private actor MockConfirmationSender: AIConfirmationSending {
    struct SentShortcut: Equatable, Sendable {
        let source: AIEventSource
        let keyCode: UInt16
        let modifiers: Set<ActionModifier>
    }

    private var frontmost: String?
    private(set) var sent: [SentShortcut] = []

    init(frontmost: String? = nil) {
        self.frontmost = frontmost
    }

    func setFrontmost(_ bundleID: String?) {
        frontmost = bundleID
    }

    func frontmostBundleIdentifier() async -> String? {
        frontmost
    }

    func sendConfirmationShortcut(
        for source: AIEventSource,
        keyCode: UInt16,
        modifiers: Set<ActionModifier>
    ) async throws {
        sent.append(SentShortcut(source: source, keyCode: keyCode, modifiers: modifiers))
    }

    func snapshot() -> [SentShortcut] { sent }
}

private actor OutcomeRecorder {
    private(set) var outcomes: [KnobAIRoutingOutcome] = []
    func append(_ outcome: KnobAIRoutingOutcome) {
        outcomes.append(outcome)
    }
    func snapshot() -> [KnobAIRoutingOutcome] { outcomes }
}

@Suite("M3 Knob AI Routing & Multi-Gesture Tests")
struct KnobAIRoutingTests {
    private struct Harness {
        let tempDir: URL
        let clock: MockTimeClock
        let pipelineSleepClock: MockSleepClock
        let engineSleepClock: MockSleepClock
        let monitorSleepClock: MockSleepClock
        let engine: LightingEngine
        let aiMonitor: AIMonitorService
        let sceneExecutor: RecordingSceneActionExecutor
        let feedbackSink: RecordingKnobFeedbackSink
        let windowActivator: MockWindowActivator
        let confirmationSender: MockConfirmationSender
        let outcomes: OutcomeRecorder
        let allowLongPressLock: OSAllocatedUnfairLock<Bool>
        let pipeline: InputActionPipeline

        init(
            allowLongPressConfirmation: Bool = false,
            frontmostBundleID: String? = nil,
            rotaryPressSceneRules: [GestureActionRule] = []
        ) throws {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("KnobAIRoutingTests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

            let clock = MockTimeClock(now: Date(timeIntervalSince1970: 1_797_780_000), uptime: 10.0)
            let pipelineSleepClock = MockSleepClock()
            let engineSleepClock = MockSleepClock()
            let monitorSleepClock = MockSleepClock()
            let registry = MockHIDSessionRegistry()
            let diagnostics = YogoDiagnosticsLog(maxEntries: 100)

            let engine = LightingEngine(
                initialTransport: .wired,
                initialPolicy: .dotMatrixWithUrgentBacklight,
                transportMonitor: MockDeviceTransportMonitor(initialTransports: [.wired]),
                recoveryStore: InMemoryRecoveryStore(),
                deviceLock: MockDeviceLock(),
                lifecycleObserver: MockSystemLifecycleObserver(),
                diagnosticsLog: diagnostics,
                sessionFactory: registry.makeFactory(),
                nowProvider: { clock.now },
                uptimeProvider: { clock.uptime },
                sleepClock: { try await engineSleepClock.sleep(for: $0) },
                streamRefreshInterval: nil
            )

            let aiMonitor = AIMonitorService(
                lightingEngine: engine,
                codexWatcher: CodexSessionWatcher(root: tempDir.appendingPathComponent("codex", isDirectory: true)),
                streamWatcher: AIEventStreamWatcher(fileURL: tempDir.appendingPathComponent("ai-events.ndjson")),
                nowProvider: { clock.now },
                sleepClock: { try await monitorSleepClock.sleep(for: $0) },
                diagnosticsLog: diagnostics
            )

            let config = try YogoConfiguration(
                triggers: [
                    ControlTrigger(control: .rotaryCounterclockwise, trigger: try ActionTrigger(usage: 0x5C)), // Num 4
                    ControlTrigger(control: .rotaryPress, trigger: try ActionTrigger(usage: 0x5D)),            // Num 5
                    ControlTrigger(control: .rotaryClockwise, trigger: try ActionTrigger(usage: 0x5E))         // Num 6
                ],
                scenes: [
                    SceneProfile(id: "default", name: "默认", actionRules: rotaryPressSceneRules),
                    SceneProfile(id: "coding", name: "编码")
                ]
            )

            let sceneExecutor = RecordingSceneActionExecutor()
            let feedbackSink = RecordingKnobFeedbackSink()
            let windowActivator = MockWindowActivator()
            let confirmationSender = MockConfirmationSender(frontmost: frontmostBundleID)
            let outcomes = OutcomeRecorder()
            let allowLongPressLock = OSAllocatedUnfairLock(initialState: allowLongPressConfirmation)

            let router = KnobAIRouter(
                aiMonitor: aiMonitor,
                windowActivator: windowActivator,
                confirmationSender: confirmationSender,
                allowLongPressConfirmationProvider: { allowLongPressLock.withLock { $0 } },
                confirmationShortcutProvider: { KnobConfirmationShortcut(keyCode: 36, modifiers: []) },
                onOutcome: { outcome in
                    await outcomes.append(outcome)
                }
            )

            let pipeline = InputActionPipeline(
                configuration: config,
                inputMonitor: MockKnobInputMonitor(),
                executor: sceneExecutor,
                feedbackSink: feedbackSink,
                diagnosticsLog: diagnostics,
                nowProvider: { clock.now },
                uptimeProvider: { clock.uptime },
                sleepClock: { try await pipelineSleepClock.sleep(for: $0) },
                gestureInterceptor: { recognized in
                    await router.handle(recognized)
                }
            )

            self.tempDir = tempDir
            self.clock = clock
            self.pipelineSleepClock = pipelineSleepClock
            self.engineSleepClock = engineSleepClock
            self.monitorSleepClock = monitorSleepClock
            self.engine = engine
            self.aiMonitor = aiMonitor
            self.sceneExecutor = sceneExecutor
            self.feedbackSink = feedbackSink
            self.windowActivator = windowActivator
            self.confirmationSender = confirmationSender
            self.outcomes = outcomes
            self.allowLongPressLock = allowLongPressLock
            self.pipeline = pipeline
        }

        func start() async {
            let stream = await engine.statusStream()
            var iterator = stream.makeAsyncIterator()
            _ = await iterator.next()
            await engine.start()
            _ = await iterator.next()
            _ = await iterator.next()
            await aiMonitor.start()
        }

        func stop() async {
            await aiMonitor.stop()
            await engine.stop()
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    @Test func bundlePolicyMatchesExpectedAIApps() {
        #expect(AIAppBundlePolicy.allowedBundleIDs(for: .codex) == ["com.openai.codex"])
        #expect(AIAppBundlePolicy.allowedBundleIDs(for: .antigravity) == ["com.google.antigravity", "com.google.antigravity-ide"])
        #expect(AIAppBundlePolicy.allowedBundleIDs(for: .custom).isEmpty)
        #expect(AIAppBundlePolicy.isBundleID("com.google.antigravity-ide", allowedFor: .antigravity))
        #expect(AIAppBundlePolicy.isBundleID("com.openai.codex", allowedFor: .codex))
        #expect(!AIAppBundlePolicy.isBundleID("com.apple.finder", allowedFor: .codex))
        #expect(!AIAppBundlePolicy.isBundleID("com.openai.codex", allowedFor: .custom))
    }

    @Test func rotationCyclesFocusAndSuppressesGenericKnobFeedbackWhileActive() async throws {
        let h = try Harness()
        defer { h.cleanup() }
        await h.start()

        let t1 = AIEvent(id: "e1", task: AITaskID(source: .codex, identifier: "c1"), state: .awaitingUser, occurredAt: h.clock.now)
        let t2 = AIEvent(id: "e2", task: AITaskID(source: .antigravity, identifier: "a1"), state: .working, occurredAt: h.clock.now)
        _ = await h.aiMonitor.injectSyntheticEvent(t1)
        _ = await h.aiMonitor.injectSyntheticEvent(t2)
        await h.pipeline.setDynamicMultiGestureControls([.rotaryPress])

        #expect(await h.aiMonitor.focusedTask()?.task == t1.task)

        // CW -> t2
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5E, pressed: true, transport: .wired, timestamp: 10.0))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5E, pressed: false, transport: .wired, timestamp: 10.01))
        #expect(await h.aiMonitor.focusedTask()?.task == t2.task)

        // CCW -> t1
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5C, pressed: true, transport: .wired, timestamp: 10.02))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5C, pressed: false, transport: .wired, timestamp: 10.03))
        #expect(await h.aiMonitor.focusedTask()?.task == t1.task)

        // Generic KnobFeedbackRenderer.step overlay must NOT fire when AI routing consumes rotation.
        #expect(await h.feedbackSink.snapshot().isEmpty)
        #expect(await h.sceneExecutor.snapshot().isEmpty)

        await h.stop()
    }

    @Test func singlePressAcknowledgesAndActivatesTargetWindowWithoutConfirmationKey() async throws {
        let h = try Harness()
        defer { h.cleanup() }
        await h.start()

        let codex = AIEvent(id: "e1", task: AITaskID(source: .codex, identifier: "c1"), state: .awaitingUser, occurredAt: h.clock.now)
        let custom = AIEvent(id: "e2", task: AITaskID(source: .custom, identifier: "u1"), state: .completed, occurredAt: h.clock.now)
        let agy = AIEvent(id: "e3", task: AITaskID(source: .antigravity, identifier: "a1"), state: .working, occurredAt: h.clock.now)
        _ = await h.aiMonitor.injectSyntheticEvent(codex)
        _ = await h.aiMonitor.injectSyntheticEvent(custom)
        _ = await h.aiMonitor.injectSyntheticEvent(agy)
        await h.pipeline.setDynamicMultiGestureControls([.rotaryPress])

        // Single press on focused Codex task (Num 5 = 0x5D), wait for double-press window (0.30s).
        h.clock.advance(by: 11.0 - h.clock.uptime)
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: true, transport: .wired, timestamp: 11.0))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: false, transport: .wired, timestamp: 11.05))
        let delay = try await h.pipelineSleepClock.waitUntilScheduled()
        #expect(abs(delay - 0.30) < 0.001)
        h.clock.advance(by: 11.35 - h.clock.uptime)
        try h.pipelineSleepClock.fireNext()
        try await Task.sleep(for: .milliseconds(30))

        #expect(await h.windowActivator.snapshot() == [.codex])
        #expect(await h.confirmationSender.snapshot().isEmpty)
        #expect(!(await h.aiMonitor.snapshot().hasUnacknowledgedAlert))

        // Focus custom task and single-press -> acknowledges without switching windows.
        _ = await h.aiMonitor.focusTask(custom.task)
        await h.pipeline.triggerSimulatedGesture(control: .rotaryPress, gesture: .singlePress)
        #expect(await h.windowActivator.snapshot() == [.codex])
        #expect(await h.outcomes.snapshot().last == .singlePressActivated(task: custom, switchedWindow: false))

        // Focus AGY task and single-press -> switches to Antigravity.
        _ = await h.aiMonitor.focusTask(agy.task)
        await h.pipeline.triggerSimulatedGesture(control: .rotaryPress, gesture: .singlePress)
        #expect(await h.windowActivator.snapshot() == [.codex, .antigravity])
        #expect(await h.confirmationSender.snapshot().isEmpty)

        await h.stop()
    }

    @Test func doublePressWithoutSceneRuleSilencesBackgroundAlertWhenWorkingTaskIsFocused() async throws {
        // Config has NO .rotaryPress action rules at all.
        let h = try Harness(rotaryPressSceneRules: [])
        defer { h.cleanup() }
        await h.start()

        let working = AIEvent(id: "w1", task: AITaskID(source: .antigravity, identifier: "ag-working"), state: .working, occurredAt: h.clock.now)
        let alert = AIEvent(id: "a1", task: AITaskID(source: .codex, identifier: "cx-wait"), state: .awaitingUser, occurredAt: h.clock.now)
        _ = await h.aiMonitor.injectSyntheticEvent(working)
        _ = await h.aiMonitor.injectSyntheticEvent(alert)

        // Focus the .working task (not the .awaitingUser task).
        _ = await h.aiMonitor.focusTask(working.task)
        await h.pipeline.setDynamicMultiGestureControls([.rotaryPress])

        #expect(await h.aiMonitor.focusedTask()?.task == working.task)
        #expect(await h.aiMonitor.snapshot().hasUnacknowledgedAlert)
        #expect((await h.engine.status()).activeKeyLayerID == AIMonitorService.urgentAlertLayerID)

        // Rapid double-press on Num 5 (0x5D) disambiguates via dynamicMultiGestureControls!
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: true, transport: .wired, timestamp: 10.0))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: false, transport: .wired, timestamp: 10.05))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: true, transport: .wired, timestamp: 10.12))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: false, transport: .wired, timestamp: 10.18))

        // Must dismiss the background .awaitingUser alert without switching windows or sending confirmation keys.
        #expect(await h.outcomes.snapshot().last == .doublePressSilenced(task: alert))
        #expect(await h.windowActivator.snapshot().isEmpty)
        #expect(await h.confirmationSender.snapshot().isEmpty)
        #expect(!(await h.aiMonitor.snapshot().hasUnacknowledgedAlert))
        #expect((await h.engine.status()).activeKeyLayerID == nil)

        await h.stop()
    }

    @Test func longPressGuardsDefaultOffCustomWrongFrontmostAndMatchingFrontmost() async throws {
        let h = try Harness(
            allowLongPressConfirmation: false,
            frontmostBundleID: "com.apple.finder",
            rotaryPressSceneRules: []
        )
        defer { h.cleanup() }
        await h.start()

        let agyAlert = AIEvent(id: "ag-wait", task: AITaskID(source: .antigravity, identifier: "ag-1"), state: .awaitingUser, occurredAt: h.clock.now)
        let customAlert = AIEvent(id: "cu-wait", task: AITaskID(source: .custom, identifier: "cu-1"), state: .awaitingUser, occurredAt: h.clock.now)
        let codexAlert = AIEvent(id: "cx-wait", task: AITaskID(source: .codex, identifier: "cx-1"), state: .awaitingUser, occurredAt: h.clock.now)
        _ = await h.aiMonitor.injectSyntheticEvent(agyAlert)
        _ = await h.aiMonitor.injectSyntheticEvent(customAlert)
        _ = await h.aiMonitor.injectSyntheticEvent(codexAlert)
        await h.pipeline.setDynamicMultiGestureControls([.rotaryPress])

        // 1. Default OFF: long press via real hold deadline is blocked and does not acknowledge or send keys.
        _ = await h.aiMonitor.focusTask(agyAlert.task)
        h.clock.advance(by: 12.0 - h.clock.uptime)
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: true, transport: .wired, timestamp: 12.0))
        let longDelay = try await h.pipelineSleepClock.waitUntilScheduled()
        #expect(abs(longDelay - 0.45) < 0.001)
        h.clock.advance(by: 0.45)
        try h.pipelineSleepClock.fireNext()
        try await Task.sleep(for: .milliseconds(30))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: false, transport: .wired, timestamp: 12.55))

        #expect(await h.outcomes.snapshot().last == .longPressBlockedDisabled)
        #expect(await h.confirmationSender.snapshot().isEmpty)
        #expect(await h.aiMonitor.snapshot().acknowledgedEventIDs[agyAlert.task] == nil)

        // Enable long press confirmation.
        h.allowLongPressLock.withLock { $0 = true }

        // 2. .custom task is explicitly blocked even when toggle is enabled.
        _ = await h.aiMonitor.focusTask(customAlert.task)
        await h.pipeline.triggerSimulatedGesture(control: .rotaryPress, gesture: .longPress)
        #expect(await h.outcomes.snapshot().last == .longPressBlockedCustomTask(task: customAlert))
        #expect(await h.confirmationSender.snapshot().isEmpty)

        // 3. Wrong frontmost app ("com.apple.finder") blocks AGY confirmation.
        _ = await h.aiMonitor.focusTask(agyAlert.task)
        await h.pipeline.triggerSimulatedGesture(control: .rotaryPress, gesture: .longPress)
        #expect(await h.outcomes.snapshot().last == .longPressBlockedNotFrontmost(task: agyAlert, frontmostBundleID: "com.apple.finder"))
        #expect(await h.confirmationSender.snapshot().isEmpty)

        // 4. Matching frontmost ("com.google.antigravity-ide") sends Return (36) and acknowledges AGY.
        await h.confirmationSender.setFrontmost("com.google.antigravity-ide")
        await h.pipeline.triggerSimulatedGesture(control: .rotaryPress, gesture: .longPress)
        #expect(await h.outcomes.snapshot().last == .longPressConfirmed(task: agyAlert))
        #expect(await h.aiMonitor.snapshot().acknowledgedEventIDs[agyAlert.task] == agyAlert.id)

        // 5. Matching frontmost ("com.openai.codex") sends Return (36) and acknowledges Codex.
        _ = await h.aiMonitor.focusTask(codexAlert.task)
        await h.confirmationSender.setFrontmost("com.openai.codex")
        await h.pipeline.triggerSimulatedGesture(control: .rotaryPress, gesture: .longPress)
        #expect(await h.outcomes.snapshot().last == .longPressConfirmed(task: codexAlert))
        #expect(await h.aiMonitor.snapshot().acknowledgedEventIDs[codexAlert.task] == codexAlert.id)

        let sent = await h.confirmationSender.snapshot()
        #expect(sent == [
            MockConfirmationSender.SentShortcut(source: .antigravity, keyCode: 36, modifiers: []),
            MockConfirmationSender.SentShortcut(source: .codex, keyCode: 36, modifiers: [])
        ])

        await h.stop()
    }

    @Test func idleAndDisabledMonitoringFallBackToSceneRulesAndKnobArrows() async throws {
        let sceneRule = GestureActionRule(
            control: .rotaryPress,
            gesture: .singlePress,
            action: .switchScene(identifier: "coding")
        )
        let h = try Harness(rotaryPressSceneRules: [sceneRule])
        defer { h.cleanup() }
        await h.start()

        // Idle: no AI tasks -> dynamicMultiGestureControls empty, rotation emits KnobFeedbackRenderer.step, press runs sceneRule.
        await h.pipeline.setDynamicMultiGestureControls([])
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5E, pressed: true, transport: .wired, timestamp: 10.0))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5E, pressed: false, transport: .wired, timestamp: 10.01))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: true, transport: .wired, timestamp: 10.05))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: false, transport: .wired, timestamp: 10.06))

        #expect((await h.feedbackSink.snapshot()).count == 1)
        #expect(await h.sceneExecutor.snapshot() == [sceneRule.action])

        // Even if an AI task exists, disabling enableAIMonitoring falls back to scene rules.
        let task = AIEvent(id: "t1", task: AITaskID(source: .codex, identifier: "c1"), state: .working, occurredAt: h.clock.now)
        _ = await h.aiMonitor.injectSyntheticEvent(task)
        let disabledSnapshot = await h.aiMonitor.updatePreferences(enableAIMonitoring: false)
        await h.pipeline.setDynamicMultiGestureControls(disabledSnapshot.hasInteractableTasks ? [.rotaryPress] : [])

        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5C, pressed: true, transport: .wired, timestamp: 10.20))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5C, pressed: false, transport: .wired, timestamp: 10.21))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: true, transport: .wired, timestamp: 10.25))
        await h.pipeline.process(YogoInputEvent(usagePage: 0x07, usage: 0x5D, pressed: false, transport: .wired, timestamp: 10.26))

        #expect((await h.feedbackSink.snapshot()).count == 2)
        #expect(await h.sceneExecutor.snapshot() == [sceneRule.action, sceneRule.action])

        await h.stop()
    }
}
