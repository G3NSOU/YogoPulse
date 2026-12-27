import Foundation
import Testing
import YogoCore

@Test func unifiedConfigurationRoundTripsAndResolvesGesturesAndScenes() throws {
    let animID = UUID()
    let red = RGBColor(red: 200, green: 0, blue: 0)
    let anim = try LightingAnimation(
        name: "Focus",
        duration: 1,
        keyframes: [LightingKeyframe(time: 0, frame: try LightingFrame(pixels: Array(repeating: red, count: 36)))]
    )
    let savedAnim = SavedLightingAnimation(id: animID, animation: anim, updatedAt: Date(timeIntervalSince1970: 1_797_770_000))

    let singleRule = GestureActionRule(control: .sideUpper, gesture: .singlePress, action: .openApplication(bundleIdentifier: "com.openai.codex"))
    let doubleRule = GestureActionRule(control: .sideUpper, gesture: .doublePress, action: .openApplication(bundleIdentifier: "com.google.antigravity"))
    let longRule = GestureActionRule(control: .sideUpper, gesture: .longPress, action: .switchScene(identifier: "coding"))

    let defaultScene = SceneProfile(id: "default", name: "默认", actionRules: [singleRule, doubleRule, longRule])
    let codingOverride = GestureActionRule(control: .sideUpper, gesture: .singlePress, action: .shortcut(keyCode: 18, modifiers: [.command]))
    let codingScene = SceneProfile(
        id: "coding",
        name: "编码",
        appBundleIdentifiers: ["com.google.antigravity-ide"],
        actionRules: [codingOverride],
        ambientAnimationID: animID
    )

    let trigger = ControlTrigger(control: .sideUpper, trigger: try ActionTrigger(usage: 0x68))
    let config = try YogoConfiguration(
        triggers: [trigger],
        animations: [savedAnim],
        scenes: [defaultScene, codingScene]
    )

    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(YogoConfiguration.self, from: encoder.encode(config))
    #expect(decoded == config)

    #expect(decoded.resolveScene(foregroundBundleID: "com.google.antigravity-ide").id == "coding")
    #expect(decoded.resolveScene(foregroundBundleID: "com.apple.finder").id == "default")
    #expect(decoded.resolveAction(control: .sideUpper, gesture: .singlePress, foregroundBundleID: "com.google.antigravity-ide") == codingOverride)
    #expect(decoded.resolveAction(control: .sideUpper, gesture: .doublePress, foregroundBundleID: "com.google.antigravity-ide") == doubleRule)
    #expect(decoded.resolveAction(control: .sideUpper, gesture: .longPress, foregroundBundleID: nil) == longRule)
}

@Test func unifiedConfigurationRejectsInvalidReferencesAndDuplicates() throws {
    let danglingRef = UUID()
    let badScene = SceneProfile(id: "default", name: "默认", ambientAnimationID: danglingRef)
    #expect(throws: YogoConfigurationError.missingAnimationReference(danglingRef)) {
        try YogoConfiguration(scenes: [badScene])
    }

    let dupA = GestureActionRule(control: .rotaryPress, gesture: .doublePress, action: .switchScene(identifier: "default"))
    let dupB = GestureActionRule(control: .rotaryPress, gesture: .doublePress, action: .openApplication(bundleIdentifier: "com.openai.codex"))
    #expect(throws: YogoConfigurationError.duplicateRule) {
        try YogoConfiguration(scenes: [SceneProfile(id: "default", name: "默认", actionRules: [dupA, dupB])])
    }

    #expect(throws: YogoConfigurationError.emptyScenes) {
        try YogoConfiguration(scenes: [])
    }

    #expect(throws: YogoConfigurationError.missingDefaultScene("missing")) {
        try YogoConfiguration(scenes: [SceneProfile(id: "default", name: "默认")], defaultSceneID: "missing")
    }
}

