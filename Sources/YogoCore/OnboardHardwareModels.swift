import Foundation

public struct YogoBatteryStatus: Codable, Equatable, Sendable {
    public static let lowBatteryThreshold = 15

    public let percentage: Int
    public let isCharging: Bool
    public let rawLevel: UInt8
    public let rawChargeState: UInt8
    public let transport: YogoTransport
    public let sampledAt: Date

    public init(
        percentage: Int,
        isCharging: Bool,
        rawLevel: UInt8,
        rawChargeState: UInt8,
        transport: YogoTransport,
        sampledAt: Date = Date()
    ) {
        self.percentage = min(100, max(0, percentage))
        self.isCharging = isCharging
        self.rawLevel = rawLevel
        self.rawChargeState = rawChargeState
        self.transport = transport
        self.sampledAt = sampledAt
    }

    /// Decodes command `0x30 power_info` response body bytes `[8, 9]` per firmware 1.26.
    public init(responseBytes: [UInt8], transport: YogoTransport, sampledAt: Date = Date()) throws {
        guard responseBytes.count >= 2 else {
            throw YogoProtocolError.shortPayload
        }
        let rawLevel = responseBytes[0]
        let rawCharge = responseBytes[1]
        self.init(
            percentage: min(100, Int(rawLevel)),
            isCharging: rawCharge == 2,
            rawLevel: rawLevel,
            rawChargeState: rawCharge,
            transport: transport,
            sampledAt: sampledAt
        )
    }

    public var isLowBattery: Bool {
        !isCharging && percentage <= Self.lowBatteryThreshold
    }

    public var displayText: String {
        "\(percentage)%"
    }

    public var detailText: String {
        if isCharging {
            return "\(percentage)%（充电中）"
        }
        if isLowBattery {
            return "\(percentage)%（低电量）"
        }
        return "\(percentage)%"
    }
}

/// Read-only decoded representation of the 58-field `0x14` onboard settings block.
/// Full `rawBytes` are preserved untouched for diagnostics and future write-back safety.
public struct YogoOnboardSettings: Codable, Equatable, Sendable {
    public let rawBytes: [UInt8]
    public let profile: UInt8

    // Main backlight (offsets 1...10)
    public let backlightEnabled: Bool
    public let backlightMode: UInt8
    public let backlightBrightness: UInt8
    public let backlightSpeedRaw: UInt8
    public let backlightColorful: Bool
    public let backlightColorIndex: UInt8
    public let backlightColor: RGBColor
    public let backlightCustomColorIndex: UInt8

    // Reserved logo + side light segments (offsets 11...28)
    public let reservedLogoAndSideBytes: [UInt8]

    // 6x6 dot matrix (offsets 29...37)
    public let dotMatrixEnabled: Bool
    public let dotMatrixMode: UInt8
    public let dotMatrixBrightness: UInt8
    public let dotMatrixSpeed: UInt8
    public let dotMatrixColorful: Bool
    public let dotMatrixColorIndex: UInt8
    public let dotMatrixColor: RGBColor

    // Performance / system switches (offsets 38...45)
    public let sixKeyRolloverEnabled: Bool
    public let isMacMode: Bool
    public let winKeyLocked: Bool
    public let wasdSwapped: Bool
    public let scanDelayRaw: UInt8
    public let layerByte: UInt8?
    public let fkeyChangeByte: UInt8?
    public let wheelModeByte: UInt8?

    // Sleep timers (offsets 46...51)
    public let sleepTimeoutSeconds: Int?
    public let deepSleepRawSeconds: Int?

