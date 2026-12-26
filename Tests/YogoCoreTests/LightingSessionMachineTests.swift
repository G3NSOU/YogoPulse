import Foundation
import Testing
import YogoCore

private final class InMemoryRecoveryStore: RecoveryStore {
    var record: SessionRecoveryRecord?

    func load() throws -> SessionRecoveryRecord? { record }
    func save(_ record: SessionRecoveryRecord) throws { self.record = record }
    func clear() throws { record = nil }
}

private final class MockHIDSession: HIDTransportSession {
    struct RecordedRequest: Equatable {
        let command: UInt8
        let offset: Int
        let length: Int
    }

    let transport: YogoTransport
    var isRemoved = false
    var identity: HIDDeviceIdentity
    var config: [UInt8]
    var simulateModeSideEffects = true
    var externalMutationAfterStop = false
    var failCommand: (command: UInt8, error: Error)?
    var requests: [RecordedRequest] = []
    var openCount = 0
    var closeCount = 0
    var configReadCount = 0
    var configWriteCount = 0
    var keepaliveCount = 0
    var pixelPackets = 0
    var keyPackets = 0
    var completionPacketSeen = false
    private var readPollsAfterWrite = 0

    init(transport: YogoTransport, serial: String = "YOGO-TEST-01", config: [UInt8]? = nil) {
        self.transport = transport
        self.identity = HIDDeviceIdentity(
            transport: transport,
            vendorID: YogoTransport.vendorID,
            productID: YogoTransport.wired.productID,
            firmwareVersion: "1.26",
            serialNumber: serial,
            locationID: 0x1000
        )
        var initial = config ?? [UInt8](repeating: 0, count: transport.configurationSize)
        initial[2] = 6
        initial[30] = 5
        self.config = initial
    }

    func open() throws {
        guard !isRemoved else { throw LightingSessionError.unavailable(transport) }
        openCount += 1
    }

    func close() {
        closeCount += 1
    }

    func deviceIdentity(info: YogoDeviceInfo) -> HIDDeviceIdentity {
        identity
    }

    @discardableResult
    func request(command: UInt8, offset: Int, length: Int, payload: [UInt8]) throws -> [UInt8] {
        guard !isRemoved else { throw LightingSessionError.unavailable(transport) }
        if let fail = failCommand, fail.command == command {
            throw fail.error
        }
        requests.append(RecordedRequest(command: command, offset: offset, length: length))
        switch command {
        case 0x10:
            keepaliveCount += 1
        case 0x3C:
            pixelPackets += 1
        case 0x2E:
            keyPackets += 1
        case 0x2F:
            if simulateModeSideEffects { config[2] = 4 }
            if externalMutationAfterStop { config[3] = 99 }
        case 0x3D:
            if simulateModeSideEffects { config[30] = 0 }
        case 0x15:
            configWriteCount += 1
            if transport == .wired && offset == 56 && length == 8 {
                completionPacketSeen = true
            } else {
                for (idx, byte) in payload.enumerated() where offset + idx < config.count {
                    config[offset + idx] = byte
                }
            }
            readPollsAfterWrite = 0
        default:
            break
        }
        return []
    }

    func read(command: UInt8, count: Int) throws -> [UInt8] {
        guard !isRemoved else { throw LightingSessionError.unavailable(transport) }
        if command == 0x12 {
            return [0xAA, 0xBB, 0x3B, 0x37, 0x9B, 0x11, 0x26, 0x01, 0x03, 0x01,
                    0, 0x02, 0x80, 0x04, 0x01, 0x15, 0x5A, 0x04, 0x01, 0,
                    0x04, 0x21, 0x5A, 0x04, 0, 0, 0x04, 0x0C, 0x5A, 0x04,
                    0, 0x01, 0x0C, 0x06, 0x06, 0x5A, 0x04, 0x01, 0]
        }
        if command == 0x14 {
            configReadCount += 1
            readPollsAfterWrite += 1
            return Array(config.prefix(count))
        }
        return [UInt8](repeating: 0, count: count)
    }
}

