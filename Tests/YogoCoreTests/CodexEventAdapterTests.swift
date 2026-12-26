import Foundation
import Testing
import YogoCore

@Test func parsesCodexTaskLifecycleWithoutMessageData() throws {
    let started = Data(#"{"timestamp":"2026-12-20T11:30:16.744Z","type":"event_msg","payload":{"type":"task_started","turn_id":"turn","root_turn_id":"root","started_at":1797766216}}"#.utf8)
    let completed = Data(#"{"timestamp":"2026-12-20T11:31:17.000Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"turn","root_turn_id":"root","last_agent_message":"ignored"}}"#.utf8)
    let start = try #require(CodexEventAdapter.event(from: started, sessionIdentifier: "session"))
    let stop = try #require(CodexEventAdapter.event(from: completed, sessionIdentifier: "session"))
    #expect(start.state == .working)
    #expect(stop.state == .completed)
    #expect(start.task == stop.task)
    #expect(start.task.identifier == "session:root")
    #expect(stop.title == nil)
    #expect(CodexEventAdapter.event(from: Data(#"{"timestamp":"2026-12-20T11:30:16Z","type":"response_item","payload":{"type":"message"}}"#.utf8), sessionIdentifier: "session") == nil)
}

@Test func decodesTaskCompleteErrorWithoutLeakingMessage() throws {
    let failedLine = Data(#"{"timestamp":"2026-12-21T06:00:00.100Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t-err","error":{"codex_error_info":"usage_limit_exceeded","message":"SECRET_CODEX_ERR_991"}}}"#.utf8)
    let failedEvent = try #require(CodexEventAdapter.event(from: failedLine, sessionIdentifier: "s.jsonl"))
    #expect(failedEvent.state == .failed)
    #expect(failedEvent.task.identifier == "s.jsonl:t-err")

    let encoded = String(decoding: try JSONEncoder().encode(failedEvent), as: UTF8.self)
    #expect(!encoded.contains("SECRET_CODEX_ERR_991"))
    #expect(!encoded.contains("usage_limit_exceeded"))

    let nonErrorCases = [
        #"{"timestamp":"2026-12-21T06:00:01Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t1","error":null}}"#,
        #"{"timestamp":"2026-12-21T06:00:02Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t2","error":""}}"#,
        #"{"timestamp":"2026-12-21T06:00:03Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t3","error":"   "}}"#,
        #"{"timestamp":"2026-12-21T06:00:04Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t4","error":{}}}"#,
        #"{"timestamp":"2026-12-21T06:00:05Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t5","error":false}}"#
    ]
    for raw in nonErrorCases {
        let parsed = try #require(CodexEventAdapter.event(from: Data(raw.utf8), sessionIdentifier: "s.jsonl"))
        #expect(parsed.state == .completed)
    }

    let boolError = #"{"timestamp":"2026-12-21T06:00:06Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t6","error":true}}"#
    #expect(CodexEventAdapter.event(from: Data(boolError.utf8), sessionIdentifier: "s.jsonl")?.state == .failed)
}

@Test func watcherConsumesCompleteLinesAcrossAppends() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("session.jsonl")
    let first = #"{"timestamp":"2026-12-20T11:30:16.744Z","type":"event_msg","payload":{"type":"task_started","turn_id":"t"}}"#
    let second = #"{"timestamp":"2026-12-20T11:31:17.000Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t"}}"#
    try Data((first + "\n" + String(second.prefix(20))).utf8).write(to: file)
    let watcher = CodexSessionWatcher(root: directory)
    let firstBatch = await watcher.poll()
    #expect(firstBatch.map(\.state) == [.working])
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data((String(second.dropFirst(20)) + "\n").utf8))
    try handle.close()
    let next = await watcher.poll()
    #expect(next.map(\.state) == [.completed])
    let empty = await watcher.poll()
    #expect(empty.isEmpty)
}

@Test func watcherTracksRequestUserInputAsyncAndResumesOnOutput() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let file = directory.appendingPathComponent("rollout-abc.jsonl")
    let lines = [
        #"{"timestamp":"2026-12-21T07:00:00.000Z","type":"event_msg","payload":{"type":"task_started","turn_id":"turn-42"}}"#,
        #"{"timestamp":"2026-12-21T07:00:01.000Z","type":"response_item","payload":{"type":"function_call","name":"request_user_input_async","call_id":"call-9","arguments":"{\"prompt\":\"SECRET_Q\"}"}}"#,
        #"{"timestamp":"2026-12-21T07:00:02.000Z","type":"response_item","payload":{"type":"function_call_output","call_id":"unrelated-call","output":"ignored"}}"#,
        #"{"timestamp":"2026-12-21T07:00:03.000Z","type":"response_item","payload":{"type":"function_call_output","call_id":"call-9","output":"SECRET_ANSWER"}}"#,
        #"{"timestamp":"2026-12-21T07:00:04.000Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"turn-42"}}"#
    ].joined(separator: "\n") + "\n"
    try Data(lines.utf8).write(to: file)

    let watcher = CodexSessionWatcher(root: directory)
    let events = await watcher.poll()
    #expect(events.map(\.state) == [.working, .awaitingUser, .working, .completed])
    #expect(events.allSatisfy { $0.task.identifier == "rollout-abc.jsonl:turn-42" })

    let serialized = String(decoding: try JSONEncoder().encode(events), as: UTF8.self)
    #expect(!serialized.contains("SECRET_Q"))
    #expect(!serialized.contains("SECRET_ANSWER"))
}

