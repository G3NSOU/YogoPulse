import CoreFoundation
import Foundation

/// Strictly sanitized schema-only snapshot of an Antigravity hook stdin payload.
/// Prompts, user inputs, tool arguments, paths, raw IDs, and error text are never stored.
public struct SanitizedHookProbeRecord: Codable, Equatable, Sendable {
    public let capturedAt: String
    public let cliEvent: String
    public let stdinByteCount: Int
    public let validJSONObject: Bool
    public let topLevelKeys: [String]
    public let keyValueTypes: [String: String]
    public let hookEventName: String?
    public let hasConversationId: Bool
    public let hasSessionId: Bool
    public let hasTaskId: Bool
    public let invocationNum: Int?
    public let initialNumSteps: Int?
    public let executionNum: Int?
    public let stepIdx: Int?
    public let terminationReason: String?
    public let fullyIdle: Bool?
    public let continuationActive: Bool?
    public let hasError: Bool
    public let toolCallKeys: [String]?
    public let toolCallName: String?
    public let hasToolCallId: Bool

    public init(
        capturedAt: String,
        cliEvent: String,
        stdinByteCount: Int,
        validJSONObject: Bool,
        topLevelKeys: [String] = [],
        keyValueTypes: [String: String] = [:],
        hookEventName: String? = nil,
        hasConversationId: Bool = false,
        hasSessionId: Bool = false,
        hasTaskId: Bool = false,
        invocationNum: Int? = nil,
        initialNumSteps: Int? = nil,
        executionNum: Int? = nil,
        stepIdx: Int? = nil,
        terminationReason: String? = nil,
        fullyIdle: Bool? = nil,
        continuationActive: Bool? = nil,
        hasError: Bool = false,
        toolCallKeys: [String]? = nil,
        toolCallName: String? = nil,
        hasToolCallId: Bool = false
    ) {
        self.capturedAt = capturedAt
        self.cliEvent = cliEvent
        self.stdinByteCount = stdinByteCount
        self.validJSONObject = validJSONObject
        self.topLevelKeys = topLevelKeys
        self.keyValueTypes = keyValueTypes
        self.hookEventName = hookEventName
        self.hasConversationId = hasConversationId
        self.hasSessionId = hasSessionId
        self.hasTaskId = hasTaskId
        self.invocationNum = invocationNum
        self.initialNumSteps = initialNumSteps
        self.executionNum = executionNum
        self.stepIdx = stepIdx
        self.terminationReason = terminationReason
        self.fullyIdle = fullyIdle
        self.continuationActive = continuationActive
        self.hasError = hasError
        self.toolCallKeys = toolCallKeys
        self.toolCallName = toolCallName
        self.hasToolCallId = hasToolCallId
    }
}

public enum HookProbeSanitizer {
    /// Returns the fail-open protojson response required by Antigravity hooks.
    /// `PreToolUse` intentionally emits empty stdout so permission prompts are unaffected.
    public static func stdoutResponse(forEvent event: String) -> String {
        switch event {
        case "Stop":
            return "{\"decision\":\"\"}\n"
        case "PreToolUse":
            return ""
        default:
            return "{}\n"
        }
    }

    public static func sanitize(
        stdinData: Data,
        cliEvent: String,
        now: Date = Date()
    ) -> SanitizedHookProbeRecord {
        let capturedAt = Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(now)
        guard !stdinData.isEmpty,
              let dict = (try? JSONSerialization.jsonObject(with: stdinData)) as? [String: Any] else {
            return SanitizedHookProbeRecord(
                capturedAt: capturedAt,
                cliEvent: cliEvent,
                stdinByteCount: stdinData.count,
                validJSONObject: false
            )
        }

        let topLevelKeys = dict.keys.sorted()
        var keyValueTypes: [String: String] = [:]
        for (key, value) in dict {
            keyValueTypes[key] = jsonTypeName(of: value)
        }

        let toolCallDict = (dict["toolCall"] as? [String: Any]) ?? (dict["tool_call"] as? [String: Any])
        let toolCallKeys = toolCallDict.map { $0.keys.sorted() }
        let toolCallName = toolCallDict.flatMap { nonEmptyString($0, keys: ["name"]) }
        let hasToolCallId = toolCallDict.map { hasNonEmptyValue($0, keys: ["id"]) } ?? false

        return SanitizedHookProbeRecord(
            capturedAt: capturedAt,
            cliEvent: cliEvent,
            stdinByteCount: stdinData.count,
            validJSONObject: true,
            topLevelKeys: topLevelKeys,
            keyValueTypes: keyValueTypes,
            hookEventName: nonEmptyString(dict, keys: ["hookEventName", "hook_event_name", "event"]),
            hasConversationId: hasNonEmptyValue(dict, keys: ["conversationId", "conversation_id"]),
            hasSessionId: hasNonEmptyValue(dict, keys: ["sessionId", "session_id"]),
            hasTaskId: hasNonEmptyValue(dict, keys: ["taskId", "task_id"]),
            invocationNum: intValue(dict, keys: ["invocationNum", "invocation_num"]),
            initialNumSteps: intValue(dict, keys: ["initialNumSteps", "initial_num_steps"]),
            executionNum: intValue(dict, keys: ["executionNum", "execution_num"]),
            stepIdx: intValue(dict, keys: ["stepIdx", "step_idx"]),
            terminationReason: nonEmptyString(dict, keys: ["terminationReason", "termination_reason"]),
            fullyIdle: boolValue(dict, keys: ["fullyIdle", "fully_idle"]),
            continuationActive: boolValue(dict, keys: ["continuationActive", "continuation_active"]),
            hasError: hasMeaningfulError(dict["error"]),
            toolCallKeys: toolCallKeys,
            toolCallName: toolCallName,
            hasToolCallId: hasToolCallId
        )
    }

    private static func jsonTypeName(of value: Any) -> String {
        if value is NSNull {
            return "null"
        }
        if value is String {
            return "string"
        }
        if let number = value as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? "bool" : "number"
        }
        if value is [Any] {
            return "array"
        }
        if value is [String: Any] {
            return "object"
        }
        return "unknown"
    }

    private static func nonEmptyString(_ dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let text = dict[key] as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return nil
    }

    private static func hasNonEmptyValue(_ dict: [String: Any], keys: [String]) -> Bool {
        for key in keys {
            guard let value = dict[key], !(value is NSNull) else { continue }
            if let text = value as? String {
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return true
                }
            } else if let array = value as? [Any] {
                if !array.isEmpty { return true }
            } else if let object = value as? [String: Any] {
                if !object.isEmpty { return true }
            } else {
                return true
            }
        }
        return false
    }

    private static func boolValue(_ dict: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            guard let number = dict[key] as? NSNumber,
                  CFGetTypeID(number) == CFBooleanGetTypeID() else { continue }
            return number.boolValue
        }
        return nil
    }

    private static func intValue(_ dict: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            guard let number = dict[key] as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID() else { continue }
            let doubleVal = number.doubleValue
            guard doubleVal.isFinite, doubleVal.rounded() == doubleVal else { continue }
            if let exact = Int(exactly: doubleVal) {
                return exact
            }
        }
        return nil
    }

    private static func hasMeaningfulError(_ raw: Any?) -> Bool {
        guard let raw, !(raw is NSNull) else { return false }
        if let text = raw as? String {
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if let object = raw as? [String: Any] {
            return !object.isEmpty
        }
        if let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue
        }
        return true
    }
}
