import Darwin
import Foundation
import Testing
import YogoCore

private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("yogo-hook-ingestion-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Test func stdinReadLoopHandlesPayloadsLargerThan64KBPipeBuffer() throws {
    let payloadText = String(repeating: "A", count: 130_000)
    let json = #"{"hookEventName":"PostToolUse","conversationId":"conv-big","stepIdx":1,"error":"","result":"\#(payloadText)"}"#
    let expected = Data(json.utf8)

    let pipe = Pipe()
    let writeQueue = DispatchQueue(label: "test.pipe.writer")
    writeQueue.async {
        pipe.fileHandleForWriting.write(expected)
        try? pipe.fileHandleForWriting.close()
    }

    let readData = HookEventIngestion.readAllStdin(fileDescriptor: pipe.fileHandleForReading.fileDescriptor)
    #expect(readData == expected)
    #expect(readData.count > 65_536)
}

@Test func stdoutResponsesAndAutoDetectionFollowContract() {
    #expect(HookEventIngestion.stdoutResponse(source: .antigravity, eventName: "PreToolUse") == "")
    #expect(HookEventIngestion.stdoutResponse(source: .antigravity, eventName: "Stop") == "{\"decision\":\"\"}\n")
    #expect(HookEventIngestion.stdoutResponse(source: .antigravity, eventName: "SessionStart") == "{}\n")
    #expect(HookEventIngestion.stdoutResponse(source: .antigravity, eventName: "PreInvocation") == "{}\n")
    #expect(HookEventIngestion.stdoutResponse(source: .antigravity, eventName: "PostInvocation") == "{}\n")
    #expect(HookEventIngestion.stdoutResponse(source: .antigravity, eventName: "PostToolUse") == "{}\n")
    #expect(HookEventIngestion.stdoutResponse(source: .codex, eventName: "Stop") == "")
    #expect(HookEventIngestion.stdoutResponse(source: .codex, eventName: "PermissionRequest") == "")
    #expect(HookEventIngestion.stdoutResponse(source: .custom, eventName: "working") == "")

    let agyStdin = Data(#"{"conversationId":"c1","hookEventName":"PreInvocation","invocationNum":0}"#.utf8)
    #expect(HookEventIngestion.detectSource(stdinData: agyStdin, explicitSource: nil, eventName: nil) == .antigravity)

    let codexStdin = Data(#"{"session_id":"s1","hook_event_name":"UserPromptSubmit"}"#.utf8)
    #expect(HookEventIngestion.detectSource(stdinData: codexStdin, explicitSource: nil, eventName: nil) == .codex)

    #expect(HookEventIngestion.detectSource(stdinData: Data(), explicitSource: nil, eventName: "PreInvocation") == .antigravity)
    #expect(HookEventIngestion.detectSource(stdinData: Data(), explicitSource: nil, eventName: "PermissionRequest") == .codex)
    #expect(HookEventIngestion.detectSource(stdinData: Data(), explicitSource: nil, eventName: "working") == .custom)
}

@Test func agyMultiTurnIsolationSubSecondPrecisionAndPrivacy() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let ndjsonURL = dir.appendingPathComponent("ai-events.ndjson")
    let stateURL = dir.appendingPathComponent("hook-run-state.json")
    let options = HookEventCLIOptions(source: .antigravity, outputURL: ndjsonURL, stateURL: stateURL)

    let baseDate = Date(timeIntervalSince1970: 1_797_831_000.000)
    let sequence: [(TimeInterval, String, String)] = [
        (0.000, "SessionStart", #"{"hookEventName":"SessionStart","conversationId":"conv-1","lastUserInput":"SECRET_PROMPT_A","cwd":"/Users/secret"}"#),
        (0.025, "PreInvocation", #"{"hookEventName":"PreInvocation","conversationId":"conv-1","invocationNum":0}"#),
        (0.050, "PreToolUse", #"{"hookEventName":"PreToolUse","conversationId":"conv-1","stepIdx":1,"toolCall":{"id":"tid","name":"ask_question","args":{"q":"SECRET_ARGS"}},"title":"ShouldBeStripped"}"#),
        (0.075, "PostToolUse", #"{"hookEventName":"PostToolUse","conversationId":"conv-1","stepIdx":1,"error":"","result":"SECRET_TOOL_RES"}"#),
        (0.095, "PostInvocation", #"{"hookEventName":"PostInvocation","conversationId":"conv-1","invocationNum":0}"#),
        (0.120, "Stop", #"{"hookEventName":"Stop","conversationId":"conv-1","continuationActive":false,"terminationReason":"NO_TOOL_CALL","error":""}"#),
        // Second turn in the same conversationId within the same second:
        (0.160, "PreInvocation", #"{"hookEventName":"PreInvocation","conversationId":"conv-1","invocationNum":0}"#),
        (0.200, "Stop", #"{"hookEventName":"Stop","conversationId":"conv-1","continuationActive":false,"terminationReason":"NO_TOOL_CALL","error":""}"#)
    ]

    var capturedStdouts: [String] = []
    for (offset, eventName, json) in sequence {
        let opts = HookEventCLIOptions(source: .antigravity, eventName: eventName, outputURL: ndjsonURL, stateURL: stateURL)
        HookEventIngestion.process(
            stdinData: Data(json.utf8),
            options: opts,
            stdoutWriter: { capturedStdouts.append($0) },
            nowProvider: { baseDate.addingTimeInterval(offset) }
        )
    }

    #expect(capturedStdouts == [
        "{}\n",
        "{}\n",
        "",
        "{}\n",
        "{}\n",
        "{\"decision\":\"\"}\n",
        "{}\n",
        "{\"decision\":\"\"}\n"
    ])
    _ = options

    let ndjsonData = try Data(contentsOf: ndjsonURL)
    let ndjsonText = String(decoding: ndjsonData, as: UTF8.self)
    for secret in ["SECRET_PROMPT_A", "/Users/secret", "SECRET_ARGS", "SECRET_TOOL_RES", "ShouldBeStripped"] {
        #expect(!ndjsonText.contains(secret))
    }

    let events = AntigravityEventAdapter.events(fromNDJSON: ndjsonData)
    // PostInvocation must be omitted -> 7 events total.
    #expect(events.count == 7)
    #expect(events[0].task.identifier == "conv-1#run-1")
    #expect(events[2].state == .awaitingUser)
    #expect(events[3].state == .working)
    #expect(events[4].task.identifier == "conv-1#run-1")
    #expect(events[4].state == .completed)
    #expect(events[5].task.identifier == "conv-1#run-2")
    #expect(events[5].state == .working)
    #expect(events[6].task.identifier == "conv-1#run-2")
    #expect(events[6].state == .completed)

    // Verify sub-second precision ordering inside AITaskAggregator.
    var aggregator = AITaskAggregator()
    let endNow = baseDate.addingTimeInterval(0.300)
    for event in events {
        let accepted = aggregator.ingest(event, now: endNow)
        #expect(accepted)
    }
    let visible = aggregator.visibleTasks(now: endNow)
    #expect(visible.count == 2)
    #expect(visible.map(\.task.identifier).sorted() == ["conv-1#run-1", "conv-1#run-2"])
    #expect(visible.allSatisfy { $0.state == .completed })
}

@Test func codexHookCorrelationAndSessionEndSuppression() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let ndjsonURL = dir.appendingPathComponent("ai-events.ndjson")
    let stateURL = dir.appendingPathComponent("hook-run-state.json")
    let baseDate = Date(timeIntervalSince1970: 1_797_832_000)

    // 1. SessionStart persists transcriptFilename and emits NO event.
    let sStart = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"SessionStart","session_id":"codex-s1","transcript_path":"/Users/u/.codex/sessions/rollout-99.jsonl"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "SessionStart", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate }
    )
    #expect(sStart.emittedEvent == nil)
    #expect(sStart.stdoutResponse == "")

    // 2. UserPromptSubmit without transcript_path or turn_id uses persisted filename + #hook-run-1.
    let p1 = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"codex-s1","prompt":"SECRET"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "UserPromptSubmit", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.05) }
    )
    #expect(p1.emittedEvent?.task.identifier == "rollout-99.jsonl#hook-run-1")
    #expect(p1.emittedEvent?.state == .working)

    // 3. PermissionRequest moves same synthetic task to .awaitingUser.
    let perm = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"PermissionRequest","session_id":"codex-s1"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "PermissionRequest", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.10) }
    )
    #expect(perm.emittedEvent?.task.identifier == "rollout-99.jsonl#hook-run-1")
    #expect(perm.emittedEvent?.state == .awaitingUser)

    // 4. Stop marks run terminal.
    let stop1 = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"Stop","session_id":"codex-s1"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "Stop", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.15) }
    )
    #expect(stop1.emittedEvent?.task.identifier == "rollout-99.jsonl#hook-run-1")
    #expect(stop1.emittedEvent?.state == .completed)

    // 5. SessionEnd after already-completed Stop MUST NOT emit .cancelled.
    let endAfterStop = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"SessionEnd","session_id":"codex-s1"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "SessionEnd", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.20) }
    )
    #expect(endAfterStop.emittedEvent == nil)

    // 6. Second turn WITH turn_id uses canonical rollout-99.jsonl:turn-2, and SessionEnd mid-run emits .cancelled.
    let p2 = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"codex-s1","turn_id":"turn-2"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "UserPromptSubmit", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.25) }
    )
    #expect(p2.emittedEvent?.task.identifier == "rollout-99.jsonl:turn-2")

    let endMidRun = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"SessionEnd","session_id":"codex-s1"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "SessionEnd", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.30) }
    )
    #expect(endMidRun.emittedEvent?.task.identifier == "rollout-99.jsonl:turn-2")
    #expect(endMidRun.emittedEvent?.state == .cancelled)

    let ndjsonText = String(decoding: try Data(contentsOf: ndjsonURL), as: UTF8.self)
    #expect(!ndjsonText.contains("SECRET"))
}

