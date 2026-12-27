import Foundation

public struct HIDDeviceIdentity: Codable, Equatable, Sendable {
    public let transport: YogoTransport
    public let vendorID: Int
    public let productID: Int
    public let firmwareVersion: String
    public let serialNumber: String?
    public let locationID: Int?

    public init(
        transport: YogoTransport,
        vendorID: Int,
        productID: Int,
        firmwareVersion: String,
        serialNumber: String? = nil,
        locationID: Int? = nil
    ) {
        self.transport = transport
        self.vendorID = vendorID
        self.productID = productID
        self.firmwareVersion = firmwareVersion
        self.serialNumber = serialNumber.flatMap { $0.isEmpty ? nil : $0 }
        self.locationID = locationID
    }
}

/// Wire-compatible recovery snapshot schema matching legacy `PreviewRecovery`.
public struct SessionRecoveryRecord: Codable, Equatable, Sendable {
    private let recordedTransport: YogoTransport?
    public var transport: YogoTransport { recordedTransport ?? .wired }
    public let vendorID: Int
    public let productID: Int
    public let firmwareVersion: String
    public let serialNumber: String?
    public let locationID: Int?
    public let original: [UInt8]
    public var pixelsStarted: Bool
    public var keysStarted: Bool

    public init(identity: HIDDeviceIdentity, original: [UInt8], pixelsStarted: Bool = false, keysStarted: Bool = false) {
        self.recordedTransport = identity.transport
        self.vendorID = identity.vendorID
        self.productID = identity.productID
        self.firmwareVersion = identity.firmwareVersion
        self.serialNumber = identity.serialNumber
        self.locationID = identity.locationID
        self.original = original
        self.pixelsStarted = pixelsStarted
        self.keysStarted = keysStarted
    }

    public func matches(identity: HIDDeviceIdentity, allowCrossTransport: Bool = false) -> Bool {
        guard vendorID == identity.vendorID,
              productID == identity.productID,
              firmwareVersion == identity.firmwareVersion else {
            return false
        }
        if transport == identity.transport {
            if let serialNumber {
                return serialNumber == identity.serialNumber
            }
            return locationID != nil && locationID == identity.locationID
        }
        // Cross-transport recovery (e.g. wired 56B <-> 2.4G 64B) is permitted only
        // when explicitly enabled and both sides share a non-empty keyboard serial number.
        guard allowCrossTransport,
              let serialNumber, !serialNumber.isEmpty,
              let currentSerial = identity.serialNumber, !currentSerial.isEmpty else {
            return false
        }
        return serialNumber == currentSerial
    }
}

public enum LightingSessionError: Error, LocalizedError, Equatable, Sendable {
    case unavailable(YogoTransport)
    case timeout(UInt8)
    case rejected(command: UInt8, status: UInt8)
    case mismatchedDevice
    case externalConfigurationChanged
    case restorationFailed
    case recoveryRequired(String)
    case recoveryPending
    case recoveryDeviceMismatch
    case invalidRecovery

    public var errorDescription: String? {
        switch self {
        case .unavailable(let transport): "未发现 \(transport.label) 接口"
        case .timeout(let command): String(format: "HID 指令 0x%02X 未收到回包", command)
        case .rejected(let command, let status): String(format: "指令 0x%02X 被拒绝，状态 0x%02X", command, status)
        case .mismatchedDevice: "设备返回的 VID/PID 与所选设备不匹配"
        case .externalConfigurationChanged: "检测到其他配置变化，未覆盖当前键盘设置"
        case .restorationFailed: "未能验证原始灯效配置恢复"
        case .recoveryRequired(let detail): "灯效会话清理失败：\(detail)"
        case .recoveryPending: "存在未恢复的灯效会话，请先恢复原始配置"
        case .recoveryDeviceMismatch: "连接设备与待恢复快照不匹配"
        case .invalidRecovery: "恢复快照格式无效"
        }
    }
}

public protocol RecoveryStore: AnyObject {
    func load() throws -> SessionRecoveryRecord?
    func save(_ record: SessionRecoveryRecord) throws
    func clear() throws
}

