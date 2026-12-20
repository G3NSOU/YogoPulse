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
    case invalidVersion(Int)

    public var errorDescription: String? {
        switch self {
        case .duplicateRule: "存在重复 ID 或同一控件、场景和优先级的规则"
        case .invalidIdentifier: "应用或场景标识不能为空"
        case .invalidVersion(let version): "不支持的动作配置版本：\\(version)"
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
