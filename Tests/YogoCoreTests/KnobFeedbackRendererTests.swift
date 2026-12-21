import Testing
import YogoCore

@Test func knobFeedbackAlwaysProducesPixelsOnlyFrame() throws {
    let cases: [KnobFeedbackKind] = [
        .volume(level: 0.0, muted: false),
        .volume(level: 0.5, muted: false),
        .volume(level: 1.0, muted: false),
        .volume(level: 0.4, muted: true),
        .volume(level: .nan, muted: false),
        .volume(level: 5.0, muted: false),
        .brightness(level: 0.0),
        .brightness(level: 0.75),
        .brightness(level: -2.0),
        .step(clockwise: true),
        .step(clockwise: false)
    ]

    for kind in cases {
        let frame = try KnobFeedbackRenderer.frame(for: kind)
        #expect(frame.pixels?.count == 36)
        #expect(frame.keys == nil)
    }

    let low = try KnobFeedbackRenderer.frame(for: .volume(level: 0.1, muted: false))
    let high = try KnobFeedbackRenderer.frame(for: .volume(level: 0.9, muted: false))
    let muted = try KnobFeedbackRenderer.frame(for: .volume(level: 0.9, muted: true))
    let cw = try KnobFeedbackRenderer.frame(for: .step(clockwise: true))
    let ccw = try KnobFeedbackRenderer.frame(for: .step(clockwise: false))

    #expect(low != high)
    #expect(high != muted)
    #expect(cw != ccw)
}
