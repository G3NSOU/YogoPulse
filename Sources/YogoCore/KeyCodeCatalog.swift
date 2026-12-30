import Foundation

/// Bidirectional catalog mapping macOS HIToolbox virtual key codes to readable labels
/// and USB HID Keyboard/Keypad usage IDs (reusable for v1.4 onboard key remapping).
public enum MacKeyCodeCatalog {
    public struct Entry: Equatable, Sendable {
        public let keyCode: UInt16
        public let label: String
        public let hidUsage: UInt8?

        public init(keyCode: UInt16, label: String, hidUsage: UInt8?) {
            self.keyCode = keyCode
            self.label = label
            self.hidUsage = hidUsage
        }
    }

    public static let entries: [Entry] = [
        // Letters
        Entry(keyCode: 0, label: "A", hidUsage: 0x04),
        Entry(keyCode: 11, label: "B", hidUsage: 0x05),
        Entry(keyCode: 8, label: "C", hidUsage: 0x06),
        Entry(keyCode: 2, label: "D", hidUsage: 0x07),
        Entry(keyCode: 14, label: "E", hidUsage: 0x08),
        Entry(keyCode: 3, label: "F", hidUsage: 0x09),
        Entry(keyCode: 5, label: "G", hidUsage: 0x0A),
        Entry(keyCode: 4, label: "H", hidUsage: 0x0B),
        Entry(keyCode: 34, label: "I", hidUsage: 0x0C),
        Entry(keyCode: 38, label: "J", hidUsage: 0x0D),
        Entry(keyCode: 40, label: "K", hidUsage: 0x0E),
        Entry(keyCode: 37, label: "L", hidUsage: 0x0F),
        Entry(keyCode: 46, label: "M", hidUsage: 0x10),
        Entry(keyCode: 45, label: "N", hidUsage: 0x11),
        Entry(keyCode: 31, label: "O", hidUsage: 0x12),
        Entry(keyCode: 35, label: "P", hidUsage: 0x13),
        Entry(keyCode: 12, label: "Q", hidUsage: 0x14),
        Entry(keyCode: 15, label: "R", hidUsage: 0x15),
        Entry(keyCode: 1, label: "S", hidUsage: 0x16),
        Entry(keyCode: 17, label: "T", hidUsage: 0x17),
        Entry(keyCode: 32, label: "U", hidUsage: 0x18),
        Entry(keyCode: 9, label: "V", hidUsage: 0x19),
        Entry(keyCode: 13, label: "W", hidUsage: 0x1A),
        Entry(keyCode: 7, label: "X", hidUsage: 0x1B),
        Entry(keyCode: 16, label: "Y", hidUsage: 0x1C),
        Entry(keyCode: 6, label: "Z", hidUsage: 0x1D),

        // Digits
        Entry(keyCode: 18, label: "1", hidUsage: 0x1E),
        Entry(keyCode: 19, label: "2", hidUsage: 0x1F),
        Entry(keyCode: 20, label: "3", hidUsage: 0x20),
        Entry(keyCode: 21, label: "4", hidUsage: 0x21),
        Entry(keyCode: 23, label: "5", hidUsage: 0x22),
        Entry(keyCode: 22, label: "6", hidUsage: 0x23),
        Entry(keyCode: 26, label: "7", hidUsage: 0x24),
        Entry(keyCode: 28, label: "8", hidUsage: 0x25),
        Entry(keyCode: 25, label: "9", hidUsage: 0x26),
        Entry(keyCode: 29, label: "0", hidUsage: 0x27),

        // Punctuation
        Entry(keyCode: 27, label: "-", hidUsage: 0x2D),
        Entry(keyCode: 24, label: "=", hidUsage: 0x2E),
        Entry(keyCode: 33, label: "[", hidUsage: 0x2F),
        Entry(keyCode: 30, label: "]", hidUsage: 0x30),
        Entry(keyCode: 42, label: "\\", hidUsage: 0x31),
        Entry(keyCode: 41, label: ";", hidUsage: 0x33),
        Entry(keyCode: 39, label: "'", hidUsage: 0x34),
        Entry(keyCode: 50, label: "`", hidUsage: 0x35),
        Entry(keyCode: 43, label: ",", hidUsage: 0x36),
        Entry(keyCode: 47, label: ".", hidUsage: 0x37),
        Entry(keyCode: 44, label: "/", hidUsage: 0x38),

        // Editing & Navigation
        Entry(keyCode: 36, label: "Return", hidUsage: 0x28),
        Entry(keyCode: 53, label: "Esc", hidUsage: 0x29),
        Entry(keyCode: 51, label: "⌫", hidUsage: 0x2A),
        Entry(keyCode: 48, label: "Tab", hidUsage: 0x2B),
        Entry(keyCode: 49, label: "Space", hidUsage: 0x2C),
        Entry(keyCode: 57, label: "CapsLock", hidUsage: 0x39),
        Entry(keyCode: 115, label: "Home", hidUsage: 0x4A),
        Entry(keyCode: 116, label: "PageUp", hidUsage: 0x4B),
        Entry(keyCode: 117, label: "⌦", hidUsage: 0x4C),
        Entry(keyCode: 119, label: "End", hidUsage: 0x4D),
        Entry(keyCode: 121, label: "PageDown", hidUsage: 0x4E),
        Entry(keyCode: 124, label: "→", hidUsage: 0x4F),
        Entry(keyCode: 123, label: "←", hidUsage: 0x50),
        Entry(keyCode: 125, label: "↓", hidUsage: 0x51),
        Entry(keyCode: 126, label: "↑", hidUsage: 0x52),

        // Function keys
        Entry(keyCode: 122, label: "F1", hidUsage: 0x3A),
        Entry(keyCode: 120, label: "F2", hidUsage: 0x3B),
        Entry(keyCode: 99, label: "F3", hidUsage: 0x3C),
        Entry(keyCode: 118, label: "F4", hidUsage: 0x3D),
        Entry(keyCode: 96, label: "F5", hidUsage: 0x3E),
        Entry(keyCode: 97, label: "F6", hidUsage: 0x3F),
        Entry(keyCode: 98, label: "F7", hidUsage: 0x40),
        Entry(keyCode: 100, label: "F8", hidUsage: 0x41),
        Entry(keyCode: 101, label: "F9", hidUsage: 0x42),
        Entry(keyCode: 109, label: "F10", hidUsage: 0x43),
        Entry(keyCode: 103, label: "F11", hidUsage: 0x44),
        Entry(keyCode: 111, label: "F12", hidUsage: 0x45),
        Entry(keyCode: 105, label: "F13", hidUsage: 0x68),
        Entry(keyCode: 107, label: "F14", hidUsage: 0x69),
        Entry(keyCode: 113, label: "F15", hidUsage: 0x6A),
        Entry(keyCode: 106, label: "F16", hidUsage: 0x6B),
        Entry(keyCode: 64, label: "F17", hidUsage: 0x6C),
        Entry(keyCode: 79, label: "F18", hidUsage: 0x6D),
        Entry(keyCode: 80, label: "F19", hidUsage: 0x6E),
        Entry(keyCode: 90, label: "F20", hidUsage: 0x6F),

        // Numpad
        Entry(keyCode: 71, label: "NumClear", hidUsage: 0x53),
        Entry(keyCode: 75, label: "Num /", hidUsage: 0x54),
        Entry(keyCode: 67, label: "Num *", hidUsage: 0x55),
        Entry(keyCode: 78, label: "Num -", hidUsage: 0x56),
        Entry(keyCode: 69, label: "Num +", hidUsage: 0x57),
        Entry(keyCode: 76, label: "NumEnter", hidUsage: 0x58),
        Entry(keyCode: 83, label: "Num 1", hidUsage: 0x59),
        Entry(keyCode: 84, label: "Num 2", hidUsage: 0x5A),
        Entry(keyCode: 85, label: "Num 3", hidUsage: 0x5B),
        Entry(keyCode: 86, label: "Num 4", hidUsage: 0x5C),
        Entry(keyCode: 87, label: "Num 5", hidUsage: 0x5D),
        Entry(keyCode: 88, label: "Num 6", hidUsage: 0x5E),
        Entry(keyCode: 89, label: "Num 7", hidUsage: 0x5F),
        Entry(keyCode: 91, label: "Num 8", hidUsage: 0x60),
        Entry(keyCode: 92, label: "Num 9", hidUsage: 0x61),
        Entry(keyCode: 82, label: "Num 0", hidUsage: 0x62),
        Entry(keyCode: 65, label: "Num .", hidUsage: 0x63),
        Entry(keyCode: 81, label: "Num =", hidUsage: 0x67)
    ]

