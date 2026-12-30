import Foundation

/// Editable onboard keymap layers exposed by ATK YOGO 75 PRO firmware `1.26`.
/// Layer 3 (`0x18/0x1E/0x1F`) and Layer 4 (`0x19/0x20/0x21`) are pure factory defaults
/// even under `isMacMode == true`, so v1.4.0 writes strictly `.base` and `.fn`.
public enum OnboardKeyLayer: String, CaseIterable, Codable, Identifiable, Sendable {
    case base
    case fn

    public var id: String { rawValue }

    public var readCommand: UInt8 {
        switch self {
        case .base: 0x1A
        case .fn: 0x1C
        }
    }

    public var writeCommand: UInt8 {
        switch self {
        case .base: 0x1B
        case .fn: 0x1D
        }
    }

    public var defaultCommand: UInt8 {
        switch self {
        case .base: 0x16
        case .fn: 0x17
        }
    }

    public var label: String {
        switch self {
        case .base: "基础层 (Base)"
        case .fn: "Fn 层"
        }
    }

    public var shortLabel: String {
        switch self {
        case .base: "Base"
        case .fn: "Fn"
        }
    }

    public var backupPrefix: String {
        switch self {
        case .base: "onboard-normal-layer"
        case .fn: "onboard-fn-layer"
        }
    }

    public var latestBackupFileName: String {
        switch self {
        case .base: OnboardNormalLayerCodec.latestBackupFileName
        case .fn: "onboard-fn-layer.latest.json"
        }
    }
}

/// 8-bit USB HID modifier bitmask stored in byte 1 of `0x10` standard key triples.
public struct OnboardHIDModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let leftControl  = OnboardHIDModifiers(rawValue: 0x01)
    public static let leftShift    = OnboardHIDModifiers(rawValue: 0x02)
    public static let leftAlt      = OnboardHIDModifiers(rawValue: 0x04)
    public static let leftGUI      = OnboardHIDModifiers(rawValue: 0x08)
    public static let rightControl = OnboardHIDModifiers(rawValue: 0x10)
    public static let rightShift   = OnboardHIDModifiers(rawValue: 0x20)
    public static let rightAlt     = OnboardHIDModifiers(rawValue: 0x40)
    public static let rightGUI     = OnboardHIDModifiers(rawValue: 0x80)

    public init(actionModifiers: Set<ActionModifier>) {
        var mask: UInt8 = 0
        if actionModifiers.contains(.control) { mask |= Self.leftControl.rawValue }
        if actionModifiers.contains(.shift)   { mask |= Self.leftShift.rawValue }
        if actionModifiers.contains(.option)  { mask |= Self.leftAlt.rawValue }
        if actionModifiers.contains(.command) { mask |= Self.leftGUI.rawValue }
        self.init(rawValue: mask)
    }

    public var actionModifiers: Set<ActionModifier> {
        var set = Set<ActionModifier>()
        if contains(.leftControl) || contains(.rightControl) { set.insert(.control) }
        if contains(.leftShift) || contains(.rightShift)     { set.insert(.shift) }
        if contains(.leftAlt) || contains(.rightAlt)         { set.insert(.option) }
        if contains(.leftGUI) || contains(.rightGUI)         { set.insert(.command) }
        return set
    }

    public var symbolPrefix: String {
        var prefix = ""
        if contains(.leftControl) || contains(.rightControl) { prefix += "⌃" }
        if contains(.leftAlt) || contains(.rightAlt)         { prefix += "⌥" }
        if contains(.leftShift) || contains(.rightShift)     { prefix += "⇧" }
        if contains(.leftGUI) || contains(.rightGUI)         { prefix += "⌘" }
        return prefix
    }
}

/// Lossless 3-byte representation of every slot in ATK YOGO 75 PRO key layers (`0x16...0x21`).
public enum OnboardKeyCode: Codable, Equatable, Hashable, Sendable {
    case standard(modifiers: OnboardHIDModifiers, usage: UInt8)
    case consumer(usage: UInt16)
    case vendor(code: UInt8, param: UInt8)
    case macro(index: UInt8, mode: UInt8)
    case macroRepeat(index: UInt8, count: UInt8)
    case fireKey(interval: UInt8, count: UInt8)
    case disabled
    case raw(UInt8, UInt8, UInt8)

    public init(bytes: [UInt8]) {
        guard bytes.count == 3 else {
            let b0 = bytes.indices.contains(0) ? bytes[0] : 0
            let b1 = bytes.indices.contains(1) ? bytes[1] : 0
            let b2 = bytes.indices.contains(2) ? bytes[2] : 0
            self = .raw(b0, b1, b2)
            return
        }
        let (b0, b1, b2) = (bytes[0], bytes[1], bytes[2])
        switch b0 {
        case 0x00 where b1 == 0 && b2 == 0:
            self = .disabled
        case 0x10:
            self = .standard(modifiers: OnboardHIDModifiers(rawValue: b1), usage: b2)
        case 0x30:
            self = .consumer(usage: UInt16(b1) | (UInt16(b2) << 8))
        case 0x50:
            self = .vendor(code: b1, param: b2)
        case 0x60:
            self = .macro(index: b1, mode: b2)
        case 0x61:
            self = .macroRepeat(index: b1, count: b2)
        case 0x70:
            self = .fireKey(interval: b1, count: b2)
        default:
            self = .raw(b0, b1, b2)
        }
    }

    public var encodedBytes: [UInt8] {
        switch self {
        case .standard(let mods, let usage):
            [0x10, mods.rawValue, usage]
        case .consumer(let usage):
            [0x30, UInt8(usage & 0xFF), UInt8((usage >> 8) & 0xFF)]
        case .vendor(let code, let param):
            [0x50, code, param]
        case .macro(let index, let mode):
            [0x60, index, mode]
        case .macroRepeat(let index, let count):
            [0x61, index, count]
        case .fireKey(let interval, let count):
            [0x70, interval, count]
        case .disabled:
            [0x00, 0x00, 0x00]
        case .raw(let b0, let b1, let b2):
            [b0, b1, b2]
        }
    }

    public var hexString: String {
        encodedBytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public var isMacroBinding: Bool {
        switch self {
        case .macro, .macroRepeat: true
        default: false
        }
    }

    /// When this triple is an unmodified standard HID usage supported by `ActionTrigger`,
    /// returns the corresponding host trigger candidate for automatic sync.
    public var hostTriggerCandidate: ActionTrigger? {
        guard case .standard(let modifiers, let usage) = self, modifiers.isEmpty else {
            return nil
        }
        return try? ActionTrigger(usage: UInt16(usage))
    }

    /// Compact legend rendered directly on keycaps in `.onboardKeyRemapper` mode.
    public var shortCapLabel: String {
        switch self {
        case .disabled:
            return "—"
        case .standard(let mods, let usage):
            if usage == 0 && mods.rawValue == 0 {
                return "—"
            }
            if usage == 0 {
                return mods.symbolPrefix
            }
            let base = MacKeyCodeCatalog.hidUsageShortLabel(for: usage)
            return mods.rawValue == 0 ? base : mods.symbolPrefix + base
        case .consumer(let usage):
            return OnboardConsumerKeyCatalog.shortLabel(for: usage)
        case .vendor(let code, let param):
            return OnboardVendorKeyCatalog.shortLabel(code: code, param: param)
        case .macro(let index, _), .macroRepeat(let index, _):
            return "M\(Int(index) + 1)"
        case .fireKey:
            return "连发"
        case .raw(let b0, let b1, let b2):
            return String(format: "%02X%02X%02X", b0, b1, b2)
        }
    }

    /// Full readable title for inspectors, diff rows, and accessibility labels.
    public var displayTitle: String {
        switch self {
        case .disabled:
            return "禁用（00 00 00）"
        case .standard(let mods, let usage):
            if usage == 0 && mods.rawValue == 0 {
                return "空按键（10 00 00）"
            }
            if usage == 0 {
                return "纯修饰键 \(mods.symbolPrefix)"
            }
            let base = MacKeyCodeCatalog.hidUsageLabel(for: usage)
            return mods.rawValue == 0 ? base : "\(mods.symbolPrefix)\(base)"
        case .consumer(let usage):
            return OnboardConsumerKeyCatalog.label(for: usage)
        case .vendor(let code, let param):
            return OnboardVendorKeyCatalog.label(code: code, param: param)
        case .macro(let index, let mode):
            return "宏 #\(Int(index) + 1)（模式 \(mode)）"
        case .macroRepeat(let index, let count):
            return "宏 #\(Int(index) + 1)（重复 \(count) 次）"
        case .fireKey(let interval, let count):
            if count == 0xFF {
                return "火力键（间隔 \(interval) · 按住连发）"
            }
            return "火力键（间隔 \(interval) · \(count) 次）"
        case .raw(let b0, let b1, let b2):
            return String(format: "原始码 %02X %02X %02X", b0, b1, b2)
        }
    }
}

// MARK: - Consumer & Vendor Key Catalogs

public enum OnboardConsumerCategory: String, CaseIterable, Identifiable, Sendable {
    case media
    case systemAndDisplay
    case officeAndBrowser

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .media: "媒体控制"
        case .systemAndDisplay: "系统与显示"
        case .officeAndBrowser: "办公与浏览器"
        }
    }
}