@Test func storeMigratesLegacyFilesAndBacksUpCorruptConfig() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("yogo-config-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    let legacyActionsURL = tempDir.appendingPathComponent("actions.json")
    let legacyAnimationURL = tempDir.appendingPathComponent("lighting-animation.json")
    let unifiedURL = tempDir.appendingPathComponent("config.json")

    let trigger = ControlTrigger(control: .sideLower, trigger: try ActionTrigger(usage: 0x69))
    let legacyRule = ActionRule(control: .sideLower, action: .openApplication(bundleIdentifier: "com.openai.codex"))
    let legacyActions = try ActionConfiguration(mapping: ActionMapping(rules: [legacyRule]), triggers: [trigger])
    try JSONEncoder().encode(legacyActions).write(to: legacyActionsURL)

    let green = RGBColor(red: 0, green: 180, blue: 0)
    let legacyAnimation = try LightingAnimation(
        name: "Legacy",
        duration: 2,
        keyframes: [LightingKeyframe(time: 0, frame: try LightingFrame(pixels: Array(repeating: green, count: 36)))]
    )
    try JSONEncoder().encode(legacyAnimation).write(to: legacyAnimationURL)

    let store = YogoConfigurationStore(fileURL: unifiedURL)
    let migrated = try store.loadOrMigrate(legacyActionsURL: legacyActionsURL, legacyAnimationURL: legacyAnimationURL)
    #expect(migrated.backedUpCorruptFile == nil)
    #expect(migrated.configuration.triggers == [trigger])
    #expect(migrated.configuration.animations.first?.animation == legacyAnimation)
    #expect(migrated.configuration.resolveAction(control: .sideLower, gesture: .singlePress, foregroundBundleID: nil)?.action == legacyRule.action)

    // Write corrupt JSON and ensure it is backed up safely before falling back.
    try Data("{corrupt".utf8).write(to: unifiedURL)
    let recovered = try store.loadOrMigrate(now: Date(timeIntervalSince1970: 1_797_770_010))
    let backupURL = try #require(recovered.backedUpCorruptFile)
    #expect(FileManager.default.fileExists(atPath: backupURL.path))
    #expect(recovered.configuration == YogoConfiguration.defaultConfiguration())
}

@Test func appPreferencesDefaultsAndLegacyConfigDecodeLosslessly() throws {
    let defaults = AppPreferences()
    #expect(defaults.allowKnobLongPressConfirmation == false)
    #expect(defaults.knobConfirmationKeyCode == 36)
    #expect(defaults.knobConfirmationModifiers.isEmpty)

    // Legacy / live config.json payload lacking M3 knob confirmation preference fields.
    let legacyJSON = """
    {
      "animations": [],
      "defaultSceneID": "default",
      "preferences": {
        "disturbancePolicy": "dotMatrixWithUrgentBacklight",
        "enableAIMonitoring": true,
        "enableInputActions": true,
        "enableInputMethodIndicator": true,
        "enableKnobFeedback": true,
        "enableMultiTaskDashboard": true,
        "launchAtLogin": false,
        "preferredTransport": "wired"
      },
      "scenes": [
        {
          "actionRules": [
            {
              "action": { "openApplication": { "bundleIdentifier": "com.openai.codex" } },
              "control": { "sideUpper": {} },
              "enabled": true,
              "gesture": "singlePress",
              "id": "7B9AAF0B-5F27-45A8-97BF-2B4DE9996BB8",
              "priority": 0,
              "scope": { "global": {} }
            }
          ],
          "appBundleIdentifiers": [],
          "id": "default",
          "name": "默认场景"
        }
      ],
      "triggers": [
        { "control": { "sideUpper": {} }, "trigger": { "usage": 98 } },
        { "control": { "sideLower": {} }, "trigger": { "usage": 89 } },
        { "control": { "rotaryPress": {} }, "trigger": { "usage": 93 } },
        { "control": { "rotaryClockwise": {} }, "trigger": { "usage": 94 } },
        { "control": { "rotaryCounterclockwise": {} }, "trigger": { "usage": 92 } }
      ],
      "version": 1
    }
    """

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(YogoConfiguration.self, from: Data(legacyJSON.utf8))
    #expect(decoded.preferences.preferredTransport == .wired)
    #expect(decoded.preferences.enableInputActions == true)
    #expect(decoded.preferences.enableAIMonitoring == true)
    #expect(decoded.preferences.enableMultiTaskDashboard == true)
    #expect(decoded.preferences.allowKnobLongPressConfirmation == false)
    #expect(decoded.preferences.knobConfirmationKeyCode == 36)
    #expect(decoded.preferences.knobConfirmationModifiers.isEmpty)
    #expect(decoded.triggers.count == 5)
    #expect(decoded.scenes.count == 1)

    // Empty preferences dictionary falls back safely to defaults for all fields.
    let minimalJSON = """
    {
      "animations": [],
      "defaultSceneID": "default",
      "preferences": {},
      "scenes": [
        { "actionRules": [], "appBundleIdentifiers": [], "id": "default", "name": "默认场景" }
      ],
      "triggers": [],
      "version": 1
    }
    """
    let minimal = try decoder.decode(YogoConfiguration.self, from: Data(minimalJSON.utf8))
    #expect(minimal.preferences == AppPreferences())
}