@Test func longLivedSessionReadsSnapshotOnceDeduplicatesStaticFramesAndRestoresOnce() throws {
    let wired = MockHIDSession(transport: .wired)
    let store = InMemoryRecoveryStore()
    let machine = LightingSessionStateMachine(session: wired, recoveryStore: store, sleepAction: { _ in })

    let green = RGBColor(red: 0, green: 180, blue: 0)
    let blue = RGBColor(red: 0, green: 80, blue: 200)
    let frame1 = try LightingFrame(pixels: Array(repeating: green, count: 36), keys: Array(repeating: blue, count: 84))
    let frame2 = try LightingFrame(pixels: Array(repeating: blue, count: 36), keys: Array(repeating: blue, count: 84))

    #expect(try machine.apply(frame: frame1, now: 0) == true)
    #expect(wired.configReadCount == 1)
    let initialPixels = wired.pixelPackets
    let initialKeys = wired.keyPackets

    // Exact duplicate frame transmits zero packets.
    #expect(try machine.apply(frame: frame1, now: 0.5) == false)
    #expect(wired.pixelPackets == initialPixels)
    #expect(wired.keyPackets == initialKeys)

    // Changing only pixels sends only pixel packets (keys untouched).
    #expect(try machine.apply(frame: frame2, now: 1.0) == true)
    #expect(wired.pixelPackets == initialPixels + 2)
    #expect(wired.keyPackets == initialKeys)

    // Keepalive waits until 2s elapse.
    let beforeKeepalive = wired.keepaliveCount
    try machine.sendKeepaliveIfNeeded(now: 1.5)
    #expect(wired.keepaliveCount == beforeKeepalive)
    try machine.sendKeepaliveIfNeeded(now: 2.1)
    #expect(wired.keepaliveCount == beforeKeepalive + 1)

    // Ending restores configuration once (including wired 8-byte completion packet) and clears recovery.
    try machine.endAndRestore()
    #expect(wired.completionPacketSeen)
    #expect(wired.config[2] == 6)
    #expect(wired.config[30] == 5)
    #expect(store.record == nil)
    #expect(!machine.isActive)
}

@Test func skipsConfigWriteWhenFirmwareDidNotAlterModes() throws {
    let wireless = MockHIDSession(transport: .wireless)
    wireless.simulateModeSideEffects = false
    let store = InMemoryRecoveryStore()
    let machine = LightingSessionStateMachine(session: wireless, recoveryStore: store, sleepAction: { _ in })

    let frame = try LightingFrame(pixels: Array(repeating: RGBColor(red: 10, green: 20, blue: 30), count: 36))
    try machine.apply(frame: frame, now: 0)
    try machine.endAndRestore()
    #expect(wireless.configWriteCount == 0)
    #expect(store.record == nil)
}

@Test func externalConfigChangePreservesRecoveryAndRefusesOverwrite() throws {
    let wireless = MockHIDSession(transport: .wireless)
    wireless.externalMutationAfterStop = true
    let store = InMemoryRecoveryStore()
    let machine = LightingSessionStateMachine(session: wireless, recoveryStore: store, sleepAction: { _ in })

    let frame = try LightingFrame(
        pixels: Array(repeating: RGBColor(red: 1, green: 2, blue: 3), count: 36),
        keys: Array(repeating: RGBColor(red: 4, green: 5, blue: 6), count: 84)
    )
    try machine.apply(frame: frame, now: 0)
    #expect(throws: LightingSessionError.self) {
        try machine.endAndRestore()
    }
    #expect(wireless.configWriteCount == 0)
    #expect(wireless.config[3] == 99)
    #expect(store.record != nil)
}

