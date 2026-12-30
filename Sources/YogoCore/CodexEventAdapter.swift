import Foundation

public struct CodexParsedLine: Equatable, Sendable {
    public let event: AIEvent?
    public let startedTurnID: String?
    public let endedTurnID: String?
    public let awaitingCallID: String?
    public let awaitingCallIsAsync: Bool
    public let resolvedCallID: String?
    public let resolvesAllAsyncAwaiting: Bool

    public init(
        event: AIEvent? = nil,
        startedTurnID: String? = nil,
        endedTurnID: String? = nil,
        awaitingCallID: String? = nil,
        awaitingCallIsAsync: Bool = false,
        resolvedCallID: String? = nil,
        resolvesAllAsyncAwaiting: Bool = false
    ) {
        self.event = event
        self.startedTurnID = startedTurnID
        self.endedTurnID = endedTurnID
        self.awaitingCallID = awaitingCallID
        self.awaitingCallIsAsync = awaitingCallIsAsync
        self.resolvedCallID = resolvedCallID
        self.resolvesAllAsyncAwaiting = resolvesAllAsyncAwaiting
    }
}

/// Extracts only lifecycle metadata from Codex JSONL sessions or Codex hook payloads.
/// Message content, prompts, tool arguments, outputs, error text, and reasoning are never decoded or stored.
public enum CodexEventAdapter {
    private static let cancelledStatusKeywords: Set<String> = [
        "aborted",
        "cancelled",
        "canceled",
        "cancelled_by_user",
        "canceled_by_user"
    ]

    private static let failedStatusKeywords: Set<String> = [
        "error",
        "failed",
        "usage_limit_exceeded",
        "rate_limit_exceeded",
        "quota_exceeded",
        "insufficient_quota",
        "resource_exhausted"
    ]

    private static let failedReasonSubstrings: [String] = [
        "error",
        "fail",
        "limit",
        "quota",
        "exhaust",
        "insufficient",
        "billing",
        "unauthorized",
        "forbidden",
        "timeout"
    ]

    private static let awaitingToolNames: Set<String> = [
        "request_user_input",
        "request_user_input_async",
        "ask_user_question"
    ]

    private static let awaitingStatusKeywords: Set<String> = [
        "awaiting_user",
        "waiting_for_user",
        "needs_input",
        "input_required",
        "elicitation",
        "plan_approval"
    ]

    private static func isAwaitingKeyword(_ value: String) -> Bool {
        let lower = value.lowercased()
        if awaitingStatusKeywords.contains(lower) {
            return true
        }
        return lower.contains("awaiting_user")
            || lower.contains("waiting_for_user")
            || lower.contains("needs_input")
            || lower.contains("input_required")
            || lower.contains("plan_approval")
    }

