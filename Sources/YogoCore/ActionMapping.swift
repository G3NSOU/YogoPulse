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

public enum SystemCommand: String, Codable, CaseIterable, Hashable, Sendable {
    case sleepMac
    case openAppLauncher

    public var label: String {
        switch self {
        case .sleepMac: "Mac 休眠"
        case .openAppLauncher: "打开 App 应用中心"
        }
    }
}

public enum KeyboardAction: Codable, Equatable, Sendable {
    case openApplication(bundleIdentifier: String)
    case shortcut(keyCode: UInt16, modifiers: Set<ActionModifier>)
    case switchScene(identifier: String)
    case adjustDotMatrixBrightness(delta: Double)
    case systemCommand(SystemCommand)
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
        case .unsupportedTrigger: "当前动作触发键支持小键盘（Num 0–9 / 运算键 / NumLock）、F13–F24 及 PrtSc / ScrLk / Pause / Insert / Menu"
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

    /// macOS HIToolbox virtual keycode to suppress via `CGEventTap` when bound
    /// so keypad/brightness-mapped keys do not leak stray characters or actions.
    public var macOSVirtualKeyCodeToSuppress: UInt16? {
        switch usage {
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
