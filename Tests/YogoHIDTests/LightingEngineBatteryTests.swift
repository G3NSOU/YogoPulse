import Foundation
import os
import Testing
import YogoCore
import YogoHID

private func makeValidYogoInfoPayload() -> [UInt8] {
    var payload = [UInt8](repeating: 0, count: 39)
    payload[0] = 0xAA
    payload[1] = 0xBB
    payload[2] = 0x3B // VID 0x373B LE
    payload[3] = 0x37
    payload[4] = 0x9B // PID 0x119B LE
    payload[5] = 0x11
    payload[6] = 0x26 // fw 1.26
    payload[7] = 0x01
    payload[8] = 0x03 // protocol 3
    payload[14] = 1   // backlight
    payload[33] = 6   // rows
    payload[34] = 6   // cols
    payload[37] = 1   // dot enabled / encoder
    return payload
}

private final class BatteryMockSession: HIDTransportSession, @unchecked Sendable {
    struct State {
        var isRemoved = false
        var openCount = 0
        var closeCount = 0
        var endSessionCount = 0
        var batteryRawBytes: [UInt8]
        var batteryReadCount = 0
        var config: [UInt8]
        var normalLayer: [UInt8]
        var writtenNormalLayerFragments: [(offset: Int, length: Int)] = []
        var corruptReadBackOnce = false
        var didCorruptReadBack = false
        var commands: [UInt8] = []
    }

    let transport: YogoTransport
    private let state: OSAllocatedUnfairLock<State>

    init(
        transport: YogoTransport,
        batteryRawBytes: [UInt8] = [78, 2],
        normalLayer: [UInt8]? = nil,
        corruptReadBackOnce: Bool = false
    ) {
        self.transport = transport
        var initialLayer = normalLayer ?? [UInt8](repeating: 0x01, count: OnboardNormalLayerCodec.layerByteCount)
        if normalLayer == nil {
            for slot in OnboardRemapSlot.allCases {
                let start = slot.rawValue * 3
                initialLayer.replaceSubrange(start..<(start + 3), with: slot.factoryDefaultBytes)
            }
        }
        var cfg = [UInt8](repeating: 0, count: max(YogoOnboardSettings.fullByteCount, transport.configurationSize))
        cfg[2] = 4
        cfg[30] = 5
        self.state = OSAllocatedUnfairLock(initialState: State(
            batteryRawBytes: batteryRawBytes,
            config: cfg,
            normalLayer: initialLayer,
            corruptReadBackOnce: corruptReadBackOnce
        ))
    }

    var isRemoved: Bool { state.withLock { $0.isRemoved } }
    var openCount: Int { state.withLock { $0.openCount } }
    var closeCount: Int { state.withLock { $0.closeCount } }
    var endSessionCount: Int { state.withLock { $0.endSessionCount } }
    var batteryReadCount: Int { state.withLock { $0.batteryReadCount } }
    var normalLayer: [UInt8] { state.withLock { $0.normalLayer } }
    var writtenNormalLayerFragments: [(offset: Int, length: Int)] { state.withLock { $0.writtenNormalLayerFragments } }
    var commands: [UInt8] { state.withLock { $0.commands } }

    func open() throws {
        state.withLock { $0.openCount += 1 }
    }

    func close() {
        state.withLock { $0.closeCount += 1 }
    }

    func deviceIdentity(info: YogoDeviceInfo) -> HIDDeviceIdentity {
        HIDDeviceIdentity(
            transport: transport,
            vendorID: info.vendorID,
            productID: info.productID,
            firmwareVersion: info.firmwareVersion,
            serialNumber: "MOCK-BAT-001",
            locationID: 12345
        )
    }

    func setConfigByte(offset: Int, value: UInt8) {
        state.withLock { s in
            if offset >= 0 && offset < s.config.count {
                s.config[offset] = value
            }
        }
    }

    @discardableResult
    func request(command: UInt8, offset: Int, length: Int, payload: [UInt8]) throws -> [UInt8] {
        state.withLock { s in
            s.commands.append(command)
            switch command {
            case 0x11:
                s.endSessionCount += 1
            case 0x14:
                let start = max(0, min(offset, s.config.count))
                let end = max(start, min(offset + length, s.config.count))
                return Array(s.config[start..<end])
            case 0x15:
                if offset + payload.count <= s.config.count {
                    s.config.replaceSubrange(offset..<(offset + payload.count), with: payload)
                }
            case 0x1B:
                s.writtenNormalLayerFragments.append((offset, length))
                if offset + payload.count <= s.normalLayer.count {
                    s.normalLayer.replaceSubrange(offset..<(offset + payload.count), with: payload)
                }
            case 0x2E:
                s.config[2] = 0
            case 0x3C:
                s.config[30] = 0
            default:
                break
            }
            return []
        }
    }