@Test func disconnectTimeoutAndNakPreserveRecoveryRecord() throws {
    let wireless = MockHIDSession(transport: .wireless)
    let store = InMemoryRecoveryStore()
    let machine = LightingSessionStateMachine(session: wireless, recoveryStore: store, sleepAction: { _ in })
    let frame = try LightingFrame(pixels: Array(repeating: RGBColor(red: 10, green: 200, blue: 10), count: 36))

    try machine.apply(frame: frame, now: 0)
    wireless.isRemoved = true
    #expect(throws: LightingSessionError.unavailable(.wireless)) {
        try machine.sendKeepaliveIfNeeded(now: 3.0)
    }
    machine.handleDisconnect()
    #expect(store.record != nil)

    // New session blocked until pending recovery is resolved.
    wireless.isRemoved = false
    #expect(throws: LightingSessionError.recoveryPending) {
        try machine.beginIfNeeded(now: 4.0)
    }

    // Wrong device rejected.
    wireless.identity = HIDDeviceIdentity(
        transport: .wireless,
        vendorID: YogoTransport.vendorID,
        productID: YogoTransport.wired.productID,
        firmwareVersion: "1.26",
        serialNumber: "OTHER-DEVICE",
        locationID: 0x2000
    )
    #expect(throws: LightingSessionError.recoveryDeviceMismatch) {
        try machine.recoverPending()
    }
    #expect(store.record != nil)

    // Matching device recovers and clears record.
    wireless.identity = HIDDeviceIdentity(
        transport: .wireless,
        vendorID: YogoTransport.vendorID,
        productID: YogoTransport.wired.productID,
        firmwareVersion: "1.26",
        serialNumber: "YOGO-TEST-01",
        locationID: 0x1000
    )
    let recovered = try machine.recoverPending()
    #expect(recovered != nil)
    #expect(store.record == nil)

    // NAK / timeout paths preserve record.
    wireless.failCommand = (0x3C, LightingSessionError.rejected(command: 0x3C, status: 0x0F))
    #expect(throws: LightingSessionError.rejected(command: 0x3C, status: 0x0F)) {
        try machine.apply(frame: frame, now: 5.0)
    }
    #expect(store.record != nil)
}

@Test func shrinkingChannelsEndsAndRestoresBeforeOpeningNarrowerSession() throws {
    let wireless = MockHIDSession(transport: .wireless)
    let store = InMemoryRecoveryStore()
    let machine = LightingSessionStateMachine(session: wireless, recoveryStore: store, sleepAction: { _ in })

    let color = RGBColor(red: 100, green: 100, blue: 100)
    let both = try LightingFrame(pixels: Array(repeating: color, count: 36), keys: Array(repeating: color, count: 84))
    let pixelsOnly = try LightingFrame(pixels: Array(repeating: color, count: 36))
    let keysOnly = try LightingFrame(keys: Array(repeating: color, count: 84))

    // Dropping keys while pixels stay active releases ONLY backlight (0x2F + 0x15 restoring key mode while keeping dot mode muted)
    // with ZERO 0x3D blanking and ZERO session close/reopen.
    try machine.apply(frame: both, now: 0)
    try machine.apply(frame: pixelsOnly, now: 1)

    #expect(wireless.openCount == 1)
    #expect(wireless.closeCount == 0)
    #expect(wireless.requests.filter { $0.command == 0x2F }.count == 1)
    #expect(wireless.requests.filter { $0.command == 0x3D }.count == 1) // initial mode-5 mute only
    #expect(wireless.config[2] == 6)
    #expect(wireless.config[30] == 0)
    #expect(store.record?.keysStarted == false)
    #expect(store.record?.pixelsStarted == true)
    #expect(store.record?.original[30] == 5)

    // Dropping pixels while keys stay active still cleanly ends/restores and reopens.
    try machine.apply(frame: keysOnly, now: 2)
    #expect(wireless.openCount == 2)
    #expect(wireless.closeCount == 1)
    #expect(wireless.config[30] == 5)
    #expect(store.record?.pixelsStarted == false)
    #expect(store.record?.keysStarted == true)

    try machine.endAndRestore()
    #expect(store.record == nil)
    #expect(wireless.config[30] == 5)
    #expect(wireless.closeCount == 2)
}

