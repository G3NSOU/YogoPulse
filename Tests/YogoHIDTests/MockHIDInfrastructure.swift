import Foundation
import os
import YogoCore
import YogoHID

public enum MockTestError: Error, LocalizedError, Equatable, Sendable {
    case timedOut(String)
    case streamEnded
    case noPendingSleep
    case injectedStoreError(String)

    public var errorDescription: String? {
        switch self {
        case .timedOut(let detail): detail
        case .streamEnded: "Status stream ended unexpectedly"
        case .noPendingSleep: "No scheduled sleep pending in MockSleepClock"
        case .injectedStoreError(let detail): detail
        }
    }
}

public final class MockTimeClock: @unchecked Sendable {
    private struct State {
        var now: Date
        var uptime: TimeInterval
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(
        now: Date = Date(timeIntervalSince1970: 1_700_000_000),
        uptime: TimeInterval = 100.0
    ) {
        self.state = OSAllocatedUnfairLock(initialState: State(now: now, uptime: uptime))
    }

    public var now: Date {
        state.withLock { $0.now }
    }

    public var uptime: TimeInterval {
        state.withLock { $0.uptime }
    }

    public func advance(by seconds: TimeInterval) {
        state.withLock { s in
            s.now = s.now.addingTimeInterval(seconds)
            s.uptime += seconds
        }
    }
}

public final class MockSleepClock: @unchecked Sendable {
    private struct Entry {
        let id: UUID
        let delay: TimeInterval
        let continuation: CheckedContinuation<Void, Error>
    }

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<TimeInterval, Error>
    }

    private struct State {
        var pending: [Entry] = []
        var waiters: [Waiter] = []
        var recordedDelays: [TimeInterval] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    public init() {}

    public var pendingCount: Int {
        state.withLock { $0.pending.count }
    }

    public var pendingDelays: [TimeInterval] {
        state.withLock { $0.pending.map(\.delay) }
    }

    public var recordedDelays: [TimeInterval] {
        state.withLock { $0.recordedDelays }
    }

    public func sleep(for delay: TimeInterval) async throws {
        try Task.checkCancellation()
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let result: (appended: Bool, waiter: Waiter?) = state.withLock { s in
                    if Task.isCancelled {
                        return (false, nil)
                    }
                    s.pending.append(Entry(id: id, delay: delay, continuation: continuation))
                    s.recordedDelays.append(delay)
                    let waiter = s.waiters.isEmpty ? nil : s.waiters.removeFirst()
                    return (true, waiter)
                }
                if !result.appended {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                result.waiter?.continuation.resume(returning: delay)
            }
        } onCancel: {
            let entry = state.withLock { s -> Entry? in
                guard let index = s.pending.firstIndex(where: { $0.id == id }) else { return nil }
                return s.pending.remove(at: index)
            }
            entry?.continuation.resume(throwing: CancellationError())
        }
    }

    @discardableResult
    public func waitUntilScheduled(timeout: Duration = .seconds(2)) async throws -> TimeInterval {
        if let existing = state.withLock({ $0.pending.first?.delay }) {
            return existing
        }
        return try await withThrowingTaskGroup(of: TimeInterval.self) { group in
            group.addTask {
                try await self.awaitNextRegistration()
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw MockTestError.timedOut("Timed out waiting for LightingEngine to schedule next wake")
            }
            guard let delay = try await group.next() else {
                throw MockTestError.streamEnded
            }
            group.cancelAll()
            return delay
        }
    }