public struct OnboardConsumerKeyItem: Equatable, Identifiable, Sendable {
    public let usage: UInt16
    public let category: OnboardConsumerCategory
    public let title: String
    public let shortLabel: String

    public var id: UInt16 { usage }
}

public enum OnboardConsumerKeyCatalog {
    public static let all: [OnboardConsumerKeyItem] = [
        // 媒体控制
        OnboardConsumerKeyItem(usage: 0x00E9, category: .media, title: "音量增大", shortLabel: "VOL+"),
        OnboardConsumerKeyItem(usage: 0x00EA, category: .media, title: "音量减小", shortLabel: "VOL-"),
        OnboardConsumerKeyItem(usage: 0x00E2, category: .media, title: "静音", shortLabel: "MUTE"),
        OnboardConsumerKeyItem(usage: 0x00CD, category: .media, title: "播放 / 暂停", shortLabel: "⏯"),
        OnboardConsumerKeyItem(usage: 0x00B5, category: .media, title: "下一曲", shortLabel: "⏭"),
        OnboardConsumerKeyItem(usage: 0x00B6, category: .media, title: "上一曲", shortLabel: "⏮"),
        OnboardConsumerKeyItem(usage: 0x00B7, category: .media, title: "停止播放", shortLabel: "⏹"),
        // 系统与显示
        OnboardConsumerKeyItem(usage: 0x006F, category: .systemAndDisplay, title: "屏幕亮度增加", shortLabel: "BRT+"),
        OnboardConsumerKeyItem(usage: 0x0070, category: .systemAndDisplay, title: "屏幕亮度降低", shortLabel: "BRT-"),
        OnboardConsumerKeyItem(usage: 0x01CB, category: .systemAndDisplay, title: "原厂上侧键功能（30 CB 01）", shortLabel: "M1原"),
        OnboardConsumerKeyItem(usage: 0x00CF, category: .systemAndDisplay, title: "原厂下侧键 / 语音（30 CF 00）", shortLabel: "M2原"),
        // 办公与浏览器
        OnboardConsumerKeyItem(usage: 0x0192, category: .officeAndBrowser, title: "打开计算器", shortLabel: "CALC"),
        OnboardConsumerKeyItem(usage: 0x018A, category: .officeAndBrowser, title: "打开邮件", shortLabel: "MAIL"),
        OnboardConsumerKeyItem(usage: 0x0221, category: .officeAndBrowser, title: "搜索", shortLabel: "🔍"),
        OnboardConsumerKeyItem(usage: 0x0223, category: .officeAndBrowser, title: "浏览器主页", shortLabel: "HOME"),
        OnboardConsumerKeyItem(usage: 0x0224, category: .officeAndBrowser, title: "浏览器后退", shortLabel: "◀WEB"),
        OnboardConsumerKeyItem(usage: 0x0225, category: .officeAndBrowser, title: "浏览器前进", shortLabel: "WEB▶"),
        OnboardConsumerKeyItem(usage: 0x0227, category: .officeAndBrowser, title: "刷新网页", shortLabel: "↻WEB")
    ]

    private static let byUsage: [UInt16: OnboardConsumerKeyItem] = Dictionary(uniqueKeysWithValues: all.map { ($0.usage, $0) })

    public static func items(in category: OnboardConsumerCategory) -> [OnboardConsumerKeyItem] {
        all.filter { $0.category == category }
    }

    public static func label(for usage: UInt16) -> String {
        byUsage[usage]?.title ?? String(format: "多媒体 0x%04X", usage)
    }

    public static func shortLabel(for usage: UInt16) -> String {
        byUsage[usage]?.shortLabel ?? String(format: "C%03X", usage)
    }
}

public enum OnboardVendorKeyCatalog {
    public static func label(code: UInt8, param: UInt8) -> String {
        guard param == 0 else {
            return String(format: "厂商功能 50 %02X %02X", code, param)
        }
        switch code {
        case 0x02: return "Fn 层切换（受保护）"
        case 0x41: return "长按恢复出厂设置"
        case 0x47: return "原厂旋钮逆时针（音量-）"
        case 0x48: return "原厂旋钮顺时针（音量+）"
        case 0x09: return "切换板载背光模式（0x09）"
        case 0x0A...0x11: return String(format: "无线/系统预设（50 %02X 00）", code)
        case 0x2B, 0x2D, 0x2F, 0x30: return String(format: "灯效调节（50 %02X 00）", code)
        case 0x31...0x37: return String(format: "板载快捷功能（50 %02X 00）", code)
        case 0x39, 0x3C, 0x3E: return String(format: "板载快捷功能（50 %02X 00）", code)
        default: return String(format: "厂商功能 50 %02X 00", code)
        }
    }

    public static func shortLabel(code: UInt8, param: UInt8) -> String {
        guard param == 0 else {
            return String(format: "V%02X", code)
        }
        switch code {
        case 0x02: return "fn"
        case 0x41: return "RST"
        case 0x47: return "VOL-"
        case 0x48: return "VOL+"
        default: return String(format: "F%02X", code)
        }
    }
}

// MARK: - 128-Slot Firmware Mapping Catalog (REA-1.26 matrix.csv)

public struct OnboardKeySlotInfo: Equatable, Hashable, Identifiable, Sendable {
    public let slot: Int
    public let ledIndex: Int?
    public let control: KeyboardControl?
    public let defaultBaseBytes: [UInt8]
    public let defaultFnBytes: [UInt8]

    public var id: Int { slot }

    public var isPhysicalSlot: Bool {
        ledIndex != nil || control != nil
    }

    public var displayName: String {
        if let ledIndex, let pos = YogoKeyLayout.position(for: ledIndex) {
            return pos.label
        }
        if let control {
            switch control {
            case .sideUpper: return "白色上侧键 M1"
            case .sideLower: return "黑色下侧键 M2"
            case .rotaryCounterclockwise: return "旋钮逆时针"
            case .rotaryClockwise: return "旋钮顺时针"
            case .rotaryPress: return "旋钮按压"
            case .key: break
            }
        }
        return "保留槽 #\(slot)"
    }

    public func defaultBytes(for layer: OnboardKeyLayer) -> [UInt8] {
        switch layer {
        case .base: defaultBaseBytes
        case .fn: defaultFnBytes
        }
    }
}

public struct OnboardKeymapConflict: Equatable, Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case hostTriggerWillAutoSync
        case hostTriggerDuplicate
        case hostTriggerChanged
        case macroBindingOverwritten
        case protectedFnChanged
    }

    public let id: String
    public let slot: Int
    public let kind: Kind
    public let message: String

    public var isWarning: Bool {
        kind != .hostTriggerWillAutoSync
    }
}

public struct OnboardHostTriggerSyncPlan: Equatable, Sendable {
    public enum Change: Equatable, Sendable {
        case bound(control: KeyboardControl, previous: ActionTrigger?, updated: ActionTrigger)
        case unbound(control: KeyboardControl, previous: ActionTrigger)
        case skippedDuplicate(control: KeyboardControl, attempted: ActionTrigger)
    }