@Test func parsesCodexHookPayloadsDualCasingAndPrivacy() throws {
    let fallback = Date(timeIntervalSince1970: 1_797_830_000)
    let promptJSON = #"{"hook_event_name":"UserPromptSubmit","session_id":"sess-1","transcript_path":"/Users/test/.codex/sessions/rollout-1.jsonl","turn_id":"turn-7","prompt":"SECRET_PROMPT_111","cwd":"/Users/test/secret"}"#
    let promptEvent = try #require(CodexEventAdapter.hookEvent(from: Data(promptJSON.utf8), fallbackTimestamp: fallback))
    #expect(promptEvent.task == AITaskID(source: .codex, identifier: "rollout-1.jsonl:turn-7"))
    #expect(promptEvent.state == .working)
    #expect(promptEvent.title == nil)

    let permJSON = #"{"hookEventName":"PermissionRequest","sessionId":"sess-1","transcriptPath":"/tmp/rollout-1.jsonl","turnId":"turn-7","toolInput":{"cmd":"SECRET_TOOL_222"}}"#
    let permEvent = try #require(CodexEventAdapter.hookEvent(from: Data(permJSON.utf8), fallbackTimestamp: fallback))
    #expect(permEvent.state == .awaitingUser)
    #expect(permEvent.task == promptEvent.task)

    let stopFailed = #"{"hook_event_name":"Stop","session_id":"sess-1","turn_id":"turn-7","error_message":"SECRET_ERR_333","last_assistant_message":"SECRET_MSG_444"}"#
    #expect(CodexEventAdapter.hookEvent(from: Data(stopFailed.utf8), fallbackTimestamp: fallback)?.state == .failed)

    let stopCancelled = #"{"hookEventName":"Stop","sessionId":"sess-1","turnId":"turn-7","stopReason":"cancelled_by_user"}"#
    #expect(CodexEventAdapter.hookEvent(from: Data(stopCancelled.utf8), fallbackTimestamp: fallback)?.state == .cancelled)

    let stopSuccessFalse = #"{"hook_event_name":"Stop","session_id":"sess-1","turn_id":"turn-7","success":false}"#
    #expect(CodexEventAdapter.hookEvent(from: Data(stopSuccessFalse.utf8), fallbackTimestamp: fallback)?.state == .failed)

    let stopOK = #"{"hook_event_name":"Stop","session_id":"sess-1","turn_id":"turn-7","error":"","error_message":"  "}"#
    #expect(CodexEventAdapter.hookEvent(from: Data(stopOK.utf8), fallbackTimestamp: fallback)?.state == .completed)

    let sessionStart = #"{"hook_event_name":"SessionStart","session_id":"sess-1"}"#
    let postCompact = #"{"hook_event_name":"PostCompact","session_id":"sess-1"}"#
    #expect(CodexEventAdapter.hookEvent(from: Data(sessionStart.utf8), fallbackTimestamp: fallback) == nil)
    #expect(CodexEventAdapter.hookEvent(from: Data(postCompact.utf8), fallbackTimestamp: fallback) == nil)

    let serialized = String(decoding: try JSONEncoder().encode([promptEvent, permEvent]), as: UTF8.self)
    for secret in ["SECRET_PROMPT_111", "SECRET_TOOL_222", "SECRET_ERR_333", "SECRET_MSG_444", "/Users/test/secret", "/Users/test/.codex"] {
        #expect(!serialized.contains(secret))
    }
}

