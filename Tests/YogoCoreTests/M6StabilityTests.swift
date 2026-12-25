import Foundation
import Testing
import YogoCore

@Suite("M6 Offline Stability Regression Tests")
struct M6StabilityTests {
    @Test func ndjsonRotationBoundsDiskUsageAndStreamsWithoutLosingEvents() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogo-m6-rotation-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let outputURL = tempDir.appendingPathComponent("ai-events.ndjson")
        let rotatedURL = HookEventIngestion.rotatedOutputURL(for: outputURL)
        let stateURL = tempDir.appendingPathComponent("hook-run-state.json")
        let options = HookEventCLIOptions(outputURL: outputURL, stateURL: stateURL)

        let maxBytes: UInt64 = 512
        let baseTime = Date(timeIntervalSince1970: 1_798_100_000)
        let watcher = AIEventStreamWatcher(fileURL: outputURL)
        var collected: [AIEvent] = []
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        let totalEvents = 40
        for index in 0..<totalEvents {
            let timestamp = baseTime.addingTimeInterval(Double(index))
            let approvalDelay: TimeInterval? = (index == 17) ? 1.5 : nil
            let event = AIEvent(
                id: String(format: "m6-evt-%02d", index),
                task: AITaskID(source: index == 17 ? .antigravity : .custom, identifier: "task-\(index % 4)"),
                state: index == 17 ? .working : (index % 5 == 0 ? .completed : .working),
                occurredAt: timestamp,
                title: nil,
                awaitingApprovalAfter: approvalDelay
            )
            let payload = try encoder.encode(event)
            let result = HookEventIngestion.process(
                stdinData: payload,
                options: options,
                maxNDJSONBytes: maxBytes,
                nowProvider: { timestamp }
            )
            #expect(result.emittedEvent != nil)

            // Poll every 2 events (within the single .1 backup window at 512B cap) to exercise inode-change tail draining.
            if index % 2 == 0 || index == totalEvents - 1 {
                let batch = await watcher.poll(now: timestamp)
                collected.append(contentsOf: batch)
            }
        }

        let fm = FileManager.default
        #expect(fm.fileExists(atPath: outputURL.path))
        #expect(fm.fileExists(atPath: rotatedURL.path))

        let activeSize = ((try fm.attributesOfItem(atPath: outputURL.path))[.size] as? NSNumber)?.uint64Value ?? 0
        let rotatedSize = ((try fm.attributesOfItem(atPath: rotatedURL.path))[.size] as? NSNumber)?.uint64Value ?? 0
        #expect(activeSize > 0 && activeSize <= maxBytes)
        #expect(rotatedSize > 0 && rotatedSize <= maxBytes)

        let expectedIDs = Set((0..<totalEvents).map { String(format: "m6-evt-%02d", $0) })
        let collectedIDs = collected.map(\.id)
        #expect(collectedIDs.count == totalEvents)
        #expect(Set(collectedIDs) == expectedIDs)

        let approvalEvent = try #require(collected.first(where: { $0.id == "m6-evt-17" }))
        #expect(approvalEvent.awaitingApprovalAfter == 1.5)
        #expect(approvalEvent.task.source == .antigravity)

