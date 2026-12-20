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