    private func awaitNextRegistration() async throws -> TimeInterval {
        try Task.checkCancellation()
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<TimeInterval, Error>) in
                let immediate: (cancelled: Bool, delay: TimeInterval?) = state.withLock { s in
                    if Task.isCancelled {
                        return (true, nil)
                    }
                    if let first = s.pending.first {
                        return (false, first.delay)
                    }
                    s.waiters.append(Waiter(id: id, continuation: continuation))
                    return (false, nil)
                }
                if immediate.cancelled {
                    continuation.resume(throwing: CancellationError())
                } else if let delay = immediate.delay {
                    continuation.resume(returning: delay)
                }
            }
        } onCancel: {
            let waiter = state.withLock { s -> Waiter? in
                guard let index = s.waiters.firstIndex(where: { $0.id == id }) else { return nil }
                return s.waiters.remove(at: index)
            }
            waiter?.continuation.resume(throwing: CancellationError())
        }
    }

    @discardableResult
    public func fireNext() throws -> TimeInterval {
        let entry = state.withLock { s -> Entry? in
            guard !s.pending.isEmpty else { return nil }
            return s.pending.removeFirst()
        }
        guard let entry else {
            throw MockTestError.noPendingSleep
        }
        entry.continuation.resume(returning: ())
        return entry.delay
    }

    public func cancelAll() {
        let entries = state.withLock { s -> [Entry] in
            let all = s.pending
            s.pending.removeAll()
            return all
        }
        for entry in entries {
            entry.continuation.resume(throwing: CancellationError())
        }
    }
}

public final class InMemoryRecoveryStore: RecoveryStore, @unchecked Sendable {
    private struct State {
        var record: SessionRecoveryRecord?
        var loadError: Error?
        var saveError: Error?
        var clearError: Error?
        var loadCount = 0
        var saveCount = 0
        var clearCount = 0
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(initialRecord: SessionRecoveryRecord? = nil) {
        self.state = OSAllocatedUnfairLock(initialState: State(record: initialRecord))
    }

    public var record: SessionRecoveryRecord? {
        get { state.withLock { $0.record } }
        set { state.withLock { $0.record = newValue } }
    }

    public var loadCount: Int { state.withLock { $0.loadCount } }
    public var saveCount: Int { state.withLock { $0.saveCount } }
    public var clearCount: Int { state.withLock { $0.clearCount } }

    public func setLoadError(_ error: Error?) {
        state.withLock { $0.loadError = error }
    }

    public func setSaveError(_ error: Error?) {
        state.withLock { $0.saveError = error }
    }

    public func setClearError(_ error: Error?) {
        state.withLock { $0.clearError = error }
    }

    public func load() throws -> SessionRecoveryRecord? {
        try state.withLock { s in
            s.loadCount += 1
            if let error = s.loadError {
                throw error
            }
            return s.record
        }
    }

    public func save(_ record: SessionRecoveryRecord) throws {
        try state.withLock { s in
            s.saveCount += 1
            if let error = s.saveError {
                throw error
            }
            s.record = record
        }
    }

    public func clear() throws {
        try state.withLock { s in
            s.clearCount += 1
            if let error = s.clearError {
                throw error
            }
            s.record = nil
        }
    }
}

public final class MockDeviceLockToken: DeviceLockToken, @unchecked Sendable {
    private let released = OSAllocatedUnfairLock(initialState: false)
    private let onRelease: @Sendable () -> Void

    public init(onRelease: @escaping @Sendable () -> Void) {
        self.onRelease = onRelease
    }

    deinit {
        release()
    }

    public var isReleased: Bool {
        released.withLock { $0 }
    }

    public func release() {
        let shouldNotify = released.withLock { flag -> Bool in
            guard !flag else { return false }
            flag = true
            return true
        }
        if shouldNotify {
            onRelease()
        }
    }
}

public final class MockDeviceLock: DeviceLocking, @unchecked Sendable {
    private struct State {
        var acquireCount = 0
        var releaseCount = 0
        var activeHoldCount = 0
        var isBusy = false
        var injectedError: Error?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    public init() {}

    public var acquireCount: Int { state.withLock { $0.acquireCount } }
    public var releaseCount: Int { state.withLock { $0.releaseCount } }
    public var activeHoldCount: Int { state.withLock { $0.activeHoldCount } }

    public func setBusy(_ busy: Bool) {
        state.withLock { $0.isBusy = busy }
    }

    public func setInjectedError(_ error: Error?) {
        state.withLock { $0.injectedError = error }
    }

    public func acquire() throws -> any DeviceLockToken {
        try state.withLock { s in
            if let error = s.injectedError {
                throw error
            }
            if s.isBusy || s.activeHoldCount > 0 {
                throw YogoHIDError.busy
            }
            s.acquireCount += 1
            s.activeHoldCount += 1
            return MockDeviceLockToken { [weak self] in
                self?.recordRelease()
            }
        }
    }