/// Abstract vendor HID transport session enabling deterministic offline state-machine tests.
public protocol HIDTransportSession: AnyObject {
    var transport: YogoTransport { get }
    var isRemoved: Bool { get }
    func open() throws
    func close()
    func deviceIdentity(info: YogoDeviceInfo) -> HIDDeviceIdentity
    @discardableResult
    func request(command: UInt8, offset: Int, length: Int, payload: [UInt8]) throws -> [UInt8]
    func requestRaw(command: UInt8, offset: Int, length: Int, payload: [UInt8], minimumPayloadCount: Int) throws -> [UInt8]
    func read(command: UInt8, count: Int) throws -> [UInt8]
}

public extension HIDTransportSession {
    @discardableResult
    func request(command: UInt8) throws -> [UInt8] {
        try request(command: command, offset: 0, length: 0, payload: [])
    }

    func requestRaw(command: UInt8, offset: Int = 0, length: Int = 0, payload: [UInt8] = [], minimumPayloadCount: Int) throws -> [UInt8] {
        let bytes = try request(command: command, offset: offset, length: length, payload: payload)
        guard bytes.count >= minimumPayloadCount else {
            throw YogoProtocolError.shortPayload
        }
        return Array(bytes.prefix(minimumPayloadCount))
    }
}

public struct LightingApplyMetrics: Equatable, Sendable {
    public let transmitted: Bool
    public let packetCount: Int
    public let usedKeepaliveOnly: Bool

    public init(transmitted: Bool, packetCount: Int, usedKeepaliveOnly: Bool) {
        self.transmitted = transmitted
        self.packetCount = packetCount
        self.usedKeepaliveOnly = usedKeepaliveOnly
    }
}

/// Long-lived lighting session state machine. Captures the hardware configuration
/// snapshot once on `idle -> active`, suppresses duplicate static channel writes,
/// keeps the vendor session alive every 2 seconds, and writes `0x15` at most once
/// during `endAndRestore()` only if the firmware changed known mode bytes.
public final class LightingSessionStateMachine {
    /// Safely below YOGO 75 PRO 1.26 firmware's ~0.5s `0x3C` dot-matrix
    /// blanking watchdog so static frames stay visible without dropping to black.
    public static let defaultStreamRefreshInterval: TimeInterval = 0.25
    /// Tighter watchdog ceiling for 2.4G links so even low FPS + transient drops stay synced.
    public static let wirelessStreamRefreshInterval: TimeInterval = 0.22
    private static let timeEpsilon: TimeInterval = 1e-6

    private let session: HIDTransportSession
    private let recoveryStore: RecoveryStore
    private let sleepInterval: TimeInterval
    private let maxRestorePolls: Int
    private let muteOnboardDotModeOnStart: Bool
    private let enableDifferentialStreaming: Bool
    private let sleepAction: (TimeInterval) -> Void

    private var activeRecovery: SessionRecoveryRecord?
    private var sessionOpened = false
    private var lastPixelsPayload: [UInt8]?
    private var lastKeysPayload: [UInt8]?
    private var lastPixelsSentTime: TimeInterval?
    private var lastKeysSentTime: TimeInterval?
    private var lastKeepaliveTime: TimeInterval?

    public var isActive: Bool { activeRecovery != nil }
    public var hasOpenSession: Bool { sessionOpened }

    public init(
        session: HIDTransportSession,
        recoveryStore: RecoveryStore,
        sleepInterval: TimeInterval = 0.1,
        maxRestorePolls: Int = 15,
        muteOnboardDotModeOnStart: Bool = true,
        enableDifferentialStreaming: Bool = true,
        sleepAction: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) {
        self.session = session
        self.recoveryStore = recoveryStore
        self.sleepInterval = sleepInterval
        self.maxRestorePolls = max(1, maxRestorePolls)
        self.muteOnboardDotModeOnStart = muteOnboardDotModeOnStart
        self.enableDifferentialStreaming = enableDifferentialStreaming
        self.sleepAction = sleepAction
    }

