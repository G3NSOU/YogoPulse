import Foundation

/// Physical control identities are independent of the currently assigned USB usage.
public enum KeyboardControl: Codable, Hashable, Sendable {
    case key(usage: UInt16)
    case sideUpper
    case sideLower
    case rotaryClockwise
    case rotaryCounterclockwise
    case rotaryPress
}

public enum ActionScope: Codable, Hashable, Sendable {
    case global
    case application(bundleIdentifier: String)
}

public enum ActionModifier: String, Codable, Hashable, Sendable {
    case command, control, option, shift
}

public enum SystemCommandCategory: String, CaseIterable, Identifiable, Sendable {
    case desktopAndWindows
    case utilities
    case folders
    case powerAndLock

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .desktopAndWindows: "桌面与窗口"
        case .utilities: "效率与工具"
        case .folders: "文件夹与路径"
        case .powerAndLock: "电源与锁屏"
        }
    }
}

public enum SystemCommand: String, Codable, CaseIterable, Hashable, Sendable {
    // 桌面与窗口
    case missionControl
    case appExpose
    case showDesktop
    case openAppLauncher
    // 效率与工具
    case openScreenshotTool
    case toggleMute
    case openSystemSettings
    // 常用文件夹
    case openDownloadsFolder
    case openDesktopFolder
    case openDocumentsFolder
    // 电源与锁屏
    case sleepDisplay
    case lockScreen
    case sleepMac

    public var category: SystemCommandCategory {
        switch self {
        case .missionControl, .appExpose, .showDesktop, .openAppLauncher:
            .desktopAndWindows
        case .openScreenshotTool, .toggleMute, .openSystemSettings:
            .utilities
        case .openDownloadsFolder, .openDesktopFolder, .openDocumentsFolder:
            .folders
        case .sleepDisplay, .lockScreen, .sleepMac:
            .powerAndLock
        }
    }

    public var label: String {
        switch self {
        case .missionControl: "调度中心"
        case .appExpose: "当前应用所有窗口"
        case .showDesktop: "显示桌面"
        case .openAppLauncher: "打开 App 应用中心"
        case .openScreenshotTool: "截图与录屏工具栏"
        case .toggleMute: "静音 / 取消静音"
        case .openSystemSettings: "打开系统设置"
        case .openDownloadsFolder: "打开「下载」文件夹"
        case .openDesktopFolder: "打开「桌面」文件夹"
        case .openDocumentsFolder: "打开「文稿」文件夹"
        case .sleepDisplay: "立即息屏"
        case .lockScreen: "锁定屏幕"
        case .sleepMac: "Mac 休眠"
        }
    }

    public var detailDescription: String {
        switch self {
        case .missionControl: "呼出或收起 macOS 调度中心，免额外快捷键权限。"
        case .appExpose: "平铺展示当前前台应用的所有窗口。"
        case .showDesktop: "移开所有窗口以快速查看桌面文件。"
        case .openAppLauncher: "优先打开 macOS 26 Apps 应用中心，自动兼容回退 macOS 15 启动台。"
        case .openScreenshotTool: "呼出系统原生截图与录屏工具栏（Screenshot.app）。"
        case .toggleMute: "通过 CoreAudio 切换默认音频输出设备的静音状态。"
        case .openSystemSettings: "快速打开 macOS「系统设置」。"
        case .openDownloadsFolder: "在 Finder 中打开 ~/Downloads 文件夹。"
        case .openDesktopFolder: "在 Finder 中打开 ~/Desktop 文件夹。"
        case .openDocumentsFolder: "在 Finder 中打开 ~/Documents 文件夹。"
        case .sleepDisplay: "调用原生 pmset displaysleepnow 立即关闭显示器。"
        case .lockScreen: "已授权辅助功能时发送 ⌃⌘Q 锁定屏幕，未授权时安全回退立即息屏。"
        case .sleepMac: "调用原生 /usr/bin/pmset sleepnow 立即进入睡眠。"
        }
    }

    public static func commands(in category: SystemCommandCategory) -> [SystemCommand] {
        allCases.filter { $0.category == category }
    }
}

