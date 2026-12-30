import Foundation
import Testing
import YogoCore

@Test func independentTasksPrioritizeAttentionAndExpire() {
    let now = Date(timeIntervalSince1970: 1_000)
    let codex = AITaskID(source: .codex, identifier: "turn-a")
    let agy = AITaskID(source: .antigravity, identifier: "task-b")
    var reducer = AITaskAggregator(policy: AIEventDisplayPolicy(terminalVisibility: 5, activeTimeout: 60))
    let working = AIEvent(id: "work", task: codex, state: .working, occurredAt: now)
    let waiting = AIEvent(id: "await", task: agy, state: .awaitingUser, occurredAt: now)
    let accepted1 = reducer.ingest(working, now: now)
    #expect(accepted1)
    let accepted2 = reducer.ingest(waiting, now: now)
    #expect(accepted2)
    #expect(reducer.prominentTask(now: now) == waiting)
    let done = AIEvent(id: "finish", task: agy, state: .completed, occurredAt: now.addingTimeInterval(1))
    let accepted3 = reducer.ingest(done, now: now.addingTimeInterval(1))
    #expect(accepted3)
    #expect(reducer.prominentTask(now: now.addingTimeInterval(2)) == done)
    #expect(reducer.prominentTask(now: now.addingTimeInterval(7)) == working)
    #expect(reducer.prominentTask(now: now.addingTimeInterval(61)) == nil)
}

@Test func deduplicatedOutOfOrderEventsCannotReopenFinishedTask() {
    let now = Date(timeIntervalSince1970: 2_000)
    let task = AITaskID(source: .codex, identifier: "turn")
    var reducer = AITaskAggregator()
    let start = AIEvent(id: "a", task: task, state: .working, occurredAt: now)
    let done = AIEvent(id: "b", task: task, state: .completed, occurredAt: now.addingTimeInterval(2))
    let accepted4 = reducer.ingest(start, now: now)
    #expect(accepted4)
    let accepted5 = reducer.ingest(start, now: now.addingTimeInterval(1))
    #expect(!accepted5)
    let accepted6 = reducer.ingest(done, now: done.occurredAt)
    #expect(accepted6)
    let late = AIEvent(id: "c", task: task, state: .working, occurredAt: now.addingTimeInterval(1))
    let accepted7 = reducer.ingest(late, now: done.occurredAt)
    #expect(!accepted7)
    let replay = AIEvent(id: "d", task: task, state: .working, occurredAt: now.addingTimeInterval(3))
    let accepted8 = reducer.ingest(replay, now: replay.occurredAt)
    #expect(!accepted8)
    #expect(reducer.prominentTask(now: replay.occurredAt) == done)
}

@Test func sourceScopedEventIDsDoNotCollide() throws {
    let now = Date(timeIntervalSince1970: 3_000)
    var reducer = AITaskAggregator()
    let one = AIEvent(id: "same", task: AITaskID(source: .codex, identifier: "1"), state: .working, occurredAt: now)
    let two = AIEvent(id: "same", task: AITaskID(source: .antigravity, identifier: "1"), state: .working, occurredAt: now)
    let accepted9 = reducer.ingest(one, now: now)
    #expect(accepted9)
    let accepted10 = reducer.ingest(two, now: now)
    #expect(accepted10)
    #expect(reducer.visibleTasks(now: now).count == 2)
    #expect(try JSONDecoder().decode(AIEvent.self, from: JSONEncoder().encode(one)) == one)
}

@Test func statusLightingProducesBothValidatedChannels() throws {
    for state in AITaskState.allCases {
        let event = AIEvent(id: "test", task: AITaskID(source: .codex, identifier: "task"),
                            state: state, occurredAt: Date())
        let candidate = try AILightingPresetLibrary.playback(for: event)
        if state == .cancelled {
            #expect(candidate == nil)
        } else {
            let playback = try #require(candidate)
            #expect(!playback.frames.isEmpty)
            #expect(playback.frames.allSatisfy { $0.pixelPayload?.count == 72 && $0.keyPayload?.count == 170 })
            #expect((playback.duration ?? 0) > 0 && (playback.duration ?? 0) <= 6)
        }
    }
}

@Test func failedTaskRetainsExtendedVisibilityAndResistsCompletedOverwrite() {
    let now = Date(timeIntervalSince1970: 5_000)
    let task = AITaskID(source: .codex, identifier: "quota-turn")
    var reducer = AITaskAggregator(policy: AIEventDisplayPolicy(terminalVisibility: 12, failedVisibility: 300, activeTimeout: 600))

    let failed = AIEvent(id: "err-1", task: task, state: .failed, occurredAt: now)
    let lateStop = AIEvent(id: "stop-2", task: task, state: .completed, occurredAt: now.addingTimeInterval(0.5))

    #expect(reducer.ingest(failed, now: now) == true)
    // A subsequent Stop hook emitting .completed must NOT overwrite .failed on the same task.
    #expect(reducer.ingest(lateStop, now: now.addingTimeInterval(0.5)) == false)
    #expect(reducer.prominentTask(now: now.addingTimeInterval(1))?.state == .failed)

    // Still visible well beyond normal 12s terminalVisibility (e.g., at +120s), then expires after failedVisibility (300s).
    #expect(reducer.visibleTasks(now: now.addingTimeInterval(120)).first?.state == .failed)
    #expect(reducer.visibleTasks(now: now.addingTimeInterval(301)).isEmpty)
}

@Test func workingTaskExpiresAtWorkingTimeoutWhileAwaitingUserPersists() {
    let now = Date(timeIntervalSince1970: 8_000)
    let workTask = AITaskID(source: .codex, identifier: "abandoned-work")
    let waitTask = AITaskID(source: .codex, identifier: "waiting-approval")

    var defaultReducer = AITaskAggregator()
    #expect(defaultReducer.policy.workingTimeout == 10 * 60)
    #expect(defaultReducer.policy.activeTimeout == 60 * 60)
    let workAccepted = defaultReducer.ingest(AIEvent(id: "w1", task: workTask, state: .working, occurredAt: now), now: now)
    let waitAccepted = defaultReducer.ingest(AIEvent(id: "a1", task: waitTask, state: .awaitingUser, occurredAt: now), now: now)
    #expect(workAccepted)
    #expect(waitAccepted)

    // At +9m both remain visible; at +10m+1s abandoned working drops out while awaitingUser stays visible.
    #expect(defaultReducer.visibleTasks(now: now.addingTimeInterval(9 * 60)).count == 2)
    let afterWorkingExpiry = defaultReducer.visibleTasks(now: now.addingTimeInterval(10 * 60 + 1))
    #expect(afterWorkingExpiry.map(\.task) == [waitTask])
    // awaitingUser remains visible through 60m activeTimeout and expires right after.
    #expect(defaultReducer.visibleTasks(now: now.addingTimeInterval(59 * 60)).map(\.task) == [waitTask])
    #expect(defaultReducer.visibleTasks(now: now.addingTimeInterval(60 * 60 + 1)).isEmpty)

    // Smaller explicit activeTimeout clamps workingTimeout automatically.
    let clampedPolicy = AIEventDisplayPolicy(activeTimeout: 60)
    #expect(clampedPolicy.workingTimeout == 60)
}