@Test func backlightColorCalibrationClampsAppliesOnlyToKeysAndDecodesLegacyDefaults() throws {
    #expect(BacklightColorCalibration.neutral.isIdentity)
    #expect(!BacklightColorCalibration.blueTranslucentSwitch.isIdentity)
    #expect(BacklightCalibrationPreset.blueTranslucentSwitch.label == "粉孤岛轴")

    // Gains clamp strictly to [0.20, 1.00].
    let extreme = BacklightColorCalibration(preset: .custom, redGain: 5.0, greenGain: 0.01, blueGain: .nan)
    #expect(extreme.redGain == 1.00)
    #expect(extreme.greenGain == 0.20)
    #expect(extreme.blueGain == 1.00)

    // Calibration affects keys (`0x2E`) exclusively; pixels (`0x3C`) stay untouched.
    let pixelColor = RGBColor(red: 255, green: 168, blue: 0)
    let keyColor = RGBColor(red: 255, green: 178, blue: 100)
    let frame = try LightingFrame(
        pixels: Array(repeating: pixelColor, count: 36),
        keys: Array(repeating: keyColor, count: 84)
    )
    let calibrated = BacklightColorCalibration.blueTranslucentSwitch.apply(to: frame)
    #expect(calibrated.pixels == frame.pixels)
    let calibratedKey = try #require(calibrated.keys?.first)
    #expect(calibratedKey.red == 255)
    #expect(calibratedKey.green == 62) // 178 * 0.35 = 62.3 -> 62
    #expect(calibratedKey.blue == 35)  // 100 * 0.35 = 35.0 -> 35

    // User-tuned 7-color calibration (1.00 / 0.35 / 0.35) round-trips within integer rounding (±2).
    let sevenKeys = BacklightCalibrationTestPattern.sevenColorKeys()
    #expect(sevenKeys.count == YogoKeyLayout.keyCount)
    #expect(sevenKeys[0] == RGBColor(red: 255, green: 255, blue: 255))   // R0 White
    #expect(sevenKeys[16] == RGBColor(red: 255, green: 0, blue: 0))      // R1 Red
    #expect(sevenKeys[31] == RGBColor(red: 255, green: 255, blue: 0))    // R2 Yellow
    #expect(sevenKeys[46] == RGBColor(red: 0, green: 255, blue: 0))      // R3 Green
    #expect(sevenKeys[60] == RGBColor(red: 0, green: 255, blue: 255))    // R4 Cyan
    #expect(sevenKeys[74] == RGBColor(red: 0, green: 0, blue: 255))      // R5 Blue
    for idx in BacklightCalibrationTestPattern.rightmostColumnIndices {
        #expect(sevenKeys[idx] == RGBColor(red: 255, green: 0, blue: 255)) // Rightmost Magenta
    }
    let cal = BacklightColorCalibration.blueTranslucentSwitch
    #expect(cal.apply(to: RGBColor(red: 255, green: 255, blue: 255)) == RGBColor(red: 255, green: 89, blue: 89))
    for band in BacklightCalibrationTestPattern.bands {
        let hw = cal.apply(to: band.color)
        let inv = cal.invert(hw)
        #expect(abs(Int(inv.red) - Int(band.color.red)) <= 2)
        #expect(abs(Int(inv.green) - Int(band.color.green)) <= 2)
        #expect(abs(Int(inv.blue) - Int(band.color.blue)) <= 2)
    }

    // Legacy config lacking backlightColorCalibration decodes to `.neutral`.
    let legacyJSON = """
    {
      "animations": [],
      "defaultSceneID": "default",
      "preferences": { "preferredTransport": "wired" },
      "scenes": [
        { "actionRules": [], "appBundleIdentifiers": [], "id": "default", "name": "默认场景" }
      ],
      "triggers": [],
      "version": 1
    }
    """
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(YogoConfiguration.self, from: Data(legacyJSON.utf8))
    #expect(decoded.preferences.backlightColorCalibration == .neutral)
    #expect(decoded.preferences.aiLightingStyle == .default)
}