@Test func customSourceAndCorruptStateFailOpen() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let ndjsonURL = dir.appendingPathComponent("ai-events.ndjson")
    let stateURL = dir.appendingPathComponent("hook-run-state.json")
    try Data("{corrupt-state".utf8).write(to: stateURL)

    // Malformed stdin fails open with compliant AGY stdout and no crash.
    let badResult = HookEventIngestion.process(
        stdinData: Data("{not-json".utf8),
        options: HookEventCLIOptions(source: .antigravity, eventName: "Stop", outputURL: ndjsonURL, stateURL: stateURL)
    )
    #expect(badResult.stdoutResponse == "{\"decision\":\"\"}\n")
    #expect(badResult.emittedEvent == nil)

    // Valid AGY payload recovers corrupt state file cleanly.
    let recovered = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"PreInvocation","conversationId":"c-rec","invocationNum":0}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, eventName: "PreInvocation", outputURL: ndjsonURL, stateURL: stateURL)
    )
    #expect(recovered.emittedEvent?.task.identifier == "c-rec#run-1")

    // Custom source via CLI flags preserves title.
    let customResult = HookEventIngestion.process(
        stdinData: Data(),
        options: HookEventCLIOptions(
            source: .custom,
            eventName: "working",
            taskID: "custom-job",
            title: "Deploying",
            outputURL: ndjsonURL,
            stateURL: stateURL
        )
    )
    #expect(customResult.stdoutResponse == "")
    #expect(customResult.emittedEvent?.task == AITaskID(source: .custom, identifier: "custom-job"))
    #expect(customResult.emittedEvent?.state == .working)
    #expect(customResult.emittedEvent?.title == "Deploying")
}

