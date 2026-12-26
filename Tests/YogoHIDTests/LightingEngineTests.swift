import Foundation
import Testing
import YogoCore
import YogoHID

@Suite("LightingEngine & YogoHID Offline Tests")
struct LightingEngineTests {
    private struct TestHarness {
        let clock: MockTimeClock
        let sleepClock: MockSleepClock
        let monitor: MockDeviceTransportMonitor
        let store: InMemoryRecoveryStore
        let lock: MockDeviceLock
        let lifecycle: MockSystemLifecycleObserver
        let registry: MockHIDSessionRegistry
        let diagnostics: YogoDiagnosticsLog
        let engine: LightingEngine

        init(
            initialTransport: YogoTransport = .wired,
            initialTransports: [YogoTransport] = [.wired],
            initialPolicy: LightingDisturbancePolicy = .dotMatrixWithUrgentBacklight,
            initialRecovery: SessionRecoveryRecord? = nil,
            streamRefreshInterval: TimeInterval? = nil
        ) {
            self.clock = MockTimeClock()
            self.sleepClock = MockSleepClock()
            self.monitor = MockDeviceTransportMonitor(initialTransports: initialTransports)
            self.store = InMemoryRecoveryStore(initialRecord: initialRecovery)
            self.lock = MockDeviceLock()
            self.lifecycle = MockSystemLifecycleObserver()
            self.registry = MockHIDSessionRegistry()
            self.diagnostics = YogoDiagnosticsLog(maxEntries: 100)
            let clock = self.clock
            let sleepClock = self.sleepClock
            self.engine = LightingEngine(
                initialTransport: initialTransport,
                initialPolicy: initialPolicy,
                transportMonitor: monitor,
                recoveryStore: store,
                deviceLock: lock,
                lifecycleObserver: lifecycle,
                diagnosticsLog: diagnostics,
                sessionFactory: registry.makeFactory(),
                nowProvider: { clock.now },
                uptimeProvider: { clock.uptime },
                sleepClock: { try await sleepClock.sleep(for: $0) },
                streamRefreshInterval: streamRefreshInterval
            )
        }

        func startAndDrainInitial() async throws {
            let stream = await engine.statusStream()
            var iterator = stream.makeAsyncIterator()
            _ = await iterator.next() // initial replay before start()
            await engine.start()
            // Both start() and the async .initial transport event emit at least once.
            _ = await iterator.next()
            _ = await iterator.next()
        }
    }

    // MARK: - 1. Static Frame, Keepalive & Drift Prevention

