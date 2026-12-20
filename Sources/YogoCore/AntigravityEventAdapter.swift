import Foundation

/// Extracts only lifecycle metadata from Antigravity hook payloads or canonical
/// `AIEvent` JSON. Prompts, message contents, tool arguments, and credentials
/// are intentionally never decoded.
public enum AntigravityEventAdapter {
    private static let awaitingNotificationTypes: Set<String> = [
        "permission_prompt",
        "elicitation_dialog",
        "approval_required"
    ]

    private struct HookPayload: Decodable {
        let hookEventName: String?
        let event: String?
        let conversationID: String?
        let sessionID: String?
        let taskID: String?
        let invocationID: String?
        let turnID: String?
        let runID: String?
        let eventID: String?
        let id: String?
        let notificationType: String?
        let timestamp: FlexibleTimestamp?
        let title: String?

        enum CodingKeys: String, CodingKey {
            case hookEventName = "hook_event_name"
            case event
            case conversationID = "conversation_id"
            case sessionID = "session_id"
            case taskID = "task_id"
            case invocationID = "invocation_id"
            case turnID = "turn_id"
            case runID = "run_id"
            case eventID = "event_id"
            case id
            case notificationType = "notification_type"
            case timestamp
            case title
        }
    }

    private enum FlexibleTimestamp: Decodable {
        case string(String)
        case number(Double)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .string(text)
            } else if let seconds = try? container.decode(Double.self) {
                self = .number(seconds)
            } else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Unsupported timestamp value"
                )
            }
        }
    }

    /// Parses a single canonical `AIEvent` JSON object (source must be `.antigravity`)
    /// or an Antigravity hook JSON payload into an `AIEvent`.
    public static func event(from data: Data, fallbackTimestamp: Date? = nil) -> AIEvent? {
        if let decoded = decodeCanonicalEvent(from: data) {
            return decoded
        }
        guard let payload = try? JSONDecoder().decode(HookPayload.self, from: data),
              let rawEventName = normalized(payload.hookEventName ?? payload.event),
              let state = mapState(eventName: rawEventName, notificationType: payload.notificationType),
              let taskIdentifier = resolveTaskIdentifier(payload),
              let occurredAt = resolveTimestamp(payload.timestamp, fallback: fallbackTimestamp) else {
            return nil
        }

        let explicitID = normalized(payload.eventID ?? payload.id)
        guard let millis = Int64(exactly: (occurredAt.timeIntervalSince1970 * 1000).rounded()) else { return nil }
        let eventID = explicitID ?? "ag:\(taskIdentifier):\(rawEventName):\(millis)"
        let task = AITaskID(source: .antigravity, identifier: taskIdentifier)
        return AIEvent(
            id: eventID,
            task: task,
            state: state,
            occurredAt: occurredAt,
            title: normalized(payload.title)
        )
    }

    /// Parses newline-delimited JSON (supports `\r\n` and `\n`), skipping blank
    /// and non-lifecycle lines.
    public static func events(fromNDJSON data: Data, fallbackTimestamp: Date? = nil) -> [AIEvent] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var results: [AIEvent] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let lineData = trimmed.data(using: .utf8) else { continue }
            if let parsed = event(from: lineData, fallbackTimestamp: fallbackTimestamp) {
                results.append(parsed)
            }
        }
        return results
    }

    private static func decodeCanonicalEvent(from data: Data) -> AIEvent? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let timestamp = try container.decode(String.self)
            guard let date = parseISO8601(timestamp) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 timestamp")
            }
            return date
        }
        guard let decoded = try? decoder.decode(AIEvent.self, from: data),
              decoded.task.source == .antigravity,
              !decoded.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !decoded.task.identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              decoded.occurredAt.timeIntervalSinceReferenceDate.isFinite else {
            return nil
        }
        return AIEvent(
            id: decoded.id.trimmingCharacters(in: .whitespacesAndNewlines),
            task: AITaskID(
                source: .antigravity,
                identifier: decoded.task.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
            ),
            state: decoded.state,
            occurredAt: decoded.occurredAt,
            title: normalized(decoded.title)
        )
    }

    private static func resolveTaskIdentifier(_ payload: HookPayload) -> String? {
        let conversation = normalized(payload.conversationID) ?? normalized(payload.sessionID)
        let run = normalized(payload.invocationID) ?? normalized(payload.turnID) ?? normalized(payload.runID)
        if let run {
            if let conversation, conversation != run { return "\(conversation)#\(run)" }
            return run
        }
        return conversation ?? normalized(payload.taskID)
    }

    private static func mapState(eventName: String, notificationType: String?) -> AITaskState? {
        switch eventName {
        case "SessionStart", "UserPromptSubmit", "PreInvocation", "PreToolUse", "working", "running":
            return .working
        case "PermissionRequest", "waiting_confirmation", "awaiting_user", "awaitingUser", "needs_input":
            return .awaitingUser
        case "Notification":
            guard let kind = normalized(notificationType),
                  awaitingNotificationTypes.contains(kind) else {
                return nil
            }
            return .awaitingUser
        case "Stop", "SubagentStop", "TaskCompleted", "completed":
            return .completed
        case "PostToolUseFailure", "Error", "failed":
            return .failed
        case "SessionEnd", "Cancelled", "cancelled":
            return .cancelled
        default:
            return nil
        }
    }

    private static func resolveTimestamp(_ value: FlexibleTimestamp?, fallback: Date?) -> Date? {
        switch value {
        case .string(let text):
            guard let trimmed = normalized(text) else { return fallback }
            return parseISO8601(trimmed)
        case .number(let seconds):
            guard seconds.isFinite else { return nil }
            let date = Date(timeIntervalSince1970: seconds)
            return date.timeIntervalSinceReferenceDate.isFinite ? date : nil
        case nil:
            guard let fallback, fallback.timeIntervalSinceReferenceDate.isFinite else { return nil }
            return fallback
        }
    }

    private static func parseISO8601(_ text: String) -> Date? {
        let fractionalStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        if let date = try? fractionalStyle.parse(text) {
            return date
        }
        let plainStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
        return try? plainStyle.parse(text)
    }

    private static func normalized(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