    public let changes: [Change]

    public init(changes: [Change]) {
        self.changes = changes
    }

    /// Computes host trigger updates for the 5 physical control slots (`46, 47, 112, 113, 114`)
    /// after a verified Base layer write. Always returns empty on `.fn`.
    public static func compute(
        layer: OnboardKeyLayer,
        originalBytes: [UInt8],
        appliedBytes: [UInt8],
        currentTriggers: [ControlTrigger]
    ) -> OnboardHostTriggerSyncPlan {
        guard layer == .base else {
            return OnboardHostTriggerSyncPlan(changes: [])
        }
        let changedSlots = Set(OnboardKeySlotCatalog.modifiedSlots(original: originalBytes, draft: appliedBytes))
        guard !changedSlots.isEmpty else {
            return OnboardHostTriggerSyncPlan(changes: [])
        }

        let triggerByControl = Dictionary(uniqueKeysWithValues: currentTriggers.map { ($0.control, $0.trigger) })
        let controlSlots: [OnboardRemapSlot] = OnboardRemapSlot.allCases
        var modifiedControls: [(control: KeyboardControl, previous: ActionTrigger?, candidate: ActionTrigger?)] = []
        var usedByUnchanged = Set<ActionTrigger>()

        for spec in controlSlots {
            let existing = triggerByControl[spec.control]
            if changedSlots.contains(spec.rawValue) {
                let nextCode = OnboardKeySlotCatalog.keyCode(at: spec.rawValue, in: appliedBytes)
                modifiedControls.append((spec.control, existing, nextCode?.hostTriggerCandidate))
            } else if let existing {
                usedByUnchanged.insert(existing)
            }
        }

        guard !modifiedControls.isEmpty else {
            return OnboardHostTriggerSyncPlan(changes: [])
        }

        var candidateCounts: [ActionTrigger: Int] = [:]
        for item in modifiedControls {
            if let candidate = item.candidate {
                candidateCounts[candidate, default: 0] += 1
            }
        }

        var changes: [Change] = []
        for item in modifiedControls {
            if let candidate = item.candidate {
                if usedByUnchanged.contains(candidate) || (candidateCounts[candidate] ?? 0) > 1 {
                    changes.append(.skippedDuplicate(control: item.control, attempted: candidate))
                    if let previous = item.previous, previous != candidate {
                        changes.append(.unbound(control: item.control, previous: previous))
                    }
                } else if item.previous != candidate {
                    changes.append(.bound(control: item.control, previous: item.previous, updated: candidate))
                }
            } else if let previous = item.previous {
                changes.append(.unbound(control: item.control, previous: previous))
            }
        }

        return OnboardHostTriggerSyncPlan(changes: changes)
    }

    /// Applies the planned trigger changes without dropping unrelated controls or action rules.
    public func applying(to currentTriggers: [ControlTrigger]) -> [ControlTrigger] {
        var affectedControls = Set<KeyboardControl>()
        var toInsert: [ControlTrigger] = []
        for change in changes {
            switch change {
            case .bound(let control, _, let updated):
                affectedControls.insert(control)
                toInsert.append(ControlTrigger(control: control, trigger: updated))
            case .unbound(let control, _):
                affectedControls.insert(control)
            case .skippedDuplicate:
                break
            }
        }
        guard !affectedControls.isEmpty else { return currentTriggers }
        let updatedTriggers = Set(toInsert.map(\.trigger))
        var next = currentTriggers.filter {
            !affectedControls.contains($0.control) && !updatedTriggers.contains($0.trigger)
        }
        next.append(contentsOf: toInsert)
        return next
    }
}

public enum OnboardKeySlotCatalog {
    public static let slotCount = 128
    public static let layerByteCount = slotCount * 3 // 384 bytes
    public static let protectedFnSlot = 90

