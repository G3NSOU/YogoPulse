import Foundation
import os
import Testing
import YogoCore
import YogoHID

private func makeValidInfo39() -> [UInt8] {
    var payload = [UInt8](repeating: 0, count: 39)
    payload[0] = 0xAA
    payload[1] = 0xBB
    payload[2] = 0x3B
    payload[3] = 0x37
    payload[4] = 0x9B
    payload[5] = 0x11
    payload[6] = 0x26
    payload[7] = 0x01
    payload[8] = 0x03
    payload[14] = 1
    payload[33] = 6
    payload[34] = 6
    payload[37] = 1
    return payload
}

private final class Stage2MockSession: HIDTransportSession, @unchecked Sendable {
    struct State {
        var config64: [UInt8]
        var customBacklight384: [UInt8]
        var dotMatrix108: [UInt8]
        var openCount = 0
        var closeCount = 0
        var configReads: [(offset: Int, length: Int)] = []
        var configWrites: [(offset: Int, length: Int)] = []
        var backlightWrites: [(offset: Int, length: Int)] = []
        var dotWrites: [(offset: Int, length: Int)] = []
        var corruptNextCommandReadBack: UInt8?
        var transientReadFailuresRemaining: Int = 0
        var failReadCommand: UInt8?
        var commands: [UInt8] = []
    }

    let transport: YogoTransport
    private let state: OSAllocatedUnfairLock<State>

    init(
        transport: YogoTransport,
        config64: [UInt8]? = nil,
        corruptNextCommandReadBack: UInt8? = nil,
        failReadCommand: UInt8? = nil,
        transientReadFailuresRemaining: Int = 0
    ) {
        self.transport = transport
        var cfg = config64 ?? [UInt8]((0..<64).map { UInt8($0) })
        if config64 == nil {
            cfg[1] = 1; cfg[2] = 4; cfg[3] = 90; cfg[4] = 3
            cfg[29] = 1; cfg[30] = 5; cfg[31] = 90; cfg[32] = 3
            cfg[38] = 1; cfg[39] = 1; cfg[42] = 2
            cfg[46] = 0xB4; cfg[47] = 0x00; cfg[48] = 0x00
        }
        var bl = [UInt8](repeating: 0, count: 384)
        bl[350] = 0xAA; bl[383] = 0xBB
        let dot = [UInt8]((0..<108).map { UInt8($0) })
        self.state = OSAllocatedUnfairLock(initialState: State(
            config64: cfg,
            customBacklight384: bl,
            dotMatrix108: dot,
            corruptNextCommandReadBack: corruptNextCommandReadBack,
            transientReadFailuresRemaining: transientReadFailuresRemaining,
            failReadCommand: failReadCommand
        ))
    }

    var isRemoved: Bool { false }
    var config64: [UInt8] { state.withLock { $0.config64 } }
    var customBacklight384: [UInt8] { state.withLock { $0.customBacklight384 } }
    var dotMatrix108: [UInt8] { state.withLock { $0.dotMatrix108 } }
    var configReads: [(offset: Int, length: Int)] { state.withLock { $0.configReads } }
    var configWrites: [(offset: Int, length: Int)] { state.withLock { $0.configWrites } }
    var backlightWrites: [(offset: Int, length: Int)] { state.withLock { $0.backlightWrites } }
    var dotWrites: [(offset: Int, length: Int)] { state.withLock { $0.dotWrites } }
    var commands: [UInt8] { state.withLock { $0.commands } }

    func open() throws { state.withLock { $0.openCount += 1 } }
    func close() { state.withLock { $0.closeCount += 1 } }

    func deviceIdentity(info: YogoDeviceInfo) -> HIDDeviceIdentity {
        HIDDeviceIdentity(
            transport: transport,
            vendorID: info.vendorID,
            productID: info.productID,
            firmwareVersion: info.firmwareVersion,
            serialNumber: "MOCK-STAGE2",
            locationID: 777
        )
    }

    @discardableResult
    func request(command: UInt8, offset: Int, length: Int, payload: [UInt8]) throws -> [UInt8] {
        state.withLock { s in
            s.commands.append(command)
            switch command {
            case 0x14:
                s.configReads.append((offset, length))
                return Array(s.config64[offset..<min(s.config64.count, offset + length)])
            case 0x15:
                s.configWrites.append((offset, length))
                if offset + payload.count <= s.config64.count {
                    s.config64.replaceSubrange(offset..<(offset + payload.count), with: payload)
                }
            case 0x23:
                s.backlightWrites.append((offset, length))
                if offset + payload.count <= s.customBacklight384.count {
                    s.customBacklight384.replaceSubrange(offset..<(offset + payload.count), with: payload)
                }
            case 0x3B:
                s.dotWrites.append((offset, length))
                if offset + payload.count <= s.dotMatrix108.count {
                    s.dotMatrix108.replaceSubrange(offset..<(offset + payload.count), with: payload)
                }
            case 0x2E:
                s.config64[2] = 0
            case 0x3C:
                s.config64[30] = 0
            default:
                break
            }
            return []
        }
    }