@Test func agyContinuationStopClosesTurnSuppressesLatePostToolUseAndAdvancesOnNextInvocation() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let ndjsonURL = dir.appendingPathComponent("ai-events.ndjson")
    let stateURL = dir.appendingPathComponent("hook-run-state.json")
    let baseDate = Date(timeIntervalSince1970: 1_797_835_000)

    // 1. Turn 1 starts.
    let r1 = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"PreInvocation","conversationId":"conv-goal","invocationNum":0}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, eventName: "PreInvocation", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate }
    )
    #expect(r1.emittedEvent?.task.identifier == "conv-goal#run-1")
    #expect(r1.emittedEvent?.state == .working)

    // 2. Stop with continuationActive: true MUST complete and mark turn terminal.
    let r2 = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"Stop","conversationId":"conv-goal","continuationActive":true,"terminationReason":"NO_TOOL_CALL","error":""}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, eventName: "Stop", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.1) }
    )
    #expect(r2.emittedEvent?.task.identifier == "conv-goal#run-1")
    #expect(r2.emittedEvent?.state == .completed)

    // 3. Late PostToolUse arriving after Stop MUST be suppressed (no stray working on closed turn).
    let latePost = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"PostToolUse","conversationId":"conv-goal","stepIdx":99,"error":""}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, eventName: "PostToolUse", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.15) }
    )
    #expect(latePost.emittedEvent == nil)
    #expect(latePost.stdoutResponse == "{}\n")

    // 4. Subsequent PreInvocation with non-zero invocationNum (goal continuation) advances cleanly to #run-2.
    let r3 = HookEventIngestion.process(
        stdinData: Data(#"{"hookEventName":"PreInvocation","conversationId":"conv-goal","invocationNum":3}"#.utf8),
        options: HookEventCLIOptions(source: .antigravity, eventName: "PreInvocation", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.2) }
    )
    #expect(r3.emittedEvent?.task.identifier == "conv-goal#run-2")
    #expect(r3.emittedEvent?.state == .working)
}