@Test func staticStreamRefreshPreventsFirmwareWatchdogBlankingWhileDeduplicatingBurstWrites() throws {
    let wired = MockHIDSession(transport: .wired)
    let store = InMemoryRecoveryStore()
    let machine = LightingSessionStateMachine(session: wired, recoveryStore: store, sleepAction: { _ in })

    let cw = try LightingFrame(pixels: Array(repeating: RGBColor(red: 0, green: 210, blue: 235), count: 36))
    let ccw = try LightingFrame(pixels: Array(repeating: RGBColor(red: 255, green: 168, blue: 0), count: 36))

    #expect(try machine.apply(frame: cw, now: 0.0, refreshInterval: 0.25) == true)
    #expect(wired.pixelPackets == 4) // 0x3C -> 0x3D (mute mode 5) -> 0x3C
    #expect(wired.config[30] == 0)
    #expect(wired.configWriteCount == 0)

    // Duplicate frames within 0.25s refresh window transmit zero packets.
    #expect(try machine.apply(frame: cw, now: 0.10, refreshInterval: 0.25) == false)
    #expect(try machine.apply(frame: cw, now: 0.24, refreshInterval: 0.25) == false)
    #expect(wired.pixelPackets == 4)

    // At 0.25s, watchdog refresh sends a single 2-byte keepalive packet without writing 0x15.
    #expect(try machine.apply(frame: cw, now: 0.25, refreshInterval: 0.25) == true)
    #expect(wired.pixelPackets == 5)
    #expect(wired.configWriteCount == 0)

    // Direction change transmits immediately at 0.30s (all 36 pixels changed -> 2 wired packets) and resets refresh deadline to +0.25s.
    #expect(try machine.apply(frame: ccw, now: 0.30, refreshInterval: 0.25) == true)
    #expect(wired.pixelPackets == 7)
    #expect(wired.configWriteCount == 0)
    #expect(abs(machine.nextStreamRefreshDelay(now: 0.30, refreshInterval: 0.25) - 0.25) < 0.001)
}

@Test func pixelSessionMutesReactiveOnboardDotModeOnlyWhenNonZero() throws {
    let frame = try LightingFrame(pixels: Array(repeating: RGBColor(red: 0, green: 200, blue: 220), count: 36))

    // Case 1: onboard dot mode 5 ("Terminal") -> primes 0x3C -> 0x3D -> 0x3C, zero 0x15 during active session.
    let reactive = MockHIDSession(transport: .wired)
    let reactiveStore = InMemoryRecoveryStore()
    let reactiveMachine = LightingSessionStateMachine(session: reactive, recoveryStore: reactiveStore, sleepAction: { _ in })

    #expect(try reactiveMachine.apply(frame: frame, now: 0.0) == true)
    #expect(reactive.pixelPackets == 4)
    #expect(reactive.requests.filter { $0.command == 0x3D }.count == 1)
    #expect(reactive.config[30] == 0)
    #expect(reactive.configWriteCount == 0)

    try reactiveMachine.endAndRestore()
    #expect(reactive.config[30] == 5)
    #expect(reactive.configWriteCount == 2)

    // Case 2: onboard dot mode already 0 -> single 0x3C, no extra 0x3D prime.
    var quietConfig = [UInt8](repeating: 0, count: YogoTransport.wired.configurationSize)
    quietConfig[2] = 6
    quietConfig[30] = 0
    let quiet = MockHIDSession(transport: .wired, config: quietConfig)
    quiet.config[30] = 0
    let quietStore = InMemoryRecoveryStore()
    let quietMachine = LightingSessionStateMachine(session: quiet, recoveryStore: quietStore, sleepAction: { _ in })

    #expect(try quietMachine.apply(frame: frame, now: 0.0) == true)
    #expect(quiet.pixelPackets == 2)
    #expect(quiet.requests.filter { $0.command == 0x3D }.count == 0)

    // forceRefresh respects transport rate floor (~67ms on wired 15 FPS).
    #expect(try quietMachine.apply(frame: frame, now: 0.03, forceRefresh: true) == false)
    #expect(quiet.pixelPackets == 2)
    #expect(try quietMachine.apply(frame: frame, now: 0.07, forceRefresh: true) == true)
    #expect(quiet.pixelPackets == 4)
}

