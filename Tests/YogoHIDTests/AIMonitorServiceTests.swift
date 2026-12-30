import Foundation
import os
import Testing
import YogoCore
import YogoHID

@Suite("AIMonitorService Offline Integration Tests")
struct AIMonitorServiceTests {
    private final class SnapshotBox: @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock<[AIMonitorSnapshot]>(initialState: [])

        func append(_ snapshot: AIMonitorSnapshot) {
            lock.withLock { $0.append(snapshot) }
        }

        var items: [AIMonitorSnapshot] {
            lock.withLock { $0 }
        }
    }

    private struct Harness {
        let tempDir: URL
        let codexDir: URL
        let ndjsonURL: URL
        let clock: MockTimeClock
        let engineSleepClock: MockSleepClock
        let monitorSleepClock: MockSleepClock
        let registry: MockHIDSessionRegistry
        let engine: LightingEngine
        let service: AIMonitorService
        let snapshots = SnapshotBox()

        init(
            initialPreferences: AIMonitorPreferences = AIMonitorPreferences()
        ) throws {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("AIMonitorServiceTests-\(UUID().uuidString)", isDirectory: true)
            let codexDir = tempDir.appendingPathComponent("codex-sessions", isDirectory: true)
            let ndjsonURL = tempDir.appendingPathComponent("ai-events.ndjson")
            try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)

            self.tempDir = tempDir
            self.codexDir = codexDir
            self.ndjsonURL = ndjsonURL
            self.clock = MockTimeClock(now: Date(), uptime: 100.0)
            self.engineSleepClock = MockSleepClock()
            self.monitorSleepClock = MockSleepClock()
            self.registry = MockHIDSessionRegistry()

            let clock = self.clock
            let engineSleep = self.engineSleepClock
            let monitorSleep = self.monitorSleepClock
            let monitor = MockDeviceTransportMonitor(initialTransports: [.wired])
            let diagnostics = YogoDiagnosticsLog(maxEntries: 100)

            self.engine = LightingEngine(
                initialTransport: .wired,
                initialPolicy: initialPreferences.disturbancePolicy,
                transportMonitor: monitor,
                recoveryStore: InMemoryRecoveryStore(),
                deviceLock: MockDeviceLock(),
                lifecycleObserver: MockSystemLifecycleObserver(),
                diagnosticsLog: diagnostics,
                sessionFactory: registry.makeFactory(),
                nowProvider: { clock.now },
                uptimeProvider: { clock.uptime },
                sleepClock: { try await engineSleep.sleep(for: $0) },
                streamRefreshInterval: nil
            )

            let box = self.snapshots
            self.service = AIMonitorService(
                lightingEngine: engine,
                codexWatcher: CodexSessionWatcher(root: codexDir),
                streamWatcher: AIEventStreamWatcher(fileURL: ndjsonURL),
                initialPreferences: initialPreferences,
                activePollInterval: 0.5,
                idlePollInterval: 1.0,
                nowProvider: { clock.now },
                sleepClock: { try await monitorSleep.sleep(for: $0) },
                diagnosticsLog: diagnostics,
                onSnapshotChanged: { box.append($0) }
            )
        }

        func startEngine() async throws {
            let stream = await engine.statusStream()
            var iterator = stream.makeAsyncIterator()
            _ = await iterator.next()
            await engine.start()
            _ = await iterator.next()
            _ = await iterator.next()
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func appendLine(_ line: String, to url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            try Data((line + "\n").utf8).write(to: url)
            return
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((line + "\n").utf8))
    }

    private func formatISO(_ date: Date) -> String {
        Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date)
    }

    private func encodeCanonical(_ event: AIEvent) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date))
        }
        return String(decoding: try encoder.encode(event), as: UTF8.self)
    }

    @Test func pollingIntervalsUnchangedDiffingAndPlanALayerPriorities() async throws {
        let h = try Harness()
        defer { h.cleanup() }
        try await h.startEngine()
        await h.service.start()

        // Idle -> 1.0s poll interval scheduled, no active layers.
        let idleDelay = try await h.monitorSleepClock.waitUntilScheduled()
        #expect(abs(idleDelay - 1.0) < 0.001)
        var engineStatus = await h.engine.status()
        #expect(engineStatus.phase == .idle)
        #expect(engineStatus.activePixelLayerID == nil)
        #expect(engineStatus.activeKeyLayerID == nil)

        // Add a manualPreview layer (priority 40) to test urgentAlert (60) preemption.
        let previewFrame = try MockLightingFixtures.solidColor(RGBColor(red: 10, green: 20, blue: 30), pixels: true, keys: false)
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "verify.staticDiagnostic",
            priority: .manualPreview,
            content: .staticFrame(previewFrame),
            startedAt: h.clock.now
        ))

        // Append an AGY .working event to NDJSON and trigger poll via sleepClock.
        let agyWorking = AIEvent(
            id: "ag-1",
            task: AITaskID(source: .antigravity, identifier: "conv-1#run-1"),
            state: .working,
            occurredAt: h.clock.now
        )
        try appendLine(try encodeCanonical(agyWorking), to: h.ndjsonURL)
        try h.monitorSleepClock.fireNext()

        // Active poll switches interval to 0.5s.
        let activeDelay = try await h.monitorSleepClock.waitUntilScheduled()
        #expect(abs(activeDelay - 0.5) < 0.001)
        #expect(await h.service.hasInteractableTasks())

        // With .working (30) vs manualPreview (40), manualPreview owns pixels and backlight stays off.
        engineStatus = await h.engine.status()
        #expect(engineStatus.activePixelLayerID == "verify.staticDiagnostic")
        #expect(engineStatus.activeKeyLayerID == nil)
        #expect(h.registry.wired.count(command: 0x2E) == 0)

        // Advance clock and run unchanged poll: signature stays equal -> zero re-upserts (no 0x3C reset).
        let pixelWritesBeforeUnchangedPolls = h.registry.wired.count(command: 0x3C)
        let signatureBefore = await h.service.currentVisualSignature()
        h.clock.advance(by: 0.5)
        try h.monitorSleepClock.fireNext()
        _ = try await h.monitorSleepClock.waitUntilScheduled()
        h.clock.advance(by: 0.5)
        try h.monitorSleepClock.fireNext()
        _ = try await h.monitorSleepClock.waitUntilScheduled()
        #expect(await h.service.currentVisualSignature() == signatureBefore)
        #expect(h.registry.wired.count(command: 0x3C) == pixelWritesBeforeUnchangedPolls)

        // Remove manualPreview so ai.dashboard takes pixels cleanly, then introduce a second task in .awaitingUser.
        await h.engine.removeLayer(id: "verify.staticDiagnostic")
        engineStatus = await h.engine.status()
        #expect(engineStatus.activePixelLayerID == AIMonitorService.dashboardLayerID)
        #expect(engineStatus.activeKeyLayerID == nil)

        // Re-add manualPreview and simultaneously emit an unacknowledged .awaitingUser task on Codex.
        await h.engine.upsertLayer(EngineLayerSpec(
            id: "verify.staticDiagnostic",
            priority: .manualPreview,
            content: .staticFrame(previewFrame),
            startedAt: h.clock.now
        ))
        let codexWait = AIEvent(
            id: "cx-wait-1",
            task: AITaskID(source: .codex, identifier: "rollout-a.jsonl:turn-1"),
            state: .awaitingUser,
            occurredAt: h.clock.now
        )
        try appendLine(try encodeCanonical(codexWait), to: h.ndjsonURL)
        let snapAfterWait = await h.service.pollNow()
        #expect(snapAfterWait.visibleTasks.count == 2)
        #expect(snapAfterWait.hasUnacknowledgedAlert)

        // ai.dashboard (promoted to .urgentAlert 60) beats manualPreview (40), and ai.urgentAlert claims keys.
        engineStatus = await h.engine.status()
        #expect(engineStatus.activePixelLayerID == AIMonitorService.dashboardLayerID)
        #expect(engineStatus.activeKeyLayerID == AIMonitorService.urgentAlertLayerID)
        #expect(h.registry.wired.count(command: 0x2E) > 0)

        // Focus the .working task (row 1), then invoke double-press silent dismiss:
        // must acknowledge the background .awaitingUser task, NOT the focused .working task!
        _ = await h.service.focusTask(agyWorking.task)
        #expect(await h.service.focusedTask()?.task == agyWorking.task)
        let dismissed = await h.service.acknowledgeAlertForDoublePress()
        #expect(dismissed?.task == codexWait.task)

        // Immediately removes ai.urgentAlert and drops ai.dashboard below manualPreview, restoring backlight!
        let snapAfterDismiss = await h.service.snapshot()
        #expect(!snapAfterDismiss.hasUnacknowledgedAlert)
        engineStatus = await h.engine.status()
        #expect(engineStatus.activeKeyLayerID == nil)
        #expect(engineStatus.activePixelLayerID == "verify.staticDiagnostic")
        #expect(h.registry.wired.count(command: 0x15) > 0)

        // Disabling AI monitoring cleans up all ai.* layers.
        await h.engine.removeLayer(id: "verify.staticDiagnostic")
        _ = await h.service.updatePreferences(enableAIMonitoring: false)
        #expect(!(await h.service.hasInteractableTasks()))
        engineStatus = await h.engine.status()
        #expect(engineStatus.phase == .idle)
        #expect(engineStatus.activePixelLayerID == nil)
        #expect(engineStatus.activeKeyLayerID == nil)

        await h.service.stop()
        await h.engine.stop()
    }

    @Test func prominentSingleTaskModeDowngradesBacklightUponAcknowledge() async throws {
        let h = try Harness(
            initialPreferences: AIMonitorPreferences(
                enableAIMonitoring: true,
                enableMultiTaskDashboard: false,
                disturbancePolicy: .dotMatrixWithUrgentBacklight
            )
        )
        defer { h.cleanup() }
        try await h.startEngine()
        await h.service.start()

        let alert = AIEvent(
            id: "fail-1",
            task: AITaskID(source: .antigravity, identifier: "conv-x#run-1"),
            state: .failed,
            occurredAt: h.clock.now
        )
        _ = await h.service.injectSyntheticEvent(alert)

        var status = await h.engine.status()
        #expect(status.activePixelLayerID == AIMonitorService.prominentLayerID)
        #expect(status.activeKeyLayerID == AIMonitorService.prominentLayerID)

        // Acknowledge alert -> ai.prominent downgrades to .widget (20), Plan A releases backlight!
        let acked = await h.service.acknowledge(taskID: alert.task)
        #expect(acked?.task == alert.task)

        status = await h.engine.status()
        #expect(status.activePixelLayerID == AIMonitorService.prominentLayerID)
        #expect(status.activeKeyLayerID == nil)
        #expect(h.registry.wired.count(command: 0x15) > 0)

        await h.service.stop()
        await h.engine.stop()
    }

    @Test func cycleFocusWrapsInBothDirectionsAndNotifiesSnapshotObservers() async throws {
        let h = try Harness()
        defer { h.cleanup() }
        try await h.startEngine()
        await h.service.start()

        let t1 = AIEvent(id: "1", task: AITaskID(source: .antigravity, identifier: "a1"), state: .awaitingUser, occurredAt: h.clock.now)
        let t2 = AIEvent(id: "2", task: AITaskID(source: .codex, identifier: "c1"), state: .working, occurredAt: h.clock.now)
        let t3 = AIEvent(id: "3", task: AITaskID(source: .custom, identifier: "u1"), state: .completed, occurredAt: h.clock.now)

        _ = await h.service.injectSyntheticEvent(t1)
        _ = await h.service.injectSyntheticEvent(t2)
        let initial = await h.service.injectSyntheticEvent(t3)

        // Visible order by priority: t1 (.awaitingUser=4), t3 (.completed=2), t2 (.working=1)
        #expect(initial.visibleTasks.map(\.task) == [t1.task, t3.task, t2.task])
        #expect(initial.focusedTaskID == t1.task)

        let cw1 = await h.service.cycleFocus(clockwise: true)
        #expect(cw1.focusedTaskID == t3.task)
        let cw2 = await h.service.cycleFocus(clockwise: true)
        #expect(cw2.focusedTaskID == t2.task)
        let cw3 = await h.service.cycleFocus(clockwise: true)
        #expect(cw3.focusedTaskID == t1.task)

        let ccw1 = await h.service.cycleFocus(clockwise: false)
        #expect(ccw1.focusedTaskID == t2.task)
        #expect(h.snapshots.items.last?.focusedTaskID == t2.task)

        await h.service.stop()
        await h.engine.stop()
    }

    @Test func codexDualSourceCorrelationPreventsDuplicateRowsInBothArrivalOrders() async throws {
        let h = try Harness()
        defer { h.cleanup() }
        try await h.startEngine()
        await h.service.start()

        let sessionFile = h.codexDir.appendingPathComponent("rollout-2026-12-21.jsonl")

        // Order A: JSONL task_started arrives first, then hook PermissionRequest (#hook-run-1) arrives.
        let t0 = h.clock.now
        let jsonlStart = #"{"type":"event_msg","timestamp":"\#(formatISO(t0))","payload":{"type":"task_started","turn_id":"turn-alpha"}}"#
        try appendLine(jsonlStart, to: sessionFile)
        var snap = await h.service.pollNow()
        #expect(snap.visibleTasks.count == 1)
        #expect(snap.visibleTasks[0].task == AITaskID(source: .codex, identifier: "rollout-2026-12-21.jsonl:turn-alpha"))
        #expect(snap.visibleTasks[0].state == .working)

        let hookPerm = AIEvent(
            id: "codex-hook-perm-1",
            task: AITaskID(source: .codex, identifier: "rollout-2026-12-21.jsonl#hook-run-1"),
            state: .awaitingUser,
            occurredAt: t0.addingTimeInterval(0.1)
        )
        h.clock.advance(by: 0.1)
        try appendLine(try encodeCanonical(hookPerm), to: h.ndjsonURL)
        snap = await h.service.pollNow()
        #expect(snap.visibleTasks.count == 1)
        #expect(snap.visibleTasks[0].task == AITaskID(source: .codex, identifier: "rollout-2026-12-21.jsonl:turn-alpha"))
        #expect(snap.visibleTasks[0].state == .awaitingUser)

        // JSONL task_complete completes turn-alpha; late hook Stop (#hook-run-1) must not spawn duplicate row.
        h.clock.advance(by: 0.1)
        let jsonlComplete = #"{"type":"event_msg","timestamp":"\#(formatISO(t0.addingTimeInterval(0.2)))","payload":{"type":"task_complete","turn_id":"turn-alpha","error":null}}"#
        try appendLine(jsonlComplete, to: sessionFile)
        snap = await h.service.pollNow()
        #expect(snap.visibleTasks.count == 1)
        #expect(snap.visibleTasks[0].state == .completed)

        h.clock.advance(by: 0.05)
        let lateHookStop = AIEvent(
            id: "codex-hook-stop-1",
            task: AITaskID(source: .codex, identifier: "rollout-2026-12-21.jsonl#hook-run-1"),
            state: .completed,
            occurredAt: t0.addingTimeInterval(0.25)
        )
        try appendLine(try encodeCanonical(lateHookStop), to: h.ndjsonURL)
        snap = await h.service.pollNow()
        #expect(snap.visibleTasks.count == 1)

        // Order B: New turn starts via hook (#hook-run-2) first, gets PermissionRequest + focus + acknowledge,
        // then JSONL task_started (turn-beta) arrives -> migrates smoothly with zero duplicates.
        h.clock.advance(by: 0.45)
        let hookPrompt2 = AIEvent(
            id: "codex-hook-prompt-2",
            task: AITaskID(source: .codex, identifier: "rollout-2026-12-21.jsonl#hook-run-2"),
            state: .working,
            occurredAt: t0.addingTimeInterval(0.5)
        )
        let hookPerm2 = AIEvent(
            id: "codex-hook-perm-2",
            task: AITaskID(source: .codex, identifier: "rollout-2026-12-21.jsonl#hook-run-2"),
            state: .awaitingUser,
            occurredAt: t0.addingTimeInterval(0.7)
        )
        try appendLine(try encodeCanonical(hookPrompt2), to: h.ndjsonURL)
        try appendLine(try encodeCanonical(hookPerm2), to: h.ndjsonURL)
        snap = await h.service.pollNow()
        #expect(snap.visibleTasks.count == 1)

        let syntheticTask2 = AITaskID(source: .codex, identifier: "rollout-2026-12-21.jsonl#hook-run-2")
        _ = await h.service.focusTask(syntheticTask2)
        _ = await h.service.acknowledge(taskID: syntheticTask2)

        // JSONL catches up with task_started (turn-beta) at t0 + 0.6s (earlier than PermissionRequest at +0.7s).
        let jsonlStart2 = #"{"type":"event_msg","timestamp":"\#(formatISO(t0.addingTimeInterval(0.6)))","payload":{"type":"task_started","turn_id":"turn-beta"}}"#
        try appendLine(jsonlStart2, to: sessionFile)
        snap = await h.service.pollNow()

        let canonicalTask2 = AITaskID(source: .codex, identifier: "rollout-2026-12-21.jsonl:turn-beta")
        #expect(snap.visibleTasks.count == 1) // turn-beta supersedes turn-alpha and migrates #hook-run-2!
        #expect(!snap.visibleTasks.contains(where: { $0.task == syntheticTask2 }))
        let migratedRow = try #require(snap.visibleTasks.first(where: { $0.task == canonicalTask2 }))
        #expect(migratedRow.state == .awaitingUser)
        #expect(snap.focusedTaskID == canonicalTask2)
        #expect(!snap.hasUnacknowledgedAlert)

        await h.service.stop()
        await h.engine.stop()
    }

    @Test func clearSyntheticTasksRemovesOnlySimulatedTasksAndRestoresIdle() async throws {
        let h = try Harness()
        defer { h.cleanup() }
        try await h.startEngine()
        await h.service.start()

        let t0 = h.clock.now
        let simCodex = AIEvent(
            id: "sim-codex-awaitingUser-1",
            task: AITaskID(source: .codex, identifier: "sim-codex-awaitingUser"),
            state: .awaitingUser,
            occurredAt: t0
        )
        let realAGY = AIEvent(
            id: "real-agy-1",
            task: AITaskID(source: .antigravity, identifier: "conv-real#run-1"),
            state: .working,
            occurredAt: t0
        )

        _ = await h.service.injectSyntheticEvent(simCodex)
        var snap = await h.service.injectSyntheticEvent(realAGY)
        #expect(snap.visibleTasks.count == 2)
        #expect(snap.hasUnacknowledgedAlert)

        // Clearing simulated tasks must remove only sim-* and preserve real tasks.
        snap = await h.service.clearSyntheticTasks()
        #expect(snap.visibleTasks.count == 1)
        #expect(snap.visibleTasks[0].task == realAGY.task)
        #expect(!snap.hasUnacknowledgedAlert)

        // When only simulated tasks remain, clearing restores empty state and removes active lighting layers.
        snap = await h.service.clearSyntheticTasks(prefix: "conv-real")
        #expect(snap.visibleTasks.isEmpty)
        let engineStatus = await h.engine.status()
        #expect(engineStatus.activePixelLayerID == nil)
        #expect(engineStatus.activeKeyLayerID == nil)

        await h.service.stop()
        await h.engine.stop()
    }

    @Test func freshCompletionTriggersOneShotRippleOnceAndRespectsUrgentAlert() async throws {
        let h = try Harness()
        defer { h.cleanup() }
        try await h.startEngine()
        await h.service.start()

        // 1. Stale completed event predating service.start() must NOT trigger ripple.
        let staleDone = AIEvent(
            id: "stale-done-1",
            task: AITaskID(source: .codex, identifier: "rollout-old:turn-1"),
            state: .completed,
            occurredAt: h.clock.now.addingTimeInterval(-3.0)
        )
        _ = await h.service.injectSyntheticEvent(staleDone)
        var engineStatus = await h.engine.status()
        #expect(engineStatus.activeKeyLayerID == nil)
        #expect(h.registry.wired.count(command: 0x2E) == 0)

        // 2. Fresh completed event triggers one-shot ripple on backlight.
        let freshDone = AIEvent(
            id: "fresh-done-1",
            task: AITaskID(source: .antigravity, identifier: "conv-live#run-1"),
            state: .completed,
            occurredAt: h.clock.now
        )
        _ = await h.service.injectSyntheticEvent(freshDone)
        engineStatus = await h.engine.status()
        #expect(engineStatus.activeKeyLayerID == AIMonitorService.completionRippleLayerID)
        #expect(h.registry.wired.count(command: 0x2E) > 0)

        // 3. Advance past ripple expiry (+1.5s): fire engine tick so LightingEngine prunes expired ripple,
        //    then poll service to verify it does NOT re-trigger for the same event ID while the green row stays visible.
        _ = try await h.engineSleepClock.waitUntilScheduled()
        h.clock.advance(by: 1.5)
        try h.engineSleepClock.fireNext()
        _ = try await h.engineSleepClock.waitUntilScheduled()
        let snapAfter = await h.service.pollNow()
        #expect(snapAfter.visibleTasks.contains(where: { $0.id == freshDone.id }))
        engineStatus = await h.engine.status()
        #expect(engineStatus.activeKeyLayerID == nil)
        #expect(engineStatus.activePixelLayerID == AIMonitorService.dashboardLayerID)

        // 4. Urgent alert suppresses ripple for a fresh completed event arriving concurrently.
        let waitingEvent = AIEvent(
            id: "wait-1",
            task: AITaskID(source: .codex, identifier: "rollout-live:turn-2"),
            state: .awaitingUser,
            occurredAt: h.clock.now
        )
        _ = await h.service.injectSyntheticEvent(waitingEvent)
        let doneDuringAlert = AIEvent(
            id: "fresh-done-during-alert",
            task: AITaskID(source: .antigravity, identifier: "conv-live#run-2"),
            state: .completed,
            occurredAt: h.clock.now
        )
        _ = await h.service.injectSyntheticEvent(doneDuringAlert)
        engineStatus = await h.engine.status()
        #expect(engineStatus.activeKeyLayerID == AIMonitorService.urgentAlertLayerID)

        await h.service.stop()
        await h.engine.stop()
    }

    @Test func delayedBypassSandboxEscalatesAfter1500msAndCancelsOnQuickPostToolUse() async throws {
        let h = try Harness()
        defer { h.cleanup() }
        try await h.startEngine()
        await h.service.start()

        let task = AITaskID(source: .antigravity, identifier: "conv-bypass#run-1")

        // Case 1: Quick "Always Allow" command finishes at +0.8s -> must NEVER escalate to awaitingUser.
        let quickPre = AIEvent(
            id: "ag:conv-bypass#run-1:PreToolUse:s10:1",
            task: task,
            state: .working,
            occurredAt: h.clock.now,
            awaitingApprovalAfter: 1.5
        )
        var snap = await h.service.injectSyntheticEvent(quickPre)
        #expect(snap.visibleTasks.first?.state == .working)
        #expect(!snap.hasUnacknowledgedAlert)

        h.clock.advance(by: 0.8)
        let quickPost = AIEvent(
            id: "ag:conv-bypass#run-1:PostToolUse:s10:2",
            task: task,
            state: .working,
            occurredAt: h.clock.now
        )
        snap = await h.service.injectSyntheticEvent(quickPost)
        h.clock.advance(by: 2.0)
        snap = await h.service.pollNow()
        #expect(snap.visibleTasks.first?.state == .working)
        #expect(!snap.hasUnacknowledgedAlert)

        // Case 2: Blocked permission prompt has no PostToolUse for >1.5s -> escalates to awaitingUser + urgentAlert layer!
        let blockedPre = AIEvent(
            id: "ag:conv-bypass#run-1:PreToolUse:s11:3",
            task: task,
            state: .working,
            occurredAt: h.clock.now,
            awaitingApprovalAfter: 1.5
        )
        snap = await h.service.injectSyntheticEvent(blockedPre)
        #expect(snap.visibleTasks.first?.state == .working)

        h.clock.advance(by: 1.0)
        snap = await h.service.pollNow()
        #expect(snap.visibleTasks.first?.state == .working)

        h.clock.advance(by: 0.6) // Total 1.6s > 1.5s
        snap = await h.service.pollNow()
        #expect(snap.visibleTasks.first?.state == .awaitingUser)
        #expect(snap.hasUnacknowledgedAlert)
        var engineStatus = await h.engine.status()
        #expect(engineStatus.activeKeyLayerID == AIMonitorService.urgentAlertLayerID)

        // Once user approves and PostToolUse arrives, task returns cleanly to .working and clears urgent alert.
        h.clock.advance(by: 0.5)
        let postAfterApproval = AIEvent(
            id: "ag:conv-bypass#run-1:PostToolUse:s11:4",
            task: task,
            state: .working,
            occurredAt: h.clock.now
        )
        snap = await h.service.injectSyntheticEvent(postAfterApproval)
        #expect(snap.visibleTasks.first?.state == .working)
        #expect(!snap.hasUnacknowledgedAlert)
        engineStatus = await h.engine.status()
        #expect(engineStatus.activeKeyLayerID == nil)

        await h.service.stop()
        await h.engine.stop()
    }

    @Test func customAILightingStyleAndLibraryBindingsUpdateServiceImmediately() async throws {
        let h = try Harness()
        defer { h.cleanup() }
        try await h.startEngine()
        await h.service.start()

        let task = AITaskID(source: .antigravity, identifier: "conv-style#run-1")
        let work = AIEvent(id: "style-work-1", task: task, state: .working, occurredAt: h.clock.now)
        var snap = await h.service.injectSyntheticEvent(work)

        // Update style to cornerBadge + custom cyan color -> preview frame updates immediately.
        let customColor = RGBColor(red: 255, green: 40, blue: 180)
        let customAnimID = UUID()
        let customAnim = try LightingBuiltInPresets.makeStarterTemplate(name: "自定义等待提醒", includeBacklight: true)
        var style = AILightingStyleConfig.default
        style.antigravityColor = customColor
        style.matrixLayout = .cornerBadge
        style.customAwaitingAnimationID = customAnimID

        snap = await h.service.updatePreferences(
            aiLightingStyle: style,
            customAnimations: [customAnimID: customAnim]
        )
        let pixels = try #require(snap.matrixPreviewFrame?.pixels)
        let cell0 = [pixels[0], pixels[1], pixels[6], pixels[7]]
        #expect(pixels[0] == RGBColor(red: 255, green: 255, blue: 255)) // Focused top-left overlay in 2×2 nine-grid cell 0
        #expect(cell0.contains { $0.red > 0 && $0.blue > 0 && $0 != RGBColor(red: 255, green: 255, blue: 255) })
        #expect(pixels[5] == RGBColor(red: 0, green: 0, blue: 0)) // Unoccupied cell 2 stays off

        // Trigger awaitingUser -> urgentAlert layer activates using custom bound library animation.
        h.clock.advance(by: 0.5)
        let waiting = AIEvent(id: "style-wait-1", task: task, state: .awaitingUser, occurredAt: h.clock.now)
        _ = await h.service.injectSyntheticEvent(waiting)
        let engineStatus = await h.engine.status()
        #expect(engineStatus.activeKeyLayerID == AIMonitorService.urgentAlertLayerID)

        await h.service.stop()
        await h.engine.stop()
    }

    @Test func sameSessionNewTurnSupersedesPriorTurnWhileKeepingDistinctSessionsSeparate() async throws {
        let h = try Harness()
        defer { h.cleanup() }
        try await h.startEngine()
        await h.service.start()

        let t0 = h.clock.now
        let codexSessionA = h.codexDir.appendingPathComponent("rollout-session-a.jsonl")
        let codexSessionB = h.codexDir.appendingPathComponent("rollout-session-b.jsonl")

        // 1. Codex session A turn-4 fails, then turn-5 starts -> only turn-5 remains.
        let t4Fail = #"{"type":"event_msg","timestamp":"\#(formatISO(t0))","payload":{"type":"task_complete","turn_id":"turn-4","error":{"codex_error_info":"error"}}}"#
        try appendLine(t4Fail, to: codexSessionA)
        var snap = await h.service.pollNow()
        #expect(snap.visibleTasks.count == 1)
        #expect(snap.visibleTasks[0].task.identifier == "rollout-session-a.jsonl:turn-4")
        #expect(snap.visibleTasks[0].state == .failed)

        h.clock.advance(by: 1.0)
        let t5Start = #"{"type":"event_msg","timestamp":"\#(formatISO(t0.addingTimeInterval(1.0)))","payload":{"type":"task_started","turn_id":"turn-5"}}"#
        try appendLine(t5Start, to: codexSessionA)
        snap = await h.service.pollNow()
        #expect(snap.visibleTasks.count == 1)
        #expect(snap.visibleTasks[0].task.identifier == "rollout-session-a.jsonl:turn-5")
        #expect(snap.visibleTasks[0].state == .working)

        // 2. Distinct Codex session B runs concurrently without evicting session A.
        h.clock.advance(by: 0.5)
        let bStart = #"{"type":"event_msg","timestamp":"\#(formatISO(t0.addingTimeInterval(1.5)))","payload":{"type":"task_started","turn_id":"turn-1"}}"#
        try appendLine(bStart, to: codexSessionB)
        snap = await h.service.pollNow()
        #expect(snap.visibleTasks.count == 2)

        // 3. Antigravity conversation A has stale working #run-1, then #run-2 starts -> only #run-2 remains.
        let agyA1 = AIEvent(
            id: "agy-a-r1",
            task: AITaskID(source: .antigravity, identifier: "conv-a#run-1"),
            state: .working,
            occurredAt: t0.addingTimeInterval(1.6)
        )
        let agyB1 = AIEvent(
            id: "agy-b-r1",
            task: AITaskID(source: .antigravity, identifier: "conv-b#run-1"),
            state: .working,
            occurredAt: t0.addingTimeInterval(1.7)
        )
        h.clock.advance(by: 0.3)
        try appendLine(try encodeCanonical(agyA1), to: h.ndjsonURL)
        try appendLine(try encodeCanonical(agyB1), to: h.ndjsonURL)
        snap = await h.service.pollNow()
        #expect(snap.visibleTasks.count == 4)

        let agyA2 = AIEvent(
            id: "agy-a-r2",
            task: AITaskID(source: .antigravity, identifier: "conv-a#run-2"),
            state: .working,
            occurredAt: t0.addingTimeInterval(2.0)
        )
        h.clock.advance(by: 0.3)
        try appendLine(try encodeCanonical(agyA2), to: h.ndjsonURL)
        snap = await h.service.pollNow()
        #expect(snap.visibleTasks.count == 4)
        #expect(snap.visibleTasks.contains { $0.task.identifier == "conv-a#run-2" })
        #expect(!snap.visibleTasks.contains { $0.task.identifier == "conv-a#run-1" })
        #expect(snap.visibleTasks.contains { $0.task.identifier == "conv-b#run-1" })
        #expect(snap.visibleTasks.contains { $0.task.identifier == "rollout-session-a.jsonl:turn-5" })
        #expect(snap.visibleTasks.contains { $0.task.identifier == "rollout-session-b.jsonl:turn-1" })

        // 4. Stale replay from earlier turn must NOT resurrect or overwrite newer turn.
        let staleA1 = AIEvent(
            id: "agy-a-r1-late",
            task: AITaskID(source: .antigravity, identifier: "conv-a#run-1"),
            state: .awaitingUser,
            occurredAt: t0.addingTimeInterval(1.8)
        )
        let staleCodexT4 = AIEvent(
            id: "codex-a-t4-late",
            task: AITaskID(source: .codex, identifier: "rollout-session-a.jsonl:turn-4"),
            state: .failed,
            occurredAt: t0.addingTimeInterval(0.5)
        )
        try appendLine(try encodeCanonical(staleA1), to: h.ndjsonURL)
        try appendLine(try encodeCanonical(staleCodexT4), to: h.ndjsonURL)
        snap = await h.service.pollNow()
        #expect(snap.visibleTasks.count == 4)
        #expect(!snap.visibleTasks.contains { $0.task.identifier == "conv-a#run-1" })
        #expect(!snap.visibleTasks.contains { $0.task.identifier == "rollout-session-a.jsonl:turn-4" })
        #expect(snap.visibleTasks.contains { $0.task.identifier == "conv-a#run-2" })
        #expect(snap.visibleTasks.contains { $0.task.identifier == "rollout-session-a.jsonl:turn-5" })

        await h.service.stop()
        await h.engine.stop()
    }

    @Test("AI style hardware preview replaces prior sim- tasks across working, awaitingUser, and completed, then clears cleanly")
    func aiStyleHardwarePreviewLifecycle() async throws {
        let h = try Harness()
        defer { h.cleanup() }
        try await h.startEngine()
        await h.service.start()

        let baseTime = h.clock.now
        for (idx, state) in [AITaskState.working, .awaitingUser, .completed].enumerated() {
            let source: AIEventSource = idx == 0 ? .antigravity : (idx == 1 ? .codex : .custom)
            _ = await h.service.clearSyntheticTasks(prefix: "sim-")
            h.clock.advance(by: 0.5)
            let ev = AIEvent(
                id: "sim-style-\(source.rawValue)-\(state.rawValue)-\(idx)",
                task: AITaskID(source: source, identifier: "sim-style-\(source.rawValue)"),
                state: state,
                occurredAt: baseTime.addingTimeInterval(Double(idx)),
                title: "AI 样式实机预览"
            )
            let snap = await h.service.injectSyntheticEvent(ev)
            #expect(snap.visibleTasks.count == 1)
            #expect(snap.visibleTasks.first?.task.source == source)
            #expect(snap.visibleTasks.first?.state == state)
            #expect(snap.visibleTasks.first?.task.identifier.hasPrefix("sim-") == true)
        }

        let cleared = await h.service.clearSyntheticTasks(prefix: "sim-")
        #expect(cleared.visibleTasks.isEmpty)

        await h.service.stop()
        await h.engine.stop()
    }
}