    private func recordRelease() {
        state.withLock { s in
            s.releaseCount += 1
            s.activeHoldCount = max(0, s.activeHoldCount - 1)
        }
    }
}

public final class MockDeviceTransportMonitor: DeviceTransportMonitoring, @unchecked Sendable {
    private struct State {
        var transports: [YogoTransport]
        var isStarted = false
        var startCount = 0
        var stopCount = 0
        var startError: Error?
        var continuations: [UUID: AsyncStream<TransportEvent>.Continuation] = [:]
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(initialTransports: [YogoTransport] = []) {
        self.state = OSAllocatedUnfairLock(initialState: State(transports: Self.sorted(initialTransports)))
    }

    public var currentTransports: [YogoTransport] {
        state.withLock { $0.transports }
    }

    public var isStarted: Bool { state.withLock { $0.isStarted } }
    public var startCount: Int { state.withLock { $0.startCount } }
    public var stopCount: Int { state.withLock { $0.stopCount } }

    public func setStartError(_ error: Error?) {
        state.withLock { $0.startError = error }
    }

    public func start() throws {
        try state.withLock { s in
            s.startCount += 1
            if let error = s.startError {
                throw error
            }
            s.isStarted = true
            let event = TransportEvent.initial(s.transports)
            for continuation in s.continuations.values {
                continuation.yield(event)
            }
        }
    }

    public func stop() {
        state.withLock { s in
            s.stopCount += 1
            s.isStarted = false
        }
    }

    public func events() -> AsyncStream<TransportEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            state.withLock { s in
                s.continuations[id] = continuation
                continuation.yield(.initial(s.transports))
            }
            continuation.onTermination = { [weak self] _ in
                self?.removeContinuation(id)
            }
        }
    }

    public func emitConnected(_ transport: YogoTransport) {
        state.withLock { s in
            var set = Set(s.transports)
            set.insert(transport)
            let updated = Self.sorted(Array(set))
            s.transports = updated
            let event = TransportEvent.connected(transport, available: updated)
            for continuation in s.continuations.values {
                continuation.yield(event)
            }
        }
    }

    public func emitDisconnected(_ transport: YogoTransport) {
        state.withLock { s in
            var set = Set(s.transports)
            set.remove(transport)
            let updated = Self.sorted(Array(set))
            s.transports = updated
            let event = TransportEvent.disconnected(transport, available: updated)
            for continuation in s.continuations.values {
                continuation.yield(event)
            }
        }
    }

    private func removeContinuation(_ id: UUID) {
        state.withLock { s in
            _ = s.continuations.removeValue(forKey: id)
        }
    }

    private static func sorted(_ transports: [YogoTransport]) -> [YogoTransport] {
        let present = Set(transports)
        return YogoTransport.allCases.filter { present.contains($0) }
    }
}

public final class MockSystemLifecycleObserver: SystemLifecycleObserving, @unchecked Sendable {
    private struct State {
        var isStarted = false
        var startCount = 0
        var stopCount = 0
        var handler: (@Sendable (SystemLifecycleEvent) -> Void)?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    public init() {}

    public var isStarted: Bool { state.withLock { $0.isStarted } }
    public var startCount: Int { state.withLock { $0.startCount } }
    public var stopCount: Int { state.withLock { $0.stopCount } }

    public func start(handler: @escaping @Sendable (SystemLifecycleEvent) -> Void) {
        state.withLock { s in
            s.isStarted = true
            s.startCount += 1
            s.handler = handler
        }
    }

    public func stop() {
        state.withLock { s in
            s.isStarted = false
            s.stopCount += 1
            s.handler = nil
        }
    }

    /// Dispatches the registered handler on a GCD queue so synchronous semaphore waits inside
    /// `LightingEngine`'s `.willSleep` / `.willTerminate` handler never block the Swift cooperative pool.
    public func emit(_ event: SystemLifecycleEvent) async {
        let handler = state.withLock { $0.handler }
        guard let handler else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                handler(event)
                continuation.resume()
            }
        }
    }
}

public struct RecordedHIDWrite: Equatable, Sendable {
    public let sessionIndex: Int
    public let kind: Kind
    public let command: UInt8
    public let offset: Int
    public let length: Int
    public let payload: [UInt8]