    public func beginIfNeeded(now: TimeInterval = 0) throws {
        guard activeRecovery == nil else { return }
        guard try recoveryStore.load() == nil else {
            throw LightingSessionError.recoveryPending
        }
        try session.open()
        sessionOpened = true
        do {
            try session.request(command: 0x10)
            let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
            guard info.matchesKeyboard(on: session.transport) else {
                throw LightingSessionError.mismatchedDevice
            }
            let identity = session.deviceIdentity(info: info)
            guard identity.serialNumber != nil || identity.locationID != nil else {
                throw LightingSessionError.recoveryDeviceMismatch
            }
            let original = try session.read(command: 0x14, count: session.transport.configurationSize)
            let record = SessionRecoveryRecord(identity: identity, original: original)
            try recoveryStore.save(record)
            activeRecovery = record
            lastPixelsPayload = nil
            lastKeysPayload = nil
            lastPixelsSentTime = nil
            lastKeysSentTime = nil
            lastKeepaliveTime = now
        } catch {
            _ = try? session.request(command: 0x11)
            session.close()
            sessionOpened = false
            throw error
        }
    }

    /// Clears the cached 6×6 differential baseline so the next apply transmits a full 72B frame.
    public func invalidatePixelDiffBaseline() {
        lastPixelsPayload = nil
        lastPixelsSentTime = nil
    }

    /// Applies a composed frame. Returns `true` if any channel payload was transmitted.
    /// Shrinking active channels safely ends and restores the previous session before
    /// starting the narrower channel set, avoiding unverified mid-stream `0x15` writes.
    @discardableResult
    public func apply(
        frame: LightingFrame,
        now: TimeInterval = 0,
        refreshInterval: TimeInterval? = nil,
        forceRefresh: Bool = false
    ) throws -> Bool {
        try applyDetailed(
            frame: frame,
            now: now,
            refreshInterval: refreshInterval,
            forceRefresh: forceRefresh,
            interFragmentDelay: 0
        ).transmitted
    }

