import Foundation
import Testing
@testable import YogoCore

@Suite("Onboard Hardware Models & v1.2.0 Protocol Tests")
struct OnboardHardwareModelsTests {
    @Test("0x30 power_info responseBody decodes wired, wireless and reportID-prefixed zero-length replies")
    func batteryResponseBodyDecoding() throws {
        let req = HIDRequest(command: 0x30, offset: 0, length: 0, sequence: 7)

        // Wired 64B packet where bytes[4] echoes 0 while bytes[8..9] contain level=82, chargeState=2 (charging)
        var wiredReply = [UInt8](repeating: 0, count: 64)
        wiredReply[0] = 0xAA
        wiredReply[1] = 0x30
        wiredReply[4] = 0x00
        wiredReply[5] = 7
        wiredReply[7] = 0x55
        wiredReply[8] = 82
        wiredReply[9] = 2

        let bodyWired = try req.responseBody(from: wiredReply, minimumPayloadCount: 2)
        let wiredBattery = try YogoBatteryStatus(responseBytes: bodyWired, transport: .wired)
        #expect(wiredBattery.percentage == 82)
        #expect(wiredBattery.isCharging == true)
        #expect(wiredBattery.isLowBattery == false)
        #expect(wiredBattery.rawLevel == 82)
        #expect(wiredBattery.rawChargeState == 2)
        #expect(wiredBattery.detailText == "82%（充电中）")

        // Strict responsePayload remains unchanged (returns empty for length=0)
        #expect(try req.responsePayload(from: wiredReply).isEmpty)

        // Wireless 32B packet with leading reportID=0x05, rawLevel=130 clamped to 100, discharging
        var wirelessReply = [UInt8](repeating: 0, count: 33)
        wirelessReply[0] = 0x05
        wirelessReply[1] = 0xAA
        wirelessReply[2] = 0x30
        wirelessReply[5] = 0x00
        wirelessReply[6] = 7
        wirelessReply[8] = 0x55
        wirelessReply[9] = 130
        wirelessReply[10] = 0
        let bodyWireless = try req.responseBody(from: wirelessReply, minimumPayloadCount: 2)
        let wirelessBattery = try YogoBatteryStatus(responseBytes: bodyWireless, transport: .wireless)
        #expect(wirelessBattery.percentage == 100)
        #expect(wirelessBattery.isCharging == false)
        #expect(wirelessBattery.isLowBattery == false)

        // Low battery threshold check: <= 15% and not charging
        let lowBattery = try YogoBatteryStatus(responseBytes: [15, 0], transport: .wireless)
        #expect(lowBattery.isLowBattery == true)
        #expect(lowBattery.detailText == "15%（低电量）")

        let lowCharging = try YogoBatteryStatus(responseBytes: [10, 2], transport: .wired)
        #expect(lowCharging.isLowBattery == false)

        // Rejection, short payload, and sequence mismatch
        var rejected = wiredReply
        rejected[7] = 0xEE
        #expect(throws: YogoProtocolError.rejected(command: 0x30, status: 0xEE)) {
            try req.responseBody(from: rejected, minimumPayloadCount: 2)
        }