    /// Exact 128-slot mapping transcribed from `REA-1.26/matrix.csv` (firmware `1.26`).
    public static let allSlots: [OnboardKeySlotInfo] = [
        OnboardKeySlotInfo(slot: 0, ledIndex: 0, control: nil, defaultBaseBytes: [0x10, 0x00, 0x29], defaultFnBytes: [0x50, 0x41, 0x00]),
        OnboardKeySlotInfo(slot: 1, ledIndex: 1, control: nil, defaultBaseBytes: [0x10, 0x00, 0x3A], defaultFnBytes: [0x30, 0x70, 0x00]),
        OnboardKeySlotInfo(slot: 2, ledIndex: 2, control: nil, defaultBaseBytes: [0x10, 0x00, 0x3B], defaultFnBytes: [0x30, 0x6F, 0x00]),
        OnboardKeySlotInfo(slot: 3, ledIndex: 3, control: nil, defaultBaseBytes: [0x10, 0x00, 0x3C], defaultFnBytes: [0x10, 0x08, 0x2B]),
        OnboardKeySlotInfo(slot: 4, ledIndex: 4, control: nil, defaultBaseBytes: [0x10, 0x00, 0x3D], defaultFnBytes: [0x30, 0x21, 0x02]),
        OnboardKeySlotInfo(slot: 5, ledIndex: 5, control: nil, defaultBaseBytes: [0x10, 0x00, 0x3E], defaultFnBytes: [0x10, 0x08, 0x0B]),
        OnboardKeySlotInfo(slot: 6, ledIndex: 6, control: nil, defaultBaseBytes: [0x10, 0x00, 0x3F], defaultFnBytes: [0x10, 0x00, 0x3F]),
        OnboardKeySlotInfo(slot: 7, ledIndex: 7, control: nil, defaultBaseBytes: [0x10, 0x00, 0x40], defaultFnBytes: [0x30, 0xB6, 0x00]),
        OnboardKeySlotInfo(slot: 8, ledIndex: 8, control: nil, defaultBaseBytes: [0x10, 0x00, 0x41], defaultFnBytes: [0x30, 0xCD, 0x00]),
        OnboardKeySlotInfo(slot: 9, ledIndex: 9, control: nil, defaultBaseBytes: [0x10, 0x00, 0x42], defaultFnBytes: [0x30, 0xB5, 0x00]),
        OnboardKeySlotInfo(slot: 10, ledIndex: 10, control: nil, defaultBaseBytes: [0x10, 0x00, 0x43], defaultFnBytes: [0x30, 0xE2, 0x00]),
        OnboardKeySlotInfo(slot: 11, ledIndex: 11, control: nil, defaultBaseBytes: [0x10, 0x00, 0x44], defaultFnBytes: [0x30, 0xEA, 0x00]),
        OnboardKeySlotInfo(slot: 12, ledIndex: 12, control: nil, defaultBaseBytes: [0x10, 0x00, 0x45], defaultFnBytes: [0x30, 0xE9, 0x00]),
        OnboardKeySlotInfo(slot: 13, ledIndex: 13, control: nil, defaultBaseBytes: [0x10, 0x00, 0x46], defaultFnBytes: [0x10, 0x00, 0x46]),
        OnboardKeySlotInfo(slot: 14, ledIndex: 14, control: nil, defaultBaseBytes: [0x10, 0x00, 0x49], defaultFnBytes: [0x50, 0x09, 0x00]),
        OnboardKeySlotInfo(slot: 15, ledIndex: 15, control: nil, defaultBaseBytes: [0x10, 0x00, 0x4C], defaultFnBytes: [0x10, 0x00, 0x4C]),
        OnboardKeySlotInfo(slot: 16, ledIndex: 16, control: nil, defaultBaseBytes: [0x10, 0x00, 0x35], defaultFnBytes: [0x10, 0x00, 0x35]),
        OnboardKeySlotInfo(slot: 17, ledIndex: 17, control: nil, defaultBaseBytes: [0x10, 0x00, 0x1E], defaultFnBytes: [0x50, 0x34, 0x00]),
        OnboardKeySlotInfo(slot: 18, ledIndex: 18, control: nil, defaultBaseBytes: [0x10, 0x00, 0x1F], defaultFnBytes: [0x50, 0x35, 0x00]),
        OnboardKeySlotInfo(slot: 19, ledIndex: 19, control: nil, defaultBaseBytes: [0x10, 0x00, 0x20], defaultFnBytes: [0x50, 0x36, 0x00]),
        OnboardKeySlotInfo(slot: 20, ledIndex: 20, control: nil, defaultBaseBytes: [0x10, 0x00, 0x21], defaultFnBytes: [0x50, 0x37, 0x00]),
        OnboardKeySlotInfo(slot: 21, ledIndex: 21, control: nil, defaultBaseBytes: [0x10, 0x00, 0x22], defaultFnBytes: [0x10, 0x00, 0x22]),
        OnboardKeySlotInfo(slot: 22, ledIndex: 22, control: nil, defaultBaseBytes: [0x10, 0x00, 0x23], defaultFnBytes: [0x10, 0x00, 0x23]),
        OnboardKeySlotInfo(slot: 23, ledIndex: 23, control: nil, defaultBaseBytes: [0x10, 0x00, 0x24], defaultFnBytes: [0x10, 0x00, 0x24]),
        OnboardKeySlotInfo(slot: 24, ledIndex: 24, control: nil, defaultBaseBytes: [0x10, 0x00, 0x25], defaultFnBytes: [0x10, 0x00, 0x25]),
        OnboardKeySlotInfo(slot: 25, ledIndex: 25, control: nil, defaultBaseBytes: [0x10, 0x00, 0x26], defaultFnBytes: [0x10, 0x00, 0x26]),
        OnboardKeySlotInfo(slot: 26, ledIndex: 26, control: nil, defaultBaseBytes: [0x10, 0x00, 0x27], defaultFnBytes: [0x10, 0x00, 0x27]),
        OnboardKeySlotInfo(slot: 27, ledIndex: 27, control: nil, defaultBaseBytes: [0x10, 0x00, 0x2D], defaultFnBytes: [0x50, 0x32, 0x00]),
        OnboardKeySlotInfo(slot: 28, ledIndex: 28, control: nil, defaultBaseBytes: [0x10, 0x00, 0x2E], defaultFnBytes: [0x50, 0x31, 0x00]),
        OnboardKeySlotInfo(slot: 29, ledIndex: 29, control: nil, defaultBaseBytes: [0x10, 0x00, 0x2A], defaultFnBytes: [0x50, 0x33, 0x00]),
        OnboardKeySlotInfo(slot: 30, ledIndex: 30, control: nil, defaultBaseBytes: [0x10, 0x00, 0x4A], defaultFnBytes: [0x10, 0x00, 0x4A]),
        OnboardKeySlotInfo(slot: 31, ledIndex: 45, control: nil, defaultBaseBytes: [0x10, 0x00, 0x4D], defaultFnBytes: [0x10, 0x00, 0x4D]),
        OnboardKeySlotInfo(slot: 32, ledIndex: 31, control: nil, defaultBaseBytes: [0x10, 0x00, 0x2B], defaultFnBytes: [0x10, 0x00, 0x2B]),
        OnboardKeySlotInfo(slot: 33, ledIndex: 32, control: nil, defaultBaseBytes: [0x10, 0x00, 0x14], defaultFnBytes: [0x50, 0x0B, 0x00]),
        OnboardKeySlotInfo(slot: 34, ledIndex: 33, control: nil, defaultBaseBytes: [0x10, 0x00, 0x1A], defaultFnBytes: [0x50, 0x0D, 0x00]),
        OnboardKeySlotInfo(slot: 35, ledIndex: 34, control: nil, defaultBaseBytes: [0x10, 0x00, 0x08], defaultFnBytes: [0x50, 0x10, 0x00]),
        OnboardKeySlotInfo(slot: 36, ledIndex: 35, control: nil, defaultBaseBytes: [0x10, 0x00, 0x15], defaultFnBytes: [0x50, 0x0E, 0x00]),
        OnboardKeySlotInfo(slot: 37, ledIndex: 36, control: nil, defaultBaseBytes: [0x10, 0x00, 0x17], defaultFnBytes: [0x10, 0x00, 0x17]),
        OnboardKeySlotInfo(slot: 38, ledIndex: 37, control: nil, defaultBaseBytes: [0x10, 0x00, 0x1C], defaultFnBytes: [0x10, 0x00, 0x1C]),
        OnboardKeySlotInfo(slot: 39, ledIndex: 38, control: nil, defaultBaseBytes: [0x10, 0x00, 0x18], defaultFnBytes: [0x10, 0x00, 0x18]),
        OnboardKeySlotInfo(slot: 40, ledIndex: 39, control: nil, defaultBaseBytes: [0x10, 0x00, 0x0C], defaultFnBytes: [0x10, 0x00, 0x0C]),
        OnboardKeySlotInfo(slot: 41, ledIndex: 40, control: nil, defaultBaseBytes: [0x10, 0x00, 0x12], defaultFnBytes: [0x10, 0x00, 0x12]),
        OnboardKeySlotInfo(slot: 42, ledIndex: 41, control: nil, defaultBaseBytes: [0x10, 0x00, 0x13], defaultFnBytes: [0x10, 0x00, 0x13]),
        OnboardKeySlotInfo(slot: 43, ledIndex: 42, control: nil, defaultBaseBytes: [0x10, 0x00, 0x2F], defaultFnBytes: [0x10, 0x00, 0x2F]),
        OnboardKeySlotInfo(slot: 44, ledIndex: 43, control: nil, defaultBaseBytes: [0x10, 0x00, 0x30], defaultFnBytes: [0x10, 0x00, 0x30]),
        OnboardKeySlotInfo(slot: 45, ledIndex: 44, control: nil, defaultBaseBytes: [0x10, 0x00, 0x31], defaultFnBytes: [0x10, 0x00, 0x31]),
        OnboardKeySlotInfo(slot: 46, ledIndex: nil, control: .sideUpper, defaultBaseBytes: [0x30, 0xCB, 0x01], defaultFnBytes: [0x30, 0xCB, 0x01]),
        OnboardKeySlotInfo(slot: 47, ledIndex: nil, control: .sideLower, defaultBaseBytes: [0x30, 0xCF, 0x00], defaultFnBytes: [0x30, 0xCF, 0x00]),
        OnboardKeySlotInfo(slot: 48, ledIndex: 46, control: nil, defaultBaseBytes: [0x10, 0x00, 0x39], defaultFnBytes: [0x10, 0x00, 0x39]),
        OnboardKeySlotInfo(slot: 49, ledIndex: 47, control: nil, defaultBaseBytes: [0x10, 0x00, 0x04], defaultFnBytes: [0x50, 0x0A, 0x00]),
        OnboardKeySlotInfo(slot: 50, ledIndex: 48, control: nil, defaultBaseBytes: [0x10, 0x00, 0x16], defaultFnBytes: [0x50, 0x0C, 0x00]),
        OnboardKeySlotInfo(slot: 51, ledIndex: 49, control: nil, defaultBaseBytes: [0x10, 0x00, 0x07], defaultFnBytes: [0x50, 0x11, 0x00]),
        OnboardKeySlotInfo(slot: 52, ledIndex: 50, control: nil, defaultBaseBytes: [0x10, 0x00, 0x09], defaultFnBytes: [0x50, 0x0F, 0x00]),
        OnboardKeySlotInfo(slot: 53, ledIndex: 51, control: nil, defaultBaseBytes: [0x10, 0x00, 0x0A], defaultFnBytes: [0x10, 0x00, 0x0A]),
        OnboardKeySlotInfo(slot: 54, ledIndex: 52, control: nil, defaultBaseBytes: [0x10, 0x00, 0x0B], defaultFnBytes: [0x50, 0x3E, 0x00]),
        OnboardKeySlotInfo(slot: 55, ledIndex: 53, control: nil, defaultBaseBytes: [0x10, 0x00, 0x0D], defaultFnBytes: [0x10, 0x00, 0x0D]),
        OnboardKeySlotInfo(slot: 56, ledIndex: 54, control: nil, defaultBaseBytes: [0x10, 0x00, 0x0E], defaultFnBytes: [0x10, 0x00, 0x0E]),
        OnboardKeySlotInfo(slot: 57, ledIndex: 55, control: nil, defaultBaseBytes: [0x10, 0x00, 0x0F], defaultFnBytes: [0x10, 0x00, 0x0F]),
        OnboardKeySlotInfo(slot: 58, ledIndex: 56, control: nil, defaultBaseBytes: [0x10, 0x00, 0x33], defaultFnBytes: [0x10, 0x00, 0x33]),
        OnboardKeySlotInfo(slot: 59, ledIndex: 57, control: nil, defaultBaseBytes: [0x10, 0x00, 0x34], defaultFnBytes: [0x10, 0x00, 0x34]),
        OnboardKeySlotInfo(slot: 60, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x32], defaultFnBytes: [0x10, 0x00, 0x32]),
        OnboardKeySlotInfo(slot: 61, ledIndex: 58, control: nil, defaultBaseBytes: [0x10, 0x00, 0x28], defaultFnBytes: [0x10, 0x00, 0x28]),
        OnboardKeySlotInfo(slot: 62, ledIndex: 59, control: nil, defaultBaseBytes: [0x10, 0x00, 0x4B], defaultFnBytes: [0x10, 0x00, 0x4B]),
        OnboardKeySlotInfo(slot: 63, ledIndex: 73, control: nil, defaultBaseBytes: [0x10, 0x00, 0x4E], defaultFnBytes: [0x10, 0x00, 0x4E]),
        OnboardKeySlotInfo(slot: 64, ledIndex: 60, control: nil, defaultBaseBytes: [0x10, 0x02, 0x00], defaultFnBytes: [0x10, 0x02, 0x00]),
        OnboardKeySlotInfo(slot: 65, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x64], defaultFnBytes: [0x10, 0x00, 0x64]),
        OnboardKeySlotInfo(slot: 66, ledIndex: 61, control: nil, defaultBaseBytes: [0x10, 0x00, 0x1D], defaultFnBytes: [0x10, 0x00, 0x1D]),
        OnboardKeySlotInfo(slot: 67, ledIndex: 62, control: nil, defaultBaseBytes: [0x10, 0x00, 0x1B], defaultFnBytes: [0x10, 0x00, 0x1B]),
        OnboardKeySlotInfo(slot: 68, ledIndex: 63, control: nil, defaultBaseBytes: [0x10, 0x00, 0x06], defaultFnBytes: [0x10, 0x00, 0x06]),
        OnboardKeySlotInfo(slot: 69, ledIndex: 64, control: nil, defaultBaseBytes: [0x10, 0x00, 0x19], defaultFnBytes: [0x10, 0x00, 0x19]),
        OnboardKeySlotInfo(slot: 70, ledIndex: 65, control: nil, defaultBaseBytes: [0x10, 0x00, 0x05], defaultFnBytes: [0x10, 0x00, 0x05]),
        OnboardKeySlotInfo(slot: 71, ledIndex: 66, control: nil, defaultBaseBytes: [0x10, 0x00, 0x11], defaultFnBytes: [0x10, 0x00, 0x11]),
        OnboardKeySlotInfo(slot: 72, ledIndex: 67, control: nil, defaultBaseBytes: [0x10, 0x00, 0x10], defaultFnBytes: [0x10, 0x00, 0x10]),
        OnboardKeySlotInfo(slot: 73, ledIndex: 68, control: nil, defaultBaseBytes: [0x10, 0x00, 0x36], defaultFnBytes: [0x10, 0x00, 0x36]),
        OnboardKeySlotInfo(slot: 74, ledIndex: 69, control: nil, defaultBaseBytes: [0x10, 0x00, 0x37], defaultFnBytes: [0x10, 0x00, 0x37]),
        OnboardKeySlotInfo(slot: 75, ledIndex: 70, control: nil, defaultBaseBytes: [0x10, 0x00, 0x38], defaultFnBytes: [0x10, 0x00, 0x38]),
        OnboardKeySlotInfo(slot: 76, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 77, ledIndex: 71, control: nil, defaultBaseBytes: [0x10, 0x20, 0x00], defaultFnBytes: [0x50, 0x39, 0x00]),
        OnboardKeySlotInfo(slot: 78, ledIndex: 72, control: nil, defaultBaseBytes: [0x10, 0x00, 0x52], defaultFnBytes: [0x50, 0x2F, 0x00]),
        OnboardKeySlotInfo(slot: 79, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 80, ledIndex: 74, control: nil, defaultBaseBytes: [0x10, 0x01, 0x00], defaultFnBytes: [0x10, 0x01, 0x00]),
        OnboardKeySlotInfo(slot: 81, ledIndex: 75, control: nil, defaultBaseBytes: [0x10, 0x08, 0x00], defaultFnBytes: [0x50, 0x3C, 0x00]),
        OnboardKeySlotInfo(slot: 82, ledIndex: 76, control: nil, defaultBaseBytes: [0x10, 0x04, 0x00], defaultFnBytes: [0x10, 0x04, 0x00]),
        OnboardKeySlotInfo(slot: 83, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 84, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 85, ledIndex: 77, control: nil, defaultBaseBytes: [0x10, 0x00, 0x2C], defaultFnBytes: [0x10, 0x00, 0x2C]),
        OnboardKeySlotInfo(slot: 86, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 87, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 88, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 89, ledIndex: 78, control: nil, defaultBaseBytes: [0x10, 0x40, 0x00], defaultFnBytes: [0x10, 0x40, 0x00]),
        OnboardKeySlotInfo(slot: 90, ledIndex: 79, control: nil, defaultBaseBytes: [0x50, 0x02, 0x00], defaultFnBytes: [0x50, 0x02, 0x00]),
        OnboardKeySlotInfo(slot: 91, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 92, ledIndex: 80, control: nil, defaultBaseBytes: [0x10, 0x10, 0x00], defaultFnBytes: [0x10, 0x10, 0x00]),
        OnboardKeySlotInfo(slot: 93, ledIndex: 81, control: nil, defaultBaseBytes: [0x10, 0x00, 0x50], defaultFnBytes: [0x50, 0x2D, 0x00]),
        OnboardKeySlotInfo(slot: 94, ledIndex: 82, control: nil, defaultBaseBytes: [0x10, 0x00, 0x51], defaultFnBytes: [0x50, 0x30, 0x00]),
        OnboardKeySlotInfo(slot: 95, ledIndex: 83, control: nil, defaultBaseBytes: [0x10, 0x00, 0x4F], defaultFnBytes: [0x50, 0x2B, 0x00]),
        OnboardKeySlotInfo(slot: 96, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 97, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 98, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 99, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 100, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 101, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 102, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 103, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 104, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 105, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 106, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 107, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 108, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 109, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 110, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 111, ledIndex: nil, control: nil, defaultBaseBytes: [0x10, 0x00, 0x00], defaultFnBytes: [0x10, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 112, ledIndex: nil, control: .rotaryCounterclockwise, defaultBaseBytes: [0x50, 0x47, 0x00], defaultFnBytes: [0x50, 0x47, 0x00]),
        OnboardKeySlotInfo(slot: 113, ledIndex: nil, control: .rotaryClockwise, defaultBaseBytes: [0x50, 0x48, 0x00], defaultFnBytes: [0x50, 0x48, 0x00]),
        OnboardKeySlotInfo(slot: 114, ledIndex: nil, control: .rotaryPress, defaultBaseBytes: [0x30, 0xE2, 0x00], defaultFnBytes: [0x30, 0xE2, 0x00]),
        OnboardKeySlotInfo(slot: 115, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 116, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 117, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 118, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 119, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 120, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 121, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 122, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 123, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 124, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 125, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 126, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00]),
        OnboardKeySlotInfo(slot: 127, ledIndex: nil, control: nil, defaultBaseBytes: [0x00, 0x00, 0x00], defaultFnBytes: [0x00, 0x00, 0x00])
    ]

    private static let byLEDIndex: [Int: OnboardKeySlotInfo] = Dictionary(
        uniqueKeysWithValues: allSlots.compactMap { info in info.ledIndex.map { ($0, info) } }
    )
    private static let byControl: [KeyboardControl: OnboardKeySlotInfo] = Dictionary(
        uniqueKeysWithValues: allSlots.compactMap { info in info.control.map { ($0, info) } }
    )

    public static let physicalSlots: [OnboardKeySlotInfo] = allSlots.filter(\.isPhysicalSlot)

    public static func info(forSlot slot: Int) -> OnboardKeySlotInfo? {
        guard (0..<slotCount).contains(slot) else { return nil }
        return allSlots[slot]
    }

    public static func slot(forLEDIndex ledIndex: Int) -> Int? {
        byLEDIndex[ledIndex]?.slot
    }

    public static func ledIndex(forSlot slot: Int) -> Int? {
        info(forSlot: slot)?.ledIndex
    }

    public static func slot(forControl control: KeyboardControl) -> Int? {
        byControl[control]?.slot
    }

    public static func isProtectedFnSlot(_ slot: Int) -> Bool {
        slot == protectedFnSlot
    }

    public static func defaultLayerBytes(for layer: OnboardKeyLayer) -> [UInt8] {
        var bytes = [UInt8]()
        bytes.reserveCapacity(layerByteCount)
        for item in allSlots {
            bytes.append(contentsOf: item.defaultBytes(for: layer))
        }
        return bytes
    }

    public static func keyCode(at slot: Int, in layerBytes: [UInt8]) -> OnboardKeyCode? {
        guard (0..<slotCount).contains(slot), layerBytes.count >= layerByteCount else { return nil }
        let start = slot * 3
        return OnboardKeyCode(bytes: Array(layerBytes[start..<(start + 3)]))
    }

    public static func setting(
        slot: Int,
        keyCode: OnboardKeyCode,
        in layerBytes: [UInt8]
    ) throws -> [UInt8] {
        guard layerBytes.count == layerByteCount else {
            throw OnboardKeymapError.invalidLayerLength(expected: layerByteCount, actual: layerBytes.count)
        }
        guard (0..<slotCount).contains(slot) else {
            throw OnboardKeymapError.invalidSlot(slot)
        }
        var updated = layerBytes
        let start = slot * 3
        updated.replaceSubrange(start..<(start + 3), with: keyCode.encodedBytes)
        return updated
    }

    public static func modifiedSlots(original: [UInt8], draft: [UInt8]) -> [Int] {
        guard original.count == layerByteCount, draft.count == layerByteCount else { return [] }
        var changed: [Int] = []
        for slot in 0..<slotCount {
            let start = slot * 3
            if original[start..<(start + 3)] != draft[start..<(start + 3)] {
                changed.append(slot)
            }
        }
        return changed
    }

    /// Detects host trigger conflicts (or auto-sync hints), overwritten macro bindings, and protected Fn edits.
    public static func detectConflicts(
        originalBytes: [UInt8],
        draftBytes: [UInt8],
        layer: OnboardKeyLayer,
        triggers: [ControlTrigger],
        autoSyncHostTriggers: Bool = true
    ) -> [OnboardKeymapConflict] {
        let changed = modifiedSlots(original: originalBytes, draft: draftBytes)
        guard !changed.isEmpty else { return [] }

        var conflicts: [OnboardKeymapConflict] = []
        let triggerByControl = Dictionary(uniqueKeysWithValues: triggers.map { ($0.control, $0.trigger) })
        let changedSet = Set(changed)

        // Precompute effective post-commit triggers across the 5 hardware controls when auto-sync is enabled.
        var effectiveControlTriggers: [KeyboardControl: ActionTrigger] = triggerByControl
        if layer == .base && autoSyncHostTriggers {
            for spec in OnboardRemapSlot.allCases where changedSet.contains(spec.rawValue) {
                if let candidate = keyCode(at: spec.rawValue, in: draftBytes)?.hostTriggerCandidate {
                    effectiveControlTriggers[spec.control] = candidate
                } else {
                    effectiveControlTriggers.removeValue(forKey: spec.control)
                }
            }
        }

        for slot in changed {
            guard let slotInfo = info(forSlot: slot),
                  let origCode = keyCode(at: slot, in: originalBytes),
                  let nextCode = keyCode(at: slot, in: draftBytes) else { continue }

            if isProtectedFnSlot(slot), nextCode != .vendor(code: 0x02, param: 0x00) {
                conflicts.append(OnboardKeymapConflict(
                    id: "fn-\(layer.rawValue)-\(slot)",
                    slot: slot,
                    kind: .protectedFnChanged,
                    message: "槽位 #\(slot)（\(slotInfo.displayName)）是系统 Fn 层切换键，改写后可能无法切回 Fn 层。"
                ))
            }

            if origCode.isMacroBinding && !nextCode.isMacroBinding {
                conflicts.append(OnboardKeymapConflict(
                    id: "macro-\(layer.rawValue)-\(slot)",
                    slot: slot,
                    kind: .macroBindingOverwritten,
                    message: "「\(slotInfo.displayName)」原绑定板载宏（\(origCode.displayTitle)），写入后将被替换为「\(nextCode.displayTitle)」。"
                ))
            }

            if layer == .base, let control = slotInfo.control {
                let oldTrigger = triggerByControl[control]
                if autoSyncHostTriggers, let newTrigger = nextCode.hostTriggerCandidate {
                    let duplicateOwner = effectiveControlTriggers.first { $0.key != control && $0.value == newTrigger }
                    if let duplicateOwner {
                        let ownerName = Self.slot(forControl: duplicateOwner.key).flatMap(info(forSlot:))?.displayName ?? "其他控件"
                        conflicts.append(OnboardKeymapConflict(
                            id: "trigger-dup-\(slot)",
                            slot: slot,
                            kind: .hostTriggerDuplicate,
                            message: "「\(slotInfo.displayName)」的触发键「\(newTrigger.label)」与「\(ownerName)」重复，写入后请改为其他独立键（如 F16–F20）。"
                        ))
                    } else if oldTrigger != newTrigger {
                        conflicts.append(OnboardKeymapConflict(
                            id: "trigger-sync-\(slot)",
                            slot: slot,
                            kind: .hostTriggerWillAutoSync,
                            message: "写入后将自动同步「\(slotInfo.displayName)」的主机触发键为「\(newTrigger.label)」。"
                        ))
                    }
                } else if let oldTrigger {
                    conflicts.append(OnboardKeymapConflict(
                        id: "trigger-\(slot)",
                        slot: slot,
                        kind: .hostTriggerChanged,
                        message: "「\(slotInfo.displayName)」当前已绑定 YogoPulse 主机劫持（\(oldTrigger.label)），改为「\(nextCode.displayTitle)」后对应主机动作将不再触发，需按需重新学习或改回独立触发键。"
                    ))
                }
            } else if layer == .base,
                      case .standard(let mods, let usage) = origCode,
                      mods.rawValue == 0,
                      let matching = triggers.first(where: { $0.trigger.usage == UInt16(usage) }),
                      nextCode.encodedBytes != origCode.encodedBytes {
                conflicts.append(OnboardKeymapConflict(
                    id: "trigger-usage-\(slot)",
                    slot: slot,
                    kind: .hostTriggerChanged,
                    message: "「\(slotInfo.displayName)」当前输出正被 YogoPulse 触发键「\(matching.trigger.label)」监听，改写可能影响主机动作。"
                ))
            }
        }

        return conflicts
    }
}