    /// Applies a composed frame with optional inter-fragment pacing and returns send metrics.
    @discardableResult
    public func applyDetailed(
        frame: LightingFrame,
        now: TimeInterval = 0,
        refreshInterval: TimeInterval? = defaultStreamRefreshInterval,
        forceRefresh: Bool = false,
        interFragmentDelay: TimeInterval = 0
    ) throws -> LightingApplyMetrics {
        if let current = activeRecovery {
            let droppingPixels = current.pixelsStarted && frame.pixels == nil
            let droppingKeys = current.keysStarted && frame.keys == nil
            if droppingKeys && !droppingPixels && current.pixelsStarted, let pixels = frame.pixelPayload {
                try releaseKeysChannelPreservingPixels(recovery: current, pixelPayload: pixels, now: now)
                return LightingApplyMetrics(transmitted: true, packetCount: 1, usedKeepaliveOnly: false)
            }
            if droppingPixels || droppingKeys {
                try endAndRestore()
            }
        }

        try beginIfNeeded(now: now)
        guard !session.isRemoved else {
            throw LightingSessionError.unavailable(session.transport)
        }
        guard var recovery = activeRecovery else {
            throw LightingSessionError.unavailable(session.transport)
        }

        let validRefresh: TimeInterval?
        if let refreshInterval, refreshInterval.isFinite, refreshInterval > 0 {
            validRefresh = refreshInterval
        } else {
            validRefresh = nil
        }

        var transmitted = false
        var packetCount = 0
        var usedNonKeepalive = false
        if let pixels = frame.pixelPayload {
            let isFirstPixelFrame = !recovery.pixelsStarted
            let changed = pixels != lastPixelsPayload
            let refreshDue: Bool
            if let validRefresh, let lastSent = lastPixelsSentTime {
                refreshDue = (now - lastSent + Self.timeEpsilon) >= validRefresh
            } else {
                refreshDue = false
            }
            let forcedDue: Bool
            if forceRefresh {
                if let lastSent = lastPixelsSentTime {
                    let minInterval = 1.0 / session.transport.maxAnimationFPS(includesBacklight: frame.keys != nil)
                    forcedDue = (now - lastSent + Self.timeEpsilon) >= minInterval
                } else {
                    forcedDue = true
                }
            } else {
                forcedDue = false
            }
            if changed || refreshDue || forcedDue {
                if isFirstPixelFrame {
                    recovery.pixelsStarted = true
                    try recoveryStore.save(recovery)
                    activeRecovery = recovery
                }
                if isFirstPixelFrame || forceRefresh || !enableDifferentialStreaming {
                    packetCount += try send(command: 0x3C, payload: pixels, interFragmentDelay: interFragmentDelay)
                    usedNonKeepalive = true
                } else if changed {
                    let diffs = HIDRequest.differentialFragments(
                        command: 0x3C,
                        previous: lastPixelsPayload,
                        current: pixels,
                        activeByteCount: 72,
                        transport: session.transport
                    )
                    packetCount += try sendFragments(diffs, interFragmentDelay: interFragmentDelay)
                    usedNonKeepalive = true
                } else if let keepalive = HIDRequest.watchdogKeepaliveFragment(command: 0x3C, payload: pixels) {
                    try session.request(
                        command: keepalive.command,
                        offset: keepalive.offset,
                        length: keepalive.length,
                        payload: keepalive.payload
                    )
                    packetCount += 1
                }
                // Firmware 1.26 reactive dot-matrix modes (e.g. mode 5 "Terminal")
                // keep painting on keypress/encoder events while 0x3C streams run.
                // Sending 0x3D resets dotDisplayMode to 0 in RAM (no 0x15 Flash write),
                // then immediately re-sending 0x3C paints onto a quiet matrix.
                if isFirstPixelFrame && muteOnboardDotModeOnStart && recovery.original.count > 30 && recovery.original[30] != 0 {
                    try session.request(command: 0x3D)
                    packetCount += 1
                    packetCount += try send(command: 0x3C, payload: pixels, interFragmentDelay: interFragmentDelay)
                    usedNonKeepalive = true
                }
                lastPixelsPayload = pixels
                lastPixelsSentTime = now
                transmitted = true
            }
        }
        if let keys = frame.keyPayload {
            let isFirstKeyFrame = !recovery.keysStarted
            let changed = keys != lastKeysPayload
            let refreshDue: Bool
            if let validRefresh, let lastSent = lastKeysSentTime {
                refreshDue = (now - lastSent + Self.timeEpsilon) >= validRefresh
            } else {
                refreshDue = false
            }
            if changed || refreshDue {
                if isFirstKeyFrame {
                    recovery.keysStarted = true
                    try recoveryStore.save(recovery)
                    activeRecovery = recovery
                }
                if isFirstKeyFrame || !enableDifferentialStreaming {
                    packetCount += try send(command: 0x2E, payload: keys, interFragmentDelay: interFragmentDelay)
                    usedNonKeepalive = true
                } else if changed {
                    let diffs = HIDRequest.differentialFragments(
                        command: 0x2E,
                        previous: lastKeysPayload,
                        current: keys,
                        activeByteCount: 168,
                        transport: session.transport
                    )
                    packetCount += try sendFragments(diffs, interFragmentDelay: interFragmentDelay)
                    usedNonKeepalive = true
                } else if let keepalive = HIDRequest.watchdogKeepaliveFragment(command: 0x2E, payload: keys) {
                    try session.request(
                        command: keepalive.command,
                        offset: keepalive.offset,
                        length: keepalive.length,
                        payload: keepalive.payload
                    )
                    packetCount += 1
                }
                lastKeysPayload = keys
                lastKeysSentTime = now
                transmitted = true
            }
        }
        return LightingApplyMetrics(
            transmitted: transmitted,
            packetCount: packetCount,
            usedKeepaliveOnly: transmitted && !usedNonKeepalive
        )
    }

    public func nextStreamRefreshDelay(now: TimeInterval, refreshInterval: TimeInterval?) -> TimeInterval {
        guard isActive,
              let refreshInterval,
              refreshInterval.isFinite,
              refreshInterval > 0 else {
            return .infinity
        }
        var earliest: TimeInterval = .infinity
        if lastPixelsPayload != nil, let last = lastPixelsSentTime {
            earliest = min(earliest, max(0.01, refreshInterval - max(0, now - last)))
        }
        if lastKeysPayload != nil, let last = lastKeysSentTime {
            earliest = min(earliest, max(0.01, refreshInterval - max(0, now - last)))
        }
        return earliest
    }

