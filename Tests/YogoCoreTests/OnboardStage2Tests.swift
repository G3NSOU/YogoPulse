import Foundation
import Testing
import YogoCore

@Suite("v1.3.0 Stage 2 Core Models, Catalog, Slots & Diff Protocol Tests")
struct OnboardStage2Tests {
    @Test("64B settings patch preserves all reserved, logo, side-light, deep-sleep, LCD and tail bytes verbatim")
    func settingsPatchPreservesReservedBytes() throws {
        var raw = [UInt8]((0..<64).map { UInt8($0 + 0x40) })
        raw[1] = 0 // Active-Low: 0 = backlight ON
        raw[2] = 4
        raw[3] = 45
        raw[4] = 3
        raw[5] = 0
        raw[29] = 0 // Active-Low: 0 = dot matrix ON
        raw[38] = 1 // NKRO
        raw[39] = 1 // Mac
        raw[42] = 2 // low latency off
        raw[46] = 0xB4; raw[47] = 0x00; raw[48] = 0x00 // 180s

        let original = try YogoOnboardSettings(rawBytes: raw)
        let patch = OnboardSettingsPatch(
            backlightEnabled: false,
            backlightMode: 253,
            backlightBrightness: 120, // clamps to 90
            backlightSpeedUI: 7,      // raw 7 - 7 = 0 (100%)
            backlightColorful: true,
            backlightColorIndex: 6,
            backlightColor: RGBColor(red: 11, green: 22, blue: 33),
            backlightDirection: 1,
            dotMatrixEnabled: true,
            dotMatrixMode: 6,
            dotMatrixBrightness: 72,
            dotMatrixSpeedUI: 1,      // raw 7 - 1 = 6 (0%)
            dotMatrixColorful: false,
            dotMatrixColorIndex: 2,
            dotMatrixColor: RGBColor(red: 44, green: 55, blue: 66),
            sixKeyRolloverEnabled: true,
            isMacMode: false,
            winKeyLocked: true,
            wasdSwapped: true,
            lowLatencyEnabled: true,
            sleepTimeoutSeconds: 65_535
        )
        let updated = try original.applying(patch)
        let bytes = updated.rawBytes

        // Changed known offsets (offset 1 & 29 are Active-Low: 0 = ON, 1 = OFF)
        #expect(bytes[1] == 1)
        #expect(updated.backlightHardwareGateOpen == false)
        #expect(updated.backlightEnabled == false)
        #expect(bytes[2] == 253)
        #expect(bytes[3] == 90)
        #expect(bytes[4] == 0)
        #expect(updated.backlightSpeedDisplay == 7)
        #expect(bytes[5] == 1)
        #expect(bytes[6] == 6)
        #expect(bytes[7] == 11 && bytes[8] == 22 && bytes[9] == 33)
        #expect(bytes[10] == 1)
        #expect(bytes[29] == 0)
        #expect(updated.dotMatrixHardwareGateOpen == true)
        #expect(updated.dotMatrixEnabled == true)
        #expect(bytes[30] == 6)
        #expect(bytes[31] == 72)
        #expect(bytes[32] == 6)
        #expect(updated.dotMatrixSpeedDisplay == 1)
        #expect(bytes[33] == 0)
        #expect(bytes[34] == 2)
        #expect(bytes[35] == 44 && bytes[36] == 55 && bytes[37] == 66)
        #expect(bytes[38] == 0)
        #expect(bytes[39] == 0)
        #expect(bytes[40] == 1)
        #expect(bytes[41] == 1)
        #expect(bytes[42] == 0)
        #expect(updated.sleepTimeoutSeconds == 65_535)
        #expect(updated.sleepTimeoutLabel == "永不休眠")

        // Reserved/unknown ranges MUST be byte-identical
        let preservedIndices = [0] + Array(11...28) + Array(43...45) + Array(49...63)
        for idx in preservedIndices {
            #expect(bytes[idx] == raw[idx], "Offset \(idx) mutated unexpectedly")
        }

        // Brightness percentage round-trip helper (backlight 0...90 vs dot matrix 0...255)
        #expect(YogoOnboardSettings.rawBrightness(fromPercent: 0) == 0)
        #expect(YogoOnboardSettings.rawBrightness(fromPercent: 100) == 90)
        #expect(YogoOnboardSettings.rawBrightness(fromPercent: 50) == 45)

        // Dot matrix preserves full 0...255 range without clamping to 90.
        let highDot = try original.applying(OnboardSettingsPatch(dotMatrixBrightness: 255))
        #expect(highDot.rawBytes[31] == 255)
        #expect(highDot.dotMatrixBrightnessPercent == 100)
        let midDot = try original.applying(OnboardSettingsPatch(dotMatrixBrightness: 114))
        #expect(midDot.rawBytes[31] == 114)
        #expect(midDot.dotMatrixBrightnessPercent == 45)
        let clampedDot = try original.applying(OnboardSettingsPatch(dotMatrixBrightness: 300))
        #expect(clampedDot.rawBytes[31] == 255)

        // Official ATK HUB real-hardware spot checks: ceil(raw / 255 * 100).
        for (rawVal, expectedPercent) in [(0, 0), (2, 1), (23, 10), (90, 36), (114, 45), (255, 100)] {
            let s = try original.applying(OnboardSettingsPatch(dotMatrixBrightness: rawVal))
            #expect(s.dotMatrixBrightnessPercent == expectedPercent, "raw=\(rawVal)")
        }

        // Strict bijection across all 101 UI percentages (0...100).
        #expect(YogoOnboardSettings.rawDotMatrixBrightness(fromPercent: 0) == 0)
        #expect(YogoOnboardSettings.rawDotMatrixBrightness(fromPercent: 1) == 2)
        #expect(YogoOnboardSettings.rawDotMatrixBrightness(fromPercent: 100) == 255)
        for percent in 0...100 {
            let encoded = YogoOnboardSettings.rawDotMatrixBrightness(fromPercent: percent)
            let s = try original.applying(OnboardSettingsPatch(dotMatrixBrightness: encoded))
            #expect(s.dotMatrixBrightnessPercent == percent, "percent=\(percent) encoded=\(encoded)")
        }

        // All 7 official speed levels round-trip cleanly (`1...7` <-> raw `6...0`).
        for uiSpeed in 1...7 {
            let s = try original.applying(OnboardSettingsPatch(backlightSpeedUI: uiSpeed, dotMatrixSpeedUI: uiSpeed))
            #expect(s.rawBytes[4] == UInt8(7 - uiSpeed))
            #expect(s.rawBytes[32] == UInt8(7 - uiSpeed))
            #expect(s.backlightSpeedDisplay == uiSpeed)
            #expect(s.dotMatrixSpeedDisplay == uiSpeed)
        }
        let mid = try original.applying(OnboardSettingsPatch(backlightSpeedUI: 4))
        #expect(mid.rawBytes[4] == 3)
        #expect(mid.backlightSpeedDisplay == 4)
    }

