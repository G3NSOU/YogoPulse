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
