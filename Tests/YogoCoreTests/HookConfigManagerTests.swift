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
        codexConfigURL: dir.appendingPathComponent("codex/config.toml"),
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
        codexConfigURL: dir.appendingPathComponent("codex/config.toml"),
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
        codexConfigURL: dir.appendingPathComponent("codex/config.toml"),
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

@Test func codexHookStatusDetectsConfigTomlTrustState() throws {
    let dir = try makeHookTestTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let agyURL = dir.appendingPathComponent("gemini/hooks.json")
    let codexURL = dir.appendingPathComponent("codex/hooks.json")
    let configURL = dir.appendingPathComponent("codex/config.toml")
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
    let initialCodex: [String: Any] = [
        "hooks": [
            "UserPromptSubmit": [orcaEntry],
            "Stop": [orcaEntry]
        ]
    ]
    var initialData = try JSONSerialization.data(
        withJSONObject: initialCodex,
        options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    )
    initialData.append(0x0A)
    try initialData.write(to: codexURL)

    let manager = HookConfigManager(
        agyHooksURL: agyURL,
        codexHooksURL: codexURL,
        codexConfigURL: configURL,
        backupDirectoryURL: backupDir
    )
    try manager.enableCodex()

    // 1. No config.toml -> falls back to .enabled (10/10 trusted).
    let noConfigStatus = manager.status().codex
    #expect(noConfigStatus.state == .enabled)
    #expect(noConfigStatus.trustedEntryCount == 10)
    #expect(noConfigStatus.existingEntryCount == 2)

    let fakeHash = "sha256:" + String(repeating: "a", count: 64)
    let eventSnakePairs: [(String, Int)] = [
        ("user_prompt_submit", 1),
        ("pre_tool_use", 0),
        ("post_tool_use", 0),
        ("permission_request", 0),
        ("interrupt", 0),
        ("stop", 1),
        ("session_start", 0),
        ("session_end", 0),
        ("subagent_start", 0),
        ("subagent_stop", 0)
    ]

    // 2. config.toml exists with 0/10 trusted Yogo entries (only Orca entry trusted).
    let zeroTrustedTOML = """
    [hooks.state]

    [hooks.state."\(codexURL.path):stop:0:0"]
    enabled = true
    trusted_hash = "\(fakeHash)"
    """
    try zeroTrustedTOML.write(to: configURL, atomically: true, encoding: .utf8)
    let zeroStatus = manager.status().codex
    #expect(zeroStatus.state == .pendingTrust(trustedCount: 0, installedCount: 10))
    #expect(zeroStatus.trustedEntryCount == 0)
    #expect(zeroStatus.existingEntryCount == 2)

    // 3. Partial trust (3/10).
    let partialSections = eventSnakePairs.prefix(3).map { name, idx in
        """
        [hooks.state."\(codexURL.path):\(name):\(idx):0"]
        enabled = true
        trusted_hash = "\(fakeHash)" # inline comment
        """
    }.joined(separator: "\n\n")
    try partialSections.write(to: configURL, atomically: true, encoding: .utf8)
    let partialStatus = manager.status().codex
    #expect(partialStatus.state == .pendingTrust(trustedCount: 3, installedCount: 10))
    #expect(partialStatus.trustedEntryCount == 3)

    // 4. All 10/10 trusted and enabled -> .enabled.
    let allTrustedSections = eventSnakePairs.map { name, idx in
        """
        [hooks.state."\(codexURL.path):\(name):\(idx):0"]
        enabled = true
        trusted_hash = "\(fakeHash)"
        """
    }.joined(separator: "\n\n")
    try allTrustedSections.write(to: configURL, atomically: true, encoding: .utf8)
    let allStatus = manager.status().codex
    #expect(allStatus.state == .enabled)
    #expect(allStatus.trustedEntryCount == 10)

    // 5. One entry explicitly disabled -> .pendingTrust(9, 10).
    let oneDisabledSections = eventSnakePairs.enumerated().map { offset, pair in
        let enabledFlag = (offset == 0) ? "false" : "true"
        return """
        [hooks.state."\(codexURL.path):\(pair.0):\(pair.1):0"]
        enabled = \(enabledFlag)
        trusted_hash = "\(fakeHash)"
        """
    }.joined(separator: "\n\n")
    try oneDisabledSections.write(to: configURL, atomically: true, encoding: .utf8)
    let oneDisabledStatus = manager.status().codex
    #expect(oneDisabledStatus.state == .pendingTrust(trustedCount: 9, installedCount: 10))
    #expect(oneDisabledStatus.trustedEntryCount == 9)

    // Verify non-Yogo entries remain untouched and config.toml is never mutated.
    let configAfter = try String(contentsOf: configURL, encoding: .utf8)
    #expect(configAfter == oneDisabledSections)
    #expect(oneDisabledStatus.existingEntryCount == 2)
}