public enum SystemPathFormatter {
    public static func abbreviateHome(
        _ path: String,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String {
        let normalizedHome = homePath.hasSuffix("/") ? String(homePath.dropLast()) : homePath
        if path == normalizedHome {
            return "~"
        }
        if path.hasPrefix(normalizedHome + "/") {
            return "~" + String(path.dropFirst(normalizedHome.count))
        }
        return path
    }

    public static func expandHome(
        _ path: String,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String {
        let normalizedHome = homePath.hasSuffix("/") ? String(homePath.dropLast()) : homePath
        if path == "~" {
            return normalizedHome
        }
        if path.hasPrefix("~/") {
            return normalizedHome + String(path.dropFirst(1))
        }
        return path
    }
}

public enum KeyboardAction: Codable, Equatable, Sendable {
    case openApplication(bundleIdentifier: String)
    case shortcut(keyCode: UInt16, modifiers: Set<ActionModifier>)
    case switchScene(identifier: String)
    case adjustDotMatrixBrightness(delta: Double)
    case systemCommand(SystemCommand)
    case openPath(path: String)
}

public struct ActionRule: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var control: KeyboardControl
    public var scope: ActionScope
    public var action: KeyboardAction
    public var priority: Int
    public var enabled: Bool

    public init(id: UUID = UUID(), control: KeyboardControl, scope: ActionScope = .global,
                action: KeyboardAction, priority: Int = 0, enabled: Bool = true) {
        self.id = id
        self.control = control
        self.scope = scope
        self.action = action
        self.priority = priority
        self.enabled = enabled
    }
}

public enum ActionMappingError: Error, LocalizedError, Equatable {
    case duplicateRule
    case invalidIdentifier
    case unsupportedTrigger
    case invalidVersion(Int)

    public var errorDescription: String? {
        switch self {
        case .duplicateRule: "存在重复 ID 或同一控件、场景和优先级的规则"
        case .invalidIdentifier: "应用或场景标识不能为空"
        case .unsupportedTrigger: "当前动作触发键支持 F13–F24（推荐 F16–F20），也兼容小键盘（Num 0–9 / 运算键 / NumLock）及 PrtSc / ScrLk / Pause / Insert / Menu"
        case .invalidVersion(let version): "不支持的动作配置版本：\(version)"
        }
    }
}

public struct ActionMapping: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public let version: Int
    public let rules: [ActionRule]

    private enum CodingKeys: String, CodingKey { case version, rules }
    private struct RuleKey: Hashable {
        let control: KeyboardControl
        let scope: ActionScope
        let priority: Int
    }

    public init(rules: [ActionRule]) throws {
        var ids = Set<UUID>()
        var keys = Set<RuleKey>()
        for rule in rules {
            let key = RuleKey(control: rule.control, scope: rule.scope, priority: rule.priority)
            guard ids.insert(rule.id).inserted, keys.insert(key).inserted else { throw ActionMappingError.duplicateRule }
            if case .application(let bundleIdentifier) = rule.scope {
                try Self.validateIdentifier(bundleIdentifier)
            }
            switch rule.action {
            case .openApplication(let bundleIdentifier): try Self.validateIdentifier(bundleIdentifier)
            case .switchScene(let identifier): try Self.validateIdentifier(identifier)
            case .openPath(let path): try Self.validateIdentifier(path)
            case .shortcut, .adjustDotMatrixBrightness, .systemCommand: break
            }
        }
        version = Self.currentVersion
        self.rules = rules
    }

    public init(from decoder: Decoder) throws {
        let body = try decoder.container(keyedBy: CodingKeys.self)
        let version = try body.decode(Int.self, forKey: .version)
        guard version == Self.currentVersion else { throw ActionMappingError.invalidVersion(version) }
        try self.init(rules: body.decode([ActionRule].self, forKey: .rules))
    }

    private static func validateIdentifier(_ value: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ActionMappingError.invalidIdentifier }
    }

    /// Foreground-app specificity takes precedence over a global binding.
    /// Priority resolves competing rules within the same scope.
    public func resolve(control: KeyboardControl, foregroundBundleID: String?) -> ActionRule? {
        let candidates = rules.filter { $0.enabled && $0.control == control }
        if let foregroundBundleID,
           let rule = candidates.filter({ $0.scope == .application(bundleIdentifier: foregroundBundleID) })
            .max(by: { $0.priority < $1.priority }) {
            return rule
        }
        return candidates.filter { $0.scope == .global }.max { $0.priority < $1.priority }
    }
}

/// Dedicated host triggers assignable via the original keyboard software.
/// Supports F13–F24, keypad/numpad keys (useful on 75% Windows-oriented
/// drivers that omit F13–F24), and non-typing Windows special keys.
public struct ActionTrigger: Codable, Hashable, Sendable {
    public let usage: UInt16

    public static func isSupported(usage: UInt16) -> Bool {
        if (0x68...0x73).contains(usage) { return true } // F13–F24
        if (0x53...0x63).contains(usage) || usage == 0x67 { return true } // Numpad / Keypad
        switch usage {
        case 0x46, 0x47, 0x48, 0x49, 0x65: // PrintScreen, ScrollLock, Pause, Insert, Menu
            return true
        default:
            return false
        }
    }