// MARK: - Read-Only Onboard Macro Codec (0x2C · FW 1.26 verified polarity)

public enum OnboardMacroError: Error, LocalizedError, Equatable, Sendable {
    case emptyBlock
    case badMagic
    case exceedsMaxCapacity(actual: Int, max: Int)
    case truncated(expected: Int, actual: Int)
    case invalidOffset(macroIndex: Int, offset: Int, totalBytes: Int)
    case macroBodyOutOfBounds(macroIndex: Int, endOffset: Int, totalBytes: Int)
    case readBackMismatch
    case unrecognizedExistingData(String)

    public var errorDescription: String? {
        switch self {
        case .emptyBlock:
            "板载宏数据为空"
        case .badMagic:
            "板载宏头部魔数不是 AA 55，已拒绝当作空宏库处理"
        case .exceedsMaxCapacity(let actual, let max):
            "板载宏总长度 \(actual) B 超过固件上限 \(max) B"
        case .truncated(let expected, let actual):
            "板载宏数据被截断（期望 \(expected) B，实得 \(actual) B）"
        case .invalidOffset(let idx, let offset, let total):
            "宏 #\(idx + 1) 偏移 \(offset) 越界（总长 \(total) B）"
        case .macroBodyOutOfBounds(let idx, let endOffset, let total):
            "宏 #\(idx + 1) 动作序列末端 \(endOffset) 越界（总长 \(total) B）"
        case .readBackMismatch:
            "写入板载宏后回读校验不一致，已尝试自动回滚原宏数据"
        case .unrecognizedExistingData(let detail):
            "检测到无法识别的既有板载宏区数据（\(detail)），已中止盲写；请先确认后再勾选强制覆盖"
        }
    }
}

