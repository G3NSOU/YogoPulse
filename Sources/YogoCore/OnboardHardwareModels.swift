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
    public static let fullByteCount = 64
    public static let maxBrightnessRaw = 90
    public static let maxDotMatrixBrightnessRaw = 255
    public static let minSpeedUI = 1
    public static let maxSpeedUI = 7

    public let rawBytes: [UInt8]
    public let profile: UInt8

    // Main backlight (offsets 1...10; offset 1 is Active-Low: 0 = gate open/ON, 1 = hardware off)
    public let backlightHardwareGateOpen: Bool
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

    // 6x6 dot matrix (offsets 29...37; offset 29 is Active-Low: 0 = gate open/ON, 1 = hardware off)
    public let dotMatrixHardwareGateOpen: Bool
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

        // Per firmware 1.26 snapshots & official ATK HUB: offset 1 is Active-Low (0 = ON, 1 = OFF).
        self.backlightHardwareGateOpen = rawBytes[1] == 0
        self.backlightMode = rawBytes[2]
        self.backlightEnabled = (rawBytes[1] == 0) && (rawBytes[2] != 0)
        self.backlightBrightness = rawBytes[3]
        self.backlightSpeedRaw = rawBytes[4]
        self.backlightColorful = rawBytes[5] != 0
        self.backlightColorIndex = rawBytes[6]
        self.backlightColor = RGBColor(red: rawBytes[7], green: rawBytes[8], blue: rawBytes[9])
        self.backlightCustomColorIndex = rawBytes[10]

        self.reservedLogoAndSideBytes = Array(rawBytes[11...28])

        // Per firmware 1.26 snapshots & official ATK HUB: offset 29 is Active-Low (0 = ON, 1 = OFF).
        self.dotMatrixHardwareGateOpen = rawBytes[29] == 0
        self.dotMatrixMode = rawBytes[30]
        self.dotMatrixEnabled = (rawBytes[29] == 0) && (rawBytes[30] != 0xFF)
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
        min(Self.maxSpeedUI, max(Self.minSpeedUI, 7 - Int(backlightSpeedRaw)))
    }

    public var dotMatrixSpeedDisplay: Int {
        min(Self.maxSpeedUI, max(Self.minSpeedUI, 7 - Int(dotMatrixSpeed)))
    }

    public var backlightBrightnessPercent: Int {
        Int((Double(min(Int(backlightBrightness), Self.maxBrightnessRaw)) / Double(Self.maxBrightnessRaw) * 100.0).rounded())
    }

    public var dotMatrixBrightnessPercent: Int {
        let raw = min(Int(dotMatrixBrightness), Self.maxDotMatrixBrightnessRaw)
        guard raw > 0 else { return 0 }
        // Exact integer ceiling matching ATK HUB's `Math.ceil(raw / 255 * 100)`.
        return min(100, (raw * 100 + Self.maxDotMatrixBrightnessRaw - 1) / Self.maxDotMatrixBrightnessRaw)
    }

    public var backlightDirection: UInt8 {
        backlightCustomColorIndex
    }

    /// Returns a new 64-byte settings block applying only fields explicitly set in `patch`.
    /// All reserved/unknown offsets (`0`, `11...28`, `43...45`, `49...51`, `52...63`) remain verbatim.
    public func applying(_ patch: OnboardSettingsPatch) throws -> YogoOnboardSettings {
        guard rawBytes.count == Self.fullByteCount else {
            throw OnboardSettingsError.invalidLength(expected: Self.fullByteCount, actual: rawBytes.count)
        }
        var next = rawBytes

        if let v = patch.backlightEnabled { next[1] = v ? 0 : 1 }
        if let v = patch.backlightMode { next[2] = v }
        if let v = patch.backlightBrightness { next[3] = UInt8(min(Self.maxBrightnessRaw, max(0, v))) }
        if let v = patch.backlightSpeedUI {
            let clamped = min(Self.maxSpeedUI, max(Self.minSpeedUI, v))
            next[4] = UInt8(7 - clamped)
        }
        if let v = patch.backlightColorful { next[5] = v ? 1 : 0 }
        if let v = patch.backlightColorIndex { next[6] = v }
        if let c = patch.backlightColor {
            next[7] = c.red
            next[8] = c.green
            next[9] = c.blue
        }
        if let v = patch.backlightDirection { next[10] = v }

        if let v = patch.dotMatrixEnabled { next[29] = v ? 0 : 1 }
        if let v = patch.dotMatrixMode { next[30] = v }
        if let v = patch.dotMatrixBrightness { next[31] = UInt8(min(Self.maxDotMatrixBrightnessRaw, max(0, v))) }
        if let v = patch.dotMatrixSpeedUI {
            let clamped = min(Self.maxSpeedUI, max(Self.minSpeedUI, v))
            next[32] = UInt8(7 - clamped)
        }
        if let v = patch.dotMatrixColorful { next[33] = v ? 1 : 0 }
        if let v = patch.dotMatrixColorIndex { next[34] = v }
        if let c = patch.dotMatrixColor {
            next[35] = c.red
            next[36] = c.green
            next[37] = c.blue
        }

        if let sixKey = patch.sixKeyRolloverEnabled { next[38] = sixKey ? 0 : 1 }
        if let mac = patch.isMacMode { next[39] = mac ? 1 : 0 }
        if let lock = patch.winKeyLocked { next[40] = lock ? 1 : 0 }
        if let swap = patch.wasdSwapped { next[41] = swap ? 1 : 0 }
        if let lowLatency = patch.lowLatencyEnabled { next[42] = lowLatency ? 0 : 2 }
        if let sleepSeconds = patch.sleepTimeoutSeconds {
            let clamped = min(0x00FF_FFFF, max(0, sleepSeconds))
            next[46] = UInt8(truncatingIfNeeded: clamped)
            next[47] = UInt8(truncatingIfNeeded: clamped >> 8)
            next[48] = UInt8(truncatingIfNeeded: clamped >> 16)
        }

        return try YogoOnboardSettings(rawBytes: next)
    }

    public static func rawBrightness(fromPercent percent: Int) -> Int {
        let clamped = min(100, max(0, percent))
        return Int((Double(clamped) / 100.0 * Double(maxBrightnessRaw)).rounded())
    }

    public static func rawDotMatrixBrightness(fromPercent percent: Int) -> Int {
        let clamped = min(100, max(0, percent))
        return (clamped * maxDotMatrixBrightnessRaw) / 100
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
        case 0: "全灭"
        case 1: "彩虹流光1"
        case 2: "彩色呼吸"
        case 3: "单色呼吸"
        case 4: "彩虹"
        case 5: "单点亮"
        case 6: "彩色漩涡1"
        case 7: "彩虹流光2"
        case 8: "彩虹流光4"
        case 9: "光谱飘动1"
        case 10: "光谱飘动2"
        case 11: "光谱飘动3"
        case 12: "霓虹"
        case 13: "彩虹雨滴"
        case 14: "彩色漩涡2"
        case 15: "彩带飘动1"
        case 16: "光谱扩散1"
        case 17: "彩虹雨滴"
        case 18: "光谱扩散2"
        case 19: "彩虹流光3"
        case 20: "动态彩虹"
        case 253: "自定义"
        case 254: "音乐律动"
        default: "模式 \(mode)"
        }
    }

    public static func dotMatrixModeLabel(_ mode: UInt8) -> String {
        switch mode {
        case 0: "恒星"
        case 1: "幽灵"
        case 2: "扫描"
        case 3: "光芒四射"
        case 4: "雨滴"
        case 5: "终端"
        case 6: "自定义"
        case 7: "打字"
        case 8: "暗夜烟花"
        case 9: "爱心"
        case 10: "今日心情"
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
        case .rotaryCounterclockwise: "原厂 50 47 00（音量-）"
        case .rotaryClockwise: "原厂 50 48 00（音量+）"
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
        prefix: String = "onboard-normal-layer",
        latestFileName: String = OnboardNormalLayerCodec.latestBackupFileName,
        maxRetained: Int = OnboardSettingsCodec.maxRetainedTimestampedBackups,
        fileManager: FileManager = .default
    ) throws -> (timestampedURL: URL, latestURL: URL) {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let stamp = formatter.string(from: backup.createdAt)
        let timestampedURL = directory.appendingPathComponent("\(prefix)-\(stamp).json")
        let latestURL = directory.appendingPathComponent(latestFileName)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(backup)

        try data.write(to: timestampedURL, options: .atomic)
        try data.write(to: latestURL, options: .atomic)
        OnboardSettingsCodec.pruneBackups(
            prefix: prefix,
            latestFileName: latestFileName,
            in: directory,
            maxRetained: maxRetained,
            fileManager: fileManager
        )
        return (timestampedURL, latestURL)
    }

    public static func loadLatestBackup(
        from directory: URL,
        latestFileName: String = OnboardNormalLayerCodec.latestBackupFileName,
        fileManager: FileManager = .default
    ) throws -> (backup: OnboardKeymapBackup, url: URL) {
        let latestURL = directory.appendingPathComponent(latestFileName)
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

/// Partial mutation targeting only known, verified `0x14 / 0x15` offsets.
/// Unspecified fields remain `nil` and preserve hardware bytes verbatim.
public struct OnboardSettingsPatch: Codable, Equatable, Sendable {
    public var backlightEnabled: Bool?
    public var backlightMode: UInt8?
    public var backlightBrightness: Int?
    public var backlightSpeedUI: Int?
    public var backlightColorful: Bool?
    public var backlightColorIndex: UInt8?
    public var backlightColor: RGBColor?
    public var backlightDirection: UInt8?

    public var dotMatrixEnabled: Bool?
    public var dotMatrixMode: UInt8?
    public var dotMatrixBrightness: Int?
    public var dotMatrixSpeedUI: Int?
    public var dotMatrixColorful: Bool?
    public var dotMatrixColorIndex: UInt8?
    public var dotMatrixColor: RGBColor?

    public var sixKeyRolloverEnabled: Bool?
    public var isMacMode: Bool?
    public var winKeyLocked: Bool?
    public var wasdSwapped: Bool?
    public var lowLatencyEnabled: Bool?
    public var sleepTimeoutSeconds: Int?

    public init(
        backlightEnabled: Bool? = nil,
        backlightMode: UInt8? = nil,
        backlightBrightness: Int? = nil,
        backlightSpeedUI: Int? = nil,
        backlightColorful: Bool? = nil,
        backlightColorIndex: UInt8? = nil,
        backlightColor: RGBColor? = nil,
        backlightDirection: UInt8? = nil,
        dotMatrixEnabled: Bool? = nil,
        dotMatrixMode: UInt8? = nil,
        dotMatrixBrightness: Int? = nil,
        dotMatrixSpeedUI: Int? = nil,
        dotMatrixColorful: Bool? = nil,
        dotMatrixColorIndex: UInt8? = nil,
        dotMatrixColor: RGBColor? = nil,
        sixKeyRolloverEnabled: Bool? = nil,
        isMacMode: Bool? = nil,
        winKeyLocked: Bool? = nil,
        wasdSwapped: Bool? = nil,
        lowLatencyEnabled: Bool? = nil,
        sleepTimeoutSeconds: Int? = nil
    ) {
        self.backlightEnabled = backlightEnabled
        self.backlightMode = backlightMode
        self.backlightBrightness = backlightBrightness
        self.backlightSpeedUI = backlightSpeedUI
        self.backlightColorful = backlightColorful
        self.backlightColorIndex = backlightColorIndex
        self.backlightColor = backlightColor
        self.backlightDirection = backlightDirection
        self.dotMatrixEnabled = dotMatrixEnabled
        self.dotMatrixMode = dotMatrixMode
        self.dotMatrixBrightness = dotMatrixBrightness
        self.dotMatrixSpeedUI = dotMatrixSpeedUI
        self.dotMatrixColorful = dotMatrixColorful
        self.dotMatrixColorIndex = dotMatrixColorIndex
        self.dotMatrixColor = dotMatrixColor
        self.sixKeyRolloverEnabled = sixKeyRolloverEnabled
        self.isMacMode = isMacMode
        self.winKeyLocked = winKeyLocked
        self.wasdSwapped = wasdSwapped
        self.lowLatencyEnabled = lowLatencyEnabled
        self.sleepTimeoutSeconds = sleepTimeoutSeconds
    }

    public var isEmpty: Bool {
        self == OnboardSettingsPatch()
    }

    /// Merges a newer patch over `self` so rapid UI edits collapse into one `0x15` write.
    public func merged(with newer: OnboardSettingsPatch) -> OnboardSettingsPatch {
        OnboardSettingsPatch(
            backlightEnabled: newer.backlightEnabled ?? backlightEnabled,
            backlightMode: newer.backlightMode ?? backlightMode,
            backlightBrightness: newer.backlightBrightness ?? backlightBrightness,
            backlightSpeedUI: newer.backlightSpeedUI ?? backlightSpeedUI,
            backlightColorful: newer.backlightColorful ?? backlightColorful,
            backlightColorIndex: newer.backlightColorIndex ?? backlightColorIndex,
            backlightColor: newer.backlightColor ?? backlightColor,
            backlightDirection: newer.backlightDirection ?? backlightDirection,
            dotMatrixEnabled: newer.dotMatrixEnabled ?? dotMatrixEnabled,
            dotMatrixMode: newer.dotMatrixMode ?? dotMatrixMode,
            dotMatrixBrightness: newer.dotMatrixBrightness ?? dotMatrixBrightness,
            dotMatrixSpeedUI: newer.dotMatrixSpeedUI ?? dotMatrixSpeedUI,
            dotMatrixColorful: newer.dotMatrixColorful ?? dotMatrixColorful,
            dotMatrixColorIndex: newer.dotMatrixColorIndex ?? dotMatrixColorIndex,
            dotMatrixColor: newer.dotMatrixColor ?? dotMatrixColor,
            sixKeyRolloverEnabled: newer.sixKeyRolloverEnabled ?? sixKeyRolloverEnabled,
            isMacMode: newer.isMacMode ?? isMacMode,
            winKeyLocked: newer.winKeyLocked ?? winKeyLocked,
            wasdSwapped: newer.wasdSwapped ?? wasdSwapped,
            lowLatencyEnabled: newer.lowLatencyEnabled ?? lowLatencyEnabled,
            sleepTimeoutSeconds: newer.sleepTimeoutSeconds ?? sleepTimeoutSeconds
        )
    }
}

public enum OnboardSleepPreset: Int, CaseIterable, Identifiable, Sendable {
    case oneMinute = 60
    case threeMinutes = 180
    case fiveMinutes = 300
    case tenMinutes = 600
    case thirtyMinutes = 1800
    case never = 65_535

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .oneMinute: "1 分钟"
        case .threeMinutes: "3 分钟"
        case .fiveMinutes: "5 分钟"
        case .tenMinutes: "10 分钟"
        case .thirtyMinutes: "30 分钟"
        case .never: "永不休眠"
        }
    }
}