@Test func crossTransportRecoveryMatchesSameSerialAndPreservesTrailingBytes() throws {
    var wiredOriginal = [UInt8](repeating: 0, count: YogoTransport.wired.configurationSize)
    wiredOriginal[2] = 6
    wiredOriginal[30] = 5
    let wiredIdentity = HIDDeviceIdentity(
        transport: .wired,
        vendorID: YogoTransport.vendorID,
        productID: YogoTransport.wired.productID,
        firmwareVersion: "1.26",
        serialNumber: "YOGO-TEST-SERIAL",
        locationID: 0x1100
    )
    let wiredRecord = SessionRecoveryRecord(
        identity: wiredIdentity,
        original: wiredOriginal,
        pixelsStarted: true,
        keysStarted: false
    )

    let sameSerialWireless = HIDDeviceIdentity(
        transport: .wireless,
        vendorID: YogoTransport.vendorID,
        productID: YogoTransport.wired.productID,
        firmwareVersion: "1.26",
        serialNumber: "YOGO-TEST-SERIAL",
        locationID: 0x2200
    )
    let otherSerialWireless = HIDDeviceIdentity(
        transport: .wireless,
        vendorID: YogoTransport.vendorID,
        productID: YogoTransport.wired.productID,
        firmwareVersion: "1.26",
        serialNumber: "99999999",
        locationID: 0x2200
    )
    let noSerialWireless = HIDDeviceIdentity(
        transport: .wireless,
        vendorID: YogoTransport.vendorID,
        productID: YogoTransport.wired.productID,
        firmwareVersion: "1.26",
        serialNumber: nil,
        locationID: 0x1100
    )

    #expect(!wiredRecord.matches(identity: sameSerialWireless, allowCrossTransport: false))
    #expect(wiredRecord.matches(identity: sameSerialWireless, allowCrossTransport: true))
    #expect(!wiredRecord.matches(identity: otherSerialWireless, allowCrossTransport: true))
    #expect(!wiredRecord.matches(identity: noSerialWireless, allowCrossTransport: true))

    // 1. Recover 56B wired record over 64B wireless while preserving trailing bytes 56..<64.
    var wirelessConfig = [UInt8](repeating: 0, count: YogoTransport.wireless.configurationSize)
    wirelessConfig[2] = 6
    wirelessConfig[30] = 0 // muted on keyboard before cable unplug
    let expectedTail: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88]
    for (idx, byte) in expectedTail.enumerated() {
        wirelessConfig[56 + idx] = byte
    }
    let wireless = MockHIDSession(transport: .wireless, serial: "YOGO-TEST-SERIAL", config: wirelessConfig)
    let store1 = InMemoryRecoveryStore()
    store1.record = wiredRecord
    let machine1 = LightingSessionStateMachine(session: wireless, recoveryStore: store1, sleepAction: { _ in })

    #expect(throws: LightingSessionError.recoveryDeviceMismatch) {
        try machine1.recoverPending(allowCrossTransport: false)
    }
    #expect(store1.record != nil)

    let recovered1 = try machine1.recoverPending(allowCrossTransport: true)
    #expect(recovered1 == wiredRecord)
    #expect(store1.record == nil)
    #expect(wireless.config[30] == 5)
    #expect(Array(wireless.config[56..<64]) == expectedTail)

    // 2. Recover 64B wireless record over 56B wired.
    var wirelessOriginal = [UInt8](repeating: 0, count: YogoTransport.wireless.configurationSize)
    wirelessOriginal[2] = 6
    wirelessOriginal[30] = 5
    for (idx, byte) in expectedTail.enumerated() {
        wirelessOriginal[56 + idx] = byte
    }
    let wirelessRecord = SessionRecoveryRecord(
        identity: sameSerialWireless,
        original: wirelessOriginal,
        pixelsStarted: true,
        keysStarted: false
    )
    var wiredConfig = [UInt8](repeating: 0, count: YogoTransport.wired.configurationSize)
    wiredConfig[2] = 6
    wiredConfig[30] = 0
    let wired = MockHIDSession(transport: .wired, serial: "YOGO-TEST-SERIAL", config: wiredConfig)
    let store2 = InMemoryRecoveryStore()
    store2.record = wirelessRecord
    let machine2 = LightingSessionStateMachine(session: wired, recoveryStore: store2, sleepAction: { _ in })

    let recovered2 = try machine2.recoverPending(allowCrossTransport: true)
    #expect(recovered2 == wirelessRecord)
    #expect(store2.record == nil)
    #expect(wired.config[30] == 5)
    #expect(wired.completionPacketSeen)
}
