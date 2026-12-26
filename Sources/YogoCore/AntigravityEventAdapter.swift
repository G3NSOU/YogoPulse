import Foundation

public struct AntigravityHookParseResult: Equatable, Sendable {
    public let event: AIEvent
    public let rootConversationID: String?
    public let isSubagent: Bool
    public let invocationNum: Int?
    public let fullyIdle: Bool?
    public let continuationActive: Bool?
    public let hasToolError: Bool

    public init(
        event: AIEvent,
        rootConversationID: String?,
        isSubagent: Bool,
        invocationNum: Int?,
        fullyIdle: Bool?,
        continuationActive: Bool?,
        hasToolError: Bool
    ) {
        self.event = event
        self.rootConversationID = rootConversationID
        self.isSubagent = isSubagent
        self.invocationNum = invocationNum
        self.fullyIdle = fullyIdle
        self.continuationActive = continuationActive
        self.hasToolError = hasToolError
    }
}

/// Extracts only lifecycle metadata from Antigravity hook payloads or canonical
/// `AIEvent` JSON. Prompts, message contents, tool arguments, tool results,
/// workspace/transcript paths, and raw error text are intentionally never decoded or stored.
public enum AntigravityEventAdapter {
    private static let awaitingNotificationTypes: Set<String> = [
        "permission_prompt",
        "elicitation_dialog",
        "approval_required"
    ]

    public static let bypassSandboxApprovalDelay: TimeInterval = 1.5

    private static let awaitingToolNames: Set<String> = [
        "ask_question",
        "ask_custom_permission",
        "request_user_input"
    ]

    private static let feedbackArtifactToolNames: Set<String> = [
        "write_file",
        "edit_file"
    ]

    private static let bypassSandboxToolNames: Set<String> = [
        "run_command"
    ]

    private static let awaitingTerminationReasons: Set<String> = [
        "AWAITING_USER",
        "WAITING_FOR_USER",
        "BLOCKED_ON_USER",
        "USER_INPUT_REQUIRED",
        "APPROVAL_REQUIRED",
        "PLAN_APPROVAL_REQUIRED",
        "FEEDBACK_REQUIRED"
    ]

    private static let cancelledTerminationReasons: Set<String> = [
        "USER_CANCELED",
        "CANCELED",
        "CANCELLED"
    ]

    private static let failedTerminationReasons: Set<String> = [
        "ERROR",
        "MAX_INVOCATIONS",
        "MAX_FORCED_INVOCATIONS",
        "MAX_TOKEN_BUDGET_EXCEEDED",
        "QUOTA_EXCEEDED",
        "QUOTA_EXHAUSTED",
        "RESOURCE_EXHAUSTED",
        "RATE_LIMITED",
        "RATE_LIMIT_EXCEEDED",
        "USAGE_LIMIT_EXCEEDED",
        "MODEL_QUOTA_EXCEEDED",
        "CAPACITY_EXHAUSTED",
        "BILLING_LIMIT_EXCEEDED"
    ]

    private static let failedTerminationSubstrings: [String] = [
        "ERROR",
        "QUOTA",
        "LIMIT",
        "EXHAUST",
        "RATE",
        "FAIL",
        "BILLING",
        "CAPACITY",
        "BUDGET",
        "TIMEOUT"
    ]

    private static func isFailedTerminationReason(_ reason: String) -> Bool {
        let upper = reason.uppercased()
        if failedTerminationReasons.contains(upper) {
            return true
        }
        return failedTerminationSubstrings.contains { upper.contains($0) }
    }

