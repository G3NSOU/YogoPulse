import Foundation
import Testing
import YogoCore

@Test func timelineSamplesAndRoundTrips() throws {
    let black = RGBColor(red: 0, green: 0, blue: 0)
    let red = RGBColor(red: 200, green: 0, blue: 0)
    let first = try LightingFrame(pixels: Array(repeating: black, count: 36))
    let second = try LightingFrame(pixels: Array(repeating: red, count: 36))
    let timeline = try LightingAnimation(name: "Test", duration: 2, keyframes: [
        LightingKeyframe(time: 0, frame: first),
        LightingKeyframe(time: 1, frame: second)
    ])
    #expect(try timeline.frame(at: 0).pixels?.first == black)
    #expect(try timeline.frame(at: 0.5).pixels?.first?.red == 100)
    #expect(try timeline.frame(at: 1.5) == second)
    #expect(try timeline.frame(at: 2) == first)
    #expect(try timeline.playback(framesPerSecond: 3, previewDuration: 6).frames.count == 6)
    #expect(try JSONDecoder().decode(LightingAnimation.self, from: JSONEncoder().encode(timeline)) == timeline)
}

@Test func timelineRejectsInvalidGeometryAndNonIncreasingFrames() throws {
    let black = RGBColor(red: 0, green: 0, blue: 0)
    let pixel = try LightingFrame(pixels: Array(repeating: black, count: 36))
    let keys = try LightingFrame(keys: Array(repeating: black, count: 84))
    #expect(throws: LightingAnimationError.inconsistentChannels) {
        try LightingAnimation(name: "Mixed", duration: 1, keyframes: [
            LightingKeyframe(time: 0, frame: pixel), LightingKeyframe(time: 0.5, frame: keys)
        ])
    }
    #expect(throws: LightingAnimationError.invalidKeyframes) {
        try LightingAnimation(name: "Duplicate", duration: 1, keyframes: [
            LightingKeyframe(time: 0, frame: pixel), LightingKeyframe(time: 0, frame: pixel)
        ])
    }
}

@Test func nonLoopingTimelineClampsFinalFrame() throws {
    let black = RGBColor(red: 0, green: 0, blue: 0)
    let red = RGBColor(red: 200, green: 0, blue: 0)
    let first = try LightingFrame(keys: Array(repeating: black, count: 84))
    let last = try LightingFrame(keys: Array(repeating: red, count: 84))
    let timeline = try LightingAnimation(name: "once", duration: 2, loops: false, interpolation: .step,
                                         keyframes: [LightingKeyframe(time: 0, frame: first), LightingKeyframe(time: 1, frame: last)])
    #expect(try timeline.frame(at: 0.5) == first)
    #expect(try timeline.frame(at: 100) == last)
    #expect(try timeline.playback(previewDuration: 4).duration == 2)
}