    private static let byKeyCode: [UInt16: Entry] = Dictionary(uniqueKeysWithValues: entries.map { ($0.keyCode, $0) })
    private static let byHIDUsage: [UInt8: Entry] = Dictionary(
        uniqueKeysWithValues: entries.compactMap { entry in entry.hidUsage.map { ($0, entry) } }
    )

    public static func label(for keyCode: UInt16) -> String {
        byKeyCode[keyCode]?.label ?? "Key \(keyCode)"
    }

    public static func hidUsage(forKeyCode keyCode: UInt16) -> UInt8? {
        byKeyCode[keyCode]?.hidUsage
    }

    public static func keyCode(forHIDUsage usage: UInt8) -> UInt16? {
        byHIDUsage[usage]?.keyCode
    }

    /// Maps macOS virtual key codes for left/right modifier keys to firmware `0x2C/0x2D` modifier bitmasks.
    public static func modifierBit(forKeyCode keyCode: UInt16) -> OnboardHIDModifiers? {
        switch keyCode {
        case 59: .leftControl
        case 56: .leftShift
        case 58: .leftAlt
        case 55: .leftGUI
        case 62: .rightControl
        case 60: .rightShift
        case 61: .rightAlt
        case 54: .rightGUI
        default: nil
        }
    }

    /// Returns the USB HID Keyboard/Keypad usage for any regular or modifier virtual key code.
    public static func hidUsageForAnyKeyCode(_ keyCode: UInt16) -> UInt8? {
        if let usage = hidUsage(forKeyCode: keyCode) {
            return usage
        }
        switch keyCode {
        case 59: return 0xE0
        case 56: return 0xE1
        case 58: return 0xE2
        case 55: return 0xE3
        case 62: return 0xE4
        case 60: return 0xE5
        case 61: return 0xE6
        case 54: return 0xE7
        default: return nil
        }
    }

