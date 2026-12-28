import Foundation
import Testing
import YogoCore

@Test func actionMappingRoundTripsAndResolvesContext() throws {
    let global = ActionRule(control: .sideUpper, action: .openApplication(bundleIdentifier: "com.openai.codex"), priority: 100)
    let context = ActionRule(control: .sideUpper, scope: .application(bundleIdentifier: "com.google.antigravity"),
                             action: .switchScene(identifier: "editing"))
    let disabled = ActionRule(control: .sideUpper, scope: context.scope, action: .switchScene(identifier: "disabled"),
                              priority: 10, enabled: false)
    let mapping = try ActionMapping(rules: [global, context, disabled])
    let encoded = try JSONEncoder().encode(mapping)
    let decoded = try JSONDecoder().decode(ActionMapping.self, from: encoded)
    #expect(decoded == mapping)
    #expect(decoded.resolve(control: .sideUpper, foregroundBundleID: "com.google.antigravity") == context)
    #expect(decoded.resolve(control: .sideUpper, foregroundBundleID: "com.apple.finder") == global)
    #expect(decoded.resolve(control: .rotaryPress, foregroundBundleID: nil) == nil)
}

@Test func rejectsAmbiguousRulesAndEmptyTargets() throws {
    let first = ActionRule(control: .rotaryPress, action: .openApplication(bundleIdentifier: "com.openai.codex"))
    let second = ActionRule(control: .rotaryPress, action: .switchScene(identifier: "work"))
    #expect(throws: ActionMappingError.duplicateRule) { try ActionMapping(rules: [first, second]) }
    let empty = ActionRule(control: .sideLower, action: .openApplication(bundleIdentifier: " "))
    #expect(throws: ActionMappingError.invalidIdentifier) { try ActionMapping(rules: [empty]) }
}

@Test func learnedTriggersResolveOnlyDedicatedFunctionKeys() throws {
    let trigger = try ActionTrigger(usage: 0x68)
    #expect(trigger.label == "F13")
    #expect(throws: ActionMappingError.unsupportedTrigger) { try ActionTrigger(usage: 0x04) }
    let rule = ActionRule(control: .sideUpper, action: .openApplication(bundleIdentifier: "com.openai.codex"))
    let binding = ControlTrigger(control: .sideUpper, trigger: trigger)
    let mapping = try ActionMapping(rules: [rule])
    let configuration = try ActionConfiguration(mapping: mapping, triggers: [binding])
    let restored = try JSONDecoder().decode(ActionConfiguration.self, from: JSONEncoder().encode(configuration))
    #expect(restored.resolve(trigger: trigger, foregroundBundleID: nil) == rule)
    #expect(throws: ActionMappingError.duplicateRule) {
        try ActionConfiguration(mapping: mapping, triggers: [binding, ControlTrigger(control: .sideLower, trigger: trigger)])
    }
}

@Test func keypadAndWindowsSpecialKeysAreSupportedWhileOrdinaryKeysAreRejected() throws {
    let expected: [(UInt16, String, UInt16?)] = [
        (0x59, "Num 1", 0x53),
        (0x62, "Num 0", 0x52),
        (0x57, "Num +", 0x45),
        (0x58, "Num Enter", 0x4C),
        (0x53, "NumLock", 0x47),
        (0x67, "Num =", 0x51),
        (0x46, "PrintScreen", nil),
        (0x49, "Insert", nil),
        (0x65, "Menu", nil),
        (0x47, "ScrollLock", 0x6B),
        (0x48, "Pause", 0x71),
        (0x68, "F13", 0x69),
        (0x69, "F14", 0x6B),
        (0x6A, "F15", 0x71),
        (0x6B, "F16", 0x6A),
        (0x6C, "F17", 0x40),
        (0x6D, "F18", 0x4F),
        (0x6E, "F19", 0x50),
        (0x6F, "F20", 0x5A)
    ]

    for (usage, label, suppressedKeyCode) in expected {
        let trigger = try ActionTrigger(usage: usage)
        #expect(trigger.label == label)
        #expect(trigger.macOSVirtualKeyCodeToSuppress == suppressedKeyCode)
    }

    #expect((try ActionTrigger(usage: 0x59)).isLegacyNumpadTrigger == true)
    #expect((try ActionTrigger(usage: 0x62)).isLegacyNumpadTrigger == true)
    #expect((try ActionTrigger(usage: 0x6B)).isLegacyNumpadTrigger == false)

    let rejected: [UInt16] = [0x04, 0x1E, 0x28, 0x2C, 0x3A, 0x45]
    for usage in rejected {
        #expect(throws: ActionMappingError.unsupportedTrigger) {
            try ActionTrigger(usage: usage)
        }
    }

    let numpadTrigger = ControlTrigger(control: .sideUpper, trigger: try ActionTrigger(usage: 0x59))
    let decoded = try JSONDecoder().decode(ControlTrigger.self, from: JSONEncoder().encode(numpadTrigger))
    #expect(decoded == numpadTrigger)
    #expect(decoded.trigger.label == "Num 1")
}
