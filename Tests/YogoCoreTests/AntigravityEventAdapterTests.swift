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