    private static let extraHIDUsageLabels: [UInt8: String] = [
        0x32: "ISO #",
        0x46: "PrtSc",
        0x47: "ScrollLock",
        0x48: "Pause",
        0x49: "Ins",
        0x64: "ISO \\",
        0x65: "Menu",
        0x66: "Power",
        0x68: "F13", 0x69: "F14", 0x6A: "F15", 0x6B: "F16",
        0x6C: "F17", 0x6D: "F18", 0x6E: "F19", 0x6F: "F20",
        0x70: "F21", 0x71: "F22", 0x72: "F23", 0x73: "F24",
        0xE0: "LCtrl",
        0xE1: "LShift",
        0xE2: "LOpt",
        0xE3: "LCmd",
        0xE4: "RCtrl",
        0xE5: "RShift",
        0xE6: "ROpt",
        0xE7: "RCmd"
    ]

    private static let extraHIDShortLabels: [UInt8: String] = [
        0x28: "⏎",
        0x29: "esc",
        0x2A: "⌫",
        0x2B: "tab",
        0x2C: "␣",
        0x39: "caps",
        0x46: "prt",
        0x47: "scr",
        0x48: "pau",
        0x49: "ins",
        0x4A: "home",
        0x4B: "pgup",
        0x4C: "del",
        0x4D: "end",
        0x4E: "pgdn",
        0x53: "num",
        0x54: "n/",
        0x55: "n*",
        0x56: "n-",
        0x57: "n+",
        0x58: "n⏎",
        0x59: "n1", 0x5A: "n2", 0x5B: "n3", 0x5C: "n4", 0x5D: "n5",
        0x5E: "n6", 0x5F: "n7", 0x60: "n8", 0x61: "n9", 0x62: "n0",
        0x63: "n.", 0x65: "menu", 0x67: "n=",
        0xE0: "ctrl", 0xE1: "shift", 0xE2: "opt", 0xE3: "cmd",
        0xE4: "rctl", 0xE5: "rsft", 0xE6: "ropt", 0xE7: "rcmd"
    ]

    /// Human-readable label for any USB HID Keyboard/Keypad usage (`0x04...0xE7`).
    public static func hidUsageLabel(for usage: UInt8) -> String {
        if usage == 0 { return "无" }
        if let entry = byHIDUsage[usage] { return entry.label }
        if let extra = extraHIDUsageLabels[usage] { return extra }
        return String(format: "HID 0x%02X", usage)
    }