        // Subsequent poll returns nothing new.
        let trailing = await watcher.poll(now: baseTime.addingTimeInterval(60))
        #expect(trailing.isEmpty)
    }

    @Test func highFrequencyAggregatorStreamRemainsStrictlyBoundedInMemory() {
        let baseTime = Date(timeIntervalSince1970: 1_798_200_000)
        var aggregator = AITaskAggregator()
        let policy = aggregator.policy
        #expect(policy.maxSeenEntries == 4_096)
        #expect(policy.maxTrackedTasks == 256)

        // Seed high-priority active tasks that must survive eviction pressure from lower-priority bursts.
        for i in 0..<4 {
            let active = AIEvent(
                id: "urgent-\(i)",
                task: AITaskID(source: .antigravity, identifier: "urgent-task-\(i)"),
                state: .awaitingUser,
                occurredAt: baseTime.addingTimeInterval(1)
            )
            let accepted = aggregator.ingest(active, now: baseTime.addingTimeInterval(10))
            #expect(accepted)
        }

        // Flood 6,000 events across 400 distinct tasks.
        var now = baseTime.addingTimeInterval(10)
        for index in 0..<6_000 {
            let taskNumber = index % 400
            let occurredAt = baseTime.addingTimeInterval(2.0 + Double(index) * 0.001)
            if occurredAt > now { now = occurredAt }
            let state: AITaskState = (taskNumber < 100) ? .cancelled : ((taskNumber < 300) ? .completed : .working)
            let event = AIEvent(
                id: "burst-\(index)",
                task: AITaskID(source: taskNumber.isMultiple(of: 2) ? .codex : .antigravity, identifier: "burst-task-\(taskNumber)"),
                state: state,
                occurredAt: occurredAt
            )
            _ = aggregator.ingest(event, now: now)
            #expect(aggregator.seenEventCount <= policy.maxSeenEntries)
            #expect(aggregator.trackedTaskCount <= policy.maxTrackedTasks)
        }

        let visible = aggregator.visibleTasks(now: now)
        let retainedUrgent = visible.filter { $0.id.hasPrefix("urgent-") }
        #expect(retainedUrgent.count == 4)
        #expect(visible.first?.state == .awaitingUser)
    }

    @Test func corruptConfigAndLibraryRecoverCleanlyWithBackups() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogo-m6-corrupt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let configURL = tempDir.appendingPathComponent("config.json")
        let libraryURL = tempDir.appendingPathComponent("library.json")
        try Data("{broken-config".utf8).write(to: configURL)
        try Data("[{\"bad\":true}".utf8).write(to: libraryURL)

        let configStore = YogoConfigurationStore(fileURL: configURL)
        let recoveredConfig = try configStore.loadOrMigrate(now: Date(timeIntervalSince1970: 1_798_300_000))
        let configBackup = try #require(recoveredConfig.backedUpCorruptFile)
        #expect(FileManager.default.fileExists(atPath: configBackup.path))
        #expect(recoveredConfig.configuration == YogoConfiguration.defaultConfiguration())

        let libraryStore = LightingLibraryStore(fileURL: libraryURL)
        let recoveredLibrary = try libraryStore.loadOrMigrate(now: Date(timeIntervalSince1970: 1_798_300_010))
        let libraryBackup = try #require(recoveredLibrary.backedUpCorruptFile)
        #expect(FileManager.default.fileExists(atPath: libraryBackup.path))
        #expect(recoveredLibrary.library.items.isEmpty)

        // Subsequent atomic saves succeed cleanly.
        try configStore.save(recoveredConfig.configuration)
        try libraryStore.save(recoveredLibrary.library)
        let reloadedConfig = try configStore.load()
        let reloadedLibrary = try libraryStore.load()
        #expect(reloadedConfig == recoveredConfig.configuration)
        #expect(reloadedLibrary == recoveredLibrary.library)
    }

    @Test func thirdPartyAndTypingKeysRemainStrictlyIsolated() {
        // Every standard typing, digit, punctuation, Return/Esc/Backspace/Tab/Space key must be rejected.
        for usage: UInt16 in 0x04...0x38 {
            #expect(!ActionTrigger.isSupported(usage: usage), "Typing usage 0x\(String(usage, radix: 16)) must not be interceptable")
            #expect(throws: ActionMappingError.unsupportedTrigger) {
                try ActionTrigger(usage: usage)
            }
        }
        // Dedicated non-typing trigger ranges remain accepted.
        for usage: UInt16 in (0x68...0x73) {
            #expect(ActionTrigger.isSupported(usage: usage))
        }
        for usage: UInt16 in (0x53...0x63) {
            #expect(ActionTrigger.isSupported(usage: usage))
        }
        for usage: UInt16 in [0x46, 0x47, 0x48, 0x49, 0x65, 0x67] {
            #expect(ActionTrigger.isSupported(usage: usage))
        }
    }

    @Test func hookConfigUninstallPreservesThirdPartyEntriesVerbatim() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogo-m6-hooks-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let agyURL = tempDir.appendingPathComponent("gemini-hooks.json")
        let codexURL = tempDir.appendingPathComponent("codex-hooks.json")
        let backupDir = tempDir.appendingPathComponent("backups", isDirectory: true)

        let initialAGY = """
        {
          "orca-status": {
            "enabled": true,
            "Stop": [{ "command": "/usr/local/bin/orca-status --stop" }]
          }
        }
        """
        let initialCodex = """
        {
          "hooks": {
            "Stop": [
              {
                "hooks": [
                  { "type": "command", "command": "/usr/local/bin/memmy-hook stop" }
                ]
              }
            ]
          }
        }
        """
        try Data(initialAGY.utf8).write(to: agyURL)
        try Data(initialCodex.utf8).write(to: codexURL)

        let manager = HookConfigManager(
            agyHooksURL: agyURL,
            codexHooksURL: codexURL,
            codexConfigURL: tempDir.appendingPathComponent("codex-config.toml"),
            backupDirectoryURL: backupDir,
            yogoctlPath: "/Applications/YogoPulse.app/Contents/MacOS/yogopulse-cli"
        )
        try manager.enableAGY()
        try manager.enableCodex()
        let enabledStatus = manager.status()
        #expect(enabledStatus.agy.state == .enabled)
        #expect(enabledStatus.agy.orcaUntouched)
        #expect(enabledStatus.codex.state == .enabled)
        #expect(enabledStatus.codex.existingEntryCount == 1)

        try manager.uninstallAGY()
        try manager.uninstallCodex()
        let finalStatus = manager.status()
        #expect(finalStatus.agy.state == .notInstalled)
        #expect(finalStatus.agy.orcaUntouched)
        #expect(finalStatus.codex.state == .notInstalled)
        #expect(finalStatus.codex.existingEntryCount == 1)

        let agyJSON = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: agyURL)) as? [String: Any])
        #expect(agyJSON["yogo-pulse"] == nil)
        #expect(agyJSON["yogo-control"] == nil)
        let orca = try #require(agyJSON["orca-status"] as? [String: Any])
        #expect(orca["enabled"] as? Bool == true)

        let codexJSON = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: codexURL)) as? [String: Any])
        let hooks = try #require(codexJSON["hooks"] as? [String: Any])
        let stopEntries = try #require(hooks["Stop"] as? [[String: Any]])
        #expect(stopEntries.count == 1)
        let nested = try #require(stopEntries.first?["hooks"] as? [[String: Any]])
        #expect(nested.first?["command"] as? String == "/usr/local/bin/memmy-hook stop")
    }
}