public enum OnboardSettingsError: Error, LocalizedError, Equatable, Sendable {
    case invalidLength(expected: Int, actual: Int)
    case readBackMismatch(command: UInt8, offset: Int?)
    case backupMissing(URL)
    case deviceDisconnectedDuringWrite

    public var errorDescription: String? {
        switch self {
        case let .invalidLength(expected, actual):
            "板载数据长度异常（预期 \(expected) 字节，实际 \(actual) 字节）"
        case let .readBackMismatch(command, offset):
            if let offset {
                String(format: "指令 0x%02X 回读校验失败（偏移 %d 不一致），已尝试自动回滚原备份。", command, offset)
            } else {
                String(format: "指令 0x%02X 回读校验失败，已尝试自动回滚原备份。", command)
            }
        case let .backupMissing(url):
            "未找到板载备份文件：\(url.path)"
        case .deviceDisconnectedDuringWrite:
            "写入期间设备连接已变化，请重连后检查状态。"
        }
    }
}

public struct OnboardBinaryBackup: Codable, Equatable, Sendable {
    public let createdAt: Date
    public let transport: YogoTransport
    public let firmwareVersion: String
    public let command: UInt8
    public let originalBytes: [UInt8]
    public let originalHex: String
    public let reason: String

    public init(
        createdAt: Date = Date(),
        transport: YogoTransport,
        firmwareVersion: String,
        command: UInt8,
        originalBytes: [UInt8],
        reason: String
    ) {
        self.createdAt = createdAt
        self.transport = transport
        self.firmwareVersion = firmwareVersion
        self.command = command
        self.originalBytes = originalBytes
        self.originalHex = originalBytes.map { String(format: "%02x", $0) }.joined()
        self.reason = reason
    }
}