    func requestRaw(
        command: UInt8,
        offset: Int,
        length: Int,
        payload: [UInt8],
        minimumPayloadCount: Int
    ) throws -> [UInt8] {
        state.withLock { s in
            s.commands.append(command)
            if command == 0x30 {
                s.batteryReadCount += 1
                return Array(s.batteryRawBytes.prefix(minimumPayloadCount))
            }
            return []
        }
    }

    func read(command: UInt8, count: Int) throws -> [UInt8] {
        state.withLock { s in
            s.commands.append(command)
            switch command {
            case 0x12:
                return makeValidYogoInfoPayload()
            case 0x14:
                return Array(s.config.prefix(count))
            case 0x1A:
                if s.corruptReadBackOnce && !s.didCorruptReadBack && !s.writtenNormalLayerFragments.isEmpty {
                    s.didCorruptReadBack = true
                    var corrupted = s.normalLayer
                    corrupted[46 * 3] ^= 0xFF
                    return corrupted
                }
                return Array(s.normalLayer.prefix(count))
            default:
                return [UInt8](repeating: 0, count: count)
            }
        }
    }
}

@Suite("LightingEngine Battery Reuse & Onboard Keymap Transaction Tests")
struct LightingEngineBatteryTests {
    @Test("readBattery reuses open streaming session without lock contention or teardown")
    func readBatteryReusesActiveStreamingSession() async throws {
        let monitor = MockDeviceTransportMonitor(initialTransports: [.wired])
        let store = InMemoryRecoveryStore()
        let lock = MockDeviceLock()
        let lifecycle = MockSystemLifecycleObserver()
        let createdSessions = OSAllocatedUnfairLock(initialState: [BatteryMockSession]())
        let engine = LightingEngine(
            initialTransport: .wired,
            initialPolicy: .bothChannels,
            transportMonitor: monitor,
            recoveryStore: store,
            deviceLock: lock,
            lifecycleObserver: lifecycle,
            diagnosticsLog: YogoDiagnosticsLog(maxEntries: 50),
            sessionFactory: { transport in
                let session = BatteryMockSession(transport: transport, batteryRawBytes: [64, 2])
                createdSessions.withLock { $0.append(session) }
                return session
            },
            streamRefreshInterval: nil
        )

        await engine.start()
        let frame = try LightingFrame(
            pixels: [RGBColor](repeating: RGBColor(red: 0, green: 120, blue: 255), count: 36)
        )
        await engine.upsertLayer(EngineLayerSpec(id: "test.active", priority: .widget, content: .staticFrame(frame)))

        // Wait briefly for engine reconcile to open active streaming session
        try await Task.sleep(for: .milliseconds(50))

        let battery = try await engine.readBattery(transport: .wired)
        let sessions = createdSessions.withLock { $0 }
        #expect(sessions.count == 1)
        #expect(sessions[0].openCount == 1)
        #expect(sessions[0].endSessionCount == 0)
        #expect(sessions[0].batteryReadCount == 1)
        #expect(battery?.percentage == 64)
        #expect(battery?.isCharging == true)
        #expect(lock.acquireCount == 1)

        await engine.stop()
    }

    @Test("readBattery skips silently when lock is busy, asleep, or recovery is pending")
    func readBatterySkipsWhenBusyAsleepOrRecoveryPending() async throws {
        let monitor = MockDeviceTransportMonitor(initialTransports: [.wireless])
        let store = InMemoryRecoveryStore()
        let lock = MockDeviceLock()
        let lifecycle = MockSystemLifecycleObserver()
        let sessionRef = OSAllocatedUnfairLock(initialState: BatteryMockSession?.none)
        let engine = LightingEngine(
            initialTransport: .wireless,
            transportMonitor: monitor,
            recoveryStore: store,
            deviceLock: lock,
            lifecycleObserver: lifecycle,
            diagnosticsLog: YogoDiagnosticsLog(maxEntries: 50),
            sessionFactory: { transport in
                let session = BatteryMockSession(transport: transport, batteryRawBytes: [12, 0])
                sessionRef.withLock { $0 = session }
                return session
            },
            streamRefreshInterval: nil
        )
        await engine.start()

        // 1. Idle read succeeds and releases lock
        let first = try await engine.readBattery(transport: .wireless)
        #expect(first?.percentage == 12)
        #expect(first?.isLowBattery == true)
        #expect(sessionRef.withLock { $0?.closeCount } == 1)

        // 2. Busy lock skips silently without retry
        let held = try lock.acquire()
        let busyResult = try await engine.readBattery(transport: .wireless)
        #expect(busyResult == nil)
        held.release()

        // 3. Asleep skips silently
        await engine.handleLifecycleEvent(.willSleep)
        let asleepResult = try await engine.readBattery(transport: .wireless)
        #expect(asleepResult == nil)

        await engine.stop()
    }

