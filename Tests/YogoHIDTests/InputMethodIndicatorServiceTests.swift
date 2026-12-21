import Foundation
import os
import Testing
import YogoCore
import YogoHID

@Suite("InputMethodIndicatorService Offline Integration Tests")
struct InputMethodIndicatorServiceTests {
    private final class MockInputMethodMonitor: InputMethodMonitoring, @unchecked Sendable {
        private struct State {
            var current: InputMethodSourceDescriptor?
            var continuations: [UUID: AsyncStream<InputMethodSourceDescriptor>.Continuation] = [:]
        }

        private let state: OSAllocatedUnfairLock<State>

        init(initial: InputMethodSourceDescriptor? = nil) {
            self.state = OSAllocatedUnfairLock(initialState: State(current: initial))
        }

        func currentDescriptor() async -> InputMethodSourceDescriptor? {
            state.withLock { $0.current }
        }

        func start() async {}

        func stop() async {
            let continuations = state.withLock { s -> [AsyncStream<InputMethodSourceDescriptor>.Continuation] in
                let list = Array(s.continuations.values)
                s.continuations.removeAll()
                return list
            }
            for cont in continuations {
                cont.finish()
            }
        }

        func events() async -> AsyncStream<InputMethodSourceDescriptor> {
            let id = UUID()
            return AsyncStream { continuation in
                state.withLock { s in
                    s.continuations[id] = continuation
                }
                continuation.onTermination = { [weak self] _ in
                    self?.state.withLock { s in
                        _ = s.continuations.removeValue(forKey: id)
                    }
                }
            }
        }

        func emit(_ descriptor: InputMethodSourceDescriptor) {
            let continuations = state.withLock { s -> [AsyncStream<InputMethodSourceDescriptor>.Continuation] in
                s.current = descriptor
                return Array(s.continuations.values)
            }
            for cont in continuations {
                cont.yield(descriptor)
            }
        }
    }

    private struct Harness {
        let clock: MockTimeClock
        let engineSleep: MockSleepClock
        let registry: MockHIDSessionRegistry
        let monitor: MockInputMethodMonitor
        let engine: LightingEngine
        let service: InputMethodIndicatorService

        init(
            initialDescriptor: InputMethodSourceDescriptor?,
            enabled: Bool = true,
            mode: InputMethodIndicatorMode = .transientOnSwitch,
            transientDuration: TimeInterval = 1.5
        ) {
            let clock = MockTimeClock(now: Date(timeIntervalSince1970: 1_798_000_000), uptime: 100.0)
            let engineSleep = MockSleepClock()
            let registry = MockHIDSessionRegistry()
            let transportMonitor = MockDeviceTransportMonitor(initialTransports: [.wired])
            let diagnostics = YogoDiagnosticsLog(maxEntries: 100)
            let engine = LightingEngine(
                initialTransport: .wired,
                initialPolicy: .dotMatrixWithUrgentBacklight,
                transportMonitor: transportMonitor,
                recoveryStore: InMemoryRecoveryStore(),
                deviceLock: MockDeviceLock(),
                lifecycleObserver: MockSystemLifecycleObserver(),
                diagnosticsLog: diagnostics,
                sessionFactory: registry.makeFactory(),
                nowProvider: { clock.now },
                uptimeProvider: { clock.uptime },
                sleepClock: { try await engineSleep.sleep(for: $0) },
                streamRefreshInterval: nil
            )
            let monitor = MockInputMethodMonitor(initial: initialDescriptor)
            let service = InputMethodIndicatorService(
                lightingEngine: engine,
                monitor: monitor,
                initialEnabled: enabled,
                initialMode: mode,
                transientDuration: transientDuration,
                nowProvider: { clock.now },
                diagnosticsLog: diagnostics
            )

            self.clock = clock
            self.engineSleep = engineSleep
            self.registry = registry
            self.monitor = monitor
            self.engine = engine
            self.service = service
        }

        func start() async throws {
            await engine.start()
            _ = try await MockLightingFixtures.waitForStatus(of: engine) { $0.availableTransports == [.wired] }
            await service.start()
        }
    }

    private let englishUS = InputMethodSourceDescriptor(
        sourceID: "com.apple.keylayout.ABC",
        localizedName: "ABC",
        languages: ["en"],
        isASCIICapable: true
    )
    private let englishUS2 = InputMethodSourceDescriptor(
        sourceID: "com.apple.keylayout.US",
        localizedName: "U.S.",
        languages: ["en"],
        isASCIICapable: true
    )
    private let chineseSCIM = InputMethodSourceDescriptor(
        sourceID: "com.apple.inputmethod.SCIM.ITABC",
        localizedName: "拼音 - 简体",
        languages: ["zh-Hans"],
        isASCIICapable: false
    )

    @Test("Transient mode avoids startup writes, flashes on switch, deduplicates same state, and expires cleanly")
    func transientModeLifecycle() async throws {
        let h = Harness(initialDescriptor: englishUS, enabled: true, mode: .transientOnSwitch, transientDuration: 1.5)
        try await h.start()

        // Zero startup disturbance on HID hardware.
        #expect(h.registry.wired.openCount == 0)
        #expect(await h.engine.status().phase == .idle)
        #expect(await h.service.snapshot().state == .english)

        // Switching to Chinese pushes pixel-only widget layer (keys == nil).
        h.monitor.emit(chineseSCIM)
        let active = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.activePixelLayerID == InputMethodIndicatorService.layerID
        }
        #expect(active.activeKeyLayerID == nil)
        #expect(h.registry.wired.count(command: 0x3C) >= 1)
        #expect(h.registry.wired.count(command: 0x2E) == 0)