public struct OnboardSettingsWriteResult: Equatable, Sendable {
    public let backupURL: URL
    public let latestBackupURL: URL
    public let originalBytes: [UInt8]
    public let appliedBytes: [UInt8]
    public let settings: YogoOnboardSettings

    public init(
        backupURL: URL,
        latestBackupURL: URL,
        originalBytes: [UInt8],
        appliedBytes: [UInt8],
        settings: YogoOnboardSettings
    ) {
        self.backupURL = backupURL
        self.latestBackupURL = latestBackupURL
        self.originalBytes = originalBytes
        self.appliedBytes = appliedBytes
        self.settings = settings
    }
}

public enum OnboardSettingsCodec {
    public static let settingsLatestFileName = "onboard-settings.latest.json"
    public static let customBacklightLatestFileName = "onboard-custom-backlight.latest.json"
    public static let dotMatrixLatestFileName = "onboard-dot-matrix.latest.json"

    public static func firstMismatchOffset(expected: [UInt8], actual: [UInt8]) -> Int? {
        let count = min(expected.count, actual.count)
        for index in 0..<count where expected[index] != actual[index] {
            return index
        }
        return expected.count == actual.count ? nil : count
    }

    public static let maxRetainedTimestampedBackups = 30

    public static func saveBackup(
        _ backup: OnboardBinaryBackup,
        prefix: String,
        latestFileName: String,
        in directory: URL,
        maxRetained: Int = maxRetainedTimestampedBackups,
        fileManager: FileManager = .default
    ) throws -> (timestampedURL: URL, latestURL: URL) {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let stamp = formatter.string(from: backup.createdAt)
        let timestampedURL = directory.appendingPathComponent("\(prefix)-\(stamp).json")
        let latestURL = directory.appendingPathComponent(latestFileName)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(backup)

        try data.write(to: timestampedURL, options: .atomic)
        try data.write(to: latestURL, options: .atomic)
        pruneBackups(prefix: prefix, latestFileName: latestFileName, in: directory, maxRetained: maxRetained, fileManager: fileManager)
        return (timestampedURL, latestURL)
    }

