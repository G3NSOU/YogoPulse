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

public enum KeyboardAction: Codable, Equatable, Sendable {
    case openApplication(bundleIdentifier: String)
    case shortcut(keyCode: UInt16, modifiers: Set<ActionModifier>)
    case switchScene(identifier: String)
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
        case .unsupportedTrigger: "当前动作触发键需为 F13–F24"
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
            case .shortcut: break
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

/// Dedicated host triggers for the initial launch feature. F13–F24 can be
/// assigned to controls using the original keyboard configuration software.
public struct ActionTrigger: Codable, Hashable, Sendable {
    public let usage: UInt16

    public init(usage: UInt16) throws {
        guard (0x68...0x73).contains(usage) else { throw ActionMappingError.unsupportedTrigger }
        self.usage = usage
    }

    public var label: String { "F\(Int(usage) - 0x68 + 13)" }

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