    @Test func staticFrameSentOnceWithTwoSecondKeepaliveWithoutRewrites() async throws {
        let h = TestHarness(initialTransport: .wired, initialTransports: [.wired])
        try await h.startAndDrainInitial()

        let green = RGBColor(red: 0, green: 180, blue: 0)
        let blue = RGBColor(red: 0, green: 60, blue: 200)
        let frame1 = try MockLightingFixtures.solidColor(green, pixels: true, keys: false)
        let frame2 = try MockLightingFixtures.solidColor(blue, pixels: true, keys: false)

        await h.engine.upsertLayer(EngineLayerSpec(
            id: "static-pixel",
            priority: .aiWorking,
            content: .staticFrame(frame1),
            startedAt: h.clock.now
        ))

        let status1 = await h.engine.status()
        #expect(status1.phase == .active)
        #expect(status1.isSessionOpen)
        #expect(status1.activePixelLayerID == "static-pixel")
        #expect(status1.activeKeyLayerID == nil)

        let hw = h.registry.wired
        #expect(hw.openCount == 1)
        #expect(hw.count(command: 0x14, kind: .read) == 1)
        #expect(hw.count(command: 0x3C, kind: .request) == 4) // 0x3C -> 0x3D (mute mode 5) -> 0x3C
        #expect(hw.config[30] == 0)
        #expect(hw.count(command: 0x2E, kind: .request) == 0)
        #expect(hw.count(command: 0x15, kind: .request) == 0)
        #expect(hw.count(command: 0x10, kind: .request) == 1)
        #expect(h.store.record != nil)

        // First scheduled wake must be the 2.0s keepalive.
        let delay1 = try await h.sleepClock.waitUntilScheduled()
        #expect(abs(delay1 - 2.0) < 0.001)

        // Advance 2.0s and fire keepalive: sends 0x10 once without rewriting static frame or 0x15.
        h.clock.advance(by: 2.0)
        try h.sleepClock.fireNext()
        let delay2 = try await h.sleepClock.waitUntilScheduled()
        #expect(abs(delay2 - 2.0) < 0.001)

        #expect(hw.count(command: 0x10, kind: .request) == 2)
        #expect(hw.count(command: 0x3C, kind: .request) == 4)
        #expect(hw.count(command: 0x14, kind: .read) == 1)
        #expect(hw.count(command: 0x15, kind: .request) == 0)

        // Re-upserting an identical static frame transmits zero packets.
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "static-pixel",
            priority: .aiWorking,
            content: .staticFrame(frame1),
            startedAt: h.clock.now
        ))
        _ = try await h.sleepClock.waitUntilScheduled()
        #expect(hw.count(command: 0x3C, kind: .request) == 4)
        #expect(hw.count(command: 0x15, kind: .request) == 0)

        // Updating to a new static color sends only the new 0x3C frame without 0x15 or re-opening.
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "static-pixel",
            priority: .aiWorking,
            content: .staticFrame(frame2),
            startedAt: h.clock.now
        ))
        _ = try await h.sleepClock.waitUntilScheduled()
        #expect(hw.openCount == 1)
        #expect(hw.count(command: 0x3C, kind: .request) == 6)
        #expect(hw.count(command: 0x15, kind: .request) == 0)
        #expect(hw.count(command: 0x14, kind: .read) == 1)

        await h.engine.stop()
        #expect(hw.count(command: 0x3D, kind: .request) == 2) // 1 mute prime + 1 end
        #expect(hw.config[30] == 5)
        #expect(hw.count(command: 0x15, kind: .request) == 2) // wired 56B + 8B completion
        #expect(h.store.record == nil)
        #expect(h.lock.activeHoldCount == 0)
    }

    @Test func finishingAnimationToStaticPreventsKeepaliveDrift() async throws {
        let h = TestHarness(initialTransport: .wireless, initialTransports: [.wireless])
        try await h.startAndDrainInitial()

        let anim = try MockLightingFixtures.stepAnimation(
            colors: [RGBColor(red: 200, green: 0, blue: 0), RGBColor(red: 0, green: 200, blue: 0)],
            duration: 1.0,
            loops: false,
            pixels: true,
            keys: false
        )

        // Start at uptime = 100.0; session open sends initial 0x10 at 100.0.
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "one-shot",
            priority: .aiWorking,
            content: .animation(anim, framesPerSecond: 2.0),
            expiresAt: nil,
            startedAt: h.clock.now
        ))

        let hw = h.registry.wireless
        #expect(hw.count(command: 0x10, kind: .request) == 1)

        // Wake 1 at +0.5s (uptime 100.5): animation tick, keepalive NOT sent yet.
        let delay1 = try await h.sleepClock.waitUntilScheduled()
        #expect(abs(delay1 - 0.5) < 0.001)
        h.clock.advance(by: 0.5)
        try h.sleepClock.fireNext()

        let delay2 = try await h.sleepClock.waitUntilScheduled()
        #expect(abs(delay2 - 0.5) < 0.001)
        #expect(hw.count(command: 0x10, kind: .request) == 1)

        // Wake 2 at +1.0s (uptime 101.0): animation reaches duration=1.0 and holds static final frame.
        // Remaining keepalive budget from 100.0 is 1.0s (NOT 2.0s!).
        h.clock.advance(by: 0.5)
        try h.sleepClock.fireNext()

        let delay3 = try await h.sleepClock.waitUntilScheduled()
        #expect(abs(delay3 - 1.0) < 0.001)
        #expect(hw.count(command: 0x10, kind: .request) == 1)

        // Wake 3 at +2.0s (uptime 102.0): keepalive fires at exact 2.0s mark!
        h.clock.advance(by: 1.0)
        try h.sleepClock.fireNext()
        let delay4 = try await h.sleepClock.waitUntilScheduled()
        #expect(abs(delay4 - 2.0) < 0.001)
        #expect(hw.count(command: 0x10, kind: .request) == 2)

        await h.engine.stop()
    }

    // MARK: - 2. Dynamic Animation Scheduling

    @Test(arguments: [
        (requestedFPS: 0.2, expectedDelay: 1.0),
        (requestedFPS: 1.0, expectedDelay: 1.0),
        (requestedFPS: 4.0, expectedDelay: 0.25),
        (requestedFPS: 6.0, expectedDelay: 1.0 / 6.0),
        (requestedFPS: 20.0, expectedDelay: 1.0 / 6.0)
    ])
    func dynamicAnimationClampsFPSWithinOneToSixRange(requestedFPS: Double, expectedDelay: TimeInterval) async throws {
        let h = TestHarness(initialTransport: .wireless, initialTransports: [.wireless])
        try await h.startAndDrainInitial()

        let anim = try MockLightingFixtures.stepAnimation(
            colors: [RGBColor(red: 10, green: 20, blue: 30), RGBColor(red: 40, green: 50, blue: 60)],
            duration: 2.0,
            loops: true,
            pixels: true,
            keys: false
        )

        await h.engine.upsertLayer(EngineLayerSpec(
            id: "fps-test",
            priority: .aiWorking,
            content: .animation(anim, framesPerSecond: requestedFPS),
            startedAt: h.clock.now
        ))

        let scheduled = try await h.sleepClock.waitUntilScheduled()
        #expect(abs(scheduled - expectedDelay) < 0.001)

        // Advancing into second keyframe transmits updated 0x3C pixel packets.
        let initialPixels = h.registry.wireless.count(command: 0x3C, kind: .request)
        h.clock.advance(by: 1.0)
        try h.sleepClock.fireNext()
        _ = try await h.sleepClock.waitUntilScheduled()
        #expect(h.registry.wireless.count(command: 0x3C, kind: .request) > initialPixels)

        await h.engine.stop()
    }

    @Test func multiLayerAnimationUsesMinimumIntervalAcrossWinningChannelsOnly() async throws {
        // Uses wired transport so 5 FPS backlight winner is not capped by the 2.4G 3 FPS protection rule.
        let h = TestHarness(
            initialTransport: .wired,
            initialTransports: [.wired],
            initialPolicy: .dotMatrixWithUrgentBacklight
        )
        try await h.startAndDrainInitial()

        let pixelAnim = try MockLightingFixtures.stepAnimation(
            colors: [RGBColor(red: 10, green: 100, blue: 10), RGBColor(red: 10, green: 200, blue: 10)],
            duration: 2.0,
            loops: true,
            pixels: true,
            keys: false
        )
        let keyAnim = try MockLightingFixtures.stepAnimation(
            colors: [RGBColor(red: 200, green: 0, blue: 0), RGBColor(red: 250, green: 50, blue: 0)],
            duration: 2.0,
            loops: true,
            pixels: false,
            keys: true
        )
        let occludedWidgetAnim = try MockLightingFixtures.stepAnimation(
            colors: [RGBColor(red: 0, green: 0, blue: 200), RGBColor(red: 0, green: 0, blue: 100)],
            duration: 2.0,
            loops: true,
            pixels: true,
            keys: false
        )

        // Occluded lower-priority widget @ 6 FPS must NOT drive scheduling once aiWorking wins pixels.
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "widget-occluded",
            priority: .widget,
            content: .animation(occludedWidgetAnim, framesPerSecond: 6.0),
            startedAt: h.clock.now
        ))
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "ai-pixels",
            priority: .aiWorking,
            content: .animation(pixelAnim, framesPerSecond: 2.0),
            startedAt: h.clock.now
        ))
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "urgent-keys",
            priority: .urgentAlert,
            content: .animation(keyAnim, framesPerSecond: 5.0),
            startedAt: h.clock.now
        ))

        let status = await h.engine.status()
        #expect(status.activePixelLayerID == "ai-pixels")
        #expect(status.activeKeyLayerID == "urgent-keys")

        // Minimum interval across advancing winners ("ai-pixels" @ 2 FPS = 0.5s, "urgent-keys" @ 5 FPS = 0.2s) -> 0.2s.
        let delay = try await h.sleepClock.waitUntilScheduled()
        #expect(abs(delay - 0.2) < 0.001)

        // Remove urgent-keys -> pixel winner remains at 2 FPS (0.5s), occluded widget @ 6 FPS still ignored.
        await h.engine.removeLayer(id: "urgent-keys")
        let nextDelay = try await h.sleepClock.waitUntilScheduled()
        #expect(abs(nextDelay - 0.5) < 0.001)

        await h.engine.stop()
    }

    // MARK: - 3. Layer Priority & Plan A Policy Switching

    @Test func layerPriorityAndPolicySwitchingAvoidRepeatedConfigWrites() async throws {
        let h = TestHarness(
            initialTransport: .wired,
            initialTransports: [.wired],
            initialPolicy: .dotMatrixWithUrgentBacklight
        )
        try await h.startAndDrainInitial()
        let hw = h.registry.wired

        let aiColor = RGBColor(red: 0, green: 140, blue: 220)
        let urgentColor = RGBColor(red: 255, green: 30, blue: 30)
        let aiBoth = try MockLightingFixtures.solidColor(aiColor, pixels: true, keys: true)
        let urgentBoth = try MockLightingFixtures.solidColor(urgentColor, pixels: true, keys: true)

        // Under Plan A, aiWorking claims pixels only; keys stay on hardware preset.
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "ai",
            priority: .aiWorking,
            content: .staticFrame(aiBoth),
            startedAt: h.clock.now
        ))
        var status = await h.engine.status()
        #expect(status.activePixelLayerID == "ai")
        #expect(status.activeKeyLayerID == nil)
        #expect(hw.count(command: 0x3C) == 4) // 0x3C -> 0x3D (mute mode 5) -> 0x3C
        #expect(hw.config[30] == 0)
        #expect(hw.count(command: 0x2E) == 0)
        #expect(hw.count(command: 0x15) == 0)

        // Escalate with urgentAlert: takes both pixels and keys without writing 0x15.
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "urgent",
            priority: .urgentAlert,
            content: .staticFrame(urgentBoth),
            startedAt: h.clock.now
        ))
        status = await h.engine.status()
        #expect(status.activePixelLayerID == "urgent")
        #expect(status.activeKeyLayerID == "urgent")
        #expect(hw.count(command: 0x2E) > 0)
        #expect(hw.count(command: 0x15) == 0)

        // Drop urgentAlert: keys channel drops -> single 0x15 restore cycle, then reopens pixels-only for "ai".
        await h.engine.removeLayer(id: "urgent")
        status = await h.engine.status()
        #expect(status.activePixelLayerID == "ai")
        #expect(status.activeKeyLayerID == nil)
        #expect(hw.count(command: 0x15) == 2) // single wired restore (56B + 8B completion)

        // Switch policy to .bothChannels: "ai" keys activate with zero 0x15 writes.
        await h.engine.setPolicy(.bothChannels)
        status = await h.engine.status()
        #expect(status.policy == .bothChannels)
        #expect(status.activePixelLayerID == "ai")
        #expect(status.activeKeyLayerID == "ai")
        #expect(hw.count(command: 0x15) == 2)

        // Switch policy to .pixelsOnly: keys channel drops -> single 0x15 restore cycle.
        await h.engine.setPolicy(.pixelsOnly)
        status = await h.engine.status()
        #expect(status.policy == .pixelsOnly)
        #expect(status.activePixelLayerID == "ai")
        #expect(status.activeKeyLayerID == nil)
        #expect(hw.count(command: 0x15) == 4)

        // Clear all layers -> single final 0x15 restore cycle.
        await h.engine.clearLayersAndRestore()
        status = await h.engine.status()
        #expect(status.phase == .idle)
        #expect(hw.count(command: 0x15) == 6)

        await h.engine.stop()
    }

    // MARK: - 4. Idle Restore & DeviceLockToken Lifecycle

    @Test func deviceLockLifecycleAndReadOnlySnapshotConcurrency() async throws {
        let h = TestHarness(initialTransport: .wired, initialTransports: [.wired])
        try await h.startAndDrainInitial()

        #expect(h.lock.acquireCount == 0)
        #expect(h.lock.activeHoldCount == 0)

        // Read-only snapshot while idle succeeds and releases lock.
        let snapshot = try await h.engine.readReadOnlySnapshot(transport: .wired)
        #expect(snapshot.transport == .wired)
        #expect(snapshot.keyLightMode == 6)
        #expect(snapshot.dotDisplayMode == 5)
        #expect(h.lock.acquireCount == 1)
        #expect(h.lock.releaseCount == 1)
        #expect(h.lock.activeHoldCount == 0)
        #expect(h.registry.wired.commandSequence() == [0x10, 0x12, 0x14, 0x11])

        // Start active lighting layer -> holds lock.
        let frame = try MockLightingFixtures.solidColor(RGBColor(red: 50, green: 200, blue: 50), pixels: true, keys: false)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "active-layer",
            priority: .aiWorking,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))
        #expect(h.lock.acquireCount == 2)
        #expect(h.lock.activeHoldCount == 1)

        // Snapshot while active refuses with YogoHIDError.busy.
        await #expect(throws: YogoHIDError.self) {
            _ = try await h.engine.readReadOnlySnapshot(transport: .wired)
        }
        #expect(h.lock.acquireCount == 2)
        #expect(h.lock.activeHoldCount == 1)

        // Removing layer restores device and releases lock.
        await h.engine.removeLayer(id: "active-layer")
        let idleStatus = await h.engine.status()
        #expect(idleStatus.phase == .idle)
        #expect(!idleStatus.isSessionOpen)
        #expect(h.lock.releaseCount == 2)
        #expect(h.lock.activeHoldCount == 0)
        #expect(h.sleepClock.pendingCount == 0)

        // External busy lock blocks read-only snapshot cleanly.
        h.lock.setBusy(true)
        await #expect(throws: YogoHIDError.self) {
            _ = try await h.engine.readReadOnlySnapshot(transport: .wired)
        }

        await h.engine.stop()
    }

    // MARK: - 5. Reconcile & Keepalive Failure Handling (Zero Retry Spin)

    @Test func reconcileLockAndApplyFailuresCleanUpWithoutRetrySpin() async throws {
        let h = TestHarness(initialTransport: .wireless, initialTransports: [.wireless])
        try await h.startAndDrainInitial()

        let frame = try MockLightingFixtures.solidColor(RGBColor(red: 120, green: 120, blue: 0), pixels: true, keys: false)

        // Case A: deviceLock.acquire() throws busy -> .error, zero HID opens, zero scheduled retries.
        h.lock.setBusy(true)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "blocked",
            priority: .aiWorking,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))
        var status = await h.engine.status()
        #expect(status.phase == .error)
        #expect(status.lastErrorMessage != nil)
        #expect(h.registry.wireless.openCount == 0)
        #expect(h.lock.activeHoldCount == 0)
        #expect(h.sleepClock.pendingCount == 0)

        // Case B: apply() throws on 0x3C after 0x14 saved recovery -> .recoveryPending, lock released, zero retry spin.
        h.lock.setBusy(false)
        h.registry.wireless.setFailCommand(0x3C, error: LightingSessionError.timeout(0x3C), once: true)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "blocked",
            priority: .aiWorking,
            content: .staticFrame(frame),
            expiresAt: h.clock.now.addingTimeInterval(5.0),
            startedAt: h.clock.now
        ))
        status = await h.engine.status()
        #expect(status.phase == .recoveryPending)
        #expect(status.hasPendingRecovery)
        #expect(!status.isSessionOpen)
        #expect(h.lock.activeHoldCount == 0)
        #expect(h.store.record != nil)

        // Only expiry wake (5.0s) is scheduled; firing at expiry only prunes the layer without retrying HID.
        let expiryDelay = try await h.sleepClock.waitUntilScheduled()
        #expect(abs(expiryDelay - 5.0) < 0.001)
        let opensBeforeExpiry = h.registry.wireless.openCount
        h.clock.advance(by: 5.0)
        try h.sleepClock.fireNext()

        status = try await MockLightingFixtures.waitForStatus(of: h.engine) { $0.layerCount == 0 }
        #expect(status.phase == .recoveryPending)
        #expect(h.registry.wireless.openCount == opensBeforeExpiry)
        #expect(h.sleepClock.pendingCount == 0)

        await h.engine.stop()
    }

    @Test func keepaliveFailureDisconnectsReleasesLockAndStopsScheduler() async throws {
        let h = TestHarness(initialTransport: .wireless, initialTransports: [.wireless])
        try await h.startAndDrainInitial()

        let frame = try MockLightingFixtures.solidColor(RGBColor(red: 0, green: 200, blue: 150), pixels: true, keys: false)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "steady",
            priority: .aiWorking,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))
        _ = try await h.sleepClock.waitUntilScheduled()
        let opensBeforeFailure = h.registry.wireless.openCount

        // Inject timeout on the 2s 0x10 keepalive.
        h.registry.wireless.setFailCommand(0x10, error: LightingSessionError.timeout(0x10), once: true)
        h.clock.advance(by: 2.0)
        try h.sleepClock.fireNext()

        let status = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .recoveryPending && !$0.isSessionOpen
        }
        #expect(status.hasPendingRecovery)
        #expect(status.pendingRecoveryTransport == .wireless)
        #expect(status.lastErrorMessage != nil)
        #expect(h.lock.activeHoldCount == 0)
        #expect(h.store.record != nil)
        #expect(h.registry.wireless.openCount == opensBeforeFailure)
        #expect(h.sleepClock.pendingCount == 0)

        await h.engine.stop()
    }

    // MARK: - 6. Sleep / Wake / Terminate Lifecycle

    @Test func sleepWakeAndTerminateLifecycleRestoresAndResumesNonExpiredLayers() async throws {
        let h = TestHarness(initialTransport: .wireless, initialTransports: [.wireless])
        try await h.startAndDrainInitial()

        let frame1 = try MockLightingFixtures.solidColor(RGBColor(red: 10, green: 100, blue: 200), pixels: true, keys: false)
        let frame2 = try MockLightingFixtures.solidColor(RGBColor(red: 20, green: 200, blue: 100), pixels: true, keys: false)

        await h.engine.upsertLayer(EngineLayerSpec(
            id: "short-layer",
            priority: .transientFeedback,
            content: .staticFrame(frame1),
            expiresAt: h.clock.now.addingTimeInterval(5.0),
            startedAt: h.clock.now
        ))
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "long-layer",
            priority: .aiWorking,
            content: .staticFrame(frame2),
            expiresAt: h.clock.now.addingTimeInterval(60.0),
            startedAt: h.clock.now
        ))
        #expect(h.lock.activeHoldCount == 1)

        // Emit .willSleep through lifecycle observer: synchronously restores & releases lock before return.
        await h.lifecycle.emit(.willSleep)
        var status = await h.engine.status()
        #expect(status.phase == .suspendedForSleep)
        #expect(!status.isSessionOpen)
        #expect(status.layerCount == 2)
        #expect(h.lock.activeHoldCount == 0)
        #expect(h.store.record == nil)
        #expect(h.sleepClock.pendingCount == 0)

        // Layers added while asleep remain queued without opening HID.
        let opensWhileAsleep = h.registry.wireless.openCount
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "queued-while-asleep",
            priority: .widget,
            content: .staticFrame(frame1),
            expiresAt: h.clock.now.addingTimeInterval(60.0),
            startedAt: h.clock.now
        ))
        #expect(h.registry.wireless.openCount == opensWhileAsleep)

        // Advance past short-layer's 5s expiry and wake up.
        h.clock.advance(by: 10.0)
        await h.lifecycle.emit(.didWake)
        status = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .active && $0.isSessionOpen
        }
        #expect(status.layerCount == 2) // "long-layer" + "queued-while-asleep"; "short-layer" pruned
        #expect(status.activePixelLayerID == "long-layer")
        #expect(h.lock.activeHoldCount == 1)

        // Emit .willTerminate: restores cleanly and releases lock.
        await h.lifecycle.emit(.willTerminate)
        status = await h.engine.status()
        #expect(status.phase == .idle)
        #expect(!status.isSessionOpen)
        #expect(h.lock.activeHoldCount == 0)
        #expect(h.store.record == nil)
    }

    @Test func sleepRestoreFailureRetainsRecoveryAndWakeAutoRecovers() async throws {
        let h = TestHarness(initialTransport: .wireless, initialTransports: [.wireless])
        try await h.startAndDrainInitial()

        let frame = try MockLightingFixtures.solidColor(RGBColor(red: 90, green: 10, blue: 180), pixels: true, keys: false)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "steady",
            priority: .aiWorking,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))

        // Force 0x15 failure during pre-sleep restore.
        h.registry.wireless.setFailCommand(0x15, error: LightingSessionError.timeout(0x15), once: true)
        await h.lifecycle.emit(.willSleep)

        var status = await h.engine.status()
        #expect(status.phase == .recoveryPending)
        #expect(status.hasPendingRecovery)
        #expect(h.lock.activeHoldCount == 0)
        #expect(h.store.record != nil)

        // Wake up with device present -> auto-recovers pending snapshot and resumes queued layer.
        await h.lifecycle.emit(.didWake)
        status = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .active && !$0.hasPendingRecovery && $0.isSessionOpen
        }
        #expect(status.activePixelLayerID == "steady")
        #expect(h.lock.activeHoldCount == 1)

        await h.engine.stop()
    }

    // MARK: - 7. Startup Recovery Detection & FileRecoveryStore Wire Compatibility

    @Test func startupPendingRecoveryDisconnectedAndExternalClearance() async throws {
        let record = MockLightingFixtures.sampleRecoveryRecord(transport: .wireless, pixelsStarted: true)
        let h = TestHarness(
            initialTransport: .wireless,
            initialTransports: [],
            initialRecovery: record
        )

        try await h.startAndDrainInitial()
        var status = await h.engine.status()
        #expect(status.phase == .recoveryPending)
        #expect(status.hasPendingRecovery)
        #expect(status.pendingRecoveryTransport == .wireless)
        #expect(h.registry.wireless.openCount == 0)

        // Explicit recoverPending() fails while disconnected without clearing record.
        await #expect(throws: LightingSessionError.unavailable(.wireless)) {
            _ = try await h.engine.recoverPending()
        }
        #expect(h.store.record != nil)

        // External clearance (e.g., `yogoctl recover`) cleared the store; recoverPending() clears state cleanly.
        try h.store.clear()
        let recovered = try await h.engine.recoverPending()
        #expect(recovered == nil)
        status = await h.engine.status()
        #expect(status.phase == .idle)
        #expect(!status.hasPendingRecovery)
        #expect(status.pendingRecoveryTransport == nil)

        // Also verify reconcile() detects external clearance after entering recoveryPending.
        h.store.record = record
        let frame = try MockLightingFixtures.solidColor(RGBColor(red: 10, green: 10, blue: 10), pixels: true, keys: false)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "queued",
            priority: .aiWorking,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))
        status = await h.engine.status()
        #expect(status.phase == .recoveryPending)
        #expect(status.hasPendingRecovery)

        try h.store.clear()
        h.monitor.emitConnected(.wireless)
        status = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .active && !$0.hasPendingRecovery
        }
        #expect(status.isSessionOpen)

        await h.engine.stop()
    }

    @Test func startupPendingRecoveryConnectedPerformsSingleDeduplicatedAttempt() async throws {
        let record = MockLightingFixtures.sampleRecoveryRecord(transport: .wireless, pixelsStarted: true)
        let h = TestHarness(
            initialTransport: .wireless,
            initialTransports: [.wireless],
            initialRecovery: record
        )
        // Simulate firmware having switched dot-display mode to 0 before crash.
        h.registry.wireless.config[30] = 0

        try await h.startAndDrainInitial()
        let status = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .idle && !$0.hasPendingRecovery
        }
        #expect(status.pendingRecoveryTransport == nil)
        #expect(h.store.record == nil)
        #expect(h.registry.wireless.openCount == 1)
        #expect(h.registry.wireless.count(command: 0x3D) == 1)
        #expect(h.registry.wireless.count(command: 0x15) > 0)
        #expect(h.registry.wireless.config[30] == 5)
        #expect(h.lock.activeHoldCount == 0)

        await h.engine.stop()
    }

    @Test func corruptRecoveryFileEntersErrorStateAndBlocksNewSessions() async throws {
        let h = TestHarness(initialTransport: .wired, initialTransports: [.wired])
        h.store.setLoadError(YogoHIDError.invalidRecovery)

        try await h.startAndDrainInitial()
        var status = await h.engine.status()
        #expect(status.phase == .error)
        #expect(!status.hasPendingRecovery)
        #expect(status.lastErrorMessage != nil)

        let frame = try MockLightingFixtures.solidColor(RGBColor(red: 255, green: 0, blue: 0), pixels: true, keys: false)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "blocked-by-corrupt-recovery",
            priority: .urgentAlert,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))
        status = await h.engine.status()
        #expect(status.phase == .error)
        #expect(!status.isSessionOpen)
        #expect(h.registry.wired.openCount == 0)

        await h.engine.stop()
    }

    @Test func fileRecoveryStoreWireCompatibilityAndValidation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("YogoHIDTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("pending-lighting-recovery.json")
        let store = FileRecoveryStore(fileURL: fileURL)

        // Initially absent -> nil, clear is idempotent.
        #expect(try store.load() == nil)
        try store.clear()

        // Roundtrip for .wired and .wireless records.
        for transport in YogoTransport.allCases {
            let record = MockLightingFixtures.sampleRecoveryRecord(transport: transport, pixelsStarted: true, keysStarted: true)
            try store.save(record)
            let loaded = try store.load()
            #expect(loaded == record)
            try store.clear()
            #expect(try store.load() == nil)
        }

        // Legacy PreviewRecovery JSON omitting `recordedTransport` decodes as `.wired`.
        let legacyWiredConfig = [UInt8](repeating: 7, count: YogoTransport.wired.configurationSize)
        let legacyJSON: [String: Any] = [
            "vendorID": YogoTransport.vendorID,
            "productID": YogoTransport.wired.productID,
            "firmwareVersion": "1.26",
            "serialNumber": "LEGACY-01",
            "locationID": 4096,
            "original": legacyWiredConfig.map(Int.init),
            "pixelsStarted": true,
            "keysStarted": false
        ]
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let legacyData = try JSONSerialization.data(withJSONObject: legacyJSON)
        try legacyData.write(to: fileURL)
        let decodedLegacy = try store.load()
        #expect(decodedLegacy?.transport == .wired)
        #expect(decodedLegacy?.original == legacyWiredConfig)

        // Mismatched vendorID / productID / config length throw YogoHIDError.invalidRecovery.
        var badVendor = legacyJSON
        badVendor["vendorID"] = 0x1234
        try JSONSerialization.data(withJSONObject: badVendor).write(to: fileURL)
        #expect(throws: YogoHIDError.self) {
            _ = try store.load()
        }

        var badProduct = legacyJSON
        badProduct["productID"] = YogoTransport.wireless.productID // 0x11FF instead of keyboard 0x119B
        try JSONSerialization.data(withJSONObject: badProduct).write(to: fileURL)
        #expect(throws: YogoHIDError.self) {
            _ = try store.load()
        }

        var badLength = legacyJSON
        badLength["original"] = [1, 2, 3]
        try JSONSerialization.data(withJSONObject: badLength).write(to: fileURL)
        #expect(throws: YogoHIDError.self) {
            _ = try store.load()
        }

        // Corrupt JSON fails load().
        try Data("not-valid-json".utf8).write(to: fileURL)
        #expect(throws: (any Error).self) {
            _ = try store.load()
        }
    }

    // MARK: - 8. Hot-Plug Attach / Detach Transitions

    @Test func hotPlugAttachDetachPreservesRecoveryAndReconnectAutoRecovers() async throws {
        let h = TestHarness(initialTransport: .wireless, initialTransports: [])
        try await h.startAndDrainInitial()

        let frame = try MockLightingFixtures.solidColor(RGBColor(red: 0, green: 220, blue: 120), pixels: true, keys: false)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "hotplug-layer",
            priority: .aiWorking,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))

        // Queued while disconnected: no HID session opened.
        var status = await h.engine.status()
        #expect(status.phase == .idle)
        #expect(status.layerCount == 1)
        #expect(h.registry.wireless.openCount == 0)

        // Attach .wireless -> opens session and streams queued layer.
        h.monitor.emitConnected(.wireless)
        status = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .active && $0.isSessionOpen
        }
        #expect(h.registry.wireless.openCount == 1)
        #expect(h.lock.activeHoldCount == 1)
        #expect(h.store.record != nil)

        // Simulate firmware mode side effect before unplugging, then hot-unplug.
        h.registry.wireless.config[30] = 0
        h.monitor.emitDisconnected(.wireless)
        status = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .recoveryPending && !$0.isSessionOpen
        }
        #expect(status.hasPendingRecovery)
        #expect(status.pendingRecoveryTransport == .wireless)
        #expect(h.lock.activeHoldCount == 0)
        #expect(h.store.record != nil)
        #expect(h.sleepClock.pendingCount == 0)

        // Hot-replug .wireless -> auto-recovers previous session (0x3D + 0x15), clears record,
        // and immediately re-opens session for remaining queued layer!
        h.monitor.emitConnected(.wireless)
        status = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .active && !$0.hasPendingRecovery && $0.isSessionOpen
        }
        #expect(status.activePixelLayerID == "hotplug-layer")
        #expect(h.registry.wireless.openCount == 3) // 1 initial + 1 recovery + 1 resumed
        #expect(h.registry.wireless.count(command: 0x3D) == 3) // mute #1 + recovery + mute #2
        #expect(h.registry.wireless.count(command: 0x15) > 0)
        #expect(h.lock.activeHoldCount == 1)

        await h.engine.stop()
    }

    @Test func productionDefaultRefreshesStaticFramesEveryQuarterSecondWithoutConfigRewrites() async throws {
        let clock = MockTimeClock()
        let sleepClock = MockSleepClock()
        let monitor = MockDeviceTransportMonitor(initialTransports: [.wired])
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

        let hw = registry.wired
        let cw = try KnobFeedbackRenderer.frame(for: .step(clockwise: true))
        let ccw = try KnobFeedbackRenderer.frame(for: .step(clockwise: false))

        // Spin CW at t=0.0 with 0.5s linger: first wake is watchdog refresh at 0.25s.
        await engine.upsertLayer(EngineLayerSpec(
            id: InputActionPipeline.knobLayerID,
            priority: .transientFeedback,
            content: .staticFrame(cw),
            expiresAt: clock.now.addingTimeInterval(0.5),
            startedAt: clock.now
        ))
        #expect(hw.count(command: 0x3C, kind: .request) == 4) // 0x3C -> 0x3D (mute mode 5) -> 0x3C
        #expect(hw.config[30] == 0)
        #expect(hw.count(command: 0x15, kind: .request) == 0)
        let firstWake = try await sleepClock.waitUntilScheduled()
        #expect(abs(firstWake - 0.25) < 0.001)

        // Repeat CW at t=0.12 (extends expiry to 0.62s): deduped, wake remains at t=0.25 (0.13s).
        clock.advance(by: 0.12)
        await engine.upsertLayer(EngineLayerSpec(
            id: InputActionPipeline.knobLayerID,
            priority: .transientFeedback,
            content: .staticFrame(cw),
            expiresAt: clock.now.addingTimeInterval(0.5),
            startedAt: clock.now
        ))
        #expect(hw.count(command: 0x3C, kind: .request) == 4)
        let secondWake = try await sleepClock.waitUntilScheduled()
        #expect(abs(secondWake - 0.13) < 0.001)

        // At t=0.25, watchdog refresh re-sends 0x3C with zero 0x15 writes.
        clock.advance(by: 0.13)
        try sleepClock.fireNext()
        _ = try await sleepClock.waitUntilScheduled()
        #expect(hw.count(command: 0x3C, kind: .request) == 5) // 4 prime + 1 single-packet watchdog keepalive
        #expect(hw.count(command: 0x15, kind: .request) == 0)

        // Switch immediately to CCW at t=0.30 (extends expiry to 0.80s): sends immediately.
        clock.advance(by: 0.05)
        await engine.upsertLayer(EngineLayerSpec(
            id: InputActionPipeline.knobLayerID,
            priority: .transientFeedback,
            content: .staticFrame(ccw),
            expiresAt: clock.now.addingTimeInterval(0.5),
            startedAt: clock.now
        ))
        #expect(hw.count(command: 0x3C, kind: .request) == 7) // 5 + 2 packets for CCW frame
        let ccwRefresh = try await sleepClock.waitUntilScheduled()
        #expect(abs(ccwRefresh - 0.25) < 0.001)

        // Fire refresh at t=0.55, then expiry at t=0.80 restores hardware lighting cleanly.
        clock.advance(by: 0.25)
        try sleepClock.fireNext()
        let expiryWake = try await sleepClock.waitUntilScheduled()
        #expect(abs(expiryWake - 0.25) < 0.001)
        #expect(hw.count(command: 0x3C, kind: .request) == 8) // 7 + 1 single-packet watchdog keepalive

        clock.advance(by: 0.25)
        try sleepClock.fireNext()
        let status = try await MockLightingFixtures.waitForStatus(of: engine) { $0.phase == .idle }
        #expect(status.phase == .idle)
        #expect(hw.count(command: 0x3D, kind: .request) == 2) // 1 mute prime + 1 end
        #expect(hw.config[30] == 5)
        #expect(hw.count(command: 0x15, kind: .request) == 2)

        await engine.stop()
    }

    @Test func activeCompositeFrameMirrorsLogicalFrameAndCalibrationAppliesOnlyToKeysChannel() async throws {
        let h = TestHarness(initialTransport: .wired, initialTransports: [.wired])
        try await h.startAndDrainInitial()

        #expect(await h.engine.status().activeCompositeFrame == nil)

        let pixelColor = RGBColor(red: 255, green: 168, blue: 0)
        let logicalKeyColor = RGBColor(red: 255, green: 178, blue: 100)
        let frame = try LightingFrame(
            pixels: Array(repeating: pixelColor, count: 36),
            keys: Array(repeating: logicalKeyColor, count: 84)
        )

        await h.engine.setBacklightCalibration(.blueTranslucentSwitch)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "manual.calibrationTest",
            priority: .manualPreview,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))

        let status = await h.engine.status()
        #expect(status.activeCompositeFrame == frame) // UI mirror always sees uncalibrated logical colors

        let expectedKey = BacklightColorCalibration.blueTranslucentSwitch.apply(to: logicalKeyColor)
        let keyWrite = try #require(h.registry.wired.records.last { $0.kind == .request && $0.command == 0x2E && $0.offset == 0 })
        #expect(Array(keyWrite.payload.prefix(2)) == expectedKey.rgb565)

        let pixelWrite = try #require(h.registry.wired.records.last { $0.kind == .request && $0.command == 0x3C && $0.offset == 0 })
        #expect(Array(pixelWrite.payload.prefix(2)) == pixelColor.rgb565)

        await h.engine.clearLayersAndRestore()
        let idleStatus = await h.engine.status()
        #expect(idleStatus.phase == .idle)
        #expect(idleStatus.activeCompositeFrame == nil)

        await h.engine.stop()
    }

    @Test func dotMatrixBrightnessScalesOnlyPixelsChannelAndPreservesKeysChannel() async throws {
        let h = TestHarness(initialTransport: .wired, initialTransports: [.wired])
        try await h.startAndDrainInitial()

        let pixelColor = RGBColor(red: 200, green: 100, blue: 50)
        let keyColor = RGBColor(red: 255, green: 80, blue: 20)
        let frame = try LightingFrame(
            pixels: Array(repeating: pixelColor, count: 36),
            keys: Array(repeating: keyColor, count: 84)
        )

        await h.engine.upsertLayer(EngineLayerSpec(
            id: "manual.brightnessTest",
            priority: .manualPreview,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))
        await h.engine.setDotMatrixBrightness(0.5)

        // UI mirror continues exposing unscaled logical composite frame.
        #expect(await h.engine.status().activeCompositeFrame == frame)

        let expectedPixel = DotMatrixBrightness.apply(0.5, to: pixelColor)
        let pixelWrite = try #require(h.registry.wired.records.last { $0.kind == .request && $0.command == 0x3C && $0.offset == 0 })
        #expect(Array(pixelWrite.payload.prefix(2)) == expectedPixel.rgb565)

        let keyWrite = try #require(h.registry.wired.records.last { $0.kind == .request && $0.command == 0x2E && $0.offset == 0 })
        #expect(Array(keyWrite.payload.prefix(2)) == keyColor.rgb565)

        await h.engine.clearLayersAndRestore()
        await h.engine.stop()
    }

    @Test func streamingPauseClearsActiveSnapshotBlocksReconcileAndResumesCleanly() async throws {
        let h = TestHarness(initialTransport: .wired, initialTransports: [.wired])
        try await h.startAndDrainInitial()

        let frame = try LightingFrame(
            pixels: Array(repeating: RGBColor(red: 10, green: 200, blue: 180), count: 36),
            keys: nil
        )
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "ai.dashboard",
            priority: .aiWorking,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))
        var status = await h.engine.status()
        #expect(status.phase == .active)
        #expect(status.isStreamingPaused == false)
        #expect(status.activeCompositeFrame == frame)

        // Pause streaming: restores hardware, clears active snapshot/layer IDs, exposes isStreamingPaused == true.
        await h.engine.setStreamingPaused(true)
        status = await h.engine.status()
        #expect(status.phase == .idle)
        #expect(status.isStreamingPaused == true)
        #expect(status.activePixelLayerID == nil)
        #expect(status.activeCompositeFrame == nil)
        #expect(status.isSessionOpen == false)

        // Background layer updates while paused must stay suppressed and never reopen a session.
        let writesBeforePausedUpsert = h.registry.wired.count(command: 0x3C, kind: .request)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "ai.dashboard",
            priority: .aiWorking,
            content: .staticFrame(frame),
            startedAt: h.clock.now.addingTimeInterval(1.0)
        ))
        status = await h.engine.status()
        #expect(status.phase == .idle)
        #expect(status.isStreamingPaused == true)
        #expect(status.activeCompositeFrame == nil)
        #expect(h.registry.wired.count(command: 0x3C, kind: .request) == writesBeforePausedUpsert)

        // Resume streaming: immediately re-renders preserved layers.
        await h.engine.setStreamingPaused(false)
        status = await h.engine.status()
        #expect(status.phase == .active)
        #expect(status.isStreamingPaused == false)
        #expect(status.activePixelLayerID == "ai.dashboard")
        #expect(status.activeCompositeFrame == frame)
        #expect(h.registry.wired.count(command: 0x3C, kind: .request) > writesBeforePausedUpsert)

        await h.engine.stop()
    }
}