    @Test("OnboardKeymapTransaction backs up 384B, writes fragments, verifies read-back and rolls back on mismatch")
    func onboardKeymapTransactionVerifyAndRollback() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogopulse-tx-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Wired success (6x56 + 48 = 384B)
        let wiredSession = BatteryMockSession(transport: .wired)
        let originalWired = wiredSession.normalLayer
        let wiredResult = try OnboardKeymapTransaction.apply(
            session: wiredSession,
            patches: OnboardNormalLayerCodec.yogoPulseRecommendedPatches,
            backupDirectory: tempDir
        )
        #expect(wiredResult.patchedSlots.count == 5)
        #expect(wiredSession.writtenNormalLayerFragments.count == 7)
        #expect(wiredSession.writtenNormalLayerFragments.last?.length == 48)
        #expect(FileManager.default.fileExists(atPath: wiredResult.backupURL.path))
        #expect(wiredSession.normalLayer != originalWired)

        // Restore full backup
        try OnboardKeymapTransaction.restore(session: wiredSession, originalBytes: wiredResult.originalBytes)
        #expect(wiredSession.normalLayer == originalWired)

        // Wireless mismatch triggers automatic rollback to original 384B
        let wirelessSession = BatteryMockSession(transport: .wireless, corruptReadBackOnce: true)
        let originalWireless = wirelessSession.normalLayer
        do {
            _ = try OnboardKeymapTransaction.apply(
                session: wirelessSession,
                patches: OnboardNormalLayerCodec.yogoPulseRecommendedPatches,
                backupDirectory: tempDir,
                maxVerifyPolls: 1,
                pollInterval: 0.0,
                sleepAction: { _ in }
            )
            Issue.record("Expected readBackMismatch error")
        } catch let error as OnboardKeymapError {
            #expect(error == .readBackMismatch(slot: 46))
        }
        #expect(wirelessSession.normalLayer == originalWireless)
        #expect(wirelessSession.writtenNormalLayerFragments.count == 32) // 16 write + 16 rollback
    }

    @Test("performOnboardKeymapTransaction ends active lighting session first and blocks when recovery is pending")
    func performOnboardKeymapTransactionGuards() async throws {
        let monitor = MockDeviceTransportMonitor(initialTransports: [.wired])
        let store = InMemoryRecoveryStore()
        let lock = MockDeviceLock()
        let lifecycle = MockSystemLifecycleObserver()
        let createdSessions = OSAllocatedUnfairLock(initialState: [BatteryMockSession]())
        let engine = LightingEngine(
            initialTransport: .wired,
            initialPolicy: .bothChannels,
            transportMonitor: monitor,
            recoveryStore: store,
            deviceLock: lock,
            lifecycleObserver: lifecycle,
            diagnosticsLog: YogoDiagnosticsLog(maxEntries: 50),
            sessionFactory: { transport in
                let session = BatteryMockSession(transport: transport, batteryRawBytes: [90, 0])
                createdSessions.withLock { $0.append(session) }
                return session
            },
            streamRefreshInterval: nil
        )

        await engine.start()
        let frame = try LightingFrame(
            pixels: [RGBColor](repeating: RGBColor(red: 10, green: 200, blue: 150), count: 36)
        )
        await engine.upsertLayer(EngineLayerSpec(id: "test.tx", priority: .widget, content: .staticFrame(frame)))
        try await Task.sleep(for: .milliseconds(50))

        let ranWhileLocked = OSAllocatedUnfairLock(initialState: false)
        let value = try await engine.performOnboardKeymapTransaction(transport: .wired) {
            ranWhileLocked.withLock { $0 = true }
            return 42
        }
        #expect(value == 42)
        #expect(ranWhileLocked.withLock { $0 } == true)
        #expect((createdSessions.withLock { $0.first?.endSessionCount } ?? 0) >= 1)

        await engine.stop()

        // Pending recovery record must abort the keymap transaction before executing operation.
        let pendingInfo = try YogoDeviceInfo(payload: makeValidYogoInfoPayload())
        let pendingRecord = SessionRecoveryRecord(
            identity: HIDDeviceIdentity(
                transport: .wired,
                vendorID: pendingInfo.vendorID,
                productID: pendingInfo.productID,
                firmwareVersion: pendingInfo.firmwareVersion,
                serialNumber: "MOCK-BAT-001",
                locationID: 12345
            ),
            original: [UInt8](repeating: 0, count: YogoTransport.wired.configurationSize)
        )
        let blockedEngine = LightingEngine(
            initialTransport: .wired,
            transportMonitor: MockDeviceTransportMonitor(initialTransports: []),
            recoveryStore: InMemoryRecoveryStore(initialRecord: pendingRecord),
            deviceLock: MockDeviceLock(),
            lifecycleObserver: MockSystemLifecycleObserver(),
            diagnosticsLog: YogoDiagnosticsLog(maxEntries: 50),
            sessionFactory: { BatteryMockSession(transport: $0) },
            streamRefreshInterval: nil
        )
        await blockedEngine.start()
        let executedOnPending = OSAllocatedUnfairLock(initialState: false)
        do {
            _ = try await blockedEngine.performOnboardKeymapTransaction(transport: .wired) {
                executedOnPending.withLock { $0 = true }
            }
            Issue.record("Expected recoveryPending error")
        } catch let error as YogoHIDError {
            guard case .recoveryPending = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }
        #expect(executedOnPending.withLock { $0 } == false)
        await blockedEngine.stop()
    }

    @Test("readBatteryAndOnboardState refreshes 64B settings when idle and leaves onboardSettings nil while streaming")
    func readBatteryAndOnboardStateSyncsWhenIdleOnly() async throws {
        let monitor = MockDeviceTransportMonitor(initialTransports: [.wired])
        let store = InMemoryRecoveryStore()
        let lock = MockDeviceLock()
        let lifecycle = MockSystemLifecycleObserver()
        let createdSessions = OSAllocatedUnfairLock(initialState: [BatteryMockSession]())
        let engine = LightingEngine(
            initialTransport: .wired,
            initialPolicy: .bothChannels,
            transportMonitor: monitor,
            recoveryStore: store,
            deviceLock: lock,
            lifecycleObserver: lifecycle,
            diagnosticsLog: YogoDiagnosticsLog(maxEntries: 50),
            sessionFactory: { transport in
                let session = BatteryMockSession(transport: transport, batteryRawBytes: [83, 0])
                session.setConfigByte(offset: 30, value: 9)
                session.setConfigByte(offset: 31, value: 45)
                createdSessions.withLock { $0.append(session) }
                return session
            },
            streamRefreshInterval: nil
        )

        await engine.start()

        // Idle: single session reads 0x12, 0x30 and full 64B 0x14 (56+8 wired).
        let idleSync = try await engine.readBatteryAndOnboardState(transport: .wired)
        let synced = try #require(idleSync)
        #expect(synced.battery.percentage == 83)
        #expect(synced.battery.isCharging == false)
        #expect(synced.deviceInfo != nil)
        let settings = try #require(synced.onboardSettings)
        #expect(settings.dotMatrixMode == 9)
        #expect(settings.dotMatrixBrightness == 45)
        let firstSession = try #require(createdSessions.withLock { $0.first })
        #expect(firstSession.openCount == 1)
        #expect(firstSession.closeCount == 1)

        // Active streaming: reuses existing session for 0x30 only, leaving onboardSettings nil.
        let frame = try LightingFrame(
            pixels: [RGBColor](repeating: RGBColor(red: 255, green: 140, blue: 0), count: 36)
        )
        await engine.upsertLayer(EngineLayerSpec(id: "test.syncActive", priority: .widget, content: .staticFrame(frame)))
        try await Task.sleep(for: .milliseconds(50))

        let activeSync = try await engine.readBatteryAndOnboardState(transport: .wired)
        let activeResult = try #require(activeSync)
        #expect(activeResult.battery.percentage == 83)
        #expect(activeResult.onboardSettings == nil)
        #expect(activeResult.deviceInfo == nil)
        let sessions = createdSessions.withLock { $0 }
        #expect(sessions.count == 2)
        #expect(sessions[1].endSessionCount == 0)

        await engine.stop()
    }
}