    public func sendKeepaliveIfNeeded(now: TimeInterval, interval: TimeInterval = 2.0) throws {
        guard isActive else { return }
        guard !session.isRemoved else {
            throw LightingSessionError.unavailable(session.transport)
        }
        if let last = lastKeepaliveTime, now - last < interval {
            return
        }
        try session.request(command: 0x10)
        lastKeepaliveTime = now
    }

    /// Reads command `0x30 power_info` over the already-open lighting session without
    /// interrupting active streams or acquiring an extra device lock.
    public func readBattery(now: Date = Date()) throws -> YogoBatteryStatus {
        guard sessionOpened else {
            throw LightingSessionError.unavailable(session.transport)
        }
        guard !session.isRemoved else {
            throw LightingSessionError.unavailable(session.transport)
        }
        let body = try session.requestRaw(
            command: 0x30,
            offset: 0,
            length: 0,
            payload: [],
            minimumPayloadCount: 2
        )
        return try YogoBatteryStatus(responseBytes: body, transport: session.transport, sampledAt: now)
    }

    /// Stops active streams, restores hardware configuration if firmware altered
    /// known mode bytes, verifies exact byte equality, and clears recovery state.
    public func endAndRestore() throws {
        guard let recovery = activeRecovery else {
            if sessionOpened {
                _ = try? session.request(command: 0x11)
                session.close()
                sessionOpened = false
            }
            return
        }
        defer {
            _ = try? session.request(command: 0x11)
            session.close()
            sessionOpened = false
            activeRecovery = nil
            lastPixelsPayload = nil
            lastKeysPayload = nil
            lastPixelsSentTime = nil
            lastKeysSentTime = nil
            lastKeepaliveTime = nil
        }

        try finish(recovery: recovery)
        try recoveryStore.clear()
    }

    /// Recovers a persisted session left by an earlier crash, disconnect, or transport switch.
    public func recoverPending(allowCrossTransport: Bool = false) throws -> SessionRecoveryRecord? {
        guard let recovery = try recoveryStore.load() else { return nil }
        try session.open()
        sessionOpened = true
        defer {
            _ = try? session.request(command: 0x11)
            session.close()
            sessionOpened = false
        }
        try session.request(command: 0x10)
        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        let identity = session.deviceIdentity(info: info)
        guard recovery.matches(identity: identity, allowCrossTransport: allowCrossTransport) else {
            throw LightingSessionError.recoveryDeviceMismatch
        }
        try finish(recovery: recovery)
        try recoveryStore.clear()
        return recovery
    }

    /// Drops the in-memory handle after a disconnect while intentionally keeping the
    /// persisted recovery record on disk so reconnection can restore safely.
    public func handleDisconnect() {
        if sessionOpened {
            session.close()
            sessionOpened = false
        }
        activeRecovery = nil
        lastPixelsPayload = nil
        lastKeysPayload = nil
        lastPixelsSentTime = nil
        lastKeysSentTime = nil
        lastKeepaliveTime = nil
    }

    private func releaseKeysChannelPreservingPixels(
        recovery: SessionRecoveryRecord,
        pixelPayload: [UInt8],
        now: TimeInterval
    ) throws {
        try session.request(command: 0x2F)
        let currentConfig = try session.read(command: 0x14, count: recovery.original.count)
        guard LightingConfigurationRestore.permitsRestore(
            original: recovery.original,
            current: currentConfig,
            keysStarted: true,
            pixelsStarted: true
        ) else {
            throw LightingSessionError.externalConfigurationChanged
        }

        if currentConfig.count > 2 && recovery.original.count > 2 && currentConfig[2] != recovery.original[2] {
            var targetConfig = recovery.original
            if targetConfig.count > 30 && currentConfig.count > 30 {
                // Keep onboard dot-matrix mode muted in RAM while pixel stream remains active.
                targetConfig[30] = currentConfig[30]
            }
            try send(command: 0x15, payload: targetConfig)
            if session.transport == .wired {
                try session.request(command: 0x15, offset: 56, length: 8, payload: [UInt8](repeating: 0, count: 8))
            }
            try send(command: 0x3C, payload: pixelPayload)
            var restored = false
            for attempt in 0..<maxRestorePolls {
                if try session.read(command: 0x14, count: targetConfig.count) == targetConfig {
                    restored = true
                    break
                }
                if attempt + 1 < maxRestorePolls {
                    sleepAction(sleepInterval)
                }
            }
            guard restored else {
                throw LightingSessionError.restorationFailed
            }
            try send(command: 0x3C, payload: pixelPayload)
        } else if pixelPayload != lastPixelsPayload {
            try send(command: 0x3C, payload: pixelPayload)
        }

        var updated = recovery
        updated.keysStarted = false
        try recoveryStore.save(updated)
        activeRecovery = updated
        lastKeysPayload = nil
        lastKeysSentTime = nil
        lastPixelsPayload = pixelPayload
        lastPixelsSentTime = now
    }