    /// Compact keycap label suitable for rendering inside the 2D keyboard canvas.
    public static func hidUsageShortLabel(for usage: UInt8) -> String {
        if usage == 0 { return "" }
        if let short = extraHIDShortLabels[usage] { return short }
        if let entry = byHIDUsage[usage] { return entry.label }
        if let extra = extraHIDUsageLabels[usage] { return extra }
        return String(format: "%02X", usage)
    }

    /// Common non-standard/special HID usages selectable directly in the onboard key remapper.
    public static let selectableSpecialHIDUsages: [UInt8] = [
        0x39, 0x46, 0x47, 0x48, 0x49, 0x65,
        0x62, 0x59, 0x5A, 0x5B, 0x5C, 0x5D, 0x5E, 0x5F, 0x60, 0x61, 0x63, 0x54, 0x55, 0x56, 0x57, 0x58, 0x53,
        0x68, 0x69, 0x6A, 0x6B, 0x6C, 0x6D, 0x6E, 0x6F, 0x70, 0x71, 0x72, 0x73,
        0xE0, 0xE1, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7
    ]

    /// Formats a shortcut using canonical macOS modifier ordering: `⌃⌥⇧⌘`.
    public static func formatShortcut(keyCode: UInt16, modifiers: Set<ActionModifier>) -> String {
        var prefix = ""
        if modifiers.contains(.control) { prefix += "⌃" }
        if modifiers.contains(.option) { prefix += "⌥" }
        if modifiers.contains(.shift) { prefix += "⇧" }
        if modifiers.contains(.command) { prefix += "⌘" }
        return prefix + label(for: keyCode)
    }
}

public enum ShortcutPresetCategory: String, CaseIterable, Identifiable, Sendable {
    case macOS
    case office
    case photoshop
    case finalCutPro
    case developer

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .macOS: "macOS 系统"
        case .office: "办公与通用"
        case .photoshop: "Photoshop"
        case .finalCutPro: "Final Cut Pro"
        case .developer: "开发与效率"
        }
    }
}

public struct ShortcutPreset: Equatable, Identifiable, Sendable {
    public let id: String
    public let category: ShortcutPresetCategory
    public let title: String
    public let keyCode: UInt16
    public let modifiers: Set<ActionModifier>