    public init(rawBytes: [UInt8]) throws {
        guard rawBytes.count >= 43 else {
            throw YogoProtocolError.shortPayload
        }
        self.rawBytes = rawBytes
        self.profile = rawBytes[0]

        self.backlightEnabled = rawBytes[1] != 0
        self.backlightMode = rawBytes[2]
        self.backlightBrightness = rawBytes[3]
        self.backlightSpeedRaw = rawBytes[4]
        self.backlightColorful = rawBytes[5] != 0
        self.backlightColorIndex = rawBytes[6]
        self.backlightColor = RGBColor(red: rawBytes[7], green: rawBytes[8], blue: rawBytes[9])
        self.backlightCustomColorIndex = rawBytes[10]

        self.reservedLogoAndSideBytes = Array(rawBytes[11...28])

        self.dotMatrixEnabled = rawBytes[29] != 0
        self.dotMatrixMode = rawBytes[30]
        self.dotMatrixBrightness = rawBytes[31]
        self.dotMatrixSpeed = rawBytes[32]
        self.dotMatrixColorful = rawBytes[33] != 0
        self.dotMatrixColorIndex = rawBytes[34]
        self.dotMatrixColor = RGBColor(red: rawBytes[35], green: rawBytes[36], blue: rawBytes[37])

        // Per ATK HUB EVISION_V2 fieldMap: sixN == 0 means 6-key rollover ON; 1 means NKRO.
        self.sixKeyRolloverEnabled = rawBytes[38] == 0
        self.isMacMode = rawBytes[39] != 0
        self.winKeyLocked = rawBytes[40] != 0
        self.wasdSwapped = rawBytes[41] != 0
        self.scanDelayRaw = rawBytes[42]
        self.layerByte = rawBytes.count > 43 ? rawBytes[43] : nil
        self.fkeyChangeByte = rawBytes.count > 44 ? rawBytes[44] : nil
        self.wheelModeByte = rawBytes.count > 45 ? rawBytes[45] : nil

        if rawBytes.count >= 49 {
            self.sleepTimeoutSeconds = Int(rawBytes[46]) | (Int(rawBytes[47]) << 8) | (Int(rawBytes[48]) << 16)
        } else {
            self.sleepTimeoutSeconds = nil
        }
        if rawBytes.count >= 52 {
            self.deepSleepRawSeconds = Int(rawBytes[49]) | (Int(rawBytes[50]) << 8) | (Int(rawBytes[51]) << 16)
        } else {
            self.deepSleepRawSeconds = nil
        }
    }

    public var backlightSpeedDisplay: Int {
        abs(6 - Int(backlightSpeedRaw))
    }

    public var dotMatrixSpeedDisplay: Int {
        abs(6 - Int(dotMatrixSpeed))
    }

    public var isNKROEnabled: Bool {
        !sixKeyRolloverEnabled
    }

    public var isLowLatencyEnabled: Bool {
        scanDelayRaw == 0
    }

    public var backlightModeName: String {
        Self.backlightModeLabel(backlightMode)
    }

    public var dotMatrixModeName: String {
        Self.dotMatrixModeLabel(dotMatrixMode)
    }

    public var sleepTimeoutLabel: String {
        guard let seconds = sleepTimeoutSeconds else { return "未知" }
        if seconds == 65_535 {
            return "永不休眠"
        }
        if seconds >= 60 && seconds % 60 == 0 {
            return "\(seconds / 60) 分钟"
        }
        return "\(seconds) 秒"
    }

    public var rolloverLabel: String {
        sixKeyRolloverEnabled ? "6 键无冲" : "全键无冲 (NKRO)"
    }

    public var systemModeLabel: String {
        isMacMode ? "Mac 模式" : "Windows 模式"
    }

    public static func backlightModeLabel(_ mode: UInt8) -> String {
        switch mode {
        case 0: "关闭"
        case 1: "彩虹流光 1"
        case 2: "彩色呼吸"
        case 3: "呼吸"
        case 4: "彩虹"
        case 5: "单点亮起"
        case 6: "绚彩旋涡 1"
        case 7: "彩虹流光 2"
        case 8: "彩虹流光 4"
        case 9: "光谱波动 1"
        case 10: "光谱波动 2"
        case 11: "光谱波动 3"
        case 12: "霓虹"
        case 13: "云爆"
        case 14: "绚彩旋涡 2"
        case 15: "彩带飘扬 1"
        case 16: "光谱扩散 1"
        case 17: "彩虹交错"
        case 18: "光谱扩散 2"
        case 19: "彩虹流光 3"
        case 20: "动感彩虹"
        case 253: "自定义"
        case 254: "音乐律动"
        default: "模式 \(mode)"
        }
    }

    public static func dotMatrixModeLabel(_ mode: UInt8) -> String {
        switch mode {
        case 0: "星"
        case 1: "幽灵"
        case 2: "扫描"
        case 3: "光芒"
        case 4: "雨滴"
        case 5: "终端"
        case 6: "自定义"
        case 7: "打字"
        case 8: "烟花"
        case 9: "心跳"
        case 10: "心情"
        case 11: "数据穿梭"
        case 12: "YOGO"
        case 0xFF: "全灭"
        default: "模式 \(mode)"
        }
    }
}

public struct OnboardSlotInspection: Codable, Equatable, Sendable {
    public let slot: Int
    public let label: String
    public let bytes: [UInt8]
    public let hex: String
    public let isFactoryDefault: Bool
    public let isYogoPulseRecommended: Bool

    public init(slot: Int, label: String, bytes: [UInt8], factoryDefault: [UInt8], recommended: [UInt8]) {
        self.slot = slot
        self.label = label
        self.bytes = bytes
        self.hex = bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
        self.isFactoryDefault = (bytes == factoryDefault)
        self.isYogoPulseRecommended = (bytes == recommended)
    }
}