    func requestRaw(command: UInt8, offset: Int, length: Int, payload: [UInt8], minimumPayloadCount: Int) throws -> [UInt8] {
        [UInt8](repeating: 0, count: minimumPayloadCount)
    }

    func read(command: UInt8, count: Int) throws -> [UInt8] {
        try state.withLock { s in
            s.commands.append(command)
            if command == s.failReadCommand && s.transientReadFailuresRemaining > 0 && (command != 0x3A || !s.dotWrites.isEmpty) && (command != 0x22 || !s.backlightWrites.isEmpty) {
                s.transientReadFailuresRemaining -= 1
                throw YogoHIDError.timeout(command)
            }
            switch command {
            case 0x12:
                return makeValidInfo39()
            case 0x14:
                s.configReads.append((0, count))
                if s.corruptNextCommandReadBack == 0x14 && !s.configWrites.isEmpty {
                    s.corruptNextCommandReadBack = nil
                    var bad = Array(s.config64.prefix(count))
                    bad[38] ^= 0xFF
                    return bad
                }
                return Array(s.config64.prefix(count))
            case 0x22:
                if s.corruptNextCommandReadBack == 0x22 && !s.backlightWrites.isEmpty {
                    s.corruptNextCommandReadBack = nil
                    var bad = Array(s.customBacklight384.prefix(count))
                    bad[0] ^= 0xFF
                    return bad
                }
                return Array(s.customBacklight384.prefix(count))
            case 0x3A:
                if s.corruptNextCommandReadBack == 0x3A && !s.dotWrites.isEmpty {
                    s.corruptNextCommandReadBack = nil
                    var bad = Array(s.dotMatrix108.prefix(count))
                    bad[0] ^= 0xFF
                    return bad
                }
                return Array(s.dotMatrix108.prefix(count))
            default:
                return [UInt8](repeating: 0, count: count)
            }
        }
    }
}

private final class Stage2NoopLifecycle: SystemLifecycleObserving, @unchecked Sendable {
    func start(handler: @escaping @Sendable (SystemLifecycleEvent) -> Void) {}
    func stop() {}
}

private final class Stage2StaticMonitor: DeviceTransportMonitoring, @unchecked Sendable {
    var currentTransports: [YogoTransport]
    init(_ transports: [YogoTransport]) { self.currentTransports = transports }
    func start() throws {}
    func stop() {}
    func events() -> AsyncStream<TransportEvent> {
        let initial = currentTransports
        return AsyncStream { cont in
            cont.yield(.initial(initial))
            cont.finish()
        }
    }
}

@Suite("v1.3.0 Onboard Persistence Transactions & Engine Integration Tests")
struct OnboardSettingsTransactionTests {
    @Test("OnboardSettingsTransaction handles wired 56+8, wireless 24+24+16, backup, mismatch rollback & restore")
    func settingsTransactionWiredWirelessAndRollback() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogo-onboard-tx-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Wired 56+8 write & verify
        let wired = Stage2MockSession(transport: .wired)
        let originalWired = wired.config64
        let resWired = try OnboardSettingsTransaction.apply(
            session: wired,
            patch: OnboardSettingsPatch(lowLatencyEnabled: true, sleepTimeoutSeconds: 600),
            backupDirectory: dir,
            maxVerifyPolls: 1,
            sleepAction: { _ in }
        )
        #expect(wired.configWrites.map(\.length) == [56, 8])
        #expect(wired.config64[42] == 0)
        #expect(resWired.settings.sleepTimeoutSeconds == 600)
        #expect(resWired.appliedBytes[58...63] == originalWired[58...63])
        #expect(FileManager.default.fileExists(atPath: resWired.latestBackupURL.path))

        // Restore wired back to original
        _ = try OnboardSettingsTransaction.restore(
            session: wired,
            originalBytes: originalWired,
            maxVerifyPolls: 1,
            sleepAction: { _ in }
        )
        #expect(wired.config64 == originalWired)