    public enum Kind: Equatable, Sendable {
        case request
        case read
    }
}

public final class MockHIDHardwareState: @unchecked Sendable {
    private struct State {
        var isRemoved = false
        var identity: HIDDeviceIdentity
        var deviceInfoPayload: [UInt8]
        var config: [UInt8]
        var simulateModeSideEffects = true
        var externalMutationAfterStop = false
        var failOnOpen: Error?
        var failCommandOnce: [UInt8: Error] = [:]
        var failCommandAlways: [UInt8: Error] = [:]
        var openCount = 0
        var closeCount = 0
        var sessionCreationCount = 0
        var records: [RecordedHIDWrite] = []
    }

    public let transport: YogoTransport
    private let state: OSAllocatedUnfairLock<State>

    public init(
        transport: YogoTransport,
        serialNumber: String? = "YOGO-TEST-01",
        locationID: Int? = 0x1000,
        firmwareVersion: String = "1.26",
        config: [UInt8]? = nil
    ) {
        self.transport = transport
        let identity = HIDDeviceIdentity(
            transport: transport,
            vendorID: YogoTransport.vendorID,
            productID: YogoTransport.wired.productID,
            firmwareVersion: firmwareVersion,
            serialNumber: serialNumber,
            locationID: locationID
        )
        var initial = config ?? [UInt8](repeating: 0, count: transport.configurationSize)
        if initial.count > 30 {
            initial[2] = 6
            initial[30] = 5
        }
        let infoPayload = Self.defaultDeviceInfoPayload()
        self.state = OSAllocatedUnfairLock(initialState: State(
            identity: identity,
            deviceInfoPayload: infoPayload,
            config: initial
        ))
    }

    public static func defaultDeviceInfoPayload(
        vendorID: Int = YogoTransport.vendorID,
        productID: Int = YogoTransport.wired.productID
    ) -> [UInt8] {
        var bytes: [UInt8] = [
            0xAA, 0xBB,
            UInt8(truncatingIfNeeded: vendorID), UInt8(truncatingIfNeeded: vendorID >> 8),
            UInt8(truncatingIfNeeded: productID), UInt8(truncatingIfNeeded: productID >> 8),
            0x26, 0x01, 0x03, 0x01,
            0x00, 0x02, 0x80, 0x04, 0x01, 0x15, 0x5A, 0x04, 0x01, 0x00,
            0x04, 0x21, 0x5A, 0x04, 0x00, 0x00, 0x04, 0x0C, 0x5A, 0x04,
            0x00, 0x01, 0x0C, 0x06, 0x06, 0x5A, 0x04, 0x01, 0x00
        ]
        if bytes.count < 39 {
            bytes.append(contentsOf: [UInt8](repeating: 0, count: 39 - bytes.count))
        }
        return bytes
    }

    public var isRemoved: Bool {
        get { state.withLock { $0.isRemoved } }
        set { state.withLock { $0.isRemoved = newValue } }
    }

    public var identity: HIDDeviceIdentity {
        get { state.withLock { $0.identity } }
        set { state.withLock { $0.identity = newValue } }
    }

    public var config: [UInt8] {
        get { state.withLock { $0.config } }
        set { state.withLock { $0.config = newValue } }
    }

    public var simulateModeSideEffects: Bool {
        get { state.withLock { $0.simulateModeSideEffects } }
        set { state.withLock { $0.simulateModeSideEffects = newValue } }
    }

    public var externalMutationAfterStop: Bool {
        get { state.withLock { $0.externalMutationAfterStop } }
        set { state.withLock { $0.externalMutationAfterStop = newValue } }
    }

    public func setDeviceInfoPayload(_ payload: [UInt8]) {
        state.withLock { $0.deviceInfoPayload = payload }
    }

    public func setFailOnOpen(_ error: Error?) {
        state.withLock { $0.failOnOpen = error }
    }

    public func setFailCommand(_ command: UInt8, error: Error?, once: Bool = false) {
        state.withLock { s in
            if let error {
                if once {
                    s.failCommandOnce[command] = error
                } else {
                    s.failCommandAlways[command] = error
                }
            } else {
                s.failCommandOnce.removeValue(forKey: command)
                s.failCommandAlways.removeValue(forKey: command)
            }
        }
    }

