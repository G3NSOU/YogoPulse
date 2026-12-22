import Foundation
import os
import Testing
import YogoCore
import YogoHID

@Suite("M6 HID Stability & Lifecycle Regression Tests")
struct M6HIDStabilityTests {
    private final class MockInputMethodMonitor: InputMethodMonitoring, @unchecked Sendable {
        private struct State {
            var current: InputMethodSourceDescriptor?
            var continuations: [UUID: AsyncStream<InputMethodSourceDescriptor>.Continuation] = [:]
            var startCount = 0
            var stopCount = 0
        }

        private let state: OSAllocatedUnfairLock<State>

        init(initial: InputMethodSourceDescriptor? = nil) {
            self.state = OSAllocatedUnfairLock(initialState: State(current: initial))
        }

        var startCount: Int { state.withLock { $0.startCount } }
        var stopCount: Int { state.withLock { $0.stopCount } }

        func currentDescriptor() async -> InputMethodSourceDescriptor? {
            state.withLock { $0.current }
        }

        func start() async {
            state.withLock { $0.startCount += 1 }
        }

        func stop() async {
            let continuations = state.withLock { s -> [AsyncStream<InputMethodSourceDescriptor>.Continuation] in
                s.stopCount += 1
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

    @Test func longRunningBurstSleepWakeReconnectAndSigkillRecovery() async throws {
        let clock = MockTimeClock(now: Date(timeIntervalSince1970: 1_798_400_000), uptime: 100.0)
        let sleepClock = MockSleepClock()
        let monitor = MockDeviceTransportMonitor(initialTransports: [.wired, .wireless])
        let store = InMemoryRecoveryStore()
        let lock = MockDeviceLock()
        let lifecycle = MockSystemLifecycleObserver()
        let registry = MockHIDSessionRegistry()
        let diagnostics = YogoDiagnosticsLog(maxEntries: 200)

        let originalWiredConfig = registry.wired.config
        let originalWirelessConfig = registry.wireless.config

        let engine = LightingEngine(
            initialTransport: .wired,
            initialPolicy: .dotMatrixWithUrgentBacklight,
            transportMonitor: monitor,
            recoveryStore: store,
            deviceLock: lock,
            lifecycleObserver: lifecycle,
            diagnosticsLog: diagnostics,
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

        // 1. High-frequency layer burst across widget, AI working, transient feedback, and urgent alert.
        let priorities: [LightingLayerPriority] = [.widget, .aiWorking, .transientFeedback, .urgentAlert]
        for i in 0..<30 {
            let priority = priorities[i % priorities.count]
            let color = RGBColor(red: UInt8((i * 17) % 255), green: UInt8((i * 31) % 255), blue: UInt8((i * 53) % 255))
            let frame = try MockLightingFixtures.solidColor(color, pixels: true, keys: priority == .urgentAlert)
            await engine.upsertLayer(EngineLayerSpec(
                id: "burst-\(priority.rawValue)",
                priority: priority,
                content: .staticFrame(frame),
                startedAt: clock.now
            ))
            clock.advance(by: 0.05)
        }

        // Keep only a long-lived AI layer active before switching transport.
        await engine.removeLayer(id: "burst-\(LightingLayerPriority.urgentAlert.rawValue)")
        await engine.removeLayer(id: "burst-\(LightingLayerPriority.transientFeedback.rawValue)")
        var status = await engine.status()
        #expect(status.phase == .active)
        #expect(status.isSessionOpen)
        #expect(lock.activeHoldCount == 1)

        // 2. Switch wired -> wireless while active; wired must restore cleanly and wireless take over.
        await engine.setSelectedTransport(.wireless)
        status = try await MockLightingFixtures.waitForStatus(of: engine) {
            $0.selectedTransport == .wireless && $0.phase == .active && $0.isSessionOpen
        }
        #expect(registry.wired.config[30] == originalWiredConfig[30])
        #expect(lock.activeHoldCount == 1)

        // 3. Sleep -> restore & release lock; Wake -> reopen cleanly and reapply layer.
        await lifecycle.emit(.willSleep)
        status = await engine.status()
        #expect(status.phase == .suspendedForSleep)
        #expect(lock.activeHoldCount == 0)
        #expect(store.record == nil)
        #expect(registry.wireless.config[30] == originalWirelessConfig[30])

        await lifecycle.emit(.didWake)
        status = try await MockLightingFixtures.waitForStatus(of: engine) {
            $0.phase == .active && $0.isSessionOpen
        }
        #expect(lock.activeHoldCount == 1)

        // 4. Physical disconnect on wireless retains pending recovery snapshot and releases lock.
        registry.wireless.config[30] = 0
        monitor.emitDisconnected(.wireless)
        status = try await MockLightingFixtures.waitForStatus(of: engine) {
            $0.phase == .recoveryPending && !$0.isSessionOpen
        }
        #expect(lock.activeHoldCount == 0)
        let savedCrashRecord = try #require(store.record)
        #expect(savedCrashRecord.transport == .wireless)

        // 5. Simulate SIGKILL & fresh process restart with persisted crash snapshot.
        let crashStore = InMemoryRecoveryStore(initialRecord: savedCrashRecord)
        let crashLock = MockDeviceLock()
        let crashMonitor = MockDeviceTransportMonitor(initialTransports: [.wireless])
        let crashLifecycle = MockSystemLifecycleObserver()
        let crashRegistry = MockHIDSessionRegistry()
        crashRegistry.wireless.config[30] = 0

        let restartedEngine = LightingEngine(
            initialTransport: .wireless,
            initialPolicy: .dotMatrixWithUrgentBacklight,
            transportMonitor: crashMonitor,
            recoveryStore: crashStore,
            deviceLock: crashLock,
            lifecycleObserver: crashLifecycle,
            diagnosticsLog: YogoDiagnosticsLog(maxEntries: 50),
            sessionFactory: crashRegistry.makeFactory(),
            nowProvider: { clock.now },
            uptimeProvider: { clock.uptime },
            sleepClock: { try await sleepClock.sleep(for: $0) }
        )

        let restartedStream = await restartedEngine.statusStream()
        var restartedIter = restartedStream.makeAsyncIterator()
        _ = await restartedIter.next()
        await restartedEngine.start()
        _ = await restartedIter.next()

        let recoveredStatus = try await MockLightingFixtures.waitForStatus(of: restartedEngine) {
            $0.phase == .idle && !$0.hasPendingRecovery
        }
        #expect(recoveredStatus.phase == .idle)
        #expect(crashStore.record == nil)
        #expect(crashLock.activeHoldCount == 0)
        #expect(crashRegistry.wireless.config == originalWirelessConfig)

        await restartedEngine.stop()
        await engine.stop()
    }

    @Test func inputMethodServiceRepeatedStartStopAndDeinitCleanlyRestoresIdle() async throws {
        let english = InputMethodSourceDescriptor(
            sourceID: "com.apple.keylayout.ABC",
            inputModeID: nil,
            localizedName: "ABC",
            languages: ["en"],
            isASCIICapable: true
        )
        let chinese = InputMethodSourceDescriptor(
            sourceID: "com.apple.inputmethod.SCIM.ITABC",
            inputModeID: "com.apple.inputmethod.SCIM.ITABC",
            localizedName: "简体拼音",
            languages: ["zh-Hans"],
            isASCIICapable: false
        )

        let clock = MockTimeClock(now: Date(timeIntervalSince1970: 1_798_410_000), uptime: 100.0)
        let sleepClock = MockSleepClock()
        let monitor = MockDeviceTransportMonitor(initialTransports: [.wired])
        let store = InMemoryRecoveryStore()
        let lock = MockDeviceLock()
        let lifecycle = MockSystemLifecycleObserver()
        let registry = MockHIDSessionRegistry()
        let diagnostics = YogoDiagnosticsLog(maxEntries: 100)

        let engine = LightingEngine(
            initialTransport: .wired,
            initialPolicy: .dotMatrixWithUrgentBacklight,
            transportMonitor: monitor,
            recoveryStore: store,
            deviceLock: lock,
            lifecycleObserver: lifecycle,
            diagnosticsLog: diagnostics,
            sessionFactory: registry.makeFactory(),
            nowProvider: { clock.now },
            uptimeProvider: { clock.uptime },
            sleepClock: { try await sleepClock.sleep(for: $0) }
        )
        await engine.start()

        let imMonitor = MockInputMethodMonitor(initial: english)
        let service = InputMethodIndicatorService(
            lightingEngine: engine,
            monitor: imMonitor,
            initialEnabled: true,
            initialMode: .persistent,
            nowProvider: { clock.now },
            diagnosticsLog: diagnostics
        )

        for cycle in 0..<5 {
            await service.start()
            imMonitor.emit(cycle.isMultiple(of: 2) ? chinese : english)
            _ = try await MockLightingFixtures.waitForStatus(of: engine) {
                $0.activePixelLayerID == InputMethodIndicatorService.layerID
            }
            await service.stop()
            let idleStatus = try await MockLightingFixtures.waitForStatus(of: engine) {
                $0.phase == .idle && $0.activePixelLayerID == nil
            }
            #expect(idleStatus.phase == .idle)
            #expect(lock.activeHoldCount == 0)
            #expect(store.record == nil)
        }
        #expect(imMonitor.startCount == 5)
        #expect(imMonitor.stopCount == 5)

        // Ensure CarbonInputMethodMonitor deallocates cleanly after start without requiring explicit stop.
        var carbonMonitor: CarbonInputMethodMonitor? = CarbonInputMethodMonitor()
        await carbonMonitor?.start()
        weak let weakMonitor = carbonMonitor
        carbonMonitor = nil
        #expect(weakMonitor == nil)

        await engine.stop()
    }

    @Test func wiredDisconnectThenSwitchToWirelessCrossRecoversAndResumesLighting() async throws {
        let clock = MockTimeClock(now: Date(timeIntervalSince1970: 1_798_420_000), uptime: 100.0)
        let sleepClock = MockSleepClock()
        let monitor = MockDeviceTransportMonitor(initialTransports: [.wired, .wireless])
        let store = InMemoryRecoveryStore()
        let lock = MockDeviceLock()
        let lifecycle = MockSystemLifecycleObserver()
        let registry = MockHIDSessionRegistry()
        let diagnostics = YogoDiagnosticsLog(maxEntries: 200)

        let engine = LightingEngine(
            initialTransport: .wired,
            initialPolicy: .dotMatrixWithUrgentBacklight,
            transportMonitor: monitor,
            recoveryStore: store,
            deviceLock: lock,
            lifecycleObserver: lifecycle,
            diagnosticsLog: diagnostics,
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

        // Active pixel layer on wired mutates onboard dotDisplayMode from 5 -> 0 on the physical keyboard.
        let frame = try MockLightingFixtures.solidColor(RGBColor(red: 0, green: 140, blue: 255), pixels: true, keys: false)
        await engine.upsertLayer(EngineLayerSpec(
            id: "ai-cross",
            priority: .aiWorking,
            content: .staticFrame(frame),
            startedAt: clock.now
        ))
        var status = await engine.status()
        #expect(status.phase == .active)
        #expect(registry.wired.config[30] == 0)

        // Mirror the physical keyboard's muted mode onto wireless side, then unplug wired USB.
        registry.wireless.config[30] = 0
        let originalWirelessTail = Array(registry.wireless.config[56..<64])
        monitor.emitDisconnected(.wired)
        status = try await MockLightingFixtures.waitForStatus(of: engine) {
            $0.phase == .recoveryPending && $0.pendingRecoveryTransport == .wired
        }
        #expect(lock.activeHoldCount == 0)
        #expect(store.record?.transport == .wired)

        // Switching to wireless must cross-recover the wired 56B snapshot over 2.4G (preserving bytes 56..<64),
        // clear the pending record, reopen wireless, and resume the active pixel layer immediately.
        await engine.setSelectedTransport(.wireless)
        status = try await MockLightingFixtures.waitForStatus(of: engine) {
            $0.selectedTransport == .wireless && $0.phase == .active && !$0.hasPendingRecovery && $0.isSessionOpen
        }
        #expect(status.activePixelLayerID == "ai-cross")
        #expect(lock.activeHoldCount == 1)
        #expect(registry.wireless.count(command: 0x15) > 0)
        #expect(Array(registry.wireless.config[56..<64]) == originalWirelessTail)

        await engine.stop()
        #expect(registry.wireless.config[30] == 5)
        #expect(store.record == nil)
        #expect(lock.activeHoldCount == 0)
    }
}