public struct OnboardMacroAction: Codable, Equatable, Hashable, Sendable {
    public let delayMs: UInt16
    public let keyCode: UInt8
    public let flags: UInt8

    public init(delayMs: UInt16, keyCode: UInt8, flags: UInt8) {
        self.delayMs = delayMs
        self.keyCode = keyCode
        self.flags = flags
    }

    public static func keyPress(_ hidUsage: UInt8, delayMs: UInt16 = 20) -> OnboardMacroAction {
        OnboardMacroAction(delayMs: delayMs, keyCode: hidUsage, flags: 0x81)
    }

    public static func keyRelease(_ hidUsage: UInt8, delayMs: UInt16 = 20) -> OnboardMacroAction {
        OnboardMacroAction(delayMs: delayMs, keyCode: hidUsage, flags: 0x01)
    }

    public static func modifierPress(_ modifiers: OnboardHIDModifiers, delayMs: UInt16 = 20) -> OnboardMacroAction {
        OnboardMacroAction(delayMs: delayMs, keyCode: modifiers.rawValue, flags: 0x82)
    }

    public static func modifierRelease(_ modifiers: OnboardHIDModifiers, delayMs: UInt16 = 20) -> OnboardMacroAction {
        OnboardMacroAction(delayMs: delayMs, keyCode: modifiers.rawValue, flags: 0x02)
    }