@Test func aiLightingStyleConfigRoundTripsAndClearsDeletedLibraryBindings() throws {
    let customID = UUID()
    let customAnim = try LightingBuiltInPresets.makeStarterTemplate(name: "AI自定义提醒", includeBacklight: true)
    let saved = SavedLightingAnimation(id: customID, animation: customAnim, updatedAt: Date(timeIntervalSince1970: 1_700_000_000))

    var style = AILightingStyleConfig.default
    style.codexColor = RGBColor(red: 255, green: 80, blue: 220)
    style.matrixLayout = .centeredIcon
    style.workingAnimation = .cometTrail
    style.alertAnimation = .urgentFlash
    style.completionEffect = .leftToRightRipple
    style.customAwaitingAnimationID = customID
    style.customCompletionAnimationID = customID

    let prefs = AppPreferences(aiLightingStyle: style)
    let config = try YogoConfiguration(
        preferences: prefs,
        animations: [saved],
        scenes: [SceneProfile(id: "default", name: "默认场景", ambientAnimationID: customID)],
        defaultSceneID: "default"
    )

    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(YogoConfiguration.self, from: try encoder.encode(config))
    #expect(decoded.preferences.aiLightingStyle == style)

    // Deleting the animation from the library safely clears both scene ambient and AI custom bindings.
    let outcome = try LightingLibrary.deleteAnimation(id: customID, from: decoded)
    #expect(outcome.clearedSceneIDs == ["default"])
    #expect(outcome.configuration.preferences.aiLightingStyle.customAwaitingAnimationID == nil)
    #expect(outcome.configuration.preferences.aiLightingStyle.customCompletionAnimationID == nil)
}