@Test func detectsCodexQuotaExhaustionAcrossEventMsgTurnAbortedAndHooks() throws {
    let fallback = Date(timeIntervalSince1970: 1_797_830_900)

    // Standalone non-retrying error event_msg -> .failed
    let quotaError = #"{"timestamp":"2026-12-22T15:00:00Z","type":"event_msg","payload":{"type":"error","turn_id":"t-q1","codex_error_info":"usage_limit_exceeded","will_retry":false,"message":"SECRET_QUOTA_TEXT"}}"#
    let parsedError = try #require(CodexEventAdapter.event(from: Data(quotaError.utf8), sessionIdentifier: "s.jsonl"))
    #expect(parsedError.state == .failed)
    let encodedErr = String(decoding: try JSONEncoder().encode(parsedError), as: UTF8.self)
    #expect(!encodedErr.contains("SECRET_QUOTA_TEXT"))

    // Retrying transient error event_msg -> ignored (nil)
    let retryingError = #"{"timestamp":"2026-12-22T15:00:01Z","type":"event_msg","payload":{"type":"error","turn_id":"t-q1","will_retry":true,"message":"retrying"}}"#
    #expect(CodexEventAdapter.event(from: Data(retryingError.utf8), sessionIdentifier: "s.jsonl") == nil)

    // turn_aborted due to quota limit -> .failed (not .cancelled)
    let abortedQuota = #"{"timestamp":"2026-12-22T15:00:02Z","type":"event_msg","payload":{"type":"turn_aborted","turn_id":"t-q2","reason":"usage_limit_exceeded"}}"#
    #expect(CodexEventAdapter.event(from: Data(abortedQuota.utf8), sessionIdentifier: "s.jsonl")?.state == .failed)

    // turn_aborted due to user interrupt -> .cancelled
    let abortedUser = #"{"timestamp":"2026-12-22T15:00:03Z","type":"event_msg","payload":{"type":"turn_aborted","turn_id":"t-q3","reason":"interrupted"}}"#
    #expect(CodexEventAdapter.event(from: Data(abortedUser.utf8), sessionIdentifier: "s.jsonl")?.state == .cancelled)

    // Stop hook with quota stop_reason -> .failed
    let stopQuota = #"{"hook_event_name":"Stop","session_id":"sess-q","turn_id":"t-q4","stop_reason":"rate_limit_exceeded"}"#
    #expect(CodexEventAdapter.hookEvent(from: Data(stopQuota.utf8), fallbackTimestamp: fallback)?.state == .failed)
}

@Test func codexSubagentStopRemainsWorkingWithoutCompletingMainTurn() throws {
    let fallback = Date(timeIntervalSince1970: 1_797_831_200)
    let subagentStop = #"{"hook_event_name":"SubagentStop","session_id":"sess-sub","turn_id":"turn-main","subagent_id":"sub-1","stop_hook_active":true}"#
    let event = try #require(CodexEventAdapter.hookEvent(from: Data(subagentStop.utf8), fallbackTimestamp: fallback))
    #expect(event.state == .working)
    #expect(event.task == AITaskID(source: .codex, identifier: "sess-sub:turn-main"))
}