    public func withDelay(_ newDelayMs: UInt16) -> OnboardMacroAction {
        OnboardMacroAction(delayMs: newDelayMs, keyCode: keyCode, flags: flags)
    }

    /// Verified on real ATK YOGO 75 PRO FW 1.26 (`cmd2C_macro` M1 46B dump):
    /// `bit7 == 1` (`0x80`) is **key down (press)**, `bit7 == 0` is **key up (release)**.
    public var isKeyDown: Bool {
        (flags & 0x80) != 0
    }

    public var kind: UInt8 {
        flags & 0x7F
    }

    public var isStandardKey: Bool {
        kind == 1
    }

    public var isModifier: Bool {
        kind == 2
    }

    public var keyDisplayName: String {
        switch kind {
        case 1:
            return MacKeyCodeCatalog.hidUsageLabel(for: keyCode)
        case 2:
            let mods = OnboardHIDModifiers(rawValue: keyCode)
            return Self.modifierNames(for: mods)
        default:
            return String(format: "T%d:0x%02X", kind, keyCode)
        }
    }

    public var displayTitle: String {
        let direction = isKeyDown ? "↓" : "↑"
        return "\(keyDisplayName) \(direction)"
    }

    private static func modifierNames(for mods: OnboardHIDModifiers) -> String {
        var parts: [String] = []
        if mods.contains(.leftControl)  { parts.append("LCtrl") }
        if mods.contains(.leftShift)    { parts.append("LShift") }
        if mods.contains(.leftAlt)      { parts.append("LOpt") }
        if mods.contains(.leftGUI)      { parts.append("LCmd") }
        if mods.contains(.rightControl) { parts.append("RCtrl") }
        if mods.contains(.rightShift)   { parts.append("RShift") }
        if mods.contains(.rightAlt)     { parts.append("ROpt") }
        if mods.contains(.rightGUI)     { parts.append("RCmd") }
        return parts.isEmpty ? String(format: "Mod 0x%02X", mods.rawValue) : parts.joined(separator: "+")
    }
}

public struct OnboardMacroEntry: Codable, Equatable, Identifiable, Sendable {
    public let index: Int
    public let offset: Int
    public let actions: [OnboardMacroAction]

    public var id: Int { index }

    public init(index: Int, offset: Int = 0, actions: [OnboardMacroAction]) {
        self.index = index
        self.offset = offset
        self.actions = actions
    }

    public var encodedBodyByteCount: Int {
        4 + actions.count * 4
    }

    public var summaryText: String {
        if actions.isEmpty { return "空宏" }
        return actions.map(\.displayTitle).joined(separator: " → ")
    }
}

public struct OnboardMacroLibrary: Codable, Equatable, Sendable {
    public static let maxCapacityBytes = 1024
    public static let headerSize = 8

    public let totalBytes: Int
    public let macroCount: Int
    public let macros: [OnboardMacroEntry]
    public let rawBytes: [UInt8]

    public init(totalBytes: Int, macroCount: Int, macros: [OnboardMacroEntry], rawBytes: [UInt8]) {
        self.totalBytes = totalBytes
        self.macroCount = macroCount
        self.macros = macros
        self.rawBytes = rawBytes
    }
}

/// Shared pure policy for keeping onboard macro baseline/draft synchronized across tab switches.
public enum OnboardMacroSyncPolicy {
    public static func hasUnsavedChanges(
        baselineActions: [[OnboardMacroAction]]?,
        draftActions: [[OnboardMacroAction]]
    ) -> Bool {
        guard let baselineActions else {
            return !draftActions.isEmpty
        }
        return baselineActions != draftActions
    }

    public static func reconciledDraft(
        existingBaseline: OnboardMacroLibrary?,
        existingDraft: [OnboardMacroEntry],
        hardwareLibrary: OnboardMacroLibrary
    ) -> [OnboardMacroEntry] {
        let hadUnsaved = hasUnsavedChanges(
            baselineActions: existingBaseline?.macros.map(\.actions),
            draftActions: existingDraft.map(\.actions)
        )
        return hadUnsaved ? existingDraft : hardwareLibrary.macros
    }
}

public enum OnboardMacroCodec {
    public static func decode(_ bytes: [UInt8]) throws -> OnboardMacroLibrary {
        guard !bytes.isEmpty else {
            throw OnboardMacroError.emptyBlock
        }
        guard bytes.count >= OnboardMacroLibrary.headerSize else {
            throw OnboardMacroError.truncated(expected: OnboardMacroLibrary.headerSize, actual: bytes.count)
        }
        guard bytes[0] == 0xAA, bytes[1] == 0x55 else {
            throw OnboardMacroError.badMagic
        }
        let totalBytes = Int(bytes[2]) | (Int(bytes[3]) << 8)
        let macroCount = Int(bytes[4]) | (Int(bytes[5]) << 8)

        guard totalBytes <= OnboardMacroLibrary.maxCapacityBytes else {
            throw OnboardMacroError.exceedsMaxCapacity(actual: totalBytes, max: OnboardMacroLibrary.maxCapacityBytes)
        }
        let tableEnd = OnboardMacroLibrary.headerSize + macroCount * 2
        guard totalBytes >= tableEnd else {
            throw OnboardMacroError.truncated(expected: tableEnd, actual: totalBytes)
        }
        guard bytes.count >= totalBytes else {
            throw OnboardMacroError.truncated(expected: totalBytes, actual: bytes.count)
        }

        var offsets: [Int] = []
        offsets.reserveCapacity(macroCount)
        for i in 0..<macroCount {
            let pos = OnboardMacroLibrary.headerSize + i * 2
            let offset = Int(bytes[pos]) | (Int(bytes[pos + 1]) << 8)
            guard offset >= tableEnd, offset + 4 <= totalBytes else {
                throw OnboardMacroError.invalidOffset(macroIndex: i, offset: offset, totalBytes: totalBytes)
            }
            offsets.append(offset)
        }

        var entries: [OnboardMacroEntry] = []
        entries.reserveCapacity(macroCount)
        for (idx, offset) in offsets.enumerated() {
            let actionCount = Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
            let bodyStart = offset + 4
            let bodyEnd = bodyStart + actionCount * 4
            guard bodyEnd <= totalBytes else {
                throw OnboardMacroError.macroBodyOutOfBounds(macroIndex: idx, endOffset: bodyEnd, totalBytes: totalBytes)
            }
            var actions: [OnboardMacroAction] = []
            actions.reserveCapacity(actionCount)
            for j in 0..<actionCount {
                let aOff = bodyStart + j * 4
                let delay = UInt16(bytes[aOff]) | (UInt16(bytes[aOff + 1]) << 8)
                let code = bytes[aOff + 2]
                let flags = bytes[aOff + 3]
                actions.append(OnboardMacroAction(delayMs: delay, keyCode: code, flags: flags))
            }
            entries.append(OnboardMacroEntry(index: idx, offset: offset, actions: actions))
        }

        return OnboardMacroLibrary(
            totalBytes: totalBytes,
            macroCount: macroCount,
            macros: entries,
            rawBytes: Array(bytes.prefix(totalBytes))
        )
    }