    public var openCount: Int { state.withLock { $0.openCount } }
    public var closeCount: Int { state.withLock { $0.closeCount } }
    public var sessionCreationCount: Int { state.withLock { $0.sessionCreationCount } }
    public var records: [RecordedHIDWrite] { state.withLock { $0.records } }

    public func count(command: UInt8, kind: RecordedHIDWrite.Kind? = nil) -> Int {
        state.withLock { s in
            s.records.filter { record in
                record.command == command && (kind == nil || record.kind == kind)
            }.count
        }
    }

    public func commandSequence() -> [UInt8] {
        state.withLock { $0.records.map(\.command) }
    }

    public func clearRecords() {
        state.withLock { $0.records.removeAll() }
    }

    public func makeSession() -> MockHIDTransportSession {
        let index = state.withLock { s -> Int in
            s.sessionCreationCount += 1
            return s.sessionCreationCount
        }
        return MockHIDTransportSession(hardware: self, sessionIndex: index)
    }

    fileprivate func open() throws {
        try state.withLock { s in
            if let error = s.failOnOpen {
                throw error
            }
            guard !s.isRemoved else {
                throw LightingSessionError.unavailable(transport)
            }
            s.openCount += 1
        }
    }

    fileprivate func close() {
        state.withLock { s in
            s.closeCount += 1
        }
    }

    fileprivate func performRequest(
        sessionIndex: Int,
        command: UInt8,
        offset: Int,
        length: Int,
        payload: [UInt8]
    ) throws -> [UInt8] {
        try state.withLock { s in
            guard !s.isRemoved else {
                throw LightingSessionError.unavailable(transport)
            }
            if let onceError = s.failCommandOnce.removeValue(forKey: command) {
                throw onceError
            }
            if let alwaysError = s.failCommandAlways[command] {
                throw alwaysError
            }
            s.records.append(RecordedHIDWrite(
                sessionIndex: sessionIndex,
                kind: .request,
                command: command,
                offset: offset,
                length: length,
                payload: payload
            ))
            switch command {
            case 0x2F:
                if s.simulateModeSideEffects, s.config.count > 2 {
                    s.config[2] = 4
                }
                if s.externalMutationAfterStop, s.config.count > 3 {
                    s.config[3] = 99
                }
            case 0x3D:
                if s.simulateModeSideEffects, s.config.count > 30 {
                    s.config[30] = 0
                }
            case 0x15:
                if !(transport == .wired && offset == 56 && length == 8) {
                    for (idx, byte) in payload.enumerated() where offset + idx < s.config.count {
                        s.config[offset + idx] = byte
                    }
                }
            default:
                break
            }
            return []
        }
    }

    fileprivate func performRead(
        sessionIndex: Int,
        command: UInt8,
        count: Int
    ) throws -> [UInt8] {
        try state.withLock { s in
            guard !s.isRemoved else {
                throw LightingSessionError.unavailable(transport)
            }
            if let onceError = s.failCommandOnce.removeValue(forKey: command) {
                throw onceError
            }
            if let alwaysError = s.failCommandAlways[command] {
                throw alwaysError
            }
            s.records.append(RecordedHIDWrite(
                sessionIndex: sessionIndex,
                kind: .read,
                command: command,
                offset: 0,
                length: count,
                payload: []
            ))
            switch command {
            case 0x12:
                return s.deviceInfoPayload
            case 0x14:
                return Array(s.config.prefix(count))
            default:
                return [UInt8](repeating: 0, count: count)
            }
        }
    }
}

public final class MockHIDTransportSession: HIDTransportSession, @unchecked Sendable {
    public let hardware: MockHIDHardwareState
    public let sessionIndex: Int

    public init(hardware: MockHIDHardwareState, sessionIndex: Int = 1) {
        self.hardware = hardware
        self.sessionIndex = sessionIndex
    }

    public convenience init(transport: YogoTransport, serialNumber: String? = "YOGO-TEST-01") {
        self.init(hardware: MockHIDHardwareState(transport: transport, serialNumber: serialNumber), sessionIndex: 1)
    }

