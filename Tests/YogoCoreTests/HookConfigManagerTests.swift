import Foundation
import Testing
import YogoCore

private func makeHookTestTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("yogo-hook-config-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Test func agyHookEnableDisableUninstallPreservesOrcaStatusAndBackup() throws {
    let dir = try makeHookTestTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let agyURL = dir.appendingPathComponent("gemini/hooks.json")
    let codexURL = dir.appendingPathComponent("codex/hooks.json")
    let backupDir = dir.appendingPathComponent("backups")
    try FileManager.default.createDirectory(at: agyURL.deletingLastPathComponent(), withIntermediateDirectories: true)

    let initialAGY: [String: Any] = [
        "orca-status": [
            "PreInvocation": [
                [
                    "type": "command",
                    "command": "/Users/test/.orca/agent-hooks/antigravity-hook.sh",
                    "timeout": 10
                ]
            ],
            "PreToolUse": [
                [
                    "matcher": "*",
                    "hooks": [
                        [
                            "type": "command",
                            "command": "/Users/test/.orca/agent-hooks/antigravity-hook.sh",
                            "timeout": 10
                        ]
                    ]
                ]
            ]
        ],
        "yogo-control": [
            "enabled": true,
            "Stop": [
                [
                    "type": "command",
                    "command": "/Applications/YogoControl.app/Contents/MacOS/yogoctl hook-probe --event Stop",
                    "timeout": 5
                ]
            ]
        ]
    ]
    var initialData = try JSONSerialization.data(withJSONObject: initialAGY, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    initialData.append(0x0A)
    try initialData.write(to: agyURL)

    let manager = HookConfigManager(
        agyHooksURL: agyURL,
        codexHooksURL: codexURL,
        backupDirectoryURL: backupDir
    )

    let probeStatus = manager.status()
    #expect(probeStatus.agy.state == .probeInstalled)
    #expect(probeStatus.agy.hasBackup == false)
    #expect(probeStatus.agy.orcaUntouched == true)
    #expect(probeStatus.codex.state == .missingConfigFile)

    try manager.enableAGY()
    let enabledStatus = manager.status()
    #expect(enabledStatus.agy.state == .enabled)
    #expect(enabledStatus.agy.hasBackup == true)
    #expect(enabledStatus.agy.orcaUntouched == true)

    // Backup must preserve the exact original probe content and never be overwritten.
    let backupSnapshot = try Data(contentsOf: manager.agyBackupURL)
    #expect(backupSnapshot == initialData)

    // Verify no escaped slashes (`\/`) in written JSON and legacy `yogo-control` migrated to `yogo-pulse`.
    let enabledText = String(decoding: try Data(contentsOf: agyURL), as: UTF8.self)
    #expect(!enabledText.contains(#"\/"#))
    #expect(enabledText.contains("/Applications/YogoPulse.app/Contents/MacOS/yogopulse-cli event --source antigravity --event Stop"))

    // Verify PreToolUse / PostToolUse matcher structure.
    let enabledRoot = try #require(JSONSerialization.jsonObject(with: try Data(contentsOf: agyURL)) as? [String: Any])
    let origOrca = initialAGY["orca-status"] as? NSDictionary
    let nextOrca = enabledRoot["orca-status"] as? NSDictionary
    #expect(origOrca == nextOrca)
    #expect(enabledRoot["yogo-control"] == nil)
    let yogo = try #require(enabledRoot["yogo-pulse"] as? [String: Any])
    let preTool = try #require((yogo["PreToolUse"] as? [[String: Any]])?.first)
    #expect(preTool["matcher"] as? String == "*")

    try manager.disableAGY()
    #expect(manager.status().agy.state == .disabled)
    #expect(try Data(contentsOf: manager.agyBackupURL) == initialData)

    try manager.uninstallAGY()
    #expect(manager.status().agy.state == .notInstalled)
    #expect(manager.status().agy.orcaUntouched == true)
    let finalRoot = try #require(JSONSerialization.jsonObject(with: try Data(contentsOf: agyURL)) as? [String: Any])
    #expect(finalRoot["yogo-pulse"] == nil)
    #expect(finalRoot["yogo-control"] == nil)
    #expect((finalRoot["orca-status"] as? NSDictionary) == origOrca)
}

@Test func codexHookEnablePartialAndUninstallPreserveOrcaAndMemmy() throws {
    let dir = try makeHookTestTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let agyURL = dir.appendingPathComponent("gemini/hooks.json")
    let codexURL = dir.appendingPathComponent("codex/hooks.json")
    let backupDir = dir.appendingPathComponent("backups")
    try FileManager.default.createDirectory(at: codexURL.deletingLastPathComponent(), withIntermediateDirectories: true)

    let orcaEntry: [String: Any] = [
        "hooks": [
            [
                "type": "command",
                "command": "/bin/sh /Users/test/.orca/agent-hooks/codex-hook.sh",
                "timeout": 10,
                "statusMessage": "Reporting status to Orca"
            ]
        ]
    ]
    let memmyResumeEntry: [String: Any] = [
        "hooks": [
            [
                "type": "command",
                "command": "'/opt/homebrew/bin/node' '/Users/test/.codex/hooks/memmy-resume-hook.mjs'",
                "timeout": 60,
                "statusMessage": "Saving Memmy turn"
            ]
        ]
    ]
    let initialCodex: [String: Any] = [
        "hooks": [
            "UserPromptSubmit": [orcaEntry, memmyResumeEntry],
            "Stop": [orcaEntry, memmyResumeEntry],
            "SessionStart": [orcaEntry, memmyResumeEntry],
            "PostCompact": [memmyResumeEntry],
            "SessionEnd": [memmyResumeEntry],
            "PermissionRequest": [orcaEntry]
        ]
    ]
    var initialData = try JSONSerialization.data(withJSONObject: initialCodex, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    initialData.append(0x0A)
    try initialData.write(to: codexURL)

    let manager = HookConfigManager(
        agyHooksURL: agyURL,
        codexHooksURL: codexURL,
        backupDirectoryURL: backupDir
    )

    let before = manager.status()
    #expect(before.codex.state == .notInstalled)
    #expect(before.codex.hasBackup == false)
    #expect(before.codex.existingEntryCount == 9)

    try manager.enableCodex()
    let afterEnable = manager.status()
    #expect(afterEnable.codex.state == .enabled)
    #expect(afterEnable.codex.hasBackup == true)
    #expect(afterEnable.codex.existingEntryCount == 9)
    #expect(try Data(contentsOf: manager.codexBackupURL) == initialData)

    let enabledText = String(decoding: try Data(contentsOf: codexURL), as: UTF8.self)
    #expect(!enabledText.contains(#"\/"#))

    let enabledRoot = try #require(JSONSerialization.jsonObject(with: try Data(contentsOf: codexURL)) as? [String: Any])
    let enabledHooks = try #require(enabledRoot["hooks"] as? [String: Any])
    // PostCompact must remain completely untouched (only Memmy entry).
    #expect((enabledHooks["PostCompact"] as? NSArray) == ([memmyResumeEntry] as NSArray))
    // UserPromptSubmit must keep Orca, Memmy in exact order, plus 1 Yogo entry.
    let ups = try #require(enabledHooks["UserPromptSubmit"] as? [[String: Any]])
    #expect(ups.count == 3)
    #expect((ups[0] as NSDictionary) == (orcaEntry as NSDictionary))
    #expect((ups[1] as NSDictionary) == (memmyResumeEntry as NSDictionary))

    // Idempotent second enable must not duplicate entries.
    try manager.enableCodex()
    let enabledRoot2 = try #require(JSONSerialization.jsonObject(with: try Data(contentsOf: codexURL)) as? [String: Any])
    let ups2 = try #require((enabledRoot2["hooks"] as? [String: Any])?["UserPromptSubmit"] as? [[String: Any]])
    #expect(ups2.count == 3)

    // Simulate partial install by removing one event's Yogo entry.
    var partialRoot = enabledRoot2
    var partialHooks = try #require(partialRoot["hooks"] as? [String: Any])
    partialHooks.removeValue(forKey: "Interrupt")
    partialRoot["hooks"] = partialHooks
    try JSONSerialization.data(withJSONObject: partialRoot, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        .write(to: codexURL)
    #expect(manager.status().codex.state == .partial(installedCount: 9, expectedCount: 10))

    // Uninstall removes only Yogo entries and restores Orca/Memmy identically.
    try manager.uninstallCodex()
    #expect(manager.status().codex.state == .notInstalled)
    #expect(manager.status().codex.existingEntryCount == 9)
    let finalRoot = try #require(JSONSerialization.jsonObject(with: try Data(contentsOf: codexURL)) as? [String: Any])
    #expect((finalRoot as NSDictionary) == (initialCodex as NSDictionary))
}

@Test func missingConfigFilesInitializeWithoutEmptyBackups() throws {
    let dir = try makeHookTestTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let agyURL = dir.appendingPathComponent("missing-gemini/hooks.json")
    let codexURL = dir.appendingPathComponent("missing-codex/hooks.json")
    let backupDir = dir.appendingPathComponent("backups")

    let manager = HookConfigManager(
        agyHooksURL: agyURL,
        codexHooksURL: codexURL,
        backupDirectoryURL: backupDir
    )

    // Disable / uninstall on missing files are clean no-ops.
    try manager.disableAGY()
    try manager.uninstallAGY()
    try manager.disableCodex()
    try manager.uninstallCodex()
    #expect(!FileManager.default.fileExists(atPath: agyURL.path))
    #expect(!FileManager.default.fileExists(atPath: codexURL.path))

    // Enable creates missing files cleanly WITHOUT creating empty .pre-yogo.json backups.
    try manager.enableAGY()
    try manager.enableCodex()
    let status = manager.status()
    #expect(status.agy.state == .enabled)
    #expect(status.agy.hasBackup == false)
    #expect(status.codex.state == .enabled)
    #expect(status.codex.hasBackup == false)
}