@Test func codexPlanModeQuestionsAndProposedPlanMapToAwaitingUserWithoutLeakingText() throws {
    let fallback = Date(timeIntervalSince1970: 1_797_832_000)

    let jsonlQuestion = #"{"timestamp":"2026-12-26T15:02:52.623Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t-plan-1","last_agent_message":"SECRET_PLAN_CONTEXT\n\n:::question_for_user{recommend=1}\n### Next step?\n:::"}}"#
    let parsedQ = try #require(CodexEventAdapter.event(from: Data(jsonlQuestion.utf8), sessionIdentifier: "s.jsonl"))
    #expect(parsedQ.state == .awaitingUser)

    let jsonlProposed = #"{"timestamp":"2026-12-26T15:03:00.000Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t-plan-2","last_agent_message":"<proposed_plan>SECRET_PROPOSED_PLAN</proposed_plan>"}}"#
    let parsedP = try #require(CodexEventAdapter.event(from: Data(jsonlProposed.utf8), sessionIdentifier: "s.jsonl"))
    #expect(parsedP.state == .awaitingUser)

    let jsonlErrorWins = #"{"timestamp":"2026-12-26T15:03:01.000Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t-plan-3","error":{"message":"boom"},"last_agent_message":":::question_for_user{}\n### Q\n:::"}}"#
    #expect(CodexEventAdapter.event(from: Data(jsonlErrorWins.utf8), sessionIdentifier: "s.jsonl")?.state == .failed)

    let hookStopQ = #"{"hook_event_name":"Stop","session_id":"sess-p","turn_id":"tp1","last_assistant_message":"SECRET_HOOK_PLAN\n:::question_for_user{recommend=1}\n### Choose?\n:::"}"#
    let hookEvQ = try #require(CodexEventAdapter.hookEvent(from: Data(hookStopQ.utf8), fallbackTimestamp: fallback))
    #expect(hookEvQ.state == .awaitingUser)

    let hookStopCancelled = #"{"hook_event_name":"Stop","session_id":"sess-p","turn_id":"tp2","stop_reason":"cancelled_by_user","last_assistant_message":":::question_for_user{}\n:::"}"#
    #expect(CodexEventAdapter.hookEvent(from: Data(hookStopCancelled.utf8), fallbackTimestamp: fallback)?.state == .cancelled)

    let hookPreAsk = #"{"hook_event_name":"PreToolUse","session_id":"sess-p","turn_id":"tp3","tool_name":"request_user_input"}"#
    #expect(CodexEventAdapter.hookEvent(from: Data(hookPreAsk.utf8), fallbackTimestamp: fallback)?.state == .awaitingUser)

    let encoded = String(decoding: try JSONEncoder().encode([parsedQ, parsedP, hookEvQ]), as: UTF8.self)
    for secret in ["SECRET_PLAN_CONTEXT", "SECRET_PROPOSED_PLAN", "SECRET_HOOK_PLAN", "question_for_user", "proposed_plan"] {
        #expect(!encoded.contains(secret))
    }

    // HookEventIngestion keeps awaiting Stop non-terminal so SessionEnd cleanly cancels it.
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("yogo-codex-plan-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let outURL = tempDir.appendingPathComponent("ai-events.ndjson")
    let stateURL = tempDir.appendingPathComponent("hook-run-state.json")

    _ = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"sess-p","turn_id":"tp-live"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, outputURL: outURL, stateURL: stateURL),
        nowProvider: { fallback }
    )
    let stopRes = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"Stop","session_id":"sess-p","turn_id":"tp-live","last_assistant_message":":::question_for_user{}\n:::"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, outputURL: outURL, stateURL: stateURL),
        nowProvider: { fallback.addingTimeInterval(1) }
    )
    #expect(stopRes.emittedEvent?.state == .awaitingUser)

    let endRes = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"SessionEnd","session_id":"sess-p"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, outputURL: outURL, stateURL: stateURL),
        nowProvider: { fallback.addingTimeInterval(2) }
    )
    #expect(endRes.emittedEvent?.state == .cancelled)
    #expect(endRes.emittedEvent?.task == stopRes.emittedEvent?.task)
}

@Test func watcherKeepsAsyncUserInputAwaitingAcrossImmediateAckUntilUserReply() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let file = directory.appendingPathComponent("rollout-async.jsonl")
    let lines = [
        #"{"timestamp":"2026-12-26T15:41:40.000Z","type":"event_msg","payload":{"type":"task_started","turn_id":"t-a"}}"#,
        #"{"timestamp":"2026-12-26T15:41:41.865Z","type":"response_item","payload":{"type":"function_call","name":"request_user_input_async","call_id":"call-async-1","arguments":"{\"q\":\"SECRET\"}"}}"#,
        #"{"timestamp":"2026-12-26T15:41:41.916Z","type":"response_item","payload":{"type":"function_call_output","call_id":"call-async-1","output":"queued"}}"#,
        #"{"timestamp":"2026-12-26T15:42:31.215Z","type":"response_item","payload":{"type":"message","role":"user","content":"SECRET_REPLY"}}"#,
        #"{"timestamp":"2026-12-26T15:42:35.000Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t-a"}}"#
    ].joined(separator: "\n") + "\n"
    try Data(lines.utf8).write(to: file)

    let watcher = CodexSessionWatcher(root: directory)
    let events = await watcher.poll()
    #expect(events.map(\.state) == [.working, .awaitingUser, .working, .completed])
    let serialized = String(decoding: try JSONEncoder().encode(events), as: UTF8.self)
    #expect(!serialized.contains("SECRET"))
    #expect(!serialized.contains("SECRET_REPLY"))
}