        // Wireless 24+24+16 write & mismatch rollback
        let wireless = Stage2MockSession(transport: .wireless, corruptNextCommandReadBack: 0x14)
        let origWireless = wireless.config64
        #expect(throws: OnboardSettingsError.self) {
            try OnboardSettingsTransaction.apply(
                session: wireless,
                patch: OnboardSettingsPatch(sixKeyRolloverEnabled: true),
                backupDirectory: dir,
                maxVerifyPolls: 1,
                sleepAction: { _ in }
            )
        }
        // Rollback wrote original 24+24+16 after mismatch
        #expect(wireless.configWrites.map(\.length) == [24, 24, 16, 24, 24, 16])
        #expect(wireless.config64 == origWireless)
    }

    @Test("Custom backlight 0x23 preserves trailing 132B and dot matrix 0x3B fragments & rolls back cleanly")
    func customBacklightAndDotMatrixTransactions() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogo-media-tx-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let wired = Stage2MockSession(transport: .wired)
        let origBL = wired.customBacklight384
        let keys = (0..<84).map { i in RGBColor(red: UInt8(i), green: 99, blue: 150) }
        let blResult = try OnboardCustomBacklightTransaction.apply(
            session: wired,
            keys: keys,
            backupDirectory: dir
        )
        #expect(wired.customBacklight384[350] == 0xAA && wired.customBacklight384[383] == 0xBB)
        #expect(FileManager.default.fileExists(atPath: blResult.latestBackupURL.path))
        let existingLatestData = try Data(contentsOf: blResult.latestBackupURL)
        let liveKeys = (0..<84).map { _ in RGBColor(red: 10, green: 20, blue: 30) }
        _ = try OnboardCustomBacklightTransaction.apply(
            session: wired,
            keys: liveKeys,
            backupDirectory: dir,
            saveBackup: false
        )
        #expect(try Data(contentsOf: blResult.latestBackupURL) == existingLatestData)
        #expect(wired.customBacklight384[0] == 10 && wired.customBacklight384[1] == 20 && wired.customBacklight384[2] == 30)
        try OnboardCustomBacklightTransaction.restore(session: wired, original384: origBL)
        #expect(wired.customBacklight384 == origBL)

        let wireless = Stage2MockSession(transport: .wireless)
        let pixels = (0..<36).map { i in RGBColor(red: UInt8(i * 4), green: 128, blue: 255) }
        let dotResult = try OnboardDotMatrixTransaction.apply(
            session: wireless,
            pixels: pixels,
            backupDirectory: dir
        )
        #expect(wireless.dotWrites.map(\.length) == [24, 24, 24, 24, 12])
        #expect(FileManager.default.fileExists(atPath: dotResult.latestBackupURL.path))

        // Corrupt read-back triggers rollback on 0x3B
        let wirelessBad = Stage2MockSession(transport: .wireless, corruptNextCommandReadBack: 0x3A)
        let origDot = wirelessBad.dotMatrix108
        #expect(throws: OnboardSettingsError.self) {
            try OnboardDotMatrixTransaction.apply(
                session: wirelessBad,
                pixels: pixels,
                backupDirectory: dir,
                maxVerifyPolls: 1,
                sleepAction: { _ in }
            )
        }
        #expect(wirelessBad.dotMatrix108 == origDot)

        // Transient 0x3A timeouts during Flash commit settle cleanly on subsequent verify poll without rollback.
        let wirelessSettle = Stage2MockSession(
            transport: .wireless,
            failReadCommand: 0x3A,
            transientReadFailuresRemaining: 2
        )
        let settled = try OnboardDotMatrixTransaction.apply(
            session: wirelessSettle,
            pixels: pixels,
            backupDirectory: dir,
            maxVerifyPolls: 6,
            pollInterval: 0,
            sleepAction: { _ in }
        )
        #expect(wirelessSettle.dotMatrix108 == settled.applied108)
    }

    @Test("LightingEngine stops active stream before onboard write, supports pause, and applies wireless tier FPS")
    func engineWriteTransactionAndWirelessTier() async throws {
        let session = Stage2MockSession(transport: .wireless)
        let recoveryStore = InMemoryRecoveryStore()
        let lock = MockDeviceLock()
        let clock = MockTimeClock()
        let sleepClock = MockSleepClock()
        let engine = LightingEngine(
            initialTransport: .wireless,
            transportMonitor: Stage2StaticMonitor([.wireless]),
            recoveryStore: recoveryStore,
            deviceLock: lock,
            lifecycleObserver: Stage2NoopLifecycle(),
            sessionFactory: { _ in session },
            nowProvider: { clock.now },
            uptimeProvider: { clock.uptime },
            sleepClock: { try await sleepClock.sleep(for: $0) },
            streamRefreshInterval: nil
        )
        await engine.start()
        await engine.setWirelessSmoothnessTier(.adaptive)

        let anim = try LightingBuiltInPresets.makeStarterTemplate(name: "test", includeBacklight: false)
        await engine.upsertLayer(EngineLayerSpec(id: "live", priority: .aiWorking, content: .animation(anim, framesPerSecond: 20.0), startedAt: clock.now))
        #expect(await engine.status().phase == .active)

        // Balanced tier unlocks 12 FPS on wireless dot-only animation.
        await engine.setWirelessSmoothnessTier(.balanced)
        let delay = try await sleepClock.waitUntilScheduled()
        #expect(delay <= (1.0 / 12.0) + 0.01)

        // Write transaction ends active stream before acquiring lock & running write, then resumes when unpaused.
        let ran = OSAllocatedUnfairLock(initialState: false)
        let result = try await engine.performOnboardWriteTransaction(transport: .wireless, pauseResumeAfter: false) {
            ran.withLock { $0 = true }
            return 42
        }
        #expect(result == 42)
        #expect(ran.withLock { $0 })
        #expect(await engine.status().phase == .active)

        // Pause-for-onboard-preview stops streaming and keeps engine idle.
        await engine.setStreamingPaused(true)
        #expect(await engine.status().phase == .idle)
        #expect(recoveryStore.record == nil)

        await engine.setStreamingPaused(false)
        #expect(await engine.status().phase == .active)

        await engine.stop()
    }

    @Test("LightingEngine tolerates transient 2.4G 0x3C timeouts, disconnects after repeated failures, skips per-frame disk reads, and gates hidden UI broadcasts")
    func wirelessStabilityResilienceAndMirrorGating() async throws {
        final class CountingRecoveryStore: RecoveryStore, @unchecked Sendable {
            private let lock = OSAllocatedUnfairLock(initialState: (record: Optional<SessionRecoveryRecord>.none, loadCount: 0))
            var loadCount: Int { lock.withLock { $0.loadCount } }
            var record: SessionRecoveryRecord? { lock.withLock { $0.record } }
            func load() throws -> SessionRecoveryRecord? {
                lock.withLock { s in
                    s.loadCount += 1
                    return s.record
                }
            }
            func save(_ record: SessionRecoveryRecord) throws {
                lock.withLock { $0.record = record }
            }
            func clear() throws {
                lock.withLock { $0.record = nil }
            }
        }

        final class TimeoutInjectableSession: HIDTransportSession, @unchecked Sendable {
            private struct S {
                var config64: [UInt8]
                var timeoutsRemainingFor3C: Int = 0
                var pixelRequests: [(offset: Int, length: Int)] = []
            }
            let transport: YogoTransport = .wireless
            private let state: OSAllocatedUnfairLock<S>

            init() {
                var cfg = [UInt8](repeating: 0, count: 64)
                cfg[30] = 5
                self.state = OSAllocatedUnfairLock(initialState: S(config64: cfg))
            }

            var isRemoved: Bool { false }
            var pixelRequests: [(offset: Int, length: Int)] { state.withLock { $0.pixelRequests } }
            func setTimeoutsFor3C(_ count: Int) { state.withLock { $0.timeoutsRemainingFor3C = count } }
            func resetPixelRequests() { state.withLock { $0.pixelRequests.removeAll() } }

            func open() throws {}
            func close() {}
            func deviceIdentity(info: YogoDeviceInfo) -> HIDDeviceIdentity {
                HIDDeviceIdentity(
                    transport: transport,
                    vendorID: info.vendorID,
                    productID: info.productID,
                    firmwareVersion: info.firmwareVersion,
                    serialNumber: "MOCK-TIMEOUT",
                    locationID: 888
                )
            }

            @discardableResult
            func request(command: UInt8, offset: Int, length: Int, payload: [UInt8]) throws -> [UInt8] {
                try state.withLock { s in
                    if command == 0x3C {
                        s.pixelRequests.append((offset, length))
                        if s.timeoutsRemainingFor3C > 0 {
                            s.timeoutsRemainingFor3C -= 1
                            throw YogoHIDError.timeout(0x3C)
                        }
                        s.config64[30] = 0
                    } else if command == 0x14 {
                        return Array(s.config64[offset..<min(s.config64.count, offset + length)])
                    } else if command == 0x15, offset + payload.count <= s.config64.count {
                        s.config64.replaceSubrange(offset..<(offset + payload.count), with: payload)
                    }
                    return []
                }
            }

            func read(command: UInt8, count: Int) throws -> [UInt8] {
                if command == 0x12 { return makeValidInfo39() }
                if command == 0x14 { return state.withLock { Array($0.config64.prefix(count)) } }
                return [UInt8](repeating: 0, count: count)
            }
        }

        let session = TimeoutInjectableSession()
        let recoveryStore = CountingRecoveryStore()
        let clock = MockTimeClock()
        let sleepClock = MockSleepClock()
        let engine = LightingEngine(
            initialTransport: .wireless,
            transportMonitor: Stage2StaticMonitor([.wireless]),
            recoveryStore: recoveryStore,
            deviceLock: MockDeviceLock(),
            lifecycleObserver: Stage2NoopLifecycle(),
            sessionFactory: { _ in session },
            nowProvider: { clock.now },
            uptimeProvider: { clock.uptime },
            sleepClock: { try await sleepClock.sleep(for: $0) },
            streamRefreshInterval: nil
        )
        await engine.start()
        await engine.setWirelessSmoothnessTier(.adaptive)

        let emittedCount = OSAllocatedUnfairLock(initialState: 0)
        let stream = await engine.statusStream()
        let observer = Task {
            for await _ in stream {
                emittedCount.withLock { $0 += 1 }
            }
        }
        defer { observer.cancel() }

        // Re-create a clear 2-frame looping pixel animation so every 0.1s step differs.
        let frameA = try LightingFrame(pixels: Array(repeating: RGBColor(red: 0, green: 200, blue: 255), count: 36))
        let frameB = try LightingFrame(pixels: Array(repeating: RGBColor(red: 255, green: 120, blue: 0), count: 36))
        let anim = try LightingAnimation(
            name: "wireless-anim",
            duration: 0.2,
            loops: true,
            interpolation: .step,
            keyframes: [
                LightingKeyframe(time: 0.0, frame: frameA),
                LightingKeyframe(time: 0.1, frame: frameB)
            ]
        )
        await engine.upsertLayer(EngineLayerSpec(id: "live", priority: .aiWorking, content: .animation(anim, framesPerSecond: 12.0), startedAt: clock.now))
        #expect(await engine.status().phase == .active)

        let loadsAfterStart = recoveryStore.loadCount
        // Disable live mirror and advance several frames: no extra disk recovery loads or redundant UI broadcasts.
        await engine.setLiveFrameMirrorEnabled(false)
        try? await Task.sleep(for: .milliseconds(25))
        let emittedBeforeFrames = emittedCount.withLock { $0 }

        for _ in 0..<4 {
            clock.advance(by: 0.1)
            _ = try await sleepClock.waitUntilScheduled()
            try sleepClock.fireNext()
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(recoveryStore.loadCount == loadsAfterStart)
        let emittedAfterHiddenFrames = emittedCount.withLock { $0 }
        #expect(emittedAfterHiddenFrames == emittedBeforeFrames)

        // Re-enabling live mirror immediately emits the latest frame snapshot.
        await engine.setLiveFrameMirrorEnabled(true)
        try? await Task.sleep(for: .milliseconds(25))
        #expect(emittedCount.withLock { $0 } > emittedAfterHiddenFrames)

        // Single/double transient 0x3C timeouts keep the session alive and resend a full frame on recovery.
        session.resetPixelRequests()
        session.setTimeoutsFor3C(2)
        clock.advance(by: 0.1)
        _ = try await sleepClock.waitUntilScheduled()
        try sleepClock.fireNext()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await engine.status().phase == .active)
        #expect(await engine.status().wirelessAdaptive?.transientDropCount == 1)

        clock.advance(by: 0.08)
        _ = try await sleepClock.waitUntilScheduled()
        try sleepClock.fireNext()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await engine.status().phase == .active)

        // Recovery frame after clearing timeouts resets diff baseline (sends offset 0 full frame) and stays active.
        session.resetPixelRequests()
        clock.advance(by: 0.08)
        _ = try await sleepClock.waitUntilScheduled()
        try sleepClock.fireNext()
        try? await Task.sleep(for: .milliseconds(25))
        #expect(await engine.status().phase == .active)
        #expect(session.pixelRequests.contains(where: { $0.offset == 0 && $0.length == 24 }))

        // Five consecutive 0x3C timeouts safely tear down into recoveryPending.
        session.setTimeoutsFor3C(10)
        for _ in 0..<5 {
            clock.advance(by: 0.08)
            _ = try await sleepClock.waitUntilScheduled()
            try sleepClock.fireNext()
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(await engine.status().phase == .recoveryPending)
        #expect(recoveryStore.record != nil)

        await engine.stop()
    }
}
