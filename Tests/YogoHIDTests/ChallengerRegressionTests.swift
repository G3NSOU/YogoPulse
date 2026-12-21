import Foundation
import os
import Testing
import YogoCore
@testable import YogoHID

@Suite("Gate 2 Challenger Regression Tests")
struct ChallengerRegressionTests {
    private enum ProbeError: Error, Equatable {
        case boom
    }

    private struct EngineHarness {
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
            _ = await iterator.next()
            await engine.start()
            _ = await iterator.next()
            _ = await iterator.next()
        }
    }

    // MARK: - 1. HIDRunLoopThread

    @Test func hidRunLoopThreadReentrantAndThrowingPropagation() throws {
        let worker = HIDRunLoopThread(name: "test.challenger.reentrant")

        let nestedValue = try worker.performSync {
            try worker.performSync {
                try worker.performSync {
                    let ranIfRunning = OSAllocatedUnfairLock(initialState: false)
                    worker.performIfRunning {
                        ranIfRunning.withLock { $0 = true }
                    }
                    #expect(ranIfRunning.withLock { $0 })
                    return 42
                }
            }
        }
        #expect(nestedValue == 42)

        #expect(throws: ProbeError.boom) {
            try worker.performSync {
                throw ProbeError.boom
            }
        }

        #expect(throws: ProbeError.boom) {
            try worker.performSync {
                try worker.performSync {
                    throw ProbeError.boom
                }
            }
        }

        worker.stop()
        worker.stop() // Idempotent

        #expect(throws: HIDRunLoopError.stopped) {
            try worker.performSync { 1 }
        }

        let ranAfterStop = OSAllocatedUnfairLock(initialState: false)
        worker.performIfRunning {
            ranAfterStop.withLock { $0 = true }
        }
        #expect(!ranAfterStop.withLock { $0 })
    }

    @Test func hidRunLoopThreadConcurrentStressStopAndDeinit() async throws {
        // Rapid init + immediate stop/deinit churn
        for i in 0..<50 {
            let t = HIDRunLoopThread(name: "test.challenger.rapid.\(i)")
            if i % 2 == 0 {
                t.stop()
            }
        }

        // Concurrent performSync / performIfRunning contended with stop()
        let worker = HIDRunLoopThread(name: "test.challenger.stress")
        await withTaskGroup(of: Void.self) { group in
            for taskIdx in 0..<12 {
                group.addTask {
                    for iter in 0..<40 {
                        if iter % 3 == 0 {
                            worker.performIfRunning { _ = taskIdx + iter }
                        } else {
                            do {
                                let value = try worker.performSync { taskIdx * 100 + iter }
                                #expect(value == taskIdx * 100 + iter)
                            } catch HIDRunLoopError.stopped {
                                // Expected once stop() executes
                            } catch {
                                Issue.record("Unexpected error from performSync: \(error)")
                            }
                        }
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(2))
                worker.stop()
            }
        }

        // Calling stop() from inside performSync while another thread also calls stop()
        let innerStopWorker = HIDRunLoopThread(name: "test.challenger.inner-stop")
        try innerStopWorker.performSync {
            innerStopWorker.stop()
        }
        innerStopWorker.stop()
        #expect(throws: HIDRunLoopError.stopped) {
            try innerStopWorker.performSync { 1 }
        }
    }

    // MARK: - 2. FileDeviceOperationLock

    @Test func fileDeviceOperationLockContentionIdempotentReleaseAndDeinit() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("YogoLockTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let lockA = FileDeviceOperationLock(directoryURL: tempDir)
        let lockB = FileDeviceOperationLock(directoryURL: tempDir)

        // First acquire succeeds; second non-blocking flock fails with .busy
        let token1 = try lockA.acquire()
        #expect(throws: YogoHIDError.self) {
            _ = try lockB.acquire()
        }

        // Concurrent idempotent release()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    token1.release()
                }
            }
        }

        // Lock is now free; deinit cleanup when token drops out of scope
        do {
            let token2 = try lockB.acquire()
            #expect(throws: YogoHIDError.self) {
                _ = try lockA.acquire()
            }
            _ = token2
        }

        let token3 = try lockA.acquire()
        token3.release()
    }

    @Test func fileDeviceOperationLockCrossProcessContention() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("YogoCrossProcLock-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let lockURL = tempDir.appendingPathComponent("device.lock")
        let readyPipe = Pipe()
        let holdPipe = Pipe()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [
            "-c",
            """
            import fcntl, os, sys
            fd = os.open(sys.argv[1], os.O_CREAT | os.O_RDWR, 0o600)
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            sys.stdout.write("LOCKED\\n")
            sys.stdout.flush()
            sys.stdin.read()
            """,
            lockURL.path
        ]
        process.standardOutput = readyPipe
        process.standardInput = holdPipe

        try process.run()
        defer {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }

        let handle = readyPipe.fileHandleForReading
        var line = Data()
        while let byte = try handle.read(upToCount: 1), !byte.isEmpty {
            line.append(byte)
            if byte[0] == 0x0A { break }
        }
        #expect(String(data: line, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == "LOCKED")

        let lock = FileDeviceOperationLock(directoryURL: tempDir)
        #expect(throws: YogoHIDError.self) {
            _ = try lock.acquire()
        }

        try holdPipe.fileHandleForWriting.close()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)

        let token = try lock.acquire()
        token.release()
    }

    // MARK: - 3. FileRecoveryStore

    @Test func fileRecoveryStoreBoundaryValidationAndNestedDirectorySave() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("YogoRecoveryEdge-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let nestedURL = tempDir
            .appendingPathComponent("nested/deep/dir", isDirectory: true)
            .appendingPathComponent("pending-lighting-recovery.json")
        let store = FileRecoveryStore(fileURL: nestedURL)

        // Idempotent clear when file and parent directory do not exist
        try store.clear()
        #expect(try store.load() == nil)

        // Save creates missing parent directories atomically
        let wirelessRecord = MockLightingFixtures.sampleRecoveryRecord(transport: .wireless)
        try store.save(wirelessRecord)
        #expect(try store.load() == wirelessRecord)
        try store.clear()
        try store.clear()

        // Wrong original.count for wired (56B expected) and wireless (64B expected)
        for badWiredCount in [0, 55, 57, 64] {
            let bad = SessionRecoveryRecord(
                identity: HIDDeviceIdentity(
                    transport: .wired,
                    vendorID: YogoTransport.vendorID,
                    productID: YogoTransport.wired.productID,
                    firmwareVersion: "1.26",
                    serialNumber: "S1"
                ),
                original: [UInt8](repeating: 1, count: badWiredCount)
            )
            try store.save(bad)
            #expect(throws: YogoHIDError.self) {
                _ = try store.load()
            }
        }

        for badWirelessCount in [0, 56, 63, 65] {
            let bad = SessionRecoveryRecord(
                identity: HIDDeviceIdentity(
                    transport: .wireless,
                    vendorID: YogoTransport.vendorID,
                    productID: YogoTransport.wired.productID,
                    firmwareVersion: "1.26",
                    serialNumber: "S1"
                ),
                original: [UInt8](repeating: 1, count: badWirelessCount)
            )
            try store.save(bad)
            #expect(throws: YogoHIDError.self) {
                _ = try store.load()
            }
        }

        // Corrupt JSON / truncated / unknown transport
        for corrupt in ["", "{", "{\"recordedTransport\":\"bluetooth\"}"] {
            try Data(corrupt.utf8).write(to: nestedURL)
            #expect(throws: (any Error).self) {
                _ = try store.load()
            }
        }
    }

    // MARK: - 4. LightingEngine

    @Test func lightingEngineRapidLayerChurnAndChannelArbitration() async throws {
        let h = EngineHarness(initialTransport: .wired, initialTransports: [.wired])
        try await h.startAndDrainInitial()

        for i in 0..<25 {
            let color = RGBColor(red: UInt8(i * 10 % 250), green: 100, blue: 200)
            let frame = try MockLightingFixtures.solidColor(color, pixels: true, keys: i % 3 == 0)
            let priority: LightingLayerPriority = (i % 4 == 0) ? .urgentAlert : .aiWorking
            await h.engine.upsertLayer(EngineLayerSpec(
                id: "churn-\(i % 5)",
                priority: priority,
                content: .staticFrame(frame),
                startedAt: h.clock.now
            ))
        }

        let midStatus = await h.engine.status()
        #expect(midStatus.phase == .active)
        #expect(midStatus.isSessionOpen)
        #expect(h.lock.activeHoldCount == 1)

        await h.engine.clearLayersAndRestore()
        let endStatus = await h.engine.status()
        #expect(endStatus.phase == .idle)
        #expect(!endStatus.isSessionOpen)
        #expect(endStatus.layerCount == 0)
        #expect(h.lock.activeHoldCount == 0)

        await h.engine.stop()
    }

    @Test func lightingEngineTransportSwitchingSuccessDisconnectedAndRestoreFailure() async throws {
        let h = EngineHarness(initialTransport: .wired, initialTransports: [.wired, .wireless])
        try await h.startAndDrainInitial()

        let frame = try MockLightingFixtures.solidColor(RGBColor(red: 10, green: 200, blue: 80), pixels: true, keys: false)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "active",
            priority: .aiWorking,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))
        #expect(h.registry.wired.openCount == 1)
        #expect(h.registry.wireless.openCount == 0)
        #expect(h.lock.activeHoldCount == 1)

        // Concurrent transport switches settle cleanly without leaking lock tokens
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await h.engine.setSelectedTransport(.wireless) }
            group.addTask { await h.engine.setSelectedTransport(.wired) }
            group.addTask { await h.engine.setSelectedTransport(.wireless) }
        }
        let postSwitch = await h.engine.status()
        #expect(postSwitch.phase == .active)
        #expect(postSwitch.isSessionOpen)
        #expect(h.lock.activeHoldCount == 1)

        // Ensure we are on .wireless, then inject 0x15 failure while switching back to .wired
        await h.engine.setSelectedTransport(.wireless)
        h.registry.wireless.setFailCommand(0x15, error: LightingSessionError.timeout(0x15), once: true)
        await h.engine.setSelectedTransport(.wired)

        let failedSwitch = await h.engine.status()
        #expect(failedSwitch.selectedTransport == .wired)
        #expect(failedSwitch.phase == .recoveryPending)
        #expect(failedSwitch.hasPendingRecovery)
        #expect(failedSwitch.pendingRecoveryTransport == .wireless)
        #expect(!failedSwitch.isSessionOpen)
        #expect(h.lock.activeHoldCount == 0)
        // Must NOT have opened .wired while .wireless recovery is still pending
        let wiredOpensBeforeRecovery = h.registry.wired.openCount
        _ = try await h.engine.recoverPending()
        let recoveredStatus = await h.engine.status()
        #expect(recoveredStatus.phase == .active)
        #expect(recoveredStatus.selectedTransport == .wired)
        #expect(h.registry.wired.openCount == wiredOpensBeforeRecovery + 1)

        // Switch to disconnected transport when .wireless is removed
        h.monitor.emitDisconnected(.wireless)
        _ = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            !$0.availableTransports.contains(.wireless)
        }
        await h.engine.setSelectedTransport(.wireless)
        let disconnectedSwitch = await h.engine.status()
        #expect(disconnectedSwitch.phase == .idle)
        #expect(!disconnectedSwitch.isSessionOpen)
        #expect(h.lock.activeHoldCount == 0)

        await h.engine.stop()
    }

    @Test func lightingEngineReadOnlySnapshotMidReadFailureReleasesLock() async throws {
        let h = EngineHarness(initialTransport: .wired, initialTransports: [.wired])
        try await h.startAndDrainInitial()

        h.registry.wired.setFailCommand(0x14, error: LightingSessionError.timeout(0x14), once: true)
        await #expect(throws: LightingSessionError.timeout(0x14)) {
            _ = try await h.engine.readReadOnlySnapshot(transport: .wired)
        }
        #expect(h.lock.activeHoldCount == 0)
        #expect(h.registry.wired.closeCount == 1)
        #expect(h.registry.wired.commandSequence().contains(0x11))

        await h.engine.stop()
    }

    @Test func lightingEngineSleepWakeAllExpiredAndDisconnectedWakeRecovery() async throws {
        let h = EngineHarness(initialTransport: .wireless, initialTransports: [.wireless])
        try await h.startAndDrainInitial()

        let frame = try MockLightingFixtures.solidColor(RGBColor(red: 200, green: 100, blue: 0), pixels: true, keys: false)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "short",
            priority: .aiWorking,
            content: .staticFrame(frame),
            expiresAt: h.clock.now.addingTimeInterval(3.0),
            startedAt: h.clock.now
        ))

        // Sleep cleanly, advance past expiry, wake -> zero layers, stays .idle with zero HID opens
        let opensBeforeSleep = h.registry.wireless.openCount
        await h.lifecycle.emit(.willSleep)
        h.clock.advance(by: 5.0)
        await h.lifecycle.emit(.didWake)
        let wokeStatus = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .idle && $0.layerCount == 0
        }
        #expect(wokeStatus.phase == .idle)
        #expect(wokeStatus.layerCount == 0)
        #expect(!wokeStatus.isSessionOpen)
        #expect(h.registry.wireless.openCount == opensBeforeSleep)

        // Now test willSleep restore failure -> wake while disconnected -> reconnect auto-recovers
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "persistent",
            priority: .aiWorking,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))
        h.registry.wireless.setFailCommand(0x15, error: LightingSessionError.timeout(0x15), once: true)
        await h.lifecycle.emit(.willSleep)
        #expect(await h.engine.status().phase == .recoveryPending)

        h.monitor.emitDisconnected(.wireless)
        _ = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            !$0.availableTransports.contains(.wireless)
        }

        await h.lifecycle.emit(.didWake)
        let wokeDisconnected = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .recoveryPending && $0.hasPendingRecovery
        }
        #expect(wokeDisconnected.phase == .recoveryPending)
        #expect(wokeDisconnected.hasPendingRecovery)
        #expect(h.lock.activeHoldCount == 0)

        h.monitor.emitConnected(.wireless)
        let recovered = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.phase == .active && !$0.hasPendingRecovery && $0.isSessionOpen
        }
        #expect(recovered.activePixelLayerID == "persistent")

        await h.engine.stop()
    }

    @Test func lightingEngineExternalRecoveryClearanceWhilePending() async throws {
        let record = MockLightingFixtures.sampleRecoveryRecord(transport: .wired, pixelsStarted: true)
        let h = EngineHarness(
            initialTransport: .wired,
            initialTransports: [],
            initialRecovery: record
        )
        try await h.startAndDrainInitial()
        #expect(await h.engine.status().phase == .recoveryPending)

        // External `yogoctl recover` clears the file while engine is .recoveryPending
        try h.store.clear()
        h.monitor.emitConnected(.wired)
        _ = try await MockLightingFixtures.waitForStatus(of: h.engine) {
            $0.availableTransports.contains(.wired) && !$0.hasPendingRecovery
        }
        let status = await h.engine.status()
        #expect(status.phase == .idle)
        #expect(!status.hasPendingRecovery)
        #expect(status.pendingRecoveryTransport == nil)

        await h.engine.stop()
    }

    @Test func lightingEngineNonFiniteAndExtremeFPSClamping() async throws {
        let h = EngineHarness(initialTransport: .wireless, initialTransports: [.wireless])
        try await h.startAndDrainInitial()

        let anim = try MockLightingFixtures.stepAnimation(
            colors: [RGBColor(red: 10, green: 20, blue: 30), RGBColor(red: 40, green: 50, blue: 60)],
            duration: 2.0,
            loops: true,
            pixels: true,
            keys: false
        )

        let cases: [(Double, TimeInterval)] = [
            (.nan, 1.0 / 3.0),
            (.infinity, 1.0 / 3.0),
            (-.infinity, 1.0 / 3.0),
            (-10.0, 1.0),
            (0.0, 1.0),
            (Double.leastNormalMagnitude, 1.0),
            (1000.0, 1.0 / 6.0),
            (Double.greatestFiniteMagnitude, 1.0 / 6.0)
        ]

        for (fps, expectedDelay) in cases {
            await h.engine.upsertLayer(EngineLayerSpec(
                id: "fps-edge",
                priority: .aiWorking,
                content: .animation(anim, framesPerSecond: fps),
                startedAt: h.clock.now
            ))
            let scheduled = try await h.sleepClock.waitUntilScheduled()
            #expect(scheduled.isFinite)
            #expect(abs(scheduled - expectedDelay) < 0.001, "Expected \(expectedDelay) for fps=\(fps), got \(scheduled)")
        }

        await h.engine.stop()
    }

    @Test func lightingEngineStartupMonitorErrorPreservesErrorMessage() async throws {
        let h = EngineHarness(initialTransport: .wired, initialTransports: [])
        h.monitor.setStartError(YogoHIDError.managerOpen(-536870208))

        await h.engine.start()
        // Allow transportEventsTask to process the .initial([]) event emitted by transportMonitor.events()
        try await Task.sleep(for: .milliseconds(50))

        let status = await h.engine.status()
        #expect(status.phase == .error)
        #expect(status.lastErrorMessage != nil)

        await h.engine.stop()
    }

    @Test func lightingEngineTransientBusyErrorResetsToIdleWhenCleared() async throws {
        let h = EngineHarness(initialTransport: .wired, initialTransports: [.wired])
        try await h.startAndDrainInitial()

        let frame = try MockLightingFixtures.solidColor(RGBColor(red: 50, green: 100, blue: 150), pixels: true, keys: false)
        h.lock.setBusy(true)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "blocked",
            priority: .aiWorking,
            content: .staticFrame(frame),
            startedAt: h.clock.now
        ))
        let errStatus = await h.engine.status()
        #expect(errStatus.phase == .error)
        #expect(errStatus.lastErrorMessage != nil)

        h.lock.setBusy(false)
        await h.engine.clearLayersAndRestore()
        let clearedStatus = await h.engine.status()
        #expect(clearedStatus.phase == .idle)
        #expect(clearedStatus.lastErrorMessage == nil)

        await h.engine.stop()
    }

    // MARK: - 5. DeviceTransportMonitor

    @Test func deviceTransportMonitorIdempotentStartStopAndStreamCleanup() async throws {
        func makeMonitorAndStreams() async throws -> (AsyncStream<TransportEvent>, AsyncStream<TransportEvent>) {
            let m = DeviceTransportMonitor()
            // stop() before start() is safe
            m.stop()

            let stream1 = m.events()
            let stream2 = m.events()

            // Cancel stream2 early via Task cancellation to test onTermination cleanup
            let canceledTask = Task {
                for await _ in stream2 {
                    break
                }
            }
            await canceledTask.value

            do {
                try m.start()
                try m.start() // idempotent
                m.stop()
                m.stop() // idempotent
                try m.start() // restartable
                m.stop()
            } catch YogoHIDError.managerOpen {
                // In restricted sandbox environments IOHIDManagerOpen may return an error;
                // idempotent stop() after failed start() must still be safe.
                m.stop()
            }
            return (stream1, stream2)
        }

        // Releasing monitor triggers deinit -> stop() -> worker.stop() -> finishes remaining continuations.
        let (stream1, _) = try await makeMonitorAndStreams()
        let finished = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                var count = 0
                for await _ in stream1 {
                    count += 1
                }
                return count >= 1
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return false
            }
            let result = await group.next() ?? false
            group.cancelAll()
            return result
        }
        #expect(finished)
    }

    @Test func unclosedHIDSessionAndUnstoppedTransportMonitorDeinitSafety() async {
        // Instantiate and drop HIDSession instances without calling open() or close()
        // (never touches physical hardware or sends HID packets).
        for _ in 0..<10 {
            let wired = HIDSession(transport: .wired)
            let wireless = HIDSession(transport: .wireless)
            #expect(!wired.isRemoved)
            #expect(!wireless.isRemoved)
        }

        // Instantiate and drop DeviceTransportMonitor without calling stop(),
        // verifying deinit cleanly stops the worker and finishes any active event stream.
        func makeUnstoppedMonitorStream() -> AsyncStream<TransportEvent> {
            let monitor = DeviceTransportMonitor()
            let stream = monitor.events()
            do {
                try monitor.start()
            } catch {
                // Sandbox may disallow IOHIDManagerOpen; deinit without stop() must still be safe.
            }
            return stream
        }

        let stream = makeUnstoppedMonitorStream()
        let finished = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                var sawInitial = false
                for await event in stream {
                    if case .initial = event {
                        sawInitial = true
                    }
                }
                return sawInitial
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return false
            }
            let result = await group.next() ?? false
            group.cancelAll()
            return result
        }
        #expect(finished)
    }
}