public struct YogoOnboardReadOnlyDump: Codable, Equatable, Sendable {
    public let capturedAt: Date
    public let transport: YogoTransport
    public let deviceInfo: YogoDeviceInfo?
    public let battery: YogoBatteryStatus?
    public let onboardSettings: YogoOnboardSettings?
    public let rawBlocksHex: [String: String]
    public let targetNormalSlots: [OnboardSlotInspection]
    public let errors: [String: String]

    public init(
        capturedAt: Date = Date(),
        transport: YogoTransport,
        deviceInfo: YogoDeviceInfo?,
        battery: YogoBatteryStatus?,
        onboardSettings: YogoOnboardSettings?,
        rawBlocksHex: [String: String],
        targetNormalSlots: [OnboardSlotInspection],
        errors: [String: String]
    ) {
        self.capturedAt = capturedAt
        self.transport = transport
        self.deviceInfo = deviceInfo
        self.battery = battery
        self.onboardSettings = onboardSettings
        self.rawBlocksHex = rawBlocksHex
        self.targetNormalSlots = targetNormalSlots
        self.errors = errors
    }
}

public enum OnboardKeymapError: Error, LocalizedError, Equatable, Sendable {
    case invalidLayerLength(expected: Int, actual: Int)
    case invalidSlot(Int)
    case invalidPatchLength(slot: Int, actual: Int)
    case duplicateSlotPatch(Int)
    case readBackMismatch(slot: Int?)
    case backupMissing(URL)

    public var errorDescription: String? {
        switch self {
        case .invalidLayerLength(let expected, let actual):
            return "普通层键位数据长度异常（预期 \(expected) 字节，实际 \(actual) 字节）"
        case .invalidSlot(let slot):
            return "非法键位槽号：\(slot)"
        case .invalidPatchLength(let slot, let actual):
            return "槽位 \(slot) 键值长度异常（预期 3 字节，实际 \(actual) 字节）"
        case .duplicateSlotPatch(let slot):
            return "存在重复的槽位修改请求：\(slot)"
        case .readBackMismatch(let slot):
            if let slot {
                return "回读校验失败（槽位 \(slot) 与写入值不一致），已尝试自动回滚原备份。"
            }
            return "回读校验失败（384 字节与写入内容不一致），已尝试自动回滚原备份。"
        case .backupMissing(let url):
            return "未找到板载备份文件：\(url.path)"
        }
    }
}

/// Verified physical slots in the 384-byte normal layer (`0x1A / 0x1B`) per REA-1.26 `matrix.csv`.
public enum OnboardRemapSlot: Int, CaseIterable, Codable, Identifiable, Sendable {
    case sideUpper = 46
    case sideLower = 47
    case rotaryCounterclockwise = 112
    case rotaryClockwise = 113
    case rotaryPress = 114

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .sideUpper: "上侧键（白色 M1）"
        case .sideLower: "下侧键（黑色 M2）"
        case .rotaryCounterclockwise: "旋钮逆时针"
        case .rotaryClockwise: "旋钮顺时针"
        case .rotaryPress: "旋钮按压"
        }
    }

    public var control: KeyboardControl {
        switch self {
        case .sideUpper: .sideUpper
        case .sideLower: .sideLower
        case .rotaryCounterclockwise: .rotaryCounterclockwise
        case .rotaryClockwise: .rotaryClockwise
        case .rotaryPress: .rotaryPress
        }
    }

    public var factoryDefaultBytes: [UInt8] {
        switch self {
        case .sideUpper: [0x30, 0xCB, 0x01]
        case .sideLower: [0x30, 0xCF, 0x00]
        case .rotaryCounterclockwise: [0x50, 0x47, 0x00]
        case .rotaryClockwise: [0x50, 0x48, 0x00]
        case .rotaryPress: [0x30, 0xE2, 0x00]
        }
    }

    public var factoryDefaultLabel: String {
        switch self {
        case .sideUpper: "原厂 30 CB 01"
        case .sideLower: "原厂 30 CF 00"
        case .rotaryCounterclockwise: "原厂 50 47 00（音量-候选）"
        case .rotaryClockwise: "原厂 50 48 00（音量+候选）"
        case .rotaryPress: "原厂 30 E2 00（静音）"
        }
    }

    public var recommendedUsage: UInt16 {
        switch self {
        case .sideUpper: 0x62 // Num 0
        case .sideLower: 0x59 // Num 1
        case .rotaryCounterclockwise: 0x5C // Num 4
        case .rotaryClockwise: 0x5E // Num 6
        case .rotaryPress: 0x5D // Num 5
        }
    }

    public var recommendedBytes: [UInt8] {
        [0x10, 0x00, UInt8(recommendedUsage)]
    }

    public var recommendedTriggerLabel: String {
        (try? ActionTrigger(usage: recommendedUsage).label) ?? String(format: "0x%02X", recommendedUsage)
    }
}