    private func finish(recovery: SessionRecoveryRecord) throws {
        var cleanupErrors: [String] = []
        if recovery.keysStarted {
            do { try session.request(command: 0x2F) }
            catch { cleanupErrors.append(error.localizedDescription) }
        }
        if recovery.pixelsStarted {
            do { try session.request(command: 0x3D) }
            catch { cleanupErrors.append(error.localizedDescription) }
        }
        do {
            try restore(original: recovery.original, keysStarted: recovery.keysStarted, pixelsStarted: recovery.pixelsStarted)
        } catch {
            cleanupErrors.append(error.localizedDescription)
        }
        if !cleanupErrors.isEmpty {
            throw LightingSessionError.recoveryRequired(cleanupErrors.joined(separator: "；"))
        }
    }

    @discardableResult
    private func send(command: UInt8, payload: [UInt8], interFragmentDelay: TimeInterval = 0) throws -> Int {
        let offsets = Array(stride(from: 0, to: payload.count, by: session.transport.payloadCapacity))
        for (index, offset) in offsets.enumerated() {
            let chunk = Array(payload[offset..<min(payload.count, offset + session.transport.payloadCapacity)])
            try session.request(command: command, offset: offset, length: chunk.count, payload: chunk)
            if interFragmentDelay > 0 && index + 1 < offsets.count {
                sleepAction(interFragmentDelay)
            }
        }
        return offsets.count
    }

    @discardableResult
    private func sendFragments(_ fragments: [HIDRequest], interFragmentDelay: TimeInterval = 0) throws -> Int {
        for (index, req) in fragments.enumerated() {
            try session.request(command: req.command, offset: req.offset, length: req.length, payload: req.payload)
            if interFragmentDelay > 0 && index + 1 < fragments.count {
                sleepAction(interFragmentDelay)
            }
        }
        return fragments.count
    }

    private func restore(original: [UInt8], keysStarted: Bool, pixelsStarted: Bool) throws {
        let targetCount = session.transport.configurationSize
        let current = try session.read(command: 0x14, count: targetCount)
        let commonCount = min(original.count, current.count)
        let originalPrefix = Array(original.prefix(commonCount))
        let currentPrefix = Array(current.prefix(commonCount))
        guard currentPrefix != originalPrefix else { return }
        guard LightingConfigurationRestore.permitsRestore(
            original: originalPrefix,
            current: currentPrefix,
            keysStarted: keysStarted,
            pixelsStarted: pixelsStarted
        ) else {
            throw LightingSessionError.externalConfigurationChanged
        }
        let payloadToWrite: [UInt8]
        if original.count == targetCount {
            payloadToWrite = original
        } else if targetCount == 64 && original.count == 56 {
            // Preserve the 2.4G-only trailing bytes (56..<64) while restoring bytes 0..<56.
            payloadToWrite = original + Array(current.dropFirst(56))
        } else if targetCount == 56 && original.count == 64 {
            payloadToWrite = Array(original.prefix(56))
        } else {
            throw LightingSessionError.invalidRecovery
        }
        try send(command: 0x15, payload: payloadToWrite)
        if session.transport == .wired {
            let completion = original.count == 64 ? Array(original.dropFirst(56)) : [UInt8](repeating: 0, count: 8)
            try session.request(command: 0x15, offset: 56, length: 8, payload: completion)
        }
        for attempt in 0..<maxRestorePolls {
            if try session.read(command: 0x14, count: targetCount) == payloadToWrite {
                return
            }
            if attempt + 1 < maxRestorePolls {
                sleepAction(sleepInterval)
            }
        }
        throw LightingSessionError.restorationFailed
    }
}