    @Test("OnboardSettingsDebouncer coalesces rapid mutations into one patch after 400ms")
    func settingsDebouncerCoalesces() {
        var debouncer = OnboardSettingsDebouncer(delay: 0.4)
        debouncer.enqueue(OnboardSettingsPatch(backlightBrightness: 20), now: 1.0)
        debouncer.enqueue(OnboardSettingsPatch(backlightMode: 3, backlightBrightness: 55), now: 1.1)
        debouncer.enqueue(OnboardSettingsPatch(backlightBrightness: 80), now: 1.25)

        #expect(debouncer.flushIfDue(now: 1.50) == nil)
        let flushed = debouncer.flushIfDue(now: 1.66)
        #expect(flushed?.backlightBrightness == 80)
        #expect(flushed?.backlightMode == 3)
        #expect(debouncer.pending == nil)
    }

    @Test("Catalog covers all 22+1 backlight and 14 dot-matrix modes and renders deterministic frames")
    func catalogAndPreviewRenderer() throws {
        #expect(OnboardBacklightModeInfo.all.count == 23) // 0 + 1..20 + 253 + 254
        #expect(OnboardBacklightModeInfo.all.contains { $0.id == 253 && $0.isCustom })
        #expect(OnboardBacklightModeInfo.all.contains { $0.id == 254 && $0.isMusicRhythm })
        #expect(OnboardBacklightModeInfo.selectableModes.count == 21) // 1..20 + 253 (0 全灭 hidden, 254 excluded)
        #expect(!OnboardBacklightModeInfo.selectableModes.contains { $0.id == 0 || $0.id == 254 })
        #expect(OnboardBacklightModeInfo.selectableModes.first?.id == 1)
        #expect(OnboardBacklightModeInfo.selectableModes.last?.id == 253)

        #expect(OnboardDotMatrixModeInfo.all.count == 14) // 0..12 + 0xFF
        #expect(OnboardDotMatrixModeInfo.all.contains { $0.id == 6 && $0.isCustom })
        #expect(OnboardDotMatrixModeInfo.all.contains { $0.id == 0xFF && $0.isAllOff })
        #expect(OnboardDotMatrixModeInfo.selectableModes.map(\.id) == Array(0...12)) // numeric 0...12 (6 自定义 visible, 0xFF hidden)
        #expect(OnboardDotMatrixModeInfo.info(for: 6).name == "自定义")
        #expect(OnboardDotMatrixModeInfo.info(for: 9).name == "爱心")
        #expect(OnboardDotMatrixModeInfo.info(for: 8).supportsColorPicker == false)
        #expect(OnboardDotMatrixModeInfo.info(for: 12).supportsColorPicker == false)
        #expect(OnboardDotMatrixModeInfo.all.allSatisfy { !$0.supportsColorful })
        #expect(OnboardBacklightModeInfo.all.allSatisfy { !$0.supportsDirection })

        // Backlight categories and color support:
        // Only 2 (彩色呼吸) and 12 (霓虹) are fixed full-color; 4 (彩虹) & 20 (动态彩虹) support color & full-color toggle.
        #expect(OnboardBacklightModeInfo.selectableCategories == ["自动循环灯效", "按键交互灯效", "自定义"])
        let interactiveIDs = OnboardBacklightModeInfo.all.filter { $0.category == "按键交互灯效" }.map(\.id)
        #expect(interactiveIDs == [5, 6, 14, 15, 16, 18, 20])
        let fixedFullColorIDs = OnboardBacklightModeInfo.all
            .filter { (1...20).contains($0.id) && !$0.supportsColorful && !$0.supportsColorPicker }
            .map(\.id)
        #expect(fixedFullColorIDs == [2, 12])
        #expect(OnboardBacklightModeInfo.info(for: 4).supportsColorful == true)
        #expect(OnboardBacklightModeInfo.info(for: 4).supportsColorPicker == true)
        #expect(OnboardBacklightModeInfo.info(for: 20).supportsColorful == true)
        #expect(OnboardBacklightModeInfo.info(for: 20).supportsColorPicker == true)
        #expect(OnboardBacklightModeInfo.info(for: 3).supportsColorful == false)
        #expect(OnboardBacklightModeInfo.info(for: 3).supportsColorPicker == true)

        let baseBytes = [UInt8](repeating: 0, count: 64)
        let baseSettings = try YogoOnboardSettings(rawBytes: baseBytes)
        let customKeys = [RGBColor](repeating: RGBColor(red: 100, green: 150, blue: 200), count: YogoKeyLayout.keyCount)
        let customPixels = [RGBColor](repeating: RGBColor(red: 255, green: 120, blue: 0), count: 36)

        for mode in OnboardBacklightModeInfo.all {
            let s = try baseSettings.applying(OnboardSettingsPatch(
                backlightEnabled: mode.id != 0,
                backlightMode: mode.id,
                backlightBrightness: 90,
                backlightSpeedUI: 3,
                backlightColorful: true
            ))
            let keys = OnboardEffectPreviewRenderer.renderBacklightKeys(settings: s, customKeys: customKeys, phase: 0.7)
            #expect(keys.count == YogoKeyLayout.keyCount)
            if mode.id != 253 {
                // Factory presets 1...20 (and 0 / 254) are not faked on the canvas.
                #expect(keys.allSatisfy { $0 == RGBColor(red: 0, green: 0, blue: 0) })
            } else {
                #expect(keys[0] == RGBColor(red: 100, green: 150, blue: 200))
            }
        }

        // Dot matrix mode 2 (扫描) advances smoothly every 100ms at level 4 (50%).
        let scanSettings = try baseSettings.applying(OnboardSettingsPatch(
            dotMatrixEnabled: true,
            dotMatrixMode: 2,
            dotMatrixBrightness: 255,
            dotMatrixSpeedUI: 4,
            dotMatrixColor: RGBColor(red: 255, green: 160, blue: 220)
        ))
        let s0 = OnboardEffectPreviewRenderer.renderDotMatrixPixels(settings: scanSettings, customPixels: [], phase: 0.0)
        let s1 = OnboardEffectPreviewRenderer.renderDotMatrixPixels(settings: scanSettings, customPixels: [], phase: 0.1)
        let s2 = OnboardEffectPreviewRenderer.renderDotMatrixPixels(settings: scanSettings, customPixels: [], phase: 0.2)
        #expect(s0 != s1 && s1 != s2)

        for mode in OnboardDotMatrixModeInfo.all {
            let s = try baseSettings.applying(OnboardSettingsPatch(
                dotMatrixEnabled: mode.id != 0xFF,
                dotMatrixMode: mode.id,
                dotMatrixBrightness: 255,
                dotMatrixSpeedUI: 3,
                dotMatrixColorful: false,
                dotMatrixColor: RGBColor(red: 0, green: 210, blue: 255)
            ))
            let pixels = OnboardEffectPreviewRenderer.renderDotMatrixPixels(settings: s, customPixels: customPixels, phase: 0.5)
            #expect(pixels.count == 36)
            if mode.id == 0xFF {
                #expect(pixels.allSatisfy { $0 == RGBColor(red: 0, green: 0, blue: 0) })
            } else if mode.id == 6 {
                #expect(pixels[0] == RGBColor(red: 255, green: 120, blue: 0))
            }
        }

        // Fixed built-in multi-color animations (8 暗夜烟花, 12 YOGO) ignore user dotMatrixColor.
        let black = RGBColor(red: 0, green: 0, blue: 0)
        for fixedMode: UInt8 in [8, 12] {
            let s = try baseSettings.applying(OnboardSettingsPatch(
                dotMatrixEnabled: true,
                dotMatrixMode: fixedMode,
                dotMatrixBrightness: 255,
                dotMatrixSpeedUI: 4,
                dotMatrixColor: black
            ))
            let rendered = OnboardEffectPreviewRenderer.renderDotMatrixPixels(settings: s, customPixels: [], phase: 0.4)
            #expect(rendered.contains { $0 != black })
        }
    }