@Test func codexSubagentStopKeepsMainTurnActiveUntilStop() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let ndjsonURL = dir.appendingPathComponent("ai-events.ndjson")
    let stateURL = dir.appendingPathComponent("hook-run-state.json")
    let baseDate = Date(timeIntervalSince1970: 1_797_836_000)

    let start = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"s-sub","transcript_path":"/Users/u/.codex/sessions/rollout-sub.jsonl","turn_id":"t-main"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "UserPromptSubmit", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate }
    )
    #expect(start.emittedEvent?.task.identifier == "rollout-sub.jsonl:t-main")
    #expect(start.emittedEvent?.state == .working)

    let subStop = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"SubagentStop","session_id":"s-sub","subagent_id":"sub-7"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "SubagentStop", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.1) }
    )
    #expect(subStop.emittedEvent?.task.identifier == "rollout-sub.jsonl:t-main")
    #expect(subStop.emittedEvent?.state == .working)

    let stop = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"Stop","session_id":"s-sub"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "Stop", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.2) }
    )
    #expect(stop.emittedEvent?.task.identifier == "rollout-sub.jsonl:t-main")
    #expect(stop.emittedEvent?.state == .completed)

    let endAfterStop = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"SessionEnd","session_id":"s-sub"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "SessionEnd", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.3) }
    )
    #expect(endAfterStop.emittedEvent == nil)
}

@Test func codexEphemeralSessionSuppressedEndToEnd() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let ndjsonURL = dir.appendingPathComponent("ai-events.ndjson")
    let stateURL = dir.appendingPathComponent("hook-run-state.json")
    let baseDate = Date(timeIntervalSince1970: 1_797_837_000)

    // 1. Ephemeral session started with transcript_path: null suppresses the entire lifecycle.
    let sStart = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"SessionStart","session_id":"ephemeral-1","transcript_path":null}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "SessionStart", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate }
    )
    #expect(sStart.emittedEvent == nil)

    for (idx, event) in ["UserPromptSubmit", "PreToolUse", "PostToolUse", "Interrupt", "SessionEnd"].enumerated() {
        let res = HookEventIngestion.process(
            stdinData: Data("{\"hook_event_name\":\"\(event)\",\"session_id\":\"ephemeral-1\",\"turn_id\":\"t-e1\"}".utf8),
            options: HookEventCLIOptions(source: .codex, eventName: event, outputURL: ndjsonURL, stateURL: stateURL),
            nowProvider: { baseDate.addingTimeInterval(Double(idx + 1)) }
        )
        #expect(res.emittedEvent == nil)
    }

    // 2. Direct UserPromptSubmit with explicit transcript_path: null (no prior SessionStart) is also suppressed.
    let nullPrompt = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"ephemeral-2","transcript_path":null,"turn_id":"t-e2"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "UserPromptSubmit", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(10) }
    )
    #expect(nullPrompt.emittedEvent == nil)

    // 3. Direct UserPromptSubmit with ephemeral: true is also suppressed.
    let flagPrompt = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"ephemeral-3","ephemeral":true,"turn_id":"t-e3"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "UserPromptSubmit", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(11) }
    )
    #expect(flagPrompt.emittedEvent == nil)

    // 4. Subsequent blank SessionStart without transcript_path also marks session ephemeral.
    let blankStart = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"SessionStart","session_id":"ephemeral-4"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "SessionStart", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(12) }
    )
    #expect(blankStart.emittedEvent == nil)
    let afterBlankStart = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"ephemeral-4","turn_id":"t-e4"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "UserPromptSubmit", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(13) }
    )
    #expect(afterBlankStart.emittedEvent == nil)

    #expect(!FileManager.default.fileExists(atPath: ndjsonURL.path))
}