    /// Scans a message field solely for interactive plan/question protocol markers
    /// and discards the raw text immediately during decoding.
    private struct AwaitingUserDirectiveMarker: Decodable {
        let containsAwaitingDirective: Bool

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                containsAwaitingDirective = text.contains(":::question_for_user{")
                    || text.contains("<proposed_plan>")
            } else {
                containsAwaitingDirective = false
            }
        }
    }

    private struct ItemTypeOnly: Decodable {
        let type: String?
    }

    private struct ToolCallNameOnly: Decodable {
        let name: String?
    }

    private static func isFailureKeyword(_ value: String) -> Bool {
        let lower = value.lowercased()
        if failedStatusKeywords.contains(lower) {
            return true
        }
        return failedReasonSubstrings.contains { lower.contains($0) }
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

    private struct Envelope: Decodable {
        let type: String
        let timestamp: String
        let payload: Payload?
    }

    private struct Payload: Decodable {
        let type: String?
        let turnID: String?
        let rootTurnID: String?
        let name: String?
        let callID: String?
        let role: String?
        let item: ItemTypeOnly?
        let lastAgentMessage: AwaitingUserDirectiveMarker?
        let lastAssistantMessage: AwaitingUserDirectiveMarker?
        let error: PresenceValue?
        let reason: String?
        let codexErrorInfo: PresenceValue?
        let willRetry: Bool?

        enum CodingKeys: String, CodingKey {
            case type
            case turnID = "turn_id"
            case rootTurnID = "root_turn_id"
            case name
            case callID = "call_id"
            case role
            case item
            case lastAgentMessage = "last_agent_message"
            case lastAssistantMessage = "last_assistant_message"
            case error
            case reason
            case codexErrorInfo = "codex_error_info"
            case willRetry = "will_retry"
        }
    }

    private struct HookPayload: Decodable {
        let hookEventName: String?
        let sessionID: String?
        let transcriptPath: String?
        let hasExplicitNullTranscriptPath: Bool
        let ephemeral: Bool?
        let turnID: String?
        let subagentID: String?
        let toolName: String?
        let lastAssistantMessage: AwaitingUserDirectiveMarker?
        let lastAgentMessage: AwaitingUserDirectiveMarker?
        let status: String?
        let stopReason: String?
        let finishReason: String?
        let reason: String?
        let success: Bool?
        let stopHookActive: Bool?
        let error: PresenceValue?
        let errorMessage: PresenceValue?
        let timestamp: FlexibleTimestamp?
        let eventID: String?

        private enum DynamicKey: String, CodingKey {
            case hook_event_name, hookEventName, event
            case session_id, sessionId, conversation_id, conversationId, thread_id, threadId
            case transcript_path, transcriptPath
            case ephemeral
            case turn_id, turnId, prompt_id, promptId, generation_id, generationId, run_id, runId
            case subagent_id, subagentId, agent_id, agentId
            case tool_name, toolName, tool_call, toolCall
            case last_assistant_message, lastAssistantMessage
            case last_agent_message, lastAgentMessage
            case status
            case stop_reason, stopReason
            case finish_reason, finishReason
            case reason
            case success
            case stop_hook_active, stopHookActive
            case error
            case error_message, errorMessage
            case timestamp
            case event_id, eventId, id
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: DynamicKey.self)

            hookEventName = Self.firstString(in: container, keys: [.hook_event_name, .hookEventName, .event])
            sessionID = Self.firstString(in: container, keys: [
                .session_id, .sessionId, .conversation_id, .conversationId, .thread_id, .threadId
            ])
            let hasTranscriptKey = container.contains(.transcript_path) || container.contains(.transcriptPath)
            transcriptPath = Self.firstString(in: container, keys: [.transcript_path, .transcriptPath])
            hasExplicitNullTranscriptPath = hasTranscriptKey && (transcriptPath == nil)
            ephemeral = try? container.decodeIfPresent(Bool.self, forKey: .ephemeral)
            turnID = Self.firstString(in: container, keys: [
                .turn_id, .turnId, .prompt_id, .promptId, .generation_id, .generationId, .run_id, .runId
            ])
            subagentID = Self.firstString(in: container, keys: [
                .subagent_id, .subagentId, .agent_id, .agentId
            ])
            let nestedToolName = ((try? container.decodeIfPresent(ToolCallNameOnly.self, forKey: .tool_call))?.name)
                ?? ((try? container.decodeIfPresent(ToolCallNameOnly.self, forKey: .toolCall))?.name)
            toolName = Self.firstString(in: container, keys: [.tool_name, .toolName])
                ?? CodexEventAdapter.normalized(nestedToolName)
            lastAssistantMessage = (try? container.decodeIfPresent(AwaitingUserDirectiveMarker.self, forKey: .last_assistant_message))
                ?? (try? container.decodeIfPresent(AwaitingUserDirectiveMarker.self, forKey: .lastAssistantMessage))
            lastAgentMessage = (try? container.decodeIfPresent(AwaitingUserDirectiveMarker.self, forKey: .last_agent_message))
                ?? (try? container.decodeIfPresent(AwaitingUserDirectiveMarker.self, forKey: .lastAgentMessage))
            status = try container.decodeIfPresent(String.self, forKey: .status)
            stopReason = Self.firstString(in: container, keys: [.stop_reason, .stopReason])
            finishReason = Self.firstString(in: container, keys: [.finish_reason, .finishReason])
            reason = try container.decodeIfPresent(String.self, forKey: .reason)
            success = try container.decodeIfPresent(Bool.self, forKey: .success)
            stopHookActive = Self.firstBool(in: container, keys: [.stop_hook_active, .stopHookActive])
            error = try container.decodeIfPresent(PresenceValue.self, forKey: .error)
            errorMessage = (try? container.decodeIfPresent(PresenceValue.self, forKey: .error_message))
                ?? (try? container.decodeIfPresent(PresenceValue.self, forKey: .errorMessage))
            timestamp = try container.decodeIfPresent(FlexibleTimestamp.self, forKey: .timestamp)
            eventID = Self.firstString(in: container, keys: [.event_id, .eventId, .id])
        }

        private static func firstString(
            in container: KeyedDecodingContainer<DynamicKey>,
            keys: [DynamicKey]
        ) -> String? {
            for key in keys {
                if let value = try? container.decodeIfPresent(String.self, forKey: key),
                   let trimmed = CodexEventAdapter.normalized(value) {
                    return trimmed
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

    public static func event(from line: Data, sessionIdentifier: String) -> AIEvent? {
        parseJSONLLine(line, sessionIdentifier: sessionIdentifier)?.event
    }

    public static func parseJSONLLine(
        _ line: Data,
        sessionIdentifier: String,
        activeTurnID: String? = nil,
        awaitingCallIDs: Set<String> = [],
        asyncAwaitingCallIDs: Set<String> = [],
        awaitingCallTimestamps: [String: Date] = [:]
    ) -> CodexParsedLine? {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: line),
              let payload = envelope.payload,
              let occurredAt = parseISO8601(envelope.timestamp) else {
            return nil
        }

        if envelope.type == "event_msg" {
            guard let type = normalized(payload.type) else {
                return nil
            }
            let explicitTurn = normalized(payload.rootTurnID ?? payload.turnID)

            switch type {
            case "task_started":
                guard let turn = explicitTurn else { return nil }
                let task = AITaskID(source: .codex, identifier: "\(sessionIdentifier):\(turn)")
                let eventID = "\(task.identifier):\(type):\(envelope.timestamp)"
                let event = AIEvent(id: eventID, task: task, state: .working, occurredAt: occurredAt)
                return CodexParsedLine(event: event, startedTurnID: turn)
            case "task_complete":
                guard let turn = explicitTurn else { return nil }
                let task = AITaskID(source: .codex, identifier: "\(sessionIdentifier):\(turn)")
                let eventID = "\(task.identifier):\(type):\(envelope.timestamp)"
                let hasError = (payload.error?.isMeaningful == true) || (payload.codexErrorInfo?.isMeaningful == true)
                let asksUser = (payload.lastAgentMessage?.containsAwaitingDirective == true)
                    || (payload.lastAssistantMessage?.containsAwaitingDirective == true)
                let state: AITaskState = hasError ? .failed : (asksUser ? .awaitingUser : .completed)
                let event = AIEvent(id: eventID, task: task, state: state, occurredAt: occurredAt)
                return CodexParsedLine(event: event, endedTurnID: turn)
            case "item_completed":
                guard !asyncAwaitingCallIDs.isEmpty,
                      normalized(payload.item?.type) == "UserMessage",
                      let resolvedTurn = explicitTurn ?? normalized(activeTurnID) else {
                    return nil
                }
                let task = AITaskID(source: .codex, identifier: "\(sessionIdentifier):\(resolvedTurn)")
                let event = AIEvent(
                    id: "\(task.identifier):user_message_resume:\(envelope.timestamp)",
                    task: task,
                    state: .working,
                    occurredAt: occurredAt
                )
                return CodexParsedLine(event: event, resolvesAllAsyncAwaiting: true)
            case "turn_aborted":
                guard let turn = explicitTurn ?? normalized(activeTurnID) else { return nil }
                let task = AITaskID(source: .codex, identifier: "\(sessionIdentifier):\(turn)")
                let eventID = "\(task.identifier):\(type):\(envelope.timestamp)"
                let isFailureAbort = (payload.error?.isMeaningful == true)
                    || (payload.codexErrorInfo?.isMeaningful == true)
                    || (normalized(payload.reason).map(isFailureKeyword) ?? false)
                let state: AITaskState = isFailureAbort ? .failed : .cancelled
                let event = AIEvent(id: eventID, task: task, state: state, occurredAt: occurredAt)
                return CodexParsedLine(event: event, endedTurnID: turn)
            case "error":
                guard payload.willRetry != true else { return nil }
                let turn = explicitTurn ?? normalized(activeTurnID) ?? "error-\(envelope.timestamp)"
                let task = AITaskID(source: .codex, identifier: "\(sessionIdentifier):\(turn)")
                let eventID = "\(task.identifier):\(type):\(envelope.timestamp)"
                let event = AIEvent(id: eventID, task: task, state: .failed, occurredAt: occurredAt)
                return CodexParsedLine(event: event, endedTurnID: explicitTurn ?? normalized(activeTurnID))
            default:
                return nil
            }
        }

        if envelope.type == "response_item" {
            guard let type = normalized(payload.type) else { return nil }

            if type == "function_call",
               let toolName = normalized(payload.name),
               awaitingToolNames.contains(toolName) {
                let turn = normalized(payload.rootTurnID ?? payload.turnID) ?? normalized(activeTurnID)
                let callID = normalized(payload.callID)
                guard let resolvedTurn = turn ?? callID else { return nil }
                let task = AITaskID(source: .codex, identifier: "\(sessionIdentifier):\(resolvedTurn)")
                let idSuffix = callID ?? envelope.timestamp
                let event = AIEvent(
                    id: "\(task.identifier):\(toolName):\(idSuffix)",
                    task: task,
                    state: .awaitingUser,
                    occurredAt: occurredAt
                )
                return CodexParsedLine(
                    event: event,
                    awaitingCallID: callID,
                    awaitingCallIsAsync: toolName == "request_user_input_async"
                )
            }

            if type == "function_call_output",
               let callID = normalized(payload.callID),
               awaitingCallIDs.contains(callID) {
                if asyncAwaitingCallIDs.contains(callID),
                   let callTimestamp = awaitingCallTimestamps[callID],
                   occurredAt.timeIntervalSince(callTimestamp) < 1.0 {
                    // Async enqueue acknowledgement (~50ms); keep awaitingUser until user replies.
                    return nil
                }
                let turn = normalized(payload.rootTurnID ?? payload.turnID) ?? normalized(activeTurnID)
                let resolvedTurn = turn ?? callID
                let task = AITaskID(source: .codex, identifier: "\(sessionIdentifier):\(resolvedTurn)")
                let event = AIEvent(
                    id: "\(task.identifier):function_call_output:\(callID):\(envelope.timestamp)",
                    task: task,
                    state: .working,
                    occurredAt: occurredAt
                )
                return CodexParsedLine(event: event, resolvedCallID: callID)
            }

            if type == "message",
               normalized(payload.role) == "user",
               !asyncAwaitingCallIDs.isEmpty {
                let turn = normalized(payload.rootTurnID ?? payload.turnID) ?? normalized(activeTurnID)
                guard let resolvedTurn = turn else { return nil }
                let task = AITaskID(source: .codex, identifier: "\(sessionIdentifier):\(resolvedTurn)")
                let event = AIEvent(
                    id: "\(task.identifier):user_message_resume:\(envelope.timestamp)",
                    task: task,
                    state: .working,
                    occurredAt: occurredAt
                )
                return CodexParsedLine(event: event, resolvesAllAsyncAwaiting: true)
            }
        }

        return nil
    }

    internal struct HookMetadata: Sendable {
        let eventName: String
        let rawSessionID: String?
        let transcriptFilename: String?
        let explicitTurnID: String?
        let isAwaitingStop: Bool
        let isExplicitlyEphemeral: Bool
    }

    internal static func extractHookMetadata(from data: Data, fallbackEventName: String? = nil) -> HookMetadata? {
        guard let payload = try? JSONDecoder().decode(HookPayload.self, from: data),
              let eventName = normalized(payload.hookEventName ?? fallbackEventName) else {
            return nil
        }
        let transcriptFilename: String?
        if let path = normalized(payload.transcriptPath) {
            let component = URL(fileURLWithPath: path).lastPathComponent
            transcriptFilename = normalized(component) == "/" ? nil : normalized(component)
        } else {
            transcriptFilename = nil
        }
        let mappedStopState = (eventName == "Stop") ? mapHookState(payload: payload, eventName: eventName) : nil
        return HookMetadata(
            eventName: eventName,
            rawSessionID: normalized(payload.sessionID),
            transcriptFilename: transcriptFilename,
            explicitTurnID: normalized(payload.turnID),
            isAwaitingStop: mappedStopState == .awaitingUser,
            isExplicitlyEphemeral: (payload.ephemeral == true) || payload.hasExplicitNullTranscriptPath
        )
    }

    internal static func hookEvent(
        from data: Data,
        fallbackTimestamp: Date? = nil,
        fallbackEventName: String? = nil,
        sessionKeyOverride: String?,
        taskIdentifierOverride: String?
    ) -> AIEvent? {
        if let canonical = decodeCanonicalEvent(from: data) {
            return canonical
        }
        guard let payload = try? JSONDecoder().decode(HookPayload.self, from: data),
              let rawEventName = normalized(payload.hookEventName ?? fallbackEventName),
              let state = mapHookState(payload: payload, eventName: rawEventName),
              let occurredAt = resolveTimestamp(payload.timestamp, fallback: fallbackTimestamp) else {
            return nil
        }

        let rawSessionID = normalized(payload.sessionID)
        let transcriptFilename: String?
        if let path = normalized(payload.transcriptPath) {
            let component = URL(fileURLWithPath: path).lastPathComponent
            transcriptFilename = normalized(component) == "/" ? nil : normalized(component)
        } else {
            transcriptFilename = nil
        }

        let taskIdentifier: String
        if let overrideID = normalized(taskIdentifierOverride) {
            taskIdentifier = overrideID
        } else {
            guard let sessionKey = normalized(sessionKeyOverride) ?? transcriptFilename ?? rawSessionID else {
                return nil
            }
            if let turnComponent = normalized(payload.turnID) {
                taskIdentifier = "\(sessionKey):\(turnComponent)"
            } else {
                taskIdentifier = sessionKey
            }
        }

        guard let millis = Int64(exactly: (occurredAt.timeIntervalSince1970 * 1000).rounded()) else {
            return nil
        }
        let explicitID = normalized(payload.eventID)
        let eventID: String
        if let explicitID {
            eventID = explicitID
        } else if let subagentID = normalized(payload.subagentID) {
            eventID = "codex:\(taskIdentifier):\(rawEventName):\(subagentID):\(millis)"
        } else {
            eventID = "codex:\(taskIdentifier):\(rawEventName):\(millis)"
        }

        return AIEvent(
            id: eventID,
            task: AITaskID(source: .codex, identifier: taskIdentifier),
            state: state,
            occurredAt: occurredAt,
            title: nil
        )
    }

    public static func hookEvent(from data: Data, fallbackTimestamp: Date? = nil) -> AIEvent? {
        hookEvent(from: data, fallbackTimestamp: fallbackTimestamp, sessionKeyOverride: nil, taskIdentifierOverride: nil)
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
              decoded.task.source == .codex,
              !decoded.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !decoded.task.identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              decoded.occurredAt.timeIntervalSinceReferenceDate.isFinite else {
            return nil
        }
        return AIEvent(
            id: decoded.id.trimmingCharacters(in: .whitespacesAndNewlines),
            task: AITaskID(
                source: .codex,
                identifier: decoded.task.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
            ),
            state: decoded.state,
            occurredAt: decoded.occurredAt,
            title: normalized(decoded.title)
        )
    }

    private static func mapHookState(payload: HookPayload, eventName: String) -> AITaskState? {
        switch eventName {
        case "SessionStart", "PostCompact":
            return nil
        case "PreToolUse":
            if let toolName = normalized(payload.toolName),
               awaitingToolNames.contains(toolName) {
                return .awaitingUser
            }
            return .working
        case "UserPromptSubmit", "PostToolUse", "SubagentStart", "SubagentStop":
            return .working
        case "PermissionRequest":
            return .awaitingUser
        case "Interrupt", "SessionEnd":
            return .cancelled
        case "Stop":
            let keywordValues = [payload.status, payload.stopReason, payload.finishReason, payload.reason]
                .compactMap { normalized($0)?.lowercased() }
            if keywordValues.contains(where: { cancelledStatusKeywords.contains($0) }) {
                return .cancelled
            }
            if payload.error?.isMeaningful == true
                || payload.errorMessage?.isMeaningful == true
                || payload.success == false
                || keywordValues.contains(where: { isFailureKeyword($0) }) {
                return .failed
            }
            if payload.lastAssistantMessage?.containsAwaitingDirective == true
                || payload.lastAgentMessage?.containsAwaitingDirective == true
                || keywordValues.contains(where: { isAwaitingKeyword($0) }) {
                return .awaitingUser
            }
            return .completed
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