    @Test("Custom backlight 384B preserves tail 132B and 5-slot dot store recovers from corruption")
    func customBacklightAndDotSlotPersistence() throws {
        var existing384 = [UInt8]((0..<384).map { UInt8($0 & 0xFF) })
        existing384[300] = 0xDE
        existing384[383] = 0xAD
        let keys = (0..<84).map { i in RGBColor(red: UInt8(i), green: 10, blue: 200) }
        let encoded = try OnboardCustomBacklightCodec.encodeKeys(keys, preserving: existing384)
        #expect(encoded.count == 384)
        #expect(encoded[252..<384] == existing384[252..<384])
        let decoded = try OnboardCustomBacklightCodec.decodeKeys(from: encoded)
        #expect(decoded == keys)

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogo-dot-slots-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = OnboardDotMatrixSlotStore(supportDirectoryURL: dir)
        var slots = store.load()
        #expect(slots.count == 5)
        let customColor = RGBColor(red: 12, green: 34, blue: 56)
        slots[2].pixels[5] = customColor
        try store.save(slots)
        let reloaded = store.load()
        #expect(reloaded[2].pixels[5] == customColor)

        let bytes108 = try OnboardStaticDotSlot.encode108Bytes(from: reloaded[2].pixels)
        #expect(bytes108.count == 108)
        #expect(try OnboardStaticDotSlot.decode108Bytes(bytes108) == reloaded[2].pixels)

        // Corrupt JSON recovers safely to 5 default slots and backs up corrupt file.
        try Data("{corrupt".utf8).write(to: store.fileURL)
        let recovered = store.load()
        #expect(recovered.count == 5)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("onboard-dot-slots.corrupt.json").path))
    }