    static func pruneBackups(
        prefix: String,
        latestFileName: String,
        in directory: URL,
        maxRetained: Int,
        fileManager: FileManager
    ) {
        guard maxRetained > 0,
              let entries = try? fileManager.contentsOfDirectory(atPath: directory.path) else {
            return
        }
        let matching = entries
            .filter { $0.hasPrefix("\(prefix)-") && $0.hasSuffix(".json") && $0 != latestFileName }
            .sorted()
        guard matching.count > maxRetained else { return }
        let removeCount = matching.count - maxRetained
        for name in matching.prefix(removeCount) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    public static func loadLatestBackup(
        latestFileName: String,
        expectedLength: Int,
        from directory: URL,
        fileManager: FileManager = .default
    ) throws -> (backup: OnboardBinaryBackup, url: URL) {
        let latestURL = directory.appendingPathComponent(latestFileName)
        guard fileManager.fileExists(atPath: latestURL.path) else {
            throw OnboardSettingsError.backupMissing(latestURL)
        }
        let data = try Data(contentsOf: latestURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(OnboardBinaryBackup.self, from: data)
        guard backup.originalBytes.count == expectedLength else {
            throw OnboardSettingsError.invalidLength(expected: expectedLength, actual: backup.originalBytes.count)
        }
        return (backup, latestURL)
    }
}

/// Pure coalescing state for 400ms debounced `0x15` onboard settings writes.
public struct OnboardSettingsDebouncer: Equatable, Sendable {
    public static let defaultDelaySeconds: TimeInterval = 0.4

    public private(set) var pending: OnboardSettingsPatch?
    public private(set) var deadline: TimeInterval?
    public let delay: TimeInterval

    public init(delay: TimeInterval = Self.defaultDelaySeconds) {
        self.delay = max(0, delay)
    }

    public mutating func enqueue(_ patch: OnboardSettingsPatch, now: TimeInterval) {
        guard !patch.isEmpty else { return }
        if let existing = pending {
            pending = existing.merged(with: patch)
        } else {
            pending = patch
        }
        deadline = now + delay
    }

    public mutating func flushIfDue(now: TimeInterval) -> OnboardSettingsPatch? {
        guard let deadline, let pending, now + 1e-9 >= deadline else { return nil }
        self.pending = nil
        self.deadline = nil
        return pending
    }

    public mutating func drain() -> OnboardSettingsPatch? {
        let value = pending
        pending = nil
        deadline = nil
        return value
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