    public static func encodedByteCount(for macros: [[OnboardMacroAction]]) -> Int {
        let tableSize = OnboardMacroLibrary.headerSize + macros.count * 2
        let bodiesSize = macros.reduce(0) { $0 + 4 + $1.count * 4 }
        return tableSize + bodiesSize
    }

    public static func encodedByteCount(for entries: [OnboardMacroEntry]) -> Int {
        encodedByteCount(for: entries.map(\.actions))
    }

    public static func encode(_ entries: [OnboardMacroEntry]) throws -> [UInt8] {
        try encode(macros: entries.map(\.actions))
    }

    /// Encodes a macro library using the FW 1.26 verified `AA 55` binary layout (`bit7 == 1` press).
    /// Always checks `totalBytes <= 1024` and self-validates via `decode(_:)` before returning.
    public static func encode(macros: [[OnboardMacroAction]]) throws -> [UInt8] {
        let totalBytes = encodedByteCount(for: macros)
        guard totalBytes <= OnboardMacroLibrary.maxCapacityBytes else {
            throw OnboardMacroError.exceedsMaxCapacity(actual: totalBytes, max: OnboardMacroLibrary.maxCapacityBytes)
        }

        var output = [UInt8](repeating: 0, count: totalBytes)
        output[0] = 0xAA
        output[1] = 0x55
        output[2] = UInt8(truncatingIfNeeded: totalBytes)
        output[3] = UInt8(truncatingIfNeeded: totalBytes >> 8)
        output[4] = UInt8(truncatingIfNeeded: macros.count)
        output[5] = UInt8(truncatingIfNeeded: macros.count >> 8)
        output[6] = 0
        output[7] = 0

        var cursor = OnboardMacroLibrary.headerSize + macros.count * 2
        for (idx, actions) in macros.enumerated() {
            let offsetPos = OnboardMacroLibrary.headerSize + idx * 2
            output[offsetPos] = UInt8(truncatingIfNeeded: cursor)
            output[offsetPos + 1] = UInt8(truncatingIfNeeded: cursor >> 8)

            let count = actions.count
            output[cursor] = UInt8(truncatingIfNeeded: count)
            output[cursor + 1] = UInt8(truncatingIfNeeded: count >> 8)
            output[cursor + 2] = 0
            output[cursor + 3] = 0
            cursor += 4

            for action in actions {
                output[cursor] = UInt8(truncatingIfNeeded: action.delayMs)
                output[cursor + 1] = UInt8(truncatingIfNeeded: action.delayMs >> 8)
                output[cursor + 2] = action.keyCode
                output[cursor + 3] = action.flags
                cursor += 4
            }
        }

        _ = try decode(output)
        return output
    }

    /// Returns press actions in LIFO order that lack a matching release action later in `actions`.
    public static func unreleasedPresses(in actions: [OnboardMacroAction]) -> [OnboardMacroAction] {
        var openStack: [OnboardMacroAction] = []
        for action in actions {
            guard action.isStandardKey || action.isModifier else { continue }
            if action.isKeyDown {
                openStack.append(action)
            } else if let matchIndex = openStack.lastIndex(where: { $0.kind == action.kind && $0.keyCode == action.keyCode }) {
                openStack.remove(at: matchIndex)
            }
        }
        return openStack.reversed()
    }

    /// Generates closing release steps in reverse press order to prevent stuck keys or modifiers.
    public static func closingReleaseActions(
        for actions: [OnboardMacroAction],
        delayMs: UInt16 = 20
    ) -> [OnboardMacroAction] {
        unreleasedPresses(in: actions).map { press in
            OnboardMacroAction(delayMs: delayMs, keyCode: press.keyCode, flags: press.flags & 0x7F)
        }
    }

    /// Returns `true` when raw `0x2C` bytes represent either an uninitialized all-zero block or empty block.
    public static func isAllZeroOrEmpty(_ bytes: [UInt8]) -> Bool {
        bytes.isEmpty || bytes.allSatisfy { $0 == 0 }
    }
}

// MARK: - Onboard Macro Backup & Local Name Stores

public struct OnboardMacroBackup: Codable, Equatable, Sendable {
    public let createdAt: Date
    public let transport: YogoTransport
    public let firmwareVersion: String
    public let originalBytes: [UInt8]
    public let reason: String

    public init(
        createdAt: Date = Date(),
        transport: YogoTransport,
        firmwareVersion: String,
        originalBytes: [UInt8],
        reason: String
    ) {
        self.createdAt = createdAt
        self.transport = transport
        self.firmwareVersion = firmwareVersion
        self.originalBytes = originalBytes
        self.reason = reason
    }
}

public enum OnboardMacroBackupStore {
    public static let backupPrefix = "onboard-macro"
    public static let latestFileName = "onboard-macro.latest.json"
    public static let maxRetainedBackups = 30

    @discardableResult
    public static func saveBackup(
        _ backup: OnboardMacroBackup,
        in directory: URL,
        maxRetained: Int = maxRetainedBackups
    ) throws -> (timestampedURL: URL, latestURL: URL) {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(backup)

        let millis = Int64((backup.createdAt.timeIntervalSince1970 * 1000).rounded())
        let timestampedURL = directory.appendingPathComponent("\(backupPrefix)-\(millis).json")
        let latestURL = directory.appendingPathComponent(latestFileName)

        try data.write(to: timestampedURL, options: .atomic)
        try data.write(to: latestURL, options: .atomic)

        if maxRetained > 0 {
            let prefix = "\(backupPrefix)-"
            let files = (try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            let matching = files
                .filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "json" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            if matching.count > maxRetained {
                for stale in matching.prefix(matching.count - maxRetained) {
                    try? fm.removeItem(at: stale)
                }
            }
        }

        return (timestampedURL, latestURL)
    }

    public static func loadLatestBackup(in directory: URL) throws -> (backup: OnboardMacroBackup, url: URL) {
        let latestURL = directory.appendingPathComponent(latestFileName)
        let data = try Data(contentsOf: latestURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(OnboardMacroBackup.self, from: data)
        return (backup, latestURL)
    }
}

public struct OnboardMacroNameStore: Sendable {
    public static let fileName = "onboard-macro-names.json"
    public let fileURL: URL

    public init(supportDirectoryURL: URL) {
        self.fileURL = supportDirectoryURL.appendingPathComponent(Self.fileName)
    }

    public func load() -> [Int: String] {
        guard let data = try? Data(contentsOf: fileURL),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        var mapped: [Int: String] = [:]
        for (key, value) in raw {
            if let idx = Int(key) {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    mapped[idx] = trimmed
                }
            }
        }
        return mapped
    }

    public func save(_ names: [Int: String]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var encodedDict: [String: String] = [:]
        for (idx, value) in names {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                encodedDict[String(idx)] = trimmed
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(encodedDict)
        try data.write(to: fileURL, options: .atomic)
    }

    /// Re-indexes stored local names after deleting macro at `removedIndex`.
    public static func reindexedNames(_ names: [Int: String], afterRemoving removedIndex: Int) -> [Int: String] {
        var next: [Int: String] = [:]
        for (idx, value) in names {
            if idx < removedIndex {
                next[idx] = value
            } else if idx > removedIndex {
                next[idx - 1] = value
            }
        }
        return next
    }
}
