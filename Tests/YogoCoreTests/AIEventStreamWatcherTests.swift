import Foundation
import Testing
import YogoCore

@Suite("AIEventStreamWatcher Tests")
struct AIEventStreamWatcherTests {
    private func makeTempFileURL() -> (dir: URL, file: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("YogoStreamWatcherTests-\(UUID().uuidString)", isDirectory: true)
        return (dir, dir.appendingPathComponent("ai-events.ndjson"))
    }

    private func encodeCanonicalLine(_ event: AIEvent) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date))
        }
        let data = try encoder.encode(event)
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    @Test func missingFileAndIncrementalTailingWithPartialLineBuffering() async throws {
        let (dir, file) = makeTempFileURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let watcher = AIEventStreamWatcher(fileURL: file)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // Missing file returns empty.
        #expect(await watcher.poll(now: now).isEmpty)

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let e1 = AIEvent(
            id: "ev-1",
            task: AITaskID(source: .antigravity, identifier: "conv-1#run-1"),
            state: .working,
            occurredAt: now.addingTimeInterval(0.010)
        )
        let e2 = AIEvent(
            id: "ev-2",
            task: AITaskID(source: .codex, identifier: "rollout.jsonl:turn-1"),
            state: .awaitingUser,
            occurredAt: now.addingTimeInterval(0.050)
        )
        let e3 = AIEvent(
            id: "ev-3",
            task: AITaskID(source: .custom, identifier: "build-job"),
            state: .completed,
            occurredAt: now.addingTimeInterval(0.090),
            title: "Build Done"
        )

        let line1 = try encodeCanonicalLine(e1)
        let line2 = try encodeCanonicalLine(e2)
        let line3 = try encodeCanonicalLine(e3)

        // Write line1 + partial half of line2 (no trailing newline yet).
        let splitIdx = line2.index(line2.startIndex, offsetBy: line2.count / 2)
        let firstChunk = line1 + String(line2[..<splitIdx])
        try Data(firstChunk.utf8).write(to: file)

        let poll1 = await watcher.poll(now: now)
        #expect(poll1.count == 1)
        #expect(poll1[0].id == "ev-1")

        // Polling again with no new bytes yields empty.
        #expect(await watcher.poll(now: now).isEmpty)

        // Append remainder of line2 + line3.
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((String(line2[splitIdx...]) + line3).utf8))
        try handle.close()

        let poll2 = await watcher.poll(now: now)
        #expect(poll2.count == 2)
        #expect(poll2.map(\.id) == ["ev-2", "ev-3"])
        #expect(poll2[1].task.source == .custom)
        #expect(poll2[1].title == "Build Done")

        // Verify fractional-second timestamps were preserved (40ms gap not truncated to 0).
        #expect(abs(poll2[0].occurredAt.timeIntervalSince(poll1[0].occurredAt) - 0.040) < 0.002)
    }

    @Test func truncationResetsCursorAndPlainISO8601PlusAdaptersDecode() async throws {
        let (dir, file) = makeTempFileURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let watcher = AIEventStreamWatcher(fileURL: file)
        let now = Date(timeIntervalSince1970: 1_800_000_100)

        let longPrefix = String(repeating: " ", count: 200)
        let lineA = #"{"id":"a1","occurredAt":"2026-12-21T08:00:00Z","state":"working","task":{"identifier":"t1","source":"antigravity"}}"# + longPrefix + "\n"
        try Data(lineA.utf8).write(to: file)

        let poll1 = await watcher.poll(now: now)
        #expect(poll1.count == 1)
        #expect(poll1[0].id == "a1")

        // Rotate/truncate file to smaller size: cursor must reset and read from offset 0.
        let codexHookLine = #"{"hook_event_name":"PermissionRequest","session_id":"sess-9","timestamp":"2026-12-21T08:00:05.250Z"}"# + "\n"
        try Data(codexHookLine.utf8).write(to: file)

        let poll2 = await watcher.poll(now: now)
        #expect(poll2.count == 1)
        #expect(poll2[0].task == AITaskID(source: .codex, identifier: "sess-9"))
        #expect(poll2[0].state == .awaitingUser)
    }

    @Test func oversizedLineIsDiscardedWithoutBlockingSubsequentLines() async throws {
        let (dir, file) = makeTempFileURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let watcher = AIEventStreamWatcher(fileURL: file)
        let now = Date(timeIntervalSince1970: 1_800_000_200)

        let oversized = String(repeating: "x", count: 300 * 1024) + "\n"
        let valid = try encodeCanonicalLine(
            AIEvent(
                id: "after-huge",
                task: AITaskID(source: .codex, identifier: "c-valid"),
                state: .completed,
                occurredAt: now
            )
        )
        try Data((oversized + valid).utf8).write(to: file)

        let events = await watcher.poll(now: now)
        #expect(events.count == 1)
        #expect(events[0].id == "after-huge")
    }
}