    private struct PresenceValue: Decodable {
        let isMeaningful: Bool

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                isMeaningful = false
            } else if let boolValue = try? container.decode(Bool.self) {
                isMeaningful = boolValue
            } else if let text = try? container.decode(String.self) {
                isMeaningful = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            } else if let array = try? container.decode([PresenceValue].self) {
                isMeaningful = !array.isEmpty
            } else if let dict = try? container.decode([String: PresenceValue].self) {
                isMeaningful = !dict.isEmpty
            } else if let number = try? container.decode(Double.self) {
                isMeaningful = number.isFinite
            } else {
                isMeaningful = false
            }
        }
    }

    private struct ArtifactMetadataFlags: Decodable {
        let requestFeedback: Bool?

        private enum CodingKeys: String, CodingKey {
            case RequestFeedback
            case requestFeedback
            case request_feedback
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            requestFeedback = (try? container.decodeIfPresent(Bool.self, forKey: .RequestFeedback))
                ?? (try? container.decodeIfPresent(Bool.self, forKey: .requestFeedback))
                ?? (try? container.decodeIfPresent(Bool.self, forKey: .request_feedback))
        }
    }

    /// Privacy-minimal subset of `toolCall.args` — reads ONLY boolean flags
    /// (`BypassSandbox`, `ArtifactMetadata.RequestFeedback`, `BlockedOnUser`);
    /// `CommandLine`, content, summaries, paths, and all other arguments are never decoded.
    private struct ToolCallArgsFlags: Decodable {
        let bypassSandbox: Bool?
        let requestFeedback: Bool?
        let blockedOnUser: Bool?

        private enum CodingKeys: String, CodingKey {
            case BypassSandbox
            case bypassSandbox
            case bypass_sandbox
            case ArtifactMetadata
            case artifactMetadata
            case artifact_metadata
            case RequestFeedback
            case requestFeedback
            case request_feedback
            case BlockedOnUser
            case blockedOnUser
            case blocked_on_user
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            bypassSandbox = (try? container.decodeIfPresent(Bool.self, forKey: .BypassSandbox))
                ?? (try? container.decodeIfPresent(Bool.self, forKey: .bypassSandbox))
                ?? (try? container.decodeIfPresent(Bool.self, forKey: .bypass_sandbox))
            let nested = (try? container.decodeIfPresent(ArtifactMetadataFlags.self, forKey: .ArtifactMetadata))
                ?? (try? container.decodeIfPresent(ArtifactMetadataFlags.self, forKey: .artifactMetadata))
                ?? (try? container.decodeIfPresent(ArtifactMetadataFlags.self, forKey: .artifact_metadata))
            requestFeedback = nested?.requestFeedback
                ?? (try? container.decodeIfPresent(Bool.self, forKey: .RequestFeedback))
                ?? (try? container.decodeIfPresent(Bool.self, forKey: .requestFeedback))
                ?? (try? container.decodeIfPresent(Bool.self, forKey: .request_feedback))
            blockedOnUser = (try? container.decodeIfPresent(Bool.self, forKey: .BlockedOnUser))
                ?? (try? container.decodeIfPresent(Bool.self, forKey: .blockedOnUser))
                ?? (try? container.decodeIfPresent(Bool.self, forKey: .blocked_on_user))
        }
    }

    private struct ToolCallPayload: Decodable {
        let id: String?
        let name: String?
        let args: ToolCallArgsFlags?

        private enum CodingKeys: String, CodingKey {
            case id, name, args, arguments, input
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try? container.decodeIfPresent(String.self, forKey: .id)
            name = try? container.decodeIfPresent(String.self, forKey: .name)
            args = (try? container.decodeIfPresent(ToolCallArgsFlags.self, forKey: .args))
                ?? (try? container.decodeIfPresent(ToolCallArgsFlags.self, forKey: .arguments))
                ?? (try? container.decodeIfPresent(ToolCallArgsFlags.self, forKey: .input))
        }
    }

    private struct HookPayload: Decodable {
        let hookEventName: String?
        let event: String?
        let conversationID: String?
        let rootConversationID: String?
        let sessionID: String?
        let taskID: String?
        let invocationID: String?
        let turnID: String?
        let runID: String?
        let eventID: String?
        let id: String?
        let toolCall: ToolCallPayload?
        let notificationType: String?
        let invocationNum: Int?
        let executionNum: Int?
        let stepIdx: Int?
        let terminationReason: String?
        let fullyIdle: Bool?
        let continuationActive: Bool?
        let error: PresenceValue?
        let errorType: PresenceValue?
        let errorCode: PresenceValue?
        let timestamp: FlexibleTimestamp?
        let title: String?

        private enum DynamicKey: String, CodingKey {
            case hookEventName, hook_event_name, event
            case conversationId, conversation_id
            case rootConversationId, root_conversation_id
            case sessionId, session_id
            case taskId, task_id
            case invocationId, invocation_id
            case turnId, turn_id
            case runId, run_id
            case eventId, event_id, id
            case toolCall, tool_call
            case notificationType, notification_type
            case invocationNum, invocation_num
            case executionNum, execution_num
            case stepIdx, step_idx
            case terminationReason, termination_reason
            case fullyIdle, fully_idle
            case continuationActive, continuation_active
            case error
            case errorType, error_type
            case errorCode, error_code
            case timestamp
            case title
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: DynamicKey.self)

            hookEventName = Self.firstString(in: container, keys: [.hookEventName, .hook_event_name])
            event = Self.firstString(in: container, keys: [.event])
            conversationID = Self.firstString(in: container, keys: [.conversationId, .conversation_id])
            rootConversationID = Self.firstString(in: container, keys: [.rootConversationId, .root_conversation_id])
            sessionID = Self.firstString(in: container, keys: [.sessionId, .session_id])
            taskID = Self.firstString(in: container, keys: [.taskId, .task_id])
            invocationID = Self.firstString(in: container, keys: [.invocationId, .invocation_id])
            turnID = Self.firstString(in: container, keys: [.turnId, .turn_id])
            runID = Self.firstString(in: container, keys: [.runId, .run_id])
            eventID = Self.firstString(in: container, keys: [.eventId, .event_id])
            id = Self.firstString(in: container, keys: [.id])
            toolCall = (try? container.decodeIfPresent(ToolCallPayload.self, forKey: .toolCall))
                ?? (try? container.decodeIfPresent(ToolCallPayload.self, forKey: .tool_call))
            notificationType = Self.firstString(in: container, keys: [.notificationType, .notification_type])
            invocationNum = Self.firstInt(in: container, keys: [.invocationNum, .invocation_num])
            executionNum = Self.firstInt(in: container, keys: [.executionNum, .execution_num])
            stepIdx = Self.firstInt(in: container, keys: [.stepIdx, .step_idx])
            terminationReason = Self.firstString(in: container, keys: [.terminationReason, .termination_reason])
            fullyIdle = Self.firstBool(in: container, keys: [.fullyIdle, .fully_idle])
            continuationActive = Self.firstBool(in: container, keys: [.continuationActive, .continuation_active])
            error = try container.decodeIfPresent(PresenceValue.self, forKey: .error)
            errorType = (try? container.decodeIfPresent(PresenceValue.self, forKey: .errorType))
                ?? (try? container.decodeIfPresent(PresenceValue.self, forKey: .error_type))
            errorCode = (try? container.decodeIfPresent(PresenceValue.self, forKey: .errorCode))
                ?? (try? container.decodeIfPresent(PresenceValue.self, forKey: .error_code))
            timestamp = try container.decodeIfPresent(FlexibleTimestamp.self, forKey: .timestamp)
            title = Self.firstString(in: container, keys: [.title])
        }

        private static func firstString(
            in container: KeyedDecodingContainer<DynamicKey>,
            keys: [DynamicKey]
        ) -> String? {
            for key in keys {
                if let value = try? container.decodeIfPresent(String.self, forKey: key),
                   let trimmed = AntigravityEventAdapter.normalized(value) {
                    return trimmed
                }
            }
            return nil
        }

        private static func firstInt(
            in container: KeyedDecodingContainer<DynamicKey>,
            keys: [DynamicKey]
        ) -> Int? {
            for key in keys {
                if let value = try? container.decodeIfPresent(Int.self, forKey: key) {
                    return value
                }
            }
            return nil
        }

        private static func firstBool(
            in container: KeyedDecodingContainer<DynamicKey>,
            keys: [DynamicKey]
        ) -> Bool? {
            for key in keys {
                if let value = try? container.decodeIfPresent(Bool.self, forKey: key) {
                    return value
                }
            }
            return nil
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
        return parseHookEvent(from: data, fallbackTimestamp: fallbackTimestamp)?.event
    }

    /// Parses an Antigravity hook JSON payload into an `AntigravityHookParseResult`
    /// carrying lifecycle state plus subagent / invocation / error metadata.
    public static func parseHookEvent(from data: Data, fallbackTimestamp: Date? = nil) -> AntigravityHookParseResult? {
        parseHookEvent(from: data, fallbackTimestamp: fallbackTimestamp, fallbackRunID: nil)
    }

    internal static func parseHookEvent(
        from data: Data,
        fallbackTimestamp: Date? = nil,
        fallbackRunID: String?,
        fallbackEventName: String? = nil
    ) -> AntigravityHookParseResult? {
        guard let payload = try? JSONDecoder().decode(HookPayload.self, from: data),
              let rawEventName = normalized(payload.hookEventName ?? payload.event ?? fallbackEventName),
              let state = mapState(eventName: rawEventName, payload: payload),
              let taskIdentifier = resolveTaskIdentifier(payload, fallbackRunID: fallbackRunID),
              let occurredAt = resolveTimestamp(payload.timestamp, fallback: fallbackTimestamp),
              let millis = Int64(exactly: (occurredAt.timeIntervalSince1970 * 1000).rounded()) else {
            return nil
        }

        let explicitID = normalized(payload.eventID ?? payload.id)
        let eventID: String
        if let explicitID {
            eventID = explicitID
        } else if let stepIdx = payload.stepIdx {
            eventID = "ag:\(taskIdentifier):\(rawEventName):s\(stepIdx):\(millis)"
        } else {
            eventID = "ag:\(taskIdentifier):\(rawEventName):\(millis)"
        }

        let awaitingApprovalAfter: TimeInterval?
        if rawEventName == "PreToolUse",
           state == .working,
           let toolName = normalized(payload.toolCall?.name),
           bypassSandboxToolNames.contains(toolName),
           payload.toolCall?.args?.bypassSandbox == true {
            awaitingApprovalAfter = Self.bypassSandboxApprovalDelay
        } else {
            awaitingApprovalAfter = nil
        }

        let event = AIEvent(
            id: eventID,
            task: AITaskID(source: .antigravity, identifier: taskIdentifier),
            state: state,
            occurredAt: occurredAt,
            title: normalized(payload.title),
            awaitingApprovalAfter: awaitingApprovalAfter
        )

        let conversationID = normalized(payload.conversationID) ?? normalized(payload.sessionID)
        let rootConversationID = normalized(payload.rootConversationID)
        let isSubagent = rootConversationID.map { root in
            conversationID != nil && root != conversationID
        } ?? false
        let hasToolError = (rawEventName == "PostToolUse") && (payload.error?.isMeaningful == true)

        return AntigravityHookParseResult(
            event: event,
            rootConversationID: rootConversationID,
            isSubagent: isSubagent,
            invocationNum: payload.invocationNum,
            fullyIdle: payload.fullyIdle,
            continuationActive: payload.continuationActive,
            hasToolError: hasToolError
        )
    }

    internal struct HookMetadata: Sendable {
        let eventName: String
        let conversationID: String?
        let hasExplicitRunID: Bool
        let invocationNum: Int?
        let continuationActive: Bool?
        let requestsUserFeedbackOnStop: Bool
        let clearsUserFeedbackOnStop: Bool
    }

    internal static func extractHookMetadata(from data: Data, fallbackEventName: String? = nil) -> HookMetadata? {
        guard let payload = try? JSONDecoder().decode(HookPayload.self, from: data),
              let eventName = normalized(payload.hookEventName ?? payload.event ?? fallbackEventName) else {
            return nil
        }
        let conversationID = normalized(payload.conversationID) ?? normalized(payload.sessionID)
        let explicitRun = normalized(payload.invocationID) ?? normalized(payload.turnID) ?? normalized(payload.runID)
        let toolName = normalized(payload.toolCall?.name)
        let requestsFeedback = (eventName == "PreToolUse") && (
            (toolName.map { feedbackArtifactToolNames.contains($0) } == true && payload.toolCall?.args?.requestFeedback == true)
            || (toolName == "notify_user" && payload.toolCall?.args?.blockedOnUser == true)
        )
        let clearsFeedback = (eventName == "PreToolUse") && (toolName == "exit_plan_mode")
        return HookMetadata(
            eventName: eventName,
            conversationID: conversationID,
            hasExplicitRunID: explicitRun != nil,
            invocationNum: payload.invocationNum,
            continuationActive: payload.continuationActive,
            requestsUserFeedbackOnStop: requestsFeedback,
            clearsUserFeedbackOnStop: clearsFeedback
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
            title: normalized(decoded.title),
            awaitingApprovalAfter: decoded.awaitingApprovalAfter
        )
    }

    private static func resolveTaskIdentifier(_ payload: HookPayload, fallbackRunID: String? = nil) -> String? {
        let conversation = normalized(payload.conversationID) ?? normalized(payload.sessionID)
        let run = normalized(payload.invocationID) ?? normalized(payload.turnID) ?? normalized(payload.runID)
        if let run {
            if let conversation, conversation != run { return "\(conversation)#\(run)" }
            return run
        }
        if let conversation, let fallbackRun = normalized(fallbackRunID), conversation != fallbackRun {
            return "\(conversation)#\(fallbackRun)"
        }
        return conversation ?? normalized(payload.taskID)
    }

    private static func mapState(eventName: String, payload: HookPayload) -> AITaskState? {
        let hasError = (payload.error?.isMeaningful == true)
            || (payload.errorType?.isMeaningful == true)
            || (payload.errorCode?.isMeaningful == true)
        switch eventName {
        case "SessionStart", "UserPromptSubmit", "PreInvocation", "working", "running":
            return .working
        case "PostInvocation":
            return nil
        case "PreToolUse":
            if let toolName = normalized(payload.toolCall?.name) {
                if awaitingToolNames.contains(toolName) {
                    return .awaitingUser
                }
                if toolName == "notify_user", payload.toolCall?.args?.blockedOnUser == true {
                    return .awaitingUser
                }
            }
            return .working
        case "PostToolUse":
            return .working
        case "PermissionRequest", "waiting_confirmation", "awaiting_user", "awaitingUser", "needs_input":
            return .awaitingUser
        case "Notification":
            guard let kind = normalized(payload.notificationType),
                  awaitingNotificationTypes.contains(kind) else {
                return nil
            }
            return .awaitingUser
        case "Stop":
            if let reason = normalized(payload.terminationReason)?.uppercased() {
                if cancelledTerminationReasons.contains(reason) {
                    return .cancelled
                }
                if isFailedTerminationReason(reason) {
                    return .failed
                }
                if awaitingTerminationReasons.contains(reason) {
                    return .awaitingUser
                }
            }
            return hasError ? .failed : .completed
        case "PostToolUseFailure", "Error", "failed":
            return .failed
        case "SubagentStop", "TaskCompleted", "completed":
            return hasError ? .failed : .completed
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