    public init(usage: UInt16) throws {
        guard Self.isSupported(usage: usage) else { throw ActionMappingError.unsupportedTrigger }
        self.usage = usage
    }

    public var label: String {
        switch usage {
        case 0x68...0x73: "F\(Int(usage) - 0x68 + 13)"
        case 0x53: "NumLock"
        case 0x54: "Num /"
        case 0x55: "Num *"
        case 0x56: "Num -"
        case 0x57: "Num +"
        case 0x58: "Num Enter"
        case 0x59...0x61: "Num \(Int(usage) - 0x59 + 1)"
        case 0x62: "Num 0"
        case 0x63: "Num ."
        case 0x67: "Num ="
        case 0x46: "PrintScreen"
        case 0x47: "ScrollLock"
        case 0x48: "Pause"
        case 0x49: "Insert"
        case 0x65: "Menu"
        default: String(format: "0x%02X", usage)
        }
    }

    public var isLegacyNumpadTrigger: Bool {
        (0x53...0x63).contains(usage) || usage == 0x67
    }

    /// macOS HIToolbox virtual keycode to suppress via `CGEventTap` when bound
    /// so keypad/function-mapped keys do not leak stray characters or actions.
    public var macOSVirtualKeyCodeToSuppress: UInt16? {
        switch usage {
        case 0x68: 0x69 // kVK_F13
        case 0x69: 0x6B // kVK_F14
        case 0x6A: 0x71 // kVK_F15
        case 0x6B: 0x6A // kVK_F16
        case 0x6C: 0x40 // kVK_F17
        case 0x6D: 0x4F // kVK_F18
        case 0x6E: 0x50 // kVK_F19
        case 0x6F: 0x5A // kVK_F20
        case 0x53: 0x47 // kVK_ANSI_KeypadClear
        case 0x54: 0x4B // kVK_ANSI_KeypadDivide
        case 0x55: 0x43 // kVK_ANSI_KeypadMultiply
        case 0x56: 0x4E // kVK_ANSI_KeypadMinus
        case 0x57: 0x45 // kVK_ANSI_KeypadPlus
        case 0x58: 0x4C // kVK_ANSI_KeypadEnter
        case 0x59: 0x53 // kVK_ANSI_Keypad1
        case 0x5A: 0x54 // kVK_ANSI_Keypad2
        case 0x5B: 0x55 // kVK_ANSI_Keypad3
        case 0x5C: 0x56 // kVK_ANSI_Keypad4
        case 0x5D: 0x57 // kVK_ANSI_Keypad5
        case 0x5E: 0x58 // kVK_ANSI_Keypad6
        case 0x5F: 0x59 // kVK_ANSI_Keypad7
        case 0x60: 0x5B // kVK_ANSI_Keypad8
        case 0x61: 0x5C // kVK_ANSI_Keypad9
        case 0x62: 0x52 // kVK_ANSI_Keypad0
        case 0x63: 0x41 // kVK_ANSI_KeypadDecimal
        case 0x67: 0x51 // kVK_ANSI_KeypadEquals
        case 0x47: 0x6B // ScrollLock -> kVK_F14
        case 0x48: 0x71 // Pause -> kVK_F15
        default: nil
        }
    }

    private enum CodingKeys: String, CodingKey { case usage }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(usage: container.decode(UInt16.self, forKey: .usage))
    }
}

public struct ControlTrigger: Codable, Equatable, Sendable {
    public let control: KeyboardControl
    public let trigger: ActionTrigger

    public init(control: KeyboardControl, trigger: ActionTrigger) {
        self.control = control
        self.trigger = trigger
    }
}

public struct ActionConfiguration: Codable, Equatable, Sendable {
    public let mapping: ActionMapping
    public let triggers: [ControlTrigger]

    public init(mapping: ActionMapping, triggers: [ControlTrigger]) throws {
        guard Set(triggers.map(\.control)).count == triggers.count,
              Set(triggers.map(\.trigger)).count == triggers.count else {
            throw ActionMappingError.duplicateRule
        }
        self.mapping = mapping
        self.triggers = triggers
    }

    private enum CodingKeys: String, CodingKey { case mapping, triggers }
    public init(from decoder: Decoder) throws {
        let body = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(mapping: body.decode(ActionMapping.self, forKey: .mapping),
                      triggers: body.decode([ControlTrigger].self, forKey: .triggers))
    }

    public func resolve(trigger: ActionTrigger, foregroundBundleID: String?) -> ActionRule? {
        guard let control = triggers.first(where: { $0.trigger == trigger })?.control else { return nil }
        return mapping.resolve(control: control, foregroundBundleID: foregroundBundleID)
    }
}