@Test func dotMatrixBrightnessAndShortcutModesMatchAndDecodeLegacyDefaults() throws {
    // 1. Clamping & scaling apply exclusively to 6×6 pixels (`0x3C`), never keys (`0x2E`).
    #expect(DotMatrixBrightness.clamp(-0.5) == 0.0)
    #expect(DotMatrixBrightness.clamp(2.5) == 1.0)
    #expect(DotMatrixBrightness.clamp(.nan) == 1.0)

    let pixelColor = RGBColor(red: 200, green: 100, blue: 50)
    let keyColor = RGBColor(red: 255, green: 80, blue: 20)
    let frame = try LightingFrame(
        pixels: Array(repeating: pixelColor, count: 36),
        keys: Array(repeating: keyColor, count: 84)
    )
    let dimmed = DotMatrixBrightness.apply(0.5, to: frame)
    #expect(dimmed.keys == frame.keys)
    #expect(dimmed.pixels?.first == RGBColor(red: 100, green: 50, blue: 25))

    let zeroed = DotMatrixBrightness.apply(0.0, to: frame)
    #expect(zeroed.keys == frame.keys)
    #expect(zeroed.pixels?.first == RGBColor(red: 0, green: 0, blue: 0))
    #expect(zeroed.pixels?.first?.rgb565 == [0, 0])

    // 1.5 Low brightness (1% / 2%) stays visible in RGB565 without turning neutral white/gray green,
    // while 0% turns off and sub-threshold dark colors remain black.
    let visibleColors: [RGBColor] = [
        RGBColor(red: 255, green: 255, blue: 255),
        RGBColor(red: 180, green: 180, blue: 180),
        RGBColor(red: 255, green: 0, blue: 0),
        RGBColor(red: 0, green: 200, blue: 0),
        RGBColor(red: 180, green: 60, blue: 220),
        RGBColor(red: 0, green: 175, blue: 240),
        RGBColor(red: 255, green: 168, blue: 0)
    ]
    for level in [0.01, 0.02] {
        for c in visibleColors {
            let scaled = DotMatrixBrightness.apply(level, to: c)
            #expect(scaled.rgb565 != [0, 0], "color=\(c) level=\(level) scaled=\(scaled)")
        }
        #expect(DotMatrixBrightness.apply(level, to: RGBColor(red: 255, green: 255, blue: 255)) == RGBColor(red: 8, green: 8, blue: 8))
        #expect(DotMatrixBrightness.apply(level, to: RGBColor(red: 180, green: 180, blue: 180)) == RGBColor(red: 8, green: 8, blue: 8))
    }
    #expect(DotMatrixBrightness.apply(0.01, to: RGBColor(red: 0, green: 0, blue: 0)) == RGBColor(red: 0, green: 0, blue: 0))
    #expect(DotMatrixBrightness.apply(0.01, to: RGBColor(red: 3, green: 2, blue: 3)) == RGBColor(red: 0, green: 0, blue: 0))

    // 2. All 5 shortcut modes match expected inputs.
    let disabled = DotMatrixBrightnessShortcutConfig(mode: .disabled)
    #expect(disabled.match(.systemMediaKey(code: 21, isKeyDown: true)) == .ignore)
    #expect(disabled.match(.keyEvent(keyCode: 120, modifiers: [], isKeyDown: true)) == .ignore)

    let kbOnly = DotMatrixBrightnessShortcutConfig(mode: .systemKeyboardBrightness, step: 0.15)
    #expect(kbOnly.match(.systemMediaKey(code: 21, isKeyDown: true)) == .adjust(delta: 0.15))
    #expect(kbOnly.match(.systemMediaKey(code: 22, isKeyDown: true)) == .adjust(delta: -0.15))
    #expect(kbOnly.match(.systemMediaKey(code: 21, isKeyDown: false)) == .consumeOnly)
    #expect(kbOnly.match(.systemMediaKey(code: 2, isKeyDown: true)) == .ignore)
    #expect(kbOnly.match(.keyEvent(keyCode: 120, modifiers: [], isKeyDown: true)) == .ignore)

    let f1f2 = DotMatrixBrightnessShortcutConfig(mode: .displayBrightnessF1F2, step: 0.10)
    #expect(f1f2.match(.systemMediaKey(code: 2, isKeyDown: true)) == .adjust(delta: 0.10))
    #expect(f1f2.match(.systemMediaKey(code: 3, isKeyDown: true)) == .adjust(delta: -0.10))
    #expect(f1f2.match(.keyEvent(keyCode: 122, modifiers: [], isKeyDown: true)) == .adjust(delta: -0.10))
    #expect(f1f2.match(.keyEvent(keyCode: 120, modifiers: [], isKeyDown: true)) == .adjust(delta: 0.10))
    #expect(f1f2.match(.keyEvent(keyCode: 120, modifiers: [.command], isKeyDown: true)) == .ignore)
    #expect(f1f2.match(.systemMediaKey(code: 21, isKeyDown: true)) == .ignore)

    let both = DotMatrixBrightnessShortcutConfig(mode: .bothSystemBrightnessKeys, step: 0.10)
    #expect(both.match(.systemMediaKey(code: 21, isKeyDown: true)) == .adjust(delta: 0.10))
    #expect(both.match(.systemMediaKey(code: 3, isKeyDown: true)) == .adjust(delta: -0.10))
    #expect(both.match(.keyEvent(keyCode: 122, modifiers: [], isKeyDown: true)) == .adjust(delta: -0.10))

    let custom = DotMatrixBrightnessShortcutConfig(
        mode: .customShortcut,
        decreaseKeyCode: 33,
        increaseKeyCode: 30,
        modifiers: [.option, .shift],
        step: 0.20
    )
    #expect(custom.match(.keyEvent(keyCode: 33, modifiers: [.option, .shift], isKeyDown: true)) == .adjust(delta: -0.20))
    #expect(custom.match(.keyEvent(keyCode: 30, modifiers: [.option, .shift], isKeyDown: true)) == .adjust(delta: 0.20))
    #expect(custom.match(.keyEvent(keyCode: 30, modifiers: [.option, .shift], isKeyDown: false)) == .consumeOnly)
    #expect(custom.match(.keyEvent(keyCode: 30, modifiers: [.option], isKeyDown: true)) == .ignore)

    // 3. Round-trip centeredRippleCustomColor, dotMatrixBrightness, dotMatrixBrightnessShortcut, and action rule.
    var style = AILightingStyleConfig.default
    style.centeredRippleCustomColor = RGBColor(red: 255, green: 120, blue: 40)
    let prefs = AppPreferences(
        aiLightingStyle: style,
        dotMatrixBrightness: 0.45,
        dotMatrixBrightnessShortcut: custom
    )
    let brightnessRule = GestureActionRule(
        control: .rotaryClockwise,
        gesture: .singlePress,
        action: .adjustDotMatrixBrightness(delta: 0.10)
    )
    let config = try YogoConfiguration(
        preferences: prefs,
        scenes: [SceneProfile(id: "default", name: "默认场景", actionRules: [brightnessRule])]
    )
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(YogoConfiguration.self, from: encoder.encode(config))
    #expect(decoded.preferences.dotMatrixBrightness == 0.45)
    #expect(decoded.preferences.dotMatrixBrightnessShortcut == custom)
    #expect(decoded.preferences.aiLightingStyle.centeredRippleCustomColor == RGBColor(red: 255, green: 120, blue: 40))
    #expect(decoded.scenes.first?.actionRules.first?.action == .adjustDotMatrixBrightness(delta: 0.10))

    // 4. Legacy config lacking new brightness fields decodes cleanly to safe defaults.
    let legacyJSON = """
    {
      "animations": [],
      "defaultSceneID": "default",
      "preferences": { "preferredTransport": "wired" },
      "scenes": [
        { "actionRules": [], "appBundleIdentifiers": [], "id": "default", "name": "默认场景" }
      ],
      "triggers": [],
      "version": 1
    }
    """
    let legacy = try decoder.decode(YogoConfiguration.self, from: Data(legacyJSON.utf8))
    #expect(legacy.preferences.dotMatrixBrightness == 1.0)
    #expect(legacy.preferences.dotMatrixBrightnessShortcut == .default)
    #expect(legacy.preferences.aiLightingStyle.centeredRippleCustomColor == nil)
    #expect(legacy.preferences.hasCompletedOnboarding == false)
}