    @Test("Differential fragments minimize 2.4G packets, enforce even alignment, and respect smoothness tiers")
    func differentialFragmentsAndWirelessTiers() {
        let base = [UInt8](repeating: 0, count: 72)
        // Nil previous falls back to full fragments (3 packets on 2.4G: 24 + 24 + 24)
        let full = HIDRequest.differentialFragments(command: 0x3C, previous: nil, current: base, activeByteCount: 72, transport: .wireless)
        #expect(full.count == 3)
        #expect(full.map(\.length) == [24, 24, 24])

        // Single pixel change emits exactly ONE 2-byte aligned fragment.
        var single = base
        single[10] = 0xFF
        single[11] = 0x07
        let diffSingle = HIDRequest.differentialFragments(command: 0x3C, previous: base, current: single, activeByteCount: 72, transport: .wireless)
        #expect(diffSingle.count == 1)
        #expect(diffSingle[0].offset == 10)
        #expect(diffSingle[0].length == 2)
        #expect(diffSingle[0].payload == [0xFF, 0x07])

        // Two separated pixels outside 24B window emit 2 minimal fragments; within 24B merge into 1.
        var twoNear = base
        twoNear[4] = 0x11; twoNear[5] = 0x22
        twoNear[14] = 0x33; twoNear[15] = 0x44
        let merged = HIDRequest.differentialFragments(command: 0x3C, previous: base, current: twoNear, activeByteCount: 72, transport: .wireless)
        #expect(merged.count == 1)
        #expect(merged[0].offset == 4)
        #expect(merged[0].length == 12) // bytes 4..<16

        var twoFar = base
        twoFar[0] = 0x01
        twoFar[60] = 0x02
        let split = HIDRequest.differentialFragments(command: 0x3C, previous: base, current: twoFar, activeByteCount: 72, transport: .wireless)
        #expect(split.count == 2)
        #expect(split[0].offset == 0 && split[0].length == 2)
        #expect(split[1].offset == 60 && split[1].length == 2)

        // Backlight ignores trailing 2 bytes (168 active bytes out of 170).
        let keyBase = [UInt8](repeating: 0, count: 170)
        var keyTailOnly = keyBase
        keyTailOnly[168] = 0xFF
        let tailDiff = HIDRequest.differentialFragments(command: 0x2E, previous: keyBase, current: keyTailOnly, activeByteCount: 168, transport: .wireless)
        #expect(tailDiff.isEmpty)

        // Watchdog keepalive fragment sends 2 bytes at offset 0.
        let keepalive = HIDRequest.watchdogKeepaliveFragment(command: 0x3C, payload: single)
        #expect(keepalive?.offset == 0)
        #expect(keepalive?.length == 2)

        // Wireless smoothness tiers and backward-compatible default.
        #expect(YogoTransport.wireless.maxAnimationFPS(includesBacklight: false) == 6.0)
        #expect(YogoTransport.wireless.maxAnimationFPS(includesBacklight: true) == 3.0)
        #expect(YogoTransport.wireless.maxAnimationFPS(includesBacklight: false, wirelessTier: .adaptive) == 20.0)
        #expect(YogoTransport.wireless.maxAnimationFPS(includesBacklight: true, wirelessTier: .adaptive) == 6.0)
        #expect(YogoTransport.wireless.maxAnimationFPS(includesBacklight: false, wirelessTier: .balanced) == 12.0)
        #expect(YogoTransport.wireless.maxAnimationFPS(includesBacklight: true, wirelessTier: .smooth) == 10.0)
        #expect(YogoTransport.wired.maxAnimationFPS(includesBacklight: true, wirelessTier: .conservative) == 30.0)

        // Old AppPreferences JSON without wirelessSmoothnessTier decodes cleanly as .adaptive.
        let legacyJSON = #"{"preferredTransport":"wireless","disturbancePolicy":"dotMatrixWithUrgentBacklight"}"#
        let decodedPrefs = try? JSONDecoder().decode(AppPreferences.self, from: Data(legacyJSON.utf8))
        #expect(decodedPrefs?.wirelessSmoothnessTier == .adaptive)
    }