public struct OnboardSlotPatch: Codable, Equatable, Sendable {
    public let slot: Int
    public let bytes: [UInt8]

    public init(slot: Int, bytes: [UInt8]) throws {
        guard (0..<OnboardNormalLayerCodec.slotCount).contains(slot) else {
            throw OnboardKeymapError.invalidSlot(slot)
        }
        guard bytes.count == OnboardNormalLayerCodec.bytesPerSlot else {
            throw OnboardKeymapError.invalidPatchLength(slot: slot, actual: bytes.count)
        }
        self.slot = slot
        self.bytes = bytes
    }
}

public struct OnboardKeymapBackup: Codable, Equatable, Sendable {
    public let createdAt: Date
    public let transport: YogoTransport
    public let firmwareVersion: String
    public let layerCommand: UInt8
    public let originalBytes: [UInt8]
    public let originalHex: String
    public let reason: String

    public init(
        createdAt: Date = Date(),
        transport: YogoTransport,
        firmwareVersion: String,
        layerCommand: UInt8 = 0x1A,
        originalBytes: [UInt8],
        reason: String
    ) throws {
        guard originalBytes.count == OnboardNormalLayerCodec.layerByteCount else {
            throw OnboardKeymapError.invalidLayerLength(
                expected: OnboardNormalLayerCodec.layerByteCount,
                actual: originalBytes.count
            )
        }
        self.createdAt = createdAt
        self.transport = transport
        self.firmwareVersion = firmwareVersion
        self.layerCommand = layerCommand
        self.originalBytes = originalBytes
        self.originalHex = originalBytes.map { String(format: "%02x", $0) }.joined()
        self.reason = reason
    }
}

public struct OnboardKeymapWriteResult: Equatable, Sendable {
    public let backupURL: URL
    public let latestBackupURL: URL
    public let originalBytes: [UInt8]
    public let appliedBytes: [UInt8]
    public let patchedSlots: [Int]

    public init(backupURL: URL, latestBackupURL: URL, originalBytes: [UInt8], appliedBytes: [UInt8], patchedSlots: [Int]) {
        self.backupURL = backupURL
        self.latestBackupURL = latestBackupURL
        self.originalBytes = originalBytes
        self.appliedBytes = appliedBytes
        self.patchedSlots = patchedSlots
    }
}

public enum OnboardNormalLayerCodec {
    public static let slotCount = 128
    public static let bytesPerSlot = 3
    public static let layerByteCount = slotCount * bytesPerSlot // 384 bytes
    public static let latestBackupFileName = "onboard-normal-layer.latest.json"

    public static var yogoPulseRecommendedPatches: [OnboardSlotPatch] {
        OnboardRemapSlot.allCases.compactMap {
            try? OnboardSlotPatch(slot: $0.rawValue, bytes: $0.recommendedBytes)
        }
    }

    public static var factoryDefaultPatches: [OnboardSlotPatch] {
        OnboardRemapSlot.allCases.compactMap {
            try? OnboardSlotPatch(slot: $0.rawValue, bytes: $0.factoryDefaultBytes)
        }
    }

    public static var yogoPulseHostTriggers: [ControlTrigger] {
        OnboardRemapSlot.allCases.compactMap { slot in
            guard let trigger = try? ActionTrigger(usage: slot.recommendedUsage) else { return nil }
            return ControlTrigger(control: slot.control, trigger: trigger)
        }
    }

    public static func inspectTargetSlots(from layerBytes: [UInt8]) -> [OnboardSlotInspection] {
        guard layerBytes.count >= layerByteCount else { return [] }
        return OnboardRemapSlot.allCases.map { slot in
            let start = slot.rawValue * bytesPerSlot
            let slice = Array(layerBytes[start..<(start + bytesPerSlot)])
            return OnboardSlotInspection(
                slot: slot.rawValue,
                label: slot.label,
                bytes: slice,
                factoryDefault: slot.factoryDefaultBytes,
                recommended: slot.recommendedBytes
            )
        }
    }