    public var transport: YogoTransport { hardware.transport }
    public var isRemoved: Bool { hardware.isRemoved }

    public func open() throws {
        try hardware.open()
    }

    public func close() {
        hardware.close()
    }

    public func deviceIdentity(info: YogoDeviceInfo) -> HIDDeviceIdentity {
        hardware.identity
    }

    @discardableResult
    public func request(command: UInt8, offset: Int, length: Int, payload: [UInt8]) throws -> [UInt8] {
        try hardware.performRequest(
            sessionIndex: sessionIndex,
            command: command,
            offset: offset,
            length: length,
            payload: payload
        )
    }

    public func read(command: UInt8, count: Int) throws -> [UInt8] {
        try hardware.performRead(sessionIndex: sessionIndex, command: command, count: count)
    }
}

public final class MockHIDSessionRegistry: @unchecked Sendable {
    public let wired: MockHIDHardwareState
    public let wireless: MockHIDHardwareState

    public init(
        wired: MockHIDHardwareState = MockHIDHardwareState(transport: .wired),
        wireless: MockHIDHardwareState = MockHIDHardwareState(transport: .wireless)
    ) {
        self.wired = wired
        self.wireless = wireless
    }

    public func hardware(for transport: YogoTransport) -> MockHIDHardwareState {
        switch transport {
        case .wired: wired
        case .wireless: wireless
        }
    }

    public func makeFactory() -> HIDSessionFactory {
        { [self] transport in
            self.hardware(for: transport).makeSession()
        }
    }
}

public enum MockLightingFixtures {
    public static func solidColor(_ color: RGBColor, pixels: Bool = true, keys: Bool = true) throws -> LightingFrame {
        try LightingFrame(
            pixels: pixels ? Array(repeating: color, count: 36) : nil,
            keys: keys ? Array(repeating: color, count: 84) : nil
        )
    }

    public static func stepAnimation(
        name: String = "TestAnim",
        colors: [RGBColor],
        duration: TimeInterval,
        loops: Bool = true,
        pixels: Bool = true,
        keys: Bool = false
    ) throws -> LightingAnimation {
        let step = duration / Double(max(1, colors.count))
        let keyframes = try colors.enumerated().map { index, color in
            let frame = try solidColor(color, pixels: pixels, keys: keys)
            return LightingKeyframe(time: Double(index) * step, frame: frame)
        }
        return try LightingAnimation(
            name: name,
            duration: duration,
            loops: loops,
            interpolation: .step,
            keyframes: keyframes
        )
    }

    public static func sampleRecoveryRecord(
        transport: YogoTransport = .wireless,
        serialNumber: String? = "YOGO-TEST-01",
        locationID: Int? = 0x1000,
        pixelsStarted: Bool = true,
        keysStarted: Bool = false
    ) -> SessionRecoveryRecord {
        var original = [UInt8](repeating: 0, count: transport.configurationSize)
        original[2] = 6
        original[30] = 5
        let identity = HIDDeviceIdentity(
            transport: transport,
            vendorID: YogoTransport.vendorID,
            productID: YogoTransport.wired.productID,
            firmwareVersion: "1.26",
            serialNumber: serialNumber,
            locationID: locationID
        )
        return SessionRecoveryRecord(
            identity: identity,
            original: original,
            pixelsStarted: pixelsStarted,
            keysStarted: keysStarted
        )
    }

    @discardableResult
    public static func waitForStatus(
        of engine: LightingEngine,
        timeout: Duration = .seconds(2),
        where predicate: @escaping @Sendable (LightingEngineStatus) -> Bool
    ) async throws -> LightingEngineStatus {
        let current = await engine.status()
        if predicate(current) {
            return current
        }
        let stream = await engine.statusStream()
        return try await withThrowingTaskGroup(of: LightingEngineStatus.self) { group in
            group.addTask {
                for await status in stream where predicate(status) {
                    return status
                }
                throw MockTestError.streamEnded
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw MockTestError.timedOut("Timed out waiting for expected LightingEngineStatus")
            }
            guard let matched = try await group.next() else {
                throw MockTestError.streamEnded
            }
            group.cancelAll()
            return matched
        }
    }
}
