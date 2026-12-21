import Foundation
import Testing
import YogoCore

@Test func compositorArbitratesLayerPriorityAndExpiry() throws {
    let now = Date(timeIntervalSince1970: 1_797_770_000)
    let cyan = RGBColor(red: 0, green: 180, blue: 220)
    let green = RGBColor(red: 0, green: 200, blue: 80)
    let amber = RGBColor(red: 255, green: 170, blue: 0)
    let red = RGBColor(red: 240, green: 30, blue: 30)

    let ambient = try LightingFrame(pixels: Array(repeating: green, count: 36), keys: Array(repeating: green, count: 84))
    let working = try LightingFrame(pixels: Array(repeating: cyan, count: 36), keys: Array(repeating: cyan, count: 84))
    let feedback = try LightingFrame(pixels: Array(repeating: amber, count: 36))
    let urgent = try LightingFrame(pixels: Array(repeating: red, count: 36), keys: Array(repeating: red, count: 84))

    var stack = LightingLayerStack(policy: .dotMatrixWithUrgentBacklight)
    stack.upsert(LightingLayer(id: "scene", priority: .sceneAmbient, frame: ambient))
    stack.upsert(LightingLayer(id: "ai", priority: .aiWorking, frame: working))

    // Plan A: aiWorking wins dot matrix; backlight falls back to explicit sceneAmbient (not aiWorking).
    let baseResult = stack.composite(at: now)
    #expect(baseResult.activePixelLayerID == "ai")
    #expect(baseResult.activeKeyLayerID == "scene")
    #expect(baseResult.frame?.pixels?.first == cyan)
    #expect(baseResult.frame?.keys?.first == green)

    // Transient feedback overrides pixels while preserving backlight rule.
    stack.upsert(LightingLayer(id: "knob", priority: .transientFeedback, frame: feedback, expiresAt: now.addingTimeInterval(1)))
    let knobResult = stack.composite(at: now)
    #expect(knobResult.activePixelLayerID == "knob")
    #expect(knobResult.activeKeyLayerID == "scene")

    // Urgent alert takes over both channels.
    stack.upsert(LightingLayer(id: "alert", priority: .urgentAlert, frame: urgent, expiresAt: now.addingTimeInterval(2)))
    let alertResult = stack.composite(at: now)
    #expect(alertResult.activePixelLayerID == "alert")
    #expect(alertResult.activeKeyLayerID == "alert")

    // After expiration, pruning falls back cleanly to ai + scene.
    let removed = stack.pruneExpired(at: now.addingTimeInterval(3))
    #expect(removed == ["alert", "knob"])
    let afterExpiry = stack.composite(at: now.addingTimeInterval(3))
    #expect(afterExpiry.activePixelLayerID == "ai")
    #expect(afterExpiry.activeKeyLayerID == "scene")

    stack.removeAll()
    #expect(stack.composite(at: now.addingTimeInterval(3)).isIdle)
}

@Test func disturbancePoliciesControlBacklightEligibility() throws {
    let blue = RGBColor(red: 0, green: 80, blue: 220)
    let bothFrame = try LightingFrame(pixels: Array(repeating: blue, count: 36), keys: Array(repeating: blue, count: 84))
    let now = Date(timeIntervalSince1970: 1_797_770_000)

    var planA = LightingLayerStack(policy: .dotMatrixWithUrgentBacklight)
    planA.upsert(LightingLayer(id: "ai-work", priority: .aiWorking, frame: bothFrame))
    let planAResult = planA.composite(at: now)
    #expect(planAResult.frame?.pixels != nil)
    #expect(planAResult.frame?.keys == nil)

    var both = LightingLayerStack(policy: .bothChannels)
    both.upsert(LightingLayer(id: "ai-work", priority: .aiWorking, frame: bothFrame))
    #expect(both.composite(at: now).frame?.keys != nil)

    var pixelsOnly = LightingLayerStack(policy: .pixelsOnly)
    pixelsOnly.upsert(LightingLayer(id: "alert", priority: .urgentAlert, frame: bothFrame))
    let pixelsOnlyResult = pixelsOnly.composite(at: now)
    #expect(pixelsOnlyResult.frame?.pixels != nil)
    #expect(pixelsOnlyResult.frame?.keys == nil)

    // aiCompletion backlight policy and priority ordering
    let ambientFrame = try LightingFrame(keys: Array(repeating: RGBColor(red: 1, green: 2, blue: 3), count: 84))
    let completionFrame = try LightingFrame(keys: Array(repeating: RGBColor(red: 0, green: 235, blue: 175), count: 84))
    let previewFrame = try LightingFrame(keys: Array(repeating: RGBColor(red: 255, green: 255, blue: 255), count: 84))
    let alertFrame = try LightingFrame(keys: Array(repeating: RGBColor(red: 235, green: 32, blue: 32), count: 84))

    #expect(LightingDisturbancePolicy.dotMatrixWithUrgentBacklight.allowsBacklight(for: .aiCompletion))
    #expect(LightingDisturbancePolicy.bothChannels.allowsBacklight(for: .aiCompletion))
    #expect(!LightingDisturbancePolicy.pixelsOnly.allowsBacklight(for: .aiCompletion))

    var completionStack = LightingLayerStack(policy: .dotMatrixWithUrgentBacklight)
    completionStack.upsert(LightingLayer(id: "scene", priority: .sceneAmbient, frame: ambientFrame))
    completionStack.upsert(LightingLayer(id: "done", priority: .aiCompletion, frame: completionFrame))
    #expect(completionStack.composite(at: now).activeKeyLayerID == "done")

    completionStack.upsert(LightingLayer(id: "preview", priority: .manualPreview, frame: previewFrame))
    #expect(completionStack.composite(at: now).activeKeyLayerID == "preview")

    completionStack.upsert(LightingLayer(id: "urgent", priority: .urgentAlert, frame: alertFrame))
    #expect(completionStack.composite(at: now).activeKeyLayerID == "urgent")

    var pixelsOnlyCompletion = LightingLayerStack(policy: .pixelsOnly)
    pixelsOnlyCompletion.upsert(LightingLayer(id: "done", priority: .aiCompletion, frame: completionFrame))
    #expect(pixelsOnlyCompletion.composite(at: now).activeKeyLayerID == nil)
}