    public init(
        category: ShortcutPresetCategory,
        title: String,
        keyCode: UInt16,
        modifiers: Set<ActionModifier>
    ) {
        self.id = "\(category.rawValue).\(title)"
        self.category = category
        self.title = title
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var shortcutText: String {
        MacKeyCodeCatalog.formatShortcut(keyCode: keyCode, modifiers: modifiers)
    }
}

public enum ShortcutPresetCatalog {
    public static let all: [ShortcutPreset] = [
        // macOS 系统
        ShortcutPreset(category: .macOS, title: "区域截图", keyCode: 21, modifiers: [.command, .shift]),
        ShortcutPreset(category: .macOS, title: "截图与录屏面板", keyCode: 23, modifiers: [.command, .shift]),
        ShortcutPreset(category: .macOS, title: "锁定屏幕", keyCode: 12, modifiers: [.control, .command]),
        ShortcutPreset(category: .macOS, title: "聚焦搜索", keyCode: 49, modifiers: [.command]),
        ShortcutPreset(category: .macOS, title: "应用切换", keyCode: 48, modifiers: [.command]),
        ShortcutPreset(category: .macOS, title: "调度中心", keyCode: 126, modifiers: [.control]),
        ShortcutPreset(category: .macOS, title: "显示桌面", keyCode: 103, modifiers: []),
        ShortcutPreset(category: .macOS, title: "隐藏当前应用", keyCode: 4, modifiers: [.command]),
        ShortcutPreset(category: .macOS, title: "最小化窗口", keyCode: 46, modifiers: [.command]),

        // 办公与通用
        ShortcutPreset(category: .office, title: "复制", keyCode: 8, modifiers: [.command]),
        ShortcutPreset(category: .office, title: "粘贴", keyCode: 9, modifiers: [.command]),
        ShortcutPreset(category: .office, title: "撤销", keyCode: 6, modifiers: [.command]),
        ShortcutPreset(category: .office, title: "重做", keyCode: 6, modifiers: [.command, .shift]),
        ShortcutPreset(category: .office, title: "全选", keyCode: 0, modifiers: [.command]),
        ShortcutPreset(category: .office, title: "查找", keyCode: 3, modifiers: [.command]),
        ShortcutPreset(category: .office, title: "保存", keyCode: 1, modifiers: [.command]),
        ShortcutPreset(category: .office, title: "新建标签页", keyCode: 17, modifiers: [.command]),
        ShortcutPreset(category: .office, title: "关闭标签页", keyCode: 13, modifiers: [.command]),
        ShortcutPreset(category: .office, title: "表情与符号", keyCode: 49, modifiers: [.control, .command]),

        // Photoshop
        ShortcutPreset(category: .photoshop, title: "画笔放大", keyCode: 30, modifiers: []),
        ShortcutPreset(category: .photoshop, title: "画笔缩小", keyCode: 33, modifiers: []),
        ShortcutPreset(category: .photoshop, title: "画笔变硬", keyCode: 30, modifiers: [.shift]),
        ShortcutPreset(category: .photoshop, title: "画笔变软", keyCode: 33, modifiers: [.shift]),
        ShortcutPreset(category: .photoshop, title: "画布旋转工具", keyCode: 15, modifiers: []),
        ShortcutPreset(category: .photoshop, title: "抓手工具", keyCode: 4, modifiers: []),
        ShortcutPreset(category: .photoshop, title: "放大画布", keyCode: 24, modifiers: [.command]),
        ShortcutPreset(category: .photoshop, title: "缩小画布", keyCode: 27, modifiers: [.command]),
        ShortcutPreset(category: .photoshop, title: "适合屏幕", keyCode: 29, modifiers: [.command]),
        ShortcutPreset(category: .photoshop, title: "新建图层", keyCode: 45, modifiers: [.command, .shift]),
        ShortcutPreset(category: .photoshop, title: "自由变换", keyCode: 17, modifiers: [.command]),

        // Final Cut Pro
        ShortcutPreset(category: .finalCutPro, title: "播放 / 暂停", keyCode: 49, modifiers: []),
        ShortcutPreset(category: .finalCutPro, title: "时间轴指针左移 1 帧", keyCode: 123, modifiers: []),
        ShortcutPreset(category: .finalCutPro, title: "时间轴指针右移 1 帧", keyCode: 124, modifiers: []),
        ShortcutPreset(category: .finalCutPro, title: "时间轴指针左移 10 帧", keyCode: 123, modifiers: [.shift]),
        ShortcutPreset(category: .finalCutPro, title: "时间轴指针右移 10 帧", keyCode: 124, modifiers: [.shift]),
        ShortcutPreset(category: .finalCutPro, title: "时间轴放大", keyCode: 24, modifiers: [.command]),
        ShortcutPreset(category: .finalCutPro, title: "时间轴缩小", keyCode: 27, modifiers: [.command]),
        ShortcutPreset(category: .finalCutPro, title: "时间轴适合窗口", keyCode: 6, modifiers: [.shift]),
        ShortcutPreset(category: .finalCutPro, title: "在指针处剪切", keyCode: 11, modifiers: [.command]),
        ShortcutPreset(category: .finalCutPro, title: "全部轨道剪切", keyCode: 11, modifiers: [.command, .shift]),
        ShortcutPreset(category: .finalCutPro, title: "刀片工具", keyCode: 11, modifiers: []),
        ShortcutPreset(category: .finalCutPro, title: "选择工具", keyCode: 0, modifiers: []),
        ShortcutPreset(category: .finalCutPro, title: "添加标记", keyCode: 46, modifiers: []),

        // 开发与效率
        ShortcutPreset(category: .developer, title: "命令面板", keyCode: 35, modifiers: [.command, .shift]),
        ShortcutPreset(category: .developer, title: "快速打开文件", keyCode: 35, modifiers: [.command]),
        ShortcutPreset(category: .developer, title: "全局搜索", keyCode: 3, modifiers: [.command, .shift]),
        ShortcutPreset(category: .developer, title: "行注释切换", keyCode: 44, modifiers: [.command]),
        ShortcutPreset(category: .developer, title: "多光标下一匹配", keyCode: 2, modifiers: [.command])
    ]

    public static func presets(in category: ShortcutPresetCategory) -> [ShortcutPreset] {
        all.filter { $0.category == category }
    }
}