        var wrongSeq = wiredReply
        wrongSeq[5] = 8
        #expect(throws: YogoProtocolError.unexpectedResponse) {
            try req.responseBody(from: wrongSeq, minimumPayloadCount: 2)
        }

        #expect(throws: YogoProtocolError.shortPayload) {
            try req.responseBody(from: Array(wiredReply.prefix(9)), minimumPayloadCount: 2)
        }
    }

    @Test("YogoOnboardSettings decodes 58-field wired 56B and wireless 64B blocks with Chinese labels")
    func onboardSettingsDecoding() throws {
        var bytes = [UInt8](repeating: 0, count: 64)
        bytes[0] = 1 // profile
        bytes[1] = 0 // Active-Low: 0 = backlight ON
        bytes[2] = 4 // rainbow
        bytes[3] = 90 // brightness
        bytes[4] = 2 // speedRaw 2 -> display 7 - 2 = 5 (of 1...7)
        bytes[5] = 1 // colorful
        bytes[7] = 250; bytes[8] = 195; bytes[9] = 151
        bytes[29] = 0 // Active-Low: 0 = dot matrix ON
        bytes[30] = 5 // terminal
        bytes[31] = 80
        bytes[32] = 3 // speedRaw 3 -> display 7 - 3 = 4 (of 1...7)
        bytes[38] = 1 // NKRO (sixKeyRolloverEnabled == false)
        bytes[39] = 1 // Mac mode
        bytes[40] = 0 // winLock off
        bytes[41] = 1 // wasd swapped
        bytes[42] = 0 // low latency ON
        // sleep = 65535 (0x00FFFF -> FF FF 00)
        bytes[46] = 0xFF; bytes[47] = 0xFF; bytes[48] = 0x00

        let decoded64 = try YogoOnboardSettings(rawBytes: bytes)
        #expect(decoded64.rawBytes == bytes)
        #expect(decoded64.profile == 1)
        #expect(decoded64.backlightHardwareGateOpen == true)
        #expect(decoded64.backlightEnabled == true)
        #expect(decoded64.backlightModeName == "彩虹")
        #expect(decoded64.backlightSpeedDisplay == 5)
        #expect(decoded64.backlightColor == RGBColor(red: 250, green: 195, blue: 151))
        #expect(decoded64.dotMatrixHardwareGateOpen == true)
        #expect(decoded64.dotMatrixEnabled == true)
        #expect(decoded64.dotMatrixModeName == "终端")
        #expect(decoded64.dotMatrixSpeedDisplay == 4)
        #expect(decoded64.sixKeyRolloverEnabled == false)
        #expect(decoded64.isNKROEnabled == true)
        #expect(decoded64.rolloverLabel == "全键无冲 (NKRO)")
        #expect(decoded64.isMacMode == true)
        #expect(decoded64.winKeyLocked == false)
        #expect(decoded64.wasdSwapped == true)
        #expect(decoded64.isLowLatencyEnabled == true)
        #expect(decoded64.sleepTimeoutSeconds == 65_535)
        #expect(decoded64.sleepTimeoutLabel == "永不休眠")

        // Wired 56B with 180s sleep and 6-key rollover
        var wired = Array(bytes.prefix(56))
        wired[38] = 0
        wired[46] = 0xB4; wired[47] = 0x00; wired[48] = 0x00
        wired[30] = 0xFF
        let decoded56 = try YogoOnboardSettings(rawBytes: wired)
        #expect(decoded56.rawBytes.count == 56)
        #expect(decoded56.sixKeyRolloverEnabled == true)
        #expect(decoded56.sleepTimeoutLabel == "3 分钟")
        #expect(decoded56.dotMatrixModeName == "全灭")
        #expect(decoded56.dotMatrixEnabled == false)
        #expect(YogoOnboardSettings.backlightModeLabel(0) == "全灭")
        #expect(YogoOnboardSettings.backlightModeLabel(3) == "单色呼吸")
        #expect(YogoOnboardSettings.backlightModeLabel(5) == "单点亮")
        #expect(YogoOnboardSettings.backlightModeLabel(6) == "彩色漩涡1")
        #expect(YogoOnboardSettings.backlightModeLabel(9) == "光谱飘动1")
        #expect(YogoOnboardSettings.backlightModeLabel(253) == "自定义")
        #expect(YogoOnboardSettings.backlightModeLabel(254) == "音乐律动")
        #expect(YogoOnboardSettings.dotMatrixModeLabel(0) == "恒星")
        #expect(YogoOnboardSettings.dotMatrixModeLabel(3) == "光芒四射")
        #expect(YogoOnboardSettings.dotMatrixModeLabel(8) == "暗夜烟花")
        #expect(YogoOnboardSettings.dotMatrixModeLabel(9) == "爱心")
        #expect(YogoOnboardSettings.dotMatrixModeLabel(10) == "今日心情")
        #expect(YogoOnboardSettings.dotMatrixModeLabel(12) == "YOGO")
    }

    @Test("OnboardNormalLayerCodec patches only 5 target slots and preserves all other 369 bytes")
    func onboardNormalLayerCodecAndBackup() throws {
        var original = [UInt8](repeating: 0, count: OnboardNormalLayerCodec.layerByteCount)
        for i in 0..<original.count {
            original[i] = UInt8(truncatingIfNeeded: (i * 7 + 3) & 0xFF)
        }
        // Populate factory defaults at target slots
        for slot in OnboardRemapSlot.allCases {
            let start = slot.rawValue * 3
            original.replaceSubrange(start..<(start + 3), with: slot.factoryDefaultBytes)
        }

        let updated = try OnboardNormalLayerCodec.apply(
            patches: OnboardNormalLayerCodec.yogoPulseRecommendedPatches,
            to: original
        )
        #expect(updated.count == 384)

        let targetSlots = Set(OnboardRemapSlot.allCases.map(\.rawValue))
        for slot in 0..<128 {
            let start = slot * 3
            if targetSlots.contains(slot) {
                let spec = try #require(OnboardRemapSlot(rawValue: slot))
                #expect(Array(updated[start..<(start + 3)]) == spec.recommendedBytes)
            } else {
                #expect(Array(updated[start..<(start + 3)]) == Array(original[start..<(start + 3)]))
            }
        }

        let inspected = OnboardNormalLayerCodec.inspectTargetSlots(from: updated)
        #expect(inspected.count == 5)
        #expect(inspected.allSatisfy { $0.isYogoPulseRecommended })

        let recommendedByControl = Dictionary(
            uniqueKeysWithValues: OnboardNormalLayerCodec.yogoPulseHostTriggers.map { ($0.control, $0.trigger.usage) }
        )
        #expect(recommendedByControl[.sideUpper] == 0x6B) // F16
        #expect(recommendedByControl[.sideLower] == 0x6C) // F17
        #expect(recommendedByControl[.rotaryCounterclockwise] == 0x6D) // F18
        #expect(recommendedByControl[.rotaryPress] == 0x6E) // F19
        #expect(recommendedByControl[.rotaryClockwise] == 0x6F) // F20
        #expect(!recommendedByControl.values.contains(0x69)) // Avoid F14 brightness
        #expect(!recommendedByControl.values.contains(0x6A)) // Avoid F15 brightness

        #expect(OnboardNormalLayerCodec.firstMismatchingSlot(expected: original, actual: updated) == 46)
        #expect(throws: OnboardKeymapError.invalidLayerLength(expected: 384, actual: 300)) {
            try OnboardNormalLayerCodec.apply(patches: [], to: [UInt8](repeating: 0, count: 300))
        }
        #expect(throws: OnboardKeymapError.invalidSlot(128)) {
            try OnboardSlotPatch(slot: 128, bytes: [0x10, 0x00, 0x04])
        }
        #expect(throws: OnboardKeymapError.duplicateSlotPatch(46)) {
            let p1 = try OnboardSlotPatch(slot: 46, bytes: [0x10, 0x00, 0x62])
            let p2 = try OnboardSlotPatch(slot: 46, bytes: [0x10, 0x00, 0x59])
            _ = try OnboardNormalLayerCodec.apply(patches: [p1, p2], to: original)
        }

        // Atomic backup round-trip
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogopulse-backup-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let backup = try OnboardKeymapBackup(
            transport: .wired,
            firmwareVersion: "1.26",
            originalBytes: original,
            reason: "unit-test"
        )
        let saved = try OnboardNormalLayerCodec.saveBackup(backup, in: tempDir)
        #expect(FileManager.default.fileExists(atPath: saved.timestampedURL.path))
        #expect(FileManager.default.fileExists(atPath: saved.latestURL.path))

        let reloaded = try OnboardNormalLayerCodec.loadLatestBackup(from: tempDir)
        #expect(reloaded.backup.originalBytes == original)
        #expect(reloaded.backup.firmwareVersion == "1.26")
    }

    @Test("SystemCommand KeyboardAction Codable round-trips and HookConfigManager resolves bundled CLI first")
    func systemCommandAndHookPathResolution() throws {
        let sleepRule = GestureActionRule(control: .sideUpper, gesture: .longPress, action: .systemCommand(.sleepMac))
        let launcherRule = GestureActionRule(control: .sideLower, gesture: .singlePress, action: .systemCommand(.openAppLauncher))

        var config = YogoConfiguration.defaultConfiguration()
        config.scenes[0].actionRules.append(contentsOf: [sleepRule, launcherRule])

        let encoded = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(YogoConfiguration.self, from: encoded)
        #expect(decoded.scenes[0].actionRules.contains(sleepRule))
        #expect(decoded.scenes[0].actionRules.contains(launcherRule))
        #expect(SystemCommand.sleepMac.label == "Mac 休眠")
        #expect(SystemCommand.openAppLauncher.label == "打开 App 应用中心")

        // HookConfigManager bundled path preference
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogopulse-hookpath-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let fakeApp = tempRoot.appendingPathComponent("CustomDir/YogoPulse.app", isDirectory: true)
        let fakeMacOS = fakeApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeMacOS, withIntermediateDirectories: true)
        let fakeCLI = fakeMacOS.appendingPathComponent("yogopulse-cli")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: fakeCLI)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeCLI.path)

        let resolved = HookConfigManager.resolveDefaultYogoctlPath(
            bundleURL: fakeApp,
            executableURL: fakeMacOS.appendingPathComponent("YogoPulse")
        )
        #expect(resolved == fakeCLI.path)

        let fallback = HookConfigManager.resolveDefaultYogoctlPath(
            bundleURL: tempRoot.appendingPathComponent("Missing.app", isDirectory: true),
            executableURL: tempRoot.appendingPathComponent("MissingExec")
        )
        #expect(fallback == HookConfigManager.defaultYogoctlPath)
    }

    @Test("BatteryPollingPolicy enforces 900s interval, 2s manual debounce and cache-miss backfill")
    func batteryPollingPolicyRules() {
        #expect(BatteryPollingPolicy.pollIntervalSeconds == 900.0)
        #expect(BatteryPollingPolicy.attachDelaySeconds == 1.5)
        #expect(BatteryPollingPolicy.manualDebounceSeconds == 2.0)

        let sample = YogoBatteryStatus(
            percentage: 70,
            isCharging: false,
            rawLevel: 70,
            rawChargeState: 0,
            transport: .wireless
        )
        #expect(BatteryPollingPolicy.shouldBackfillOnPopoverOpen(cachedBattery: nil, isOnline: true, isRefreshing: false) == true)
        #expect(BatteryPollingPolicy.shouldBackfillOnPopoverOpen(cachedBattery: sample, isOnline: true, isRefreshing: false) == false)
        #expect(BatteryPollingPolicy.shouldBackfillOnPopoverOpen(cachedBattery: nil, isOnline: false, isRefreshing: false) == false)
        #expect(BatteryPollingPolicy.shouldBackfillOnPopoverOpen(cachedBattery: nil, isOnline: true, isRefreshing: true) == false)

        let t0 = Date(timeIntervalSince1970: 1_000)
        #expect(BatteryPollingPolicy.canTriggerManualRefresh(lastRefreshAt: nil, now: t0, isOnline: true, isRefreshing: false) == true)
        #expect(BatteryPollingPolicy.canTriggerManualRefresh(lastRefreshAt: t0, now: t0.addingTimeInterval(1.9), isOnline: true, isRefreshing: false) == false)
        #expect(BatteryPollingPolicy.canTriggerManualRefresh(lastRefreshAt: t0, now: t0.addingTimeInterval(2.0), isOnline: true, isRefreshing: false) == true)
        #expect(BatteryPollingPolicy.canTriggerManualRefresh(lastRefreshAt: t0, now: t0.addingTimeInterval(10.0), isOnline: true, isRefreshing: true) == false)
    }

    @Test("AppLauncherTargetResolver prefers macOS 26 Apps and falls back to macOS 15 Launchpad")
    func appLauncherTargetResolverFallback() {
        let appsURL = URL(fileURLWithPath: "/System/Applications/Apps.app")
        let launchpadURL = URL(fileURLWithPath: "/System/Applications/Launchpad.app")

        let preferred = AppLauncherTargetResolver.resolveURL(
            lookupByBundleID: { id in id == AppLauncherTargetResolver.macOS26BundleID ? appsURL : launchpadURL },
            fileExists: { _ in true }
        )
        #expect(preferred == appsURL)

        let pathFallback26 = AppLauncherTargetResolver.resolveURL(
            lookupByBundleID: { _ in nil },
            fileExists: { $0 == AppLauncherTargetResolver.macOS26AppPath }
        )
        #expect(pathFallback26 == appsURL)

        let bundleFallback15 = AppLauncherTargetResolver.resolveURL(
            lookupByBundleID: { id in id == AppLauncherTargetResolver.macOS15BundleID ? launchpadURL : nil },
            fileExists: { _ in false }
        )
        #expect(bundleFallback15 == launchpadURL)

        let pathFallback15 = AppLauncherTargetResolver.resolveURL(
            lookupByBundleID: { _ in nil },
            fileExists: { $0 == AppLauncherTargetResolver.macOS15AppPath }
        )
        #expect(pathFallback15 == launchpadURL)

        let missing = AppLauncherTargetResolver.resolveURL(
            lookupByBundleID: { _ in nil },
            fileExists: { _ in false }
        )
        #expect(missing == nil)
    }

    @Test("MacKeyCodeCatalog has collision-free bidirectional HID mappings and covers all shortcut presets")
    func keyCodeCatalogAndShortcutPresets() {
        var seenKeyCodes = Set<UInt16>()
        var seenHIDUsages = Set<UInt8>()
        for entry in MacKeyCodeCatalog.entries {
            #expect(seenKeyCodes.insert(entry.keyCode).inserted)
            if let usage = entry.hidUsage {
                #expect(seenHIDUsages.insert(usage).inserted)
                #expect(MacKeyCodeCatalog.keyCode(forHIDUsage: usage) == entry.keyCode)
                #expect(MacKeyCodeCatalog.hidUsage(forKeyCode: entry.keyCode) == usage)
            }
        }

        // Spot-check key labels & canonical modifier order
        #expect(MacKeyCodeCatalog.formatShortcut(keyCode: 21, modifiers: [.command, .shift]) == "⇧⌘4")
        #expect(MacKeyCodeCatalog.formatShortcut(keyCode: 12, modifiers: [.control, .command]) == "⌃⌘Q")
        #expect(MacKeyCodeCatalog.formatShortcut(keyCode: 30, modifiers: []) == "]")
        #expect(MacKeyCodeCatalog.formatShortcut(keyCode: 123, modifiers: [.shift]) == "⇧←")
        #expect(MacKeyCodeCatalog.formatShortcut(keyCode: 11, modifiers: [.command]) == "⌘B")
        #expect(MacKeyCodeCatalog.label(for: 250) == "Key 250")

        // Every category has non-empty presets and every preset resolves to a known catalog label
        for category in ShortcutPresetCategory.allCases {
            let items = ShortcutPresetCatalog.presets(in: category)
            #expect(!items.isEmpty)
            for item in items {
                #expect(!MacKeyCodeCatalog.label(for: item.keyCode).hasPrefix("Key "))
            }
        }
        #expect(ShortcutPresetCatalog.presets(in: .photoshop).contains { $0.title == "画笔放大" && $0.keyCode == 30 })
        #expect(ShortcutPresetCatalog.presets(in: .photoshop).contains { $0.title == "画布旋转工具" && $0.keyCode == 15 })
        #expect(ShortcutPresetCatalog.presets(in: .finalCutPro).contains { $0.title == "在指针处剪切" && $0.keyCode == 11 })
    }

    @Test("Expanded SystemCommand categories and openPath action round-trip cleanly")
    func expandedSystemCommandsAndOpenPath() throws {
        // Every category is non-empty and all commands carry non-empty label & detail
        for category in SystemCommandCategory.allCases {
            let cmds = SystemCommand.commands(in: category)
            #expect(!cmds.isEmpty)
            for cmd in cmds {
                #expect(!cmd.label.isEmpty)
                #expect(!cmd.detailDescription.isEmpty)
                let encoded = try JSONEncoder().encode(KeyboardAction.systemCommand(cmd))
                let decoded = try JSONDecoder().decode(KeyboardAction.self, from: encoded)
                #expect(decoded == .systemCommand(cmd))
            }
        }

        // openPath round-trip + empty-path validation rejection
        let openRule = GestureActionRule(control: .sideUpper, gesture: .singlePress, action: .openPath(path: "~/Downloads"))
        var config = YogoConfiguration.defaultConfiguration()
        config.scenes[0].actionRules.append(openRule)
        let data = try JSONEncoder().encode(config)
        let decodedConfig = try JSONDecoder().decode(YogoConfiguration.self, from: data)
        #expect(decodedConfig.scenes[0].actionRules.contains(openRule))

        var badConfig = YogoConfiguration.defaultConfiguration()
        badConfig.scenes[0].actionRules.append(
            GestureActionRule(control: .sideUpper, gesture: .singlePress, action: .openPath(path: "   "))
        )
        #expect(throws: YogoConfigurationError.invalidIdentifier) {
            _ = try YogoConfiguration(
                preferences: badConfig.preferences,
                triggers: badConfig.triggers,
                animations: badConfig.animations,
                scenes: badConfig.scenes,
                defaultSceneID: badConfig.defaultSceneID
            )
        }

        // ActionMapping also rejects blank openPath
        #expect(throws: ActionMappingError.invalidIdentifier) {
            _ = try ActionMapping(rules: [
                ActionRule(control: .sideLower, action: .openPath(path: ""))
            ])
        }

        // SystemPathFormatter tilde normalization
        #expect(SystemPathFormatter.abbreviateHome("/Users/alice/Downloads", homePath: "/Users/alice") == "~/Downloads")
        #expect(SystemPathFormatter.abbreviateHome("/Users/alice", homePath: "/Users/alice") == "~")
        #expect(SystemPathFormatter.abbreviateHome("/Volumes/Work", homePath: "/Users/alice") == "/Volumes/Work")
        #expect(SystemPathFormatter.expandHome("~/Downloads", homePath: "/Users/alice") == "/Users/alice/Downloads")
        #expect(SystemPathFormatter.expandHome("~", homePath: "/Users/alice") == "/Users/alice")
    }
}