@Test func onboardingPreferenceDefaultsFalseAndRoundTrips() throws {
    let defaultPrefs = AppPreferences()
    #expect(defaultPrefs.hasCompletedOnboarding == false)

    let encoder = JSONEncoder()
    let decoder = JSONDecoder()

    let legacyPrefsJSON = """
    { "preferredTransport": "wireless" }
    """
    let decodedLegacy = try decoder.decode(AppPreferences.self, from: Data(legacyPrefsJSON.utf8))
    #expect(decodedLegacy.hasCompletedOnboarding == false)

    var completedPrefs = AppPreferences()
    completedPrefs.hasCompletedOnboarding = true
    completedPrefs.keyboardVisualStyle = .schematic2D
    completedPrefs.enable3DDotMatrixCloseUp = false
    let roundTripped = try decoder.decode(AppPreferences.self, from: encoder.encode(completedPrefs))
    #expect(roundTripped.hasCompletedOnboarding == true)
    #expect(roundTripped.keyboardVisualStyle == .schematic2D)
    #expect(roundTripped.enable3DDotMatrixCloseUp == false)
    #expect(decodedLegacy.keyboardVisualStyle == .realistic)
    #expect(decodedLegacy.enable3DDotMatrixCloseUp == true)
    #expect(KeyboardVisualStyle.realistic.label == "实景键盘")
    #expect(KeyboardVisualStyle.schematic2D.label == "2D 示意图")
}