    /// Replaces only the targeted 3-byte slots inside a 384-byte normal layer snapshot,
    /// leaving all other bytes verbatim.
    public static func apply(patches: [OnboardSlotPatch], to original: [UInt8]) throws -> [UInt8] {
        guard original.count == layerByteCount else {
            throw OnboardKeymapError.invalidLayerLength(expected: layerByteCount, actual: original.count)
        }
        var seen = Set<Int>()
        var updated = original
        for patch in patches {
            guard (0..<slotCount).contains(patch.slot) else {
                throw OnboardKeymapError.invalidSlot(patch.slot)
            }
            guard patch.bytes.count == bytesPerSlot else {
                throw OnboardKeymapError.invalidPatchLength(slot: patch.slot, actual: patch.bytes.count)
            }
            guard seen.insert(patch.slot).inserted else {
                throw OnboardKeymapError.duplicateSlotPatch(patch.slot)
            }
            let offset = patch.slot * bytesPerSlot
            updated.replaceSubrange(offset..<(offset + bytesPerSlot), with: patch.bytes)
        }
        return updated
    }

    public static func firstMismatchingSlot(expected: [UInt8], actual: [UInt8]) -> Int? {
        guard expected.count == layerByteCount, actual.count == layerByteCount else { return nil }
        for slot in 0..<slotCount {
            let offset = slot * bytesPerSlot
            if expected[offset..<(offset + bytesPerSlot)] != actual[offset..<(offset + bytesPerSlot)] {
                return slot
            }
        }
        return nil
    }

    public static func saveBackup(
        _ backup: OnboardKeymapBackup,
        in directory: URL,
        fileManager: FileManager = .default
    ) throws -> (timestampedURL: URL, latestURL: URL) {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let stamp = formatter.string(from: backup.createdAt)
        let timestampedURL = directory.appendingPathComponent("onboard-normal-layer-\(stamp).json")
        let latestURL = directory.appendingPathComponent(latestBackupFileName)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(backup)

        try data.write(to: timestampedURL, options: .atomic)
        try data.write(to: latestURL, options: .atomic)
        return (timestampedURL, latestURL)
    }

    public static func loadLatestBackup(
        from directory: URL,
        fileManager: FileManager = .default
    ) throws -> (backup: OnboardKeymapBackup, url: URL) {
        let latestURL = directory.appendingPathComponent(latestBackupFileName)
        guard fileManager.fileExists(atPath: latestURL.path) else {
            throw OnboardKeymapError.backupMissing(latestURL)
        }
        let data = try Data(contentsOf: latestURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(OnboardKeymapBackup.self, from: data)
        guard backup.originalBytes.count == layerByteCount else {
            throw OnboardKeymapError.invalidLayerLength(expected: layerByteCount, actual: backup.originalBytes.count)
        }
        return (backup, latestURL)
    }
}

/// Low-frequency battery polling & manual refresh debounce policy shared by AppCoordinator and tests.
public enum BatteryPollingPolicy {
    public static let pollIntervalSeconds: TimeInterval = 900.0
    public static let attachDelaySeconds: TimeInterval = 1.5
    public static let manualDebounceSeconds: TimeInterval = 2.0

    public static func shouldBackfillOnPopoverOpen(
        cachedBattery: YogoBatteryStatus?,
        isOnline: Bool,
        isRefreshing: Bool
    ) -> Bool {
        isOnline && !isRefreshing && cachedBattery == nil
    }

    public static func canTriggerManualRefresh(
        lastRefreshAt: Date?,
        now: Date,
        isOnline: Bool,
        isRefreshing: Bool
    ) -> Bool {
        guard isOnline && !isRefreshing else { return false }
        guard let lastRefreshAt else { return true }
        return now.timeIntervalSince(lastRefreshAt) >= manualDebounceSeconds
    }
}

/// Pure resolver preferring macOS 26 Apps launcher with automatic fallback to macOS 15 Launchpad.
public enum AppLauncherTargetResolver {
    public static let macOS26BundleID = "com.apple.apps.launcher"
    public static let macOS26AppPath = "/System/Applications/Apps.app"
    public static let macOS15BundleID = "com.apple.launchpad.launcher"
    public static let macOS15AppPath = "/System/Applications/Launchpad.app"

    public static func resolveURL(
        lookupByBundleID: (String) -> URL?,
        fileExists: (String) -> Bool
    ) -> URL? {
        if let url = lookupByBundleID(macOS26BundleID) {
            return url
        }
        if fileExists(macOS26AppPath) {
            return URL(fileURLWithPath: macOS26AppPath)
        }
        if let url = lookupByBundleID(macOS15BundleID) {
            return url
        }
        if fileExists(macOS15AppPath) {
            return URL(fileURLWithPath: macOS15AppPath)
        }
        return nil
    }
}