@Test func codexInterruptAfterStopAndLatePostToolUseSuppressed() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let ndjsonURL = dir.appendingPathComponent("ai-events.ndjson")
    let stateURL = dir.appendingPathComponent("hook-run-state.json")
    let baseDate = Date(timeIntervalSince1970: 1_797_838_000)

    // Persistent rollout session completes turn 1 via Stop.
    _ = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"SessionStart","session_id":"codex-real","transcript_path":"/Users/u/.codex/sessions/rollout-real.jsonl"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "SessionStart", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate }
    )
    let p1 = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"codex-real","turn_id":"turn-1"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "UserPromptSubmit", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.1) }
    )
    #expect(p1.emittedEvent?.state == .working)

    let stop1 = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"Stop","session_id":"codex-real","turn_id":"turn-1"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "Stop", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.2) }
    )
    #expect(stop1.emittedEvent?.state == .completed)

    // Post-Stop Interrupt, late PostToolUse, and late SubagentStop must ALL be suppressed.
    let lateInterrupt = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"Interrupt","session_id":"codex-real"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "Interrupt", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.3) }
    )
    #expect(lateInterrupt.emittedEvent == nil)

    let latePost = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"PostToolUse","session_id":"codex-real"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "PostToolUse", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.4) }
    )
    #expect(latePost.emittedEvent == nil)

    let lateSubStop = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"SubagentStop","session_id":"codex-real"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "SubagentStop", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.5) }
    )
    #expect(lateSubStop.emittedEvent == nil)

    // Active turn 2 receiving a mismatched turn Interrupt is ignored, while matching Interrupt cancels cleanly.
    let p2 = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"codex-real","turn_id":"turn-2"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "UserPromptSubmit", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.6) }
    )
    #expect(p2.emittedEvent?.task.identifier == "rollout-real.jsonl:turn-2")

    let staleInterrupt = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"Interrupt","session_id":"codex-real","turn_id":"turn-1"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "Interrupt", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.7) }
    )
    #expect(staleInterrupt.emittedEvent == nil)

    // Re-open turn-2 (since stale Interrupt closed terminal state per plan, start turn-3 to verify active Interrupt).
    let p3 = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"codex-real","turn_id":"turn-3"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "UserPromptSubmit", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.8) }
    )
    #expect(p3.emittedEvent?.task.identifier == "rollout-real.jsonl:turn-3")

    let activeInterrupt = HookEventIngestion.process(
        stdinData: Data(#"{"hook_event_name":"Interrupt","session_id":"codex-real","turn_id":"turn-3"}"#.utf8),
        options: HookEventCLIOptions(source: .codex, eventName: "Interrupt", outputURL: ndjsonURL, stateURL: stateURL),
        nowProvider: { baseDate.addingTimeInterval(0.9) }
    )
    #expect(activeInterrupt.emittedEvent?.task.identifier == "rollout-real.jsonl:turn-3")
    #expect(activeInterrupt.emittedEvent?.state == .cancelled)
}