        let writesAfterSwitch = h.registry.wired.count(command: 0x3C)

        // Advance past 1.5s expiry and wake scheduler to restore hardware.
        try await h.engineSleep.waitUntilScheduled()
        h.clock.advance(by: 1.55)
        try h.engineSleep.fireNext()
        let restored = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .idle && $0.activePixelLayerID == nil
        }
        #expect(restored.isSessionOpen == false)
        #expect(h.registry.wired.count(command: 0x3D) >= 1)

        // Emitting another English descriptor after switching to English triggers once, then duplicate EN is ignored.
        h.monitor.emit(englishUS)
        _ = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.activePixelLayerID == InputMethodIndicatorService.layerID
        }
        let writesAfterEN = h.registry.wired.count(command: 0x3C)
        #expect(writesAfterEN > writesAfterSwitch)

        // Expire and confirm duplicate English source does NOT flash.
        try await h.engineSleep.waitUntilScheduled()
        h.clock.advance(by: 1.6)
        try h.engineSleep.fireNext()
        _ = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .idle && $0.activePixelLayerID == nil
        }

        h.monitor.emit(englishUS2)
        // Give the async monitor task a brief turn to deliver the event.
        try await Task.sleep(for: .milliseconds(40))
        #expect(await h.service.snapshot().descriptor?.sourceID == englishUS2.sourceID)
        #expect(await h.engine.status().phase == .idle)
        #expect(h.registry.wired.count(command: 0x3C) == writesAfterEN)

        await h.service.stop()
        await h.engine.stop()
    }

    @Test("Persistent mode displays immediately and removes layer when disabled or switched back to transient")
    func persistentModeAndToggle() async throws {
        let h = Harness(initialDescriptor: chineseSCIM, enabled: true, mode: .persistent)
        try await h.start()

        let active = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.activePixelLayerID == InputMethodIndicatorService.layerID
        }
        #expect(active.activeKeyLayerID == nil)

        // Switching to transient removes the persistent layer.
        _ = await h.service.updatePreferences(mode: .transientOnSwitch)
        _ = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .idle && $0.activePixelLayerID == nil
        }

        // Re-enabling persistent restores immediately.
        _ = await h.service.updatePreferences(mode: .persistent)
        _ = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.activePixelLayerID == InputMethodIndicatorService.layerID
        }

        // Turning the feature off removes the layer immediately.
        _ = await h.service.updatePreferences(enabled: false)
        _ = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .idle && $0.activePixelLayerID == nil
        }

        await h.service.stop()
        await h.engine.stop()
    }

    @Test("Widget layer yields cleanly to AI working, knob feedback, and urgent alerts, then resumes")
    func layerYieldingPriority() async throws {
        let h = Harness(initialDescriptor: chineseSCIM, enabled: true, mode: .persistent)
        try await h.start()

        _ = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.activePixelLayerID == InputMethodIndicatorService.layerID
        }

        // AI dashboard (.aiWorking = 30) preempts .widget (20).
        let aiFrame = try MockLightingFixtures.solidColor(RGBColor(red: 0, green: 110, blue: 255), pixels: true, keys: false)
        await h.engine.upsertLayer(EngineLayerSpec(id: "ai.dashboard", priority: .aiWorking, content: .staticFrame(aiFrame)))
        #expect(await h.engine.status().activePixelLayerID == "ai.dashboard")

        // Knob feedback (.transientFeedback = 50) preempts AI dashboard and widget.
        let knobFrame = try KnobFeedbackRenderer.frame(for: .step(clockwise: true))
        await h.engine.upsertLayer(EngineLayerSpec(id: "widget.knobFeedback", priority: .transientFeedback, content: .staticFrame(knobFrame)))
        #expect(await h.engine.status().activePixelLayerID == "widget.knobFeedback")

        // Urgent alert (.urgentAlert = 60) preempts everything.
        let urgentFrame = try MockLightingFixtures.solidColor(RGBColor(red: 235, green: 32, blue: 32), pixels: true, keys: true)
        await h.engine.upsertLayer(EngineLayerSpec(id: "ai.urgentAlert", priority: .urgentAlert, content: .staticFrame(urgentFrame)))
        let withUrgent = await h.engine.status()
        #expect(withUrgent.activePixelLayerID == "ai.urgentAlert")
        #expect(withUrgent.activeKeyLayerID == "ai.urgentAlert")

        // Removing higher layers reveals the persistent input method widget again.
        await h.engine.removeLayer(id: "ai.urgentAlert")
        await h.engine.removeLayer(id: "widget.knobFeedback")
        await h.engine.removeLayer(id: "ai.dashboard")

        let resumed = await h.engine.status()
        #expect(resumed.activePixelLayerID == InputMethodIndicatorService.layerID)
        #expect(resumed.activeKeyLayerID == nil)

        await h.service.stop()
        await h.engine.stop()
    }
}