    @Test("OnboardBacklightSlotStore persists 5 slots, recovers from corruption, and saveBackup prunes old timestamps")
    func backlightSlotsAndBackupRotation() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogopulse-stage2-blslots-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = OnboardBacklightSlotStore(supportDirectoryURL: dir)
        var slots = store.load()
        #expect(slots.count == 5)
        #expect(slots[0].keys == BacklightCalibrationTestPattern.sevenColorKeys())

        slots[2].keys[0] = RGBColor(red: 12, green: 34, blue: 56)
        try store.save(slots)
        let reloaded = store.load()
        #expect(reloaded[2].keys[0] == RGBColor(red: 12, green: 34, blue: 56))

        try Data("not-json".utf8).write(to: store.fileURL, options: .atomic)
        let recovered = store.load()
        #expect(recovered.count == 5)
        #expect(recovered[0].keys == BacklightCalibrationTestPattern.sevenColorKeys())
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("onboard-backlight-slots.corrupt.json").path))

        // Backup rotation retains at most `maxRetained` timestamped files plus latest.json.
        let backupDir = dir.appendingPathComponent("backups", isDirectory: true)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0..<35 {
            let backup = OnboardBinaryBackup(
                createdAt: baseDate.addingTimeInterval(Double(i)),
                transport: .wired,
                firmwareVersion: "1.26",
                command: 0x14,
                originalBytes: [UInt8](repeating: UInt8(i), count: 64),
                reason: "rotation-test"
            )
            _ = try OnboardSettingsCodec.saveBackup(
                backup,
                prefix: "onboard-settings",
                latestFileName: OnboardSettingsCodec.settingsLatestFileName,
                in: backupDir,
                maxRetained: 30
            )
        }
        let entries = try FileManager.default.contentsOfDirectory(atPath: backupDir.path)
        let timestamped = entries.filter { $0.hasPrefix("onboard-settings-") && $0.hasSuffix(".json") }
        #expect(timestamped.count == 30)
        #expect(entries.contains(OnboardSettingsCodec.settingsLatestFileName))
    }

    @Test("WiredPreferredTransportPolicy handles startup fallback, retries, wired priority, manual override and unhealthy wired")
    func wiredPreferredAutoSwitchingPolicy() {
        // Empty available list keeps current.
        #expect(WiredPreferredTransportPolicy.decide(selected: .wired, available: [], manualOverride: nil, isWiredHealthy: true) == .keepCurrent)

        // Startup with only 2.4G online auto-switches to 2.4G with backoff retries.
        #expect(
            WiredPreferredTransportPolicy.decide(selected: .wired, available: [.wireless], manualOverride: nil, isWiredHealthy: true)
                == .probeAndSwitch(target: .wireless, retryDelaysSeconds: WiredPreferredTransportPolicy.wirelessFallbackRetryDelays)
        )

        // Reattaching wired switches back automatically (even without prior fallback memory flag).
        #expect(
            WiredPreferredTransportPolicy.decide(selected: .wireless, available: [.wired, .wireless], manualOverride: nil, isWiredHealthy: true)
                == .probeAndSwitch(target: .wired, retryDelaysSeconds: WiredPreferredTransportPolicy.wiredAttachRetryDelays)
        )

        // Explicit manual override to wireless holds while both are attached.
        #expect(
            WiredPreferredTransportPolicy.decide(selected: .wireless, available: [.wired, .wireless], manualOverride: .wireless, isWiredHealthy: true)
                == .keepCurrent
        )

        // Unhealthy wired with 2.4G online falls back to 2.4G even if wired is still enumerated.
        #expect(
            WiredPreferredTransportPolicy.decide(selected: .wired, available: [.wired, .wireless], manualOverride: nil, isWiredHealthy: false)
                == .probeAndSwitch(target: .wireless, retryDelaysSeconds: WiredPreferredTransportPolicy.wirelessFallbackRetryDelays)
        )

        // Already selected healthy wired keeps current.
        #expect(
            WiredPreferredTransportPolicy.decide(selected: .wired, available: [.wired, .wireless], manualOverride: nil, isWiredHealthy: true)
                == .keepCurrent
        )

        // Unplugged wireless with only wired online switches to wired even if manualOverride was wireless.
        #expect(
            WiredPreferredTransportPolicy.decide(selected: .wireless, available: [.wired], manualOverride: .wireless, isWiredHealthy: true)
                == .probeAndSwitch(target: .wired, retryDelaysSeconds: WiredPreferredTransportPolicy.wiredAttachRetryDelays)
        )
    }

    @Test("OnboardEffectPreviewRenderer.requiresAnimation returns false for static, disabled, custom, and zero-brightness modes")
    func onboardEffectPreviewRequiresAnimationPolicy() throws {
        let base = try YogoOnboardSettings(rawBytes: [UInt8](repeating: 0, count: 64))

        let animated = try base.applying(OnboardSettingsPatch(
            dotMatrixEnabled: true,
            dotMatrixMode: 5,
            dotMatrixBrightness: 128
        ))
        #expect(OnboardEffectPreviewRenderer.requiresAnimation(settings: animated))

        let customStatic = try base.applying(OnboardSettingsPatch(
            dotMatrixEnabled: true,
            dotMatrixMode: 6,
            dotMatrixBrightness: 128
        ))
        #expect(!OnboardEffectPreviewRenderer.requiresAnimation(settings: customStatic))

        let offMode = try base.applying(OnboardSettingsPatch(
            dotMatrixEnabled: true,
            dotMatrixMode: 0xFF,
            dotMatrixBrightness: 128
        ))
        #expect(!OnboardEffectPreviewRenderer.requiresAnimation(settings: offMode))

        let disabled = try base.applying(OnboardSettingsPatch(
            dotMatrixEnabled: false,
            dotMatrixMode: 5,
            dotMatrixBrightness: 128
        ))
        #expect(!OnboardEffectPreviewRenderer.requiresAnimation(settings: disabled))

        let zeroBrightness = try base.applying(OnboardSettingsPatch(
            dotMatrixEnabled: true,
            dotMatrixMode: 5,
            dotMatrixBrightness: 0
        ))
        #expect(!OnboardEffectPreviewRenderer.requiresAnimation(settings: zeroBrightness))
    }
}
