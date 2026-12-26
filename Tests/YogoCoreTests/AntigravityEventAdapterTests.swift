import Foundation
import Testing
import YogoCore

@Test func mapsHookLifecycleEventsToTaskStates() {
    let cases: [(String, AITaskState)] = [
        (#"{"hook_event_name":"PreToolUse","conversation_id":"conv-1","timestamp":"2026-12-20T12:00:00.250Z","title":"Build"}"#, .working),
        (#"{"hook_event_name":"PermissionRequest","conversation_id":"conv-1","timestamp":"2026-12-20T12:00:01Z"}"#, .awaitingUser),
        (#"{"event":"Notification","notification_type":"permission_prompt","session_id":"conv-1","timestamp":1797768002}"#, .awaitingUser),
        (#"{"hook_event_name":"Stop","task_id":"conv-1","timestamp":"2026-12-20T12:00:03Z"}"#, .completed),
        (#"{"hook_event_name":"PostToolUseFailure","conversation_id":"conv-1","timestamp":"2026-12-20T12:00:04Z"}"#, .failed),
        (#"{"hook_event_name":"SessionEnd","conversation_id":"conv-1","timestamp":"2026-12-20T12:00:05Z"}"#, .cancelled)
    ]

    for (json, expectedState) in cases {
        let parsed = AntigravityEventAdapter.event(from: Data(json.utf8))
        #expect(parsed != nil)
        #expect(parsed?.task == AITaskID(source: .antigravity, identifier: "conv-1"))
        #expect(parsed?.state == expectedState)
    }
    #expect(AntigravityEventAdapter.event(from: Data(cases[0].0.utf8))?.title == "Build")
}

@Test func ignoresInformationalAndInvalidPayloads() {
    let fallback = Date(timeIntervalSince1970: 1_797_768_000)
    let infoNotification = #"{"hook_event_name":"Notification","notification_type":"info","conversation_id":"conv-1","timestamp":"2026-12-20T12:00:00Z"}"#
    let missingConversation = #"{"hook_event_name":"Stop","timestamp":"2026-12-20T12:00:00Z"}"#
    let unknownEvent = #"{"hook_event_name":"TelemetryPing","conversation_id":"conv-1","timestamp":"2026-12-20T12:00:00Z"}"#
    let wrongSourceCanonical = #"{"id":"ev-1","task":{"source":"codex","identifier":"t1"},"state":"working","occurredAt":"2026-12-20T12:00:00Z"}"#
    let malformed = #"{not-json"#
    let missingTimestamp = #"{"hook_event_name":"Stop","conversation_id":"conv-1"}"#

    #expect(AntigravityEventAdapter.event(from: Data(infoNotification.utf8), fallbackTimestamp: fallback) == nil)
    #expect(AntigravityEventAdapter.event(from: Data(missingConversation.utf8), fallbackTimestamp: fallback) == nil)
    #expect(AntigravityEventAdapter.event(from: Data(unknownEvent.utf8), fallbackTimestamp: fallback) == nil)
    #expect(AntigravityEventAdapter.event(from: Data(wrongSourceCanonical.utf8), fallbackTimestamp: fallback) == nil)
    #expect(AntigravityEventAdapter.event(from: Data(malformed.utf8), fallbackTimestamp: fallback) == nil)
    #expect(AntigravityEventAdapter.event(from: Data(missingTimestamp.utf8)) == nil)
    #expect(AntigravityEventAdapter.event(from: Data(missingTimestamp.utf8), fallbackTimestamp: fallback)?.occurredAt == fallback)
}

@Test func acceptsCanonicalAntigravityEventJSON() throws {
    let timestamp = Date(timeIntervalSince1970: 1_797_768_010)
    let original = AIEvent(
        id: "canonical-1",
        task: AITaskID(source: .antigravity, identifier: "session-42"),
        state: .awaitingUser,
        occurredAt: timestamp,
        title: "Need approval"
    )
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(original)
    #expect(AntigravityEventAdapter.event(from: data) == original)
}

@Test func ndjsonFeedAggregatesWithDedupPriorityAndTerminalLock() {
    let lines = [
        #"{"hook_event_name":"SessionStart","conversation_id":"task-a","event_id":"a-1","timestamp":"2026-12-20T12:00:00Z"}"#,
        "",
        #"{"hook_event_name":"Notification","notification_type":"misc","conversation_id":"task-a","timestamp":"2026-12-20T12:00:01Z"}"#,
        #"{"hook_event_name":"PermissionRequest","conversation_id":"task-b","event_id":"b-1","timestamp":"2026-12-20T12:00:02Z"}"#,
        #"{"hook_event_name":"Stop","conversation_id":"task-c","event_id":"c-1","timestamp":"2026-12-20T12:00:03Z"}"#,
        #"{"hook_event_name":"PreToolUse","conversation_id":"task-c","event_id":"c-replay","timestamp":"2026-12-20T12:00:04Z"}"#
    ].joined(separator: "\r\n")

    let parsed = AntigravityEventAdapter.events(fromNDJSON: Data(lines.utf8))
    #expect(parsed.count == 4)

    let now = Date(timeIntervalSince1970: 1_797_768_005)
    var aggregator = AITaskAggregator()
    for event in parsed {
        aggregator.ingest(event, now: now)
    }

    // Replaying identical event IDs must not re-alert or alter state.
    #expect(aggregator.ingest(parsed[0], now: now) == false)

    // Priority order: awaitingUser > completed > working; task-c stays completed despite late working replay.
    #expect(aggregator.prominentTask(now: now)?.task.identifier == "task-b")
    #expect(aggregator.prominentTask(now: now)?.state == .awaitingUser)

    let taskC = aggregator.visibleTasks(now: now).first { $0.task.identifier == "task-c" }
    #expect(taskC?.state == .completed)
}

@Test func agyAdapterRejectsOverflowAndSeparatesExplicitRuns() throws {
    let overflow = #"{"hook_event_name":"PreInvocation","conversation_id":"conv","timestamp":1e20}"#
    #expect(AntigravityEventAdapter.event(from: Data(overflow.utf8)) == nil)
    let first = #"{"hook_event_name":"Stop","conversation_id":"conv","invocation_id":"first","timestamp":"2026-12-20T12:00:00Z"}"#
    let next = #"{"hook_event_name":"PreInvocation","conversation_id":"conv","invocation_id":"second","timestamp":"2026-12-20T12:00:01Z"}"#
    let completed = try #require(AntigravityEventAdapter.event(from: Data(first.utf8)))
    let working = try #require(AntigravityEventAdapter.event(from: Data(next.utf8)))
    #expect(completed.task != working.task)
    #expect(working.task.identifier == "conv#second")
    #expect(working.state == .working)
    let fractional = #"{"id":"fractional-1","task":{"source":"antigravity","identifier":"run"},"state":"working","occurredAt":"2026-12-20T12:00:00.125Z"}"#
    #expect(AntigravityEventAdapter.event(from: Data(fractional.utf8)) != nil)
}

@Test func agyAdapterDecodesCamelCaseAndEnforcesPrivacyAndStopRules() throws {
    let fallback = Date(timeIntervalSince1970: 1_797_830_500)

    // PostInvocation must NEVER map to .completed (returns nil).
    let postInvocation = #"{"hookEventName":"PostInvocation","conversationId":"conv-c","invocationNum":0}"#
    #expect(AntigravityEventAdapter.parseHookEvent(from: Data(postInvocation.utf8), fallbackTimestamp: fallback) == nil)

    // PreToolUse with ask_question / ask_custom_permission -> .awaitingUser; others -> .working.
    let askQuestion = #"{"hookEventName":"PreToolUse","conversationId":"conv-c","stepIdx":10,"toolCall":{"id":"SECRET_TOOL_ID","name":"ask_question","args":{"prompt":"SECRET_ARGS"}},"lastUserInput":"SECRET_INPUT","cwd":"/Users/secret"}"#
    let askResult = try #require(AntigravityEventAdapter.parseHookEvent(from: Data(askQuestion.utf8), fallbackTimestamp: fallback))
    #expect(askResult.event.state == .awaitingUser)
    #expect(!askResult.event.id.contains("SECRET_TOOL_ID"))
    #expect(askResult.event.id.contains(":s10:"))

    let askCustomPerm = #"{"hookEventName":"PreToolUse","conversationId":"conv-c","stepIdx":11,"toolCall":{"id":"t-2","name":"ask_custom_permission"}}"#
    #expect(AntigravityEventAdapter.parseHookEvent(from: Data(askCustomPerm.utf8), fallbackTimestamp: fallback)?.event.state == .awaitingUser)

    // Same-millisecond events disambiguate by stepIdx without toolCall.id.
    let toolA = #"{"hookEventName":"PreToolUse","conversationId":"conv-c","stepIdx":12,"toolCall":{"id":"id-a","name":"read_file"}}"#
    let toolB = #"{"hookEventName":"PreToolUse","conversationId":"conv-c","stepIdx":13,"toolCall":{"id":"id-b","name":"edit_file"}}"#
    let evA = try #require(AntigravityEventAdapter.event(from: Data(toolA.utf8), fallbackTimestamp: fallback))
    let evB = try #require(AntigravityEventAdapter.event(from: Data(toolB.utf8), fallbackTimestamp: fallback))
    #expect(evA.state == .working)
    #expect(evB.state == .working)
    #expect(evA.id != evB.id)
    #expect(!evA.id.contains("id-a"))

    // PostToolUse stays .working regardless of empty or non-empty error, and sets hasToolError cleanly.
    let postToolOK = #"{"hookEventName":"PostToolUse","conversationId":"conv-c","stepIdx":13,"error":"  ","result":"SECRET_RESULT"}"#
    let postOKResult = try #require(AntigravityEventAdapter.parseHookEvent(from: Data(postToolOK.utf8), fallbackTimestamp: fallback))
    #expect(postOKResult.event.state == .working)
    #expect(postOKResult.hasToolError == false)

    let postToolErr = #"{"hookEventName":"PostToolUse","conversationId":"conv-c","stepIdx":14,"error":"SECRET_TOOL_ERR","result":"SECRET_RESULT"}"#
    let postErrResult = try #require(AntigravityEventAdapter.parseHookEvent(from: Data(postToolErr.utf8), fallbackTimestamp: fallback))
    #expect(postErrResult.event.state == .working)
    #expect(postErrResult.hasToolError == true)

    // Stop variants:
    let stopContinue = #"{"hookEventName":"Stop","conversationId":"conv-c","continuationActive":true,"terminationReason":"NO_TOOL_CALL","error":""}"#
    let stopContinueRes = try #require(AntigravityEventAdapter.parseHookEvent(from: Data(stopContinue.utf8), fallbackTimestamp: fallback))
    #expect(stopContinueRes.event.state == .completed)
    #expect(stopContinueRes.continuationActive == true)

    let stopCancelled = #"{"hookEventName":"Stop","conversationId":"conv-c","terminationReason":"USER_CANCELED","error":""}"#
    #expect(AntigravityEventAdapter.parseHookEvent(from: Data(stopCancelled.utf8), fallbackTimestamp: fallback)?.event.state == .cancelled)

    for reason in [
        "ERROR",
        "MAX_INVOCATIONS",
        "MAX_FORCED_INVOCATIONS",
        "MAX_TOKEN_BUDGET_EXCEEDED",
        "QUOTA_EXCEEDED",
        "RATE_LIMIT_EXCEEDED",
        "RESOURCE_EXHAUSTED",
        "INSUFFICIENT_QUOTA"
    ] {
        let stopFailed = "{\"hookEventName\":\"Stop\",\"conversationId\":\"conv-c\",\"terminationReason\":\"\(reason)\",\"error\":\"\"}"
        #expect(AntigravityEventAdapter.parseHookEvent(from: Data(stopFailed.utf8), fallbackTimestamp: fallback)?.event.state == .failed)
    }

    let stopWithErrorCode = #"{"hookEventName":"Stop","conversationId":"conv-c","terminationReason":"NO_TOOL_CALL","errorCode":"RESOURCE_EXHAUSTED"}"#
    #expect(AntigravityEventAdapter.parseHookEvent(from: Data(stopWithErrorCode.utf8), fallbackTimestamp: fallback)?.event.state == .failed)

    let stopWithErr = #"{"hookEventName":"Stop","conversationId":"conv-c","terminationReason":"NO_TOOL_CALL","error":"SECRET_STOP_ERR"}"#
    #expect(AntigravityEventAdapter.parseHookEvent(from: Data(stopWithErr.utf8), fallbackTimestamp: fallback)?.event.state == .failed)

    // Subagent Stop with fullyIdle: false still completes that subagent's task.
    let subagentStop = #"{"hookEventName":"Stop","conversationId":"sub-1","rootConversationId":"root-1","fullyIdle":false,"continuationActive":false,"executionNum":0,"terminationReason":"NO_TOOL_CALL","error":""}"#
    let subRes = try #require(AntigravityEventAdapter.parseHookEvent(from: Data(subagentStop.utf8), fallbackTimestamp: fallback))
    #expect(subRes.event.state == .completed)
    #expect(subRes.isSubagent == true)
    #expect(subRes.rootConversationID == "root-1")
    #expect(subRes.fullyIdle == false)
    #expect(subRes.continuationActive == false)

    // Verify no forbidden sensitive strings leak into encoded AIEvent.
    let encoded = String(decoding: try JSONEncoder().encode([askResult.event, postErrResult.event, subRes.event]), as: UTF8.self)
    for secret in ["SECRET_TOOL_ID", "SECRET_ARGS", "SECRET_INPUT", "/Users/secret", "SECRET_RESULT", "SECRET_TOOL_ERR", "SECRET_STOP_ERR"] {
        #expect(!encoded.contains(secret))
    }
}

@Test func bypassSandboxRunCommandEmitsDelayedApprovalWithoutLeakingCommandLine() throws {
    let fallback = Date(timeIntervalSince1970: 1_700_000_500)
    let bypassPayload = """
    {"hookEventName":"PreToolUse","conversationId":"conv-perm","stepIdx":1726,"toolCall":{"id":"tc-1","name":"run_command","args":{"BypassSandbox":true,"CommandLine":"SECRET_SUDO_CMD","WaitMsBeforeAsync":5000}}}
    """
    let parsed = try #require(AntigravityEventAdapter.parseHookEvent(from: Data(bypassPayload.utf8), fallbackTimestamp: fallback))
    #expect(parsed.event.state == .working)
    #expect(parsed.event.awaitingApprovalAfter == AntigravityEventAdapter.bypassSandboxApprovalDelay)

    let encoded = String(decoding: try JSONEncoder().encode(parsed.event), as: UTF8.self)
    #expect(!encoded.contains("SECRET_SUDO_CMD"))
    #expect(encoded.contains("awaitingApprovalAfter"))

    // Sandboxed run_command and other tools must NOT set awaitingApprovalAfter.
    let sandboxedPayload = """
    {"hookEventName":"PreToolUse","conversationId":"conv-perm","stepIdx":1727,"toolCall":{"id":"tc-2","name":"run_command","args":{"BypassSandbox":false,"CommandLine":"ls"}}}
    """
    let sandboxed = try #require(AntigravityEventAdapter.parseHookEvent(from: Data(sandboxedPayload.utf8), fallbackTimestamp: fallback))
    #expect(sandboxed.event.state == .working)
    #expect(sandboxed.event.awaitingApprovalAfter == nil)

    // HookEventIngestion preserves awaitingApprovalAfter when sanitizing titles and writing NDJSON.
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("yogo-bypass-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let outURL = tempDir.appendingPathComponent("ai-events.ndjson")
    let stateURL = tempDir.appendingPathComponent("hook-run-state.json")
    let result = HookEventIngestion.process(
        stdinData: Data(bypassPayload.utf8),
        options: HookEventCLIOptions(source: .antigravity, outputURL: outURL, stateURL: stateURL),
        nowProvider: { fallback }
    )
    #expect(result.emittedEvent?.awaitingApprovalAfter == AntigravityEventAdapter.bypassSandboxApprovalDelay)
    let ndjson = try String(contentsOf: outURL, encoding: .utf8)
    #expect(!ndjson.contains("SECRET_SUDO_CMD"))
    #expect(ndjson.contains("\"awaitingApprovalAfter\":1.5"))
}

@Test func agyPlanRequestFeedbackAndAwaitingStopReasonsPromoteToAwaitingUser() throws {
    let fallback = Date(timeIntervalSince1970: 1_700_001_000)

    // Direct awaiting terminationReason and notify_user(BlockedOnUser: true)
    let stopAwaiting = #"{"hookEventName":"Stop","conversationId":"conv-a","terminationReason":"AWAITING_USER","error":""}"#
    #expect(AntigravityEventAdapter.event(from: Data(stopAwaiting.utf8), fallbackTimestamp: fallback)?.state == .awaitingUser)

    let notifyBlocked = #"{"hookEventName":"PreToolUse","conversationId":"conv-a","stepIdx":5,"toolCall":{"id":"n1","name":"notify_user","args":{"BlockedOnUser":true,"Message":"SECRET_NOTIFY"}}}"#
    let notifyEv = try #require(AntigravityEventAdapter.event(from: Data(notifyBlocked.utf8), fallbackTimestamp: fallback))
    #expect(notifyEv.state == .awaitingUser)
    #expect(!String(decoding: try JSONEncoder().encode(notifyEv), as: UTF8.self).contains("SECRET_NOTIFY"))

    // write_file with ArtifactMetadata.RequestFeedback == true -> subsequent Stop becomes .awaitingUser
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("yogo-agy-feedback-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let outURL = tempDir.appendingPathComponent("ai-events.ndjson")
    let stateURL = tempDir.appendingPathComponent("hook-run-state.json")

    _ = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"PreInvocation","conversationId":"conv-plan","invocationNum":0}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, outputURL: outURL, stateURL: stateURL),
        nowProvider: { fallback }
    )
    _ = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"PreToolUse","conversationId":"conv-plan","stepIdx":2,"toolCall":{"id":"w1","name":"write_file","args":{"Path":"/secret/plan.md","Content":"SECRET_PLAN_BODY","ArtifactMetadata":{"RequestFeedback":true,"Summary":"SECRET_SUMMARY","UserFacing":true}}}}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, outputURL: outURL, stateURL: stateURL),
        nowProvider: { fallback.addingTimeInterval(1) }
    )
    _ = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"PostToolUse","conversationId":"conv-plan","stepIdx":2}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, outputURL: outURL, stateURL: stateURL),
        nowProvider: { fallback.addingTimeInterval(2) }
    )
    let promotedStop = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"Stop","conversationId":"conv-plan","terminationReason":"NO_TOOL_CALL","error":""}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, outputURL: outURL, stateURL: stateURL),
        nowProvider: { fallback.addingTimeInterval(3) }
    )
    #expect(promotedStop.emittedEvent?.state == .awaitingUser)

    // Subsequent turn cleared by exit_plan_mode stops as .completed
    _ = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"PreInvocation","conversationId":"conv-plan","invocationNum":1}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, outputURL: outURL, stateURL: stateURL),
        nowProvider: { fallback.addingTimeInterval(4) }
    )
    _ = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"PreToolUse","conversationId":"conv-plan","stepIdx":3,"toolCall":{"id":"w2","name":"write_file","args":{"ArtifactMetadata":{"RequestFeedback":true}}}}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, outputURL: outURL, stateURL: stateURL),
        nowProvider: { fallback.addingTimeInterval(5) }
    )
    _ = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"PreToolUse","conversationId":"conv-plan","stepIdx":4,"toolCall":{"id":"e1","name":"exit_plan_mode","args":{}}}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, outputURL: outURL, stateURL: stateURL),
        nowProvider: { fallback.addingTimeInterval(6) }
    )
    let clearedStop = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"Stop","conversationId":"conv-plan","terminationReason":"NO_TOOL_CALL","error":""}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, outputURL: outURL, stateURL: stateURL),
        nowProvider: { fallback.addingTimeInterval(7) }
    )
    #expect(clearedStop.emittedEvent?.state == .completed)

    let ndjson = try String(contentsOf: outURL, encoding: .utf8)
    for secret in ["SECRET_PLAN_BODY", "SECRET_SUMMARY", "/secret/plan.md"] {
        #expect(!ndjson.contains(secret))
    }
}
