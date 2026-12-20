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
