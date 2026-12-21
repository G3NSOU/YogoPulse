import Foundation

/// Selects which physical lighting channels an AI state preset populates.
public enum AILightingChannelMode: String, CaseIterable, Codable, Sendable {
    case both
    case pixelsOnly
    case keysOnly
}

/// Deterministic, persisted-compatible lighting animation presets for AI task
/// lifecycle states. Reuses `LightingAnimation` and `LightingFrame` contracts
/// (36 dot-matrix pixels / 84 per-key LEDs) without touching HID APIs.
public enum AILightingPresetLibrary {
    private static let pixelCount = 36
    private static let keyCount = 84
    private static let black = RGBColor(red: 0, green: 0, blue: 0)

    /// Returns a scene identifier compatible with `KeyboardAction.switchScene(identifier:)`.
    /// `nil` represents the idle state (`"ai.idle"`).
    public static func sceneIdentifier(for state: AITaskState?, source: AIEventSource? = nil) -> String {
        guard let state else { return "ai.idle" }
        if let source {
            return "ai.\(state.rawValue).\(source.rawValue)"
        }
        return "ai.\(state.rawValue)"
    }

    /// Returns the lighting animation preset for a given state and optional source.
    /// `nil` and `.cancelled` return `nil`, signaling the controller to stop streaming
    /// and restore the keyboard's original lighting configuration.
    public static func animation(
        for state: AITaskState?,
        source: AIEventSource? = nil,
        channels: AILightingChannelMode = .both
    ) throws -> LightingAnimation? {
        guard let state else { return nil }
        switch state {
        case .cancelled:
            return nil
        case .working:
            return try workingAnimation(source: source, channels: channels)
        case .awaitingUser:
            return try awaitingUserAnimation(source: source, channels: channels)
        case .completed:
            return try completedAnimation(source: source, channels: channels)
        case .failed:
            return try failedAnimation(source: source, channels: channels)
        }
    }

    /// Maps the prominent task returned by `AITaskAggregator.prominentTask(now:)`
    /// to its corresponding preset animation (`nil` restores hardware lighting).
    public static func animation(
        for event: AIEvent?,
        channels: AILightingChannelMode = .both
    ) throws -> LightingAnimation? {
        try animation(for: event?.state, source: event?.task.source, channels: channels)
    }

    /// Single playback entry for device and task views. Idle or cancelled states
    /// request restoration rather than producing a second set of patterns.
    public static func playback(for event: AIEvent, previewDuration: TimeInterval = 6,
                                channels: AILightingChannelMode = .both) throws -> LightingPlayback? {
        try animation(for: event, channels: channels)?.playback(previewDuration: previewDuration)
    }

    /// Resolves a scene identifier (`"ai.idle"`, `"ai.working"`, `"ai.working.codex"`, etc.)
    /// back into its preset animation. Unknown identifiers return `nil`.
    public static func animation(
        forSceneIdentifier identifier: String,
        channels: AILightingChannelMode = .both
    ) throws -> LightingAnimation? {
        let parts = identifier.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".").map(String.init)
        guard parts.count >= 2, parts[0] == "ai" else { return nil }
        if parts[1] == "idle" { return nil }
        guard let state = AITaskState(rawValue: parts[1]) else { return nil }
        let source: AIEventSource?
        if parts.count == 2 {
            source = nil
        } else if parts.count == 3, let parsed = AIEventSource(rawValue: parts[2]) {
            source = parsed
        } else {
            return nil
        }
        return try animation(for: state, source: source, channels: channels)
    }

    // MARK: - Presets

    private static func workingAnimation(
        source: AIEventSource?,
        channels: AILightingChannelMode
    ) throws -> LightingAnimation {
        let accent: RGBColor
        switch source {
        case .codex:
            accent = RGBColor(red: 0, green: 190, blue: 150) // teal-green
        case .antigravity:
            accent = RGBColor(red: 40, green: 140, blue: 220) // cyan-blue
        case .custom:
            accent = RGBColor(red: 170, green: 90, blue: 240) // violet
        case nil:
            accent = RGBColor(red: 0, green: 165, blue: 200) // neutral cyan
        }
        let dim = scaled(accent, by: 0.25)
        let keyLowFactor = 0.18
        let keyHighFactor = 0.45

        // Outer ring in clockwise order on the 6x6 matrix.
        let ring = [0, 1, 2, 3, 4, 5, 11, 17, 23, 29, 35, 34, 33, 32, 31, 30, 24, 18, 12, 6]
        let totalDuration: TimeInterval = 2.0
        let stepDuration = totalDuration / Double(ring.count)
        let presetName = sceneIdentifier(for: .working, source: source)
        let glyph: [Int]
        switch source {
        case .codex: glyph = [8, 9, 13, 19, 26, 27] // compact C
        case .antigravity: glyph = [9, 14, 15, 16, 20, 21, 22, 27] // compact star
        case .custom: glyph = [9, 14, 15, 20, 21, 26] // compact diamond
        case nil: glyph = []
        }
        // Include an explicit closing keyframe at t == duration matching t == 0
        // so looping playback glides continuously without stalling at cycle end.
        let keyframes = try (0...ring.count).map { step in
            let time = step == ring.count ? totalDuration : Double(step) * stepDuration
            var pixels = Array(repeating: black, count: pixelCount)
            for idx in ring {
                pixels[idx] = dim
            }
            let head = step % ring.count
            for trail in 0..<4 {
                let ringIdx = ring[(head + ring.count - trail) % ring.count]
                let factor = trail == 0 ? 1.0 : max(0.35, 1.0 - Double(trail) * 0.22)
                pixels[ringIdx] = scaled(accent, by: factor)
            }
            // Preserve a source-specific glyph within the moving perimeter.
            for index in glyph { pixels[index] = accent }
            let phase = Double(head) / Double(ring.count)
            let breath = 0.5 - 0.5 * cos(phase * 2.0 * .pi)
            let keyColor = scaled(accent, by: keyLowFactor + (keyHighFactor - keyLowFactor) * breath)
            let keys = Array(repeating: keyColor, count: keyCount)
            return LightingKeyframe(
                id: keyframeID(state: .working, source: source, channels: channels, index: step),
                time: time,
                frame: try makeFrame(pixels: pixels, keys: keys, channels: channels)
            )
        }
        return try LightingAnimation(
            name: presetName,
            duration: totalDuration,
            loops: true,
            interpolation: .linear,
            keyframes: keyframes
        )
    }

    private static func awaitingUserAnimation(
        source: AIEventSource?,
        channels: AILightingChannelMode
    ) throws -> LightingAnimation {
        let amber = RGBColor(red: 255, green: 168, blue: 0)
        let warmDim = scaled(amber, by: 0.22)
        let warmHigh = scaled(amber, by: 0.72)

        // 6x6 exclamation mark '!'
        let exclamation: Set<Int> = [2, 3, 8, 9, 14, 15, 20, 21, 32, 33]
        let highPixels = patternPixels(indices: exclamation, on: amber, off: black)
        let lowPixels = patternPixels(indices: exclamation, on: warmDim, off: black)

        let keyframes = try [
            LightingKeyframe(
                id: keyframeID(state: .awaitingUser, source: source, channels: channels, index: 0),
                time: 0.0,
                frame: makeFrame(pixels: highPixels, keys: Array(repeating: warmHigh, count: keyCount), channels: channels)
            ),
            LightingKeyframe(
                id: keyframeID(state: .awaitingUser, source: source, channels: channels, index: 1),
                time: 0.75,
                frame: makeFrame(pixels: lowPixels, keys: Array(repeating: warmDim, count: keyCount), channels: channels)
            ),
            LightingKeyframe(
                id: keyframeID(state: .awaitingUser, source: source, channels: channels, index: 2),
                time: 1.5,
                frame: makeFrame(pixels: highPixels, keys: Array(repeating: warmHigh, count: keyCount), channels: channels)
            )
        ]
        return try LightingAnimation(
            name: sceneIdentifier(for: .awaitingUser, source: source),
            duration: 1.5,
            loops: true,
            interpolation: .linear,
            keyframes: keyframes
        )
    }

    private static func completedAnimation(
        source: AIEventSource?,
        channels: AILightingChannelMode
    ) throws -> LightingAnimation {
        let green = RGBColor(red: 0, green: 210, blue: 95)
        let softGreen = scaled(green, by: 0.25)
        let flashGreen = scaled(green, by: 0.60)

        // Crisp centered check mark '✓' on the 6x6 grid.
        let checkmark: Set<Int> = [11, 16, 21, 26, 19, 12]
        let litPixels = patternPixels(indices: checkmark, on: green, off: black)
        let dimPixels = patternPixels(indices: checkmark, on: softGreen, off: black)

        let keyframes = try [
            LightingKeyframe(
                id: keyframeID(state: .completed, source: source, channels: channels, index: 0),
                time: 0.0,
                frame: makeFrame(pixels: dimPixels, keys: Array(repeating: softGreen, count: keyCount), channels: channels)
            ),
            LightingKeyframe(
                id: keyframeID(state: .completed, source: source, channels: channels, index: 1),
                time: 0.4,
                frame: makeFrame(pixels: litPixels, keys: Array(repeating: flashGreen, count: keyCount), channels: channels)
            ),
            LightingKeyframe(
                id: keyframeID(state: .completed, source: source, channels: channels, index: 2),
                time: 1.2,
                frame: makeFrame(pixels: litPixels, keys: Array(repeating: softGreen, count: keyCount), channels: channels)
            ),
            LightingKeyframe(
                id: keyframeID(state: .completed, source: source, channels: channels, index: 3),
                time: 2.0,
                frame: makeFrame(pixels: litPixels, keys: Array(repeating: black, count: keyCount), channels: channels)
            )
        ]
        return try LightingAnimation(
            name: sceneIdentifier(for: .completed, source: source),
            duration: 2.0,
            loops: false,
            interpolation: .linear,
            keyframes: keyframes
        )
    }

    private static func failedAnimation(
        source: AIEventSource?,
        channels: AILightingChannelMode
    ) throws -> LightingAnimation {
        let red = RGBColor(red: 235, green: 32, blue: 32)
        let dimRed = scaled(red, by: 0.20)
        let keyAlert = scaled(red, by: 0.62)

        // 6x6 cross '×'
        let cross: Set<Int> = [0, 5, 7, 10, 14, 15, 20, 21, 25, 28, 30, 35]
        let brightPixels = patternPixels(indices: cross, on: red, off: black)
        let dimPixels = patternPixels(indices: cross, on: dimRed, off: black)

        let keyframes = try [
            LightingKeyframe(
                id: keyframeID(state: .failed, source: source, channels: channels, index: 0),
                time: 0.0,
                frame: makeFrame(pixels: brightPixels, keys: Array(repeating: keyAlert, count: keyCount), channels: channels)
            ),
            LightingKeyframe(
                id: keyframeID(state: .failed, source: source, channels: channels, index: 1),
                time: 0.6,
                frame: makeFrame(pixels: dimPixels, keys: Array(repeating: dimRed, count: keyCount), channels: channels)
            ),
            LightingKeyframe(
                id: keyframeID(state: .failed, source: source, channels: channels, index: 2),
                time: 1.2,
                frame: makeFrame(pixels: brightPixels, keys: Array(repeating: keyAlert, count: keyCount), channels: channels)
            )
        ]
        return try LightingAnimation(
            name: sceneIdentifier(for: .failed, source: source),
            duration: 1.2,
            loops: true,
            interpolation: .linear,
            keyframes: keyframes
        )
    }

    // MARK: - Helpers

    private static func keyframeID(
        state: AITaskState,
        source: AIEventSource?,
        channels: AILightingChannelMode,
        index: Int
    ) -> UUID {
        let stateCode: UInt8
        switch state {
        case .working: stateCode = 1
        case .awaitingUser: stateCode = 2
        case .completed: stateCode = 3
        case .failed: stateCode = 4
        case .cancelled: stateCode = 5
        }
        let sourceCode: UInt8
        switch source {
        case nil: sourceCode = 0
        case .codex: sourceCode = 1
        case .antigravity: sourceCode = 2
        case .custom: sourceCode = 3
        }
        let channelCode: UInt8
        switch channels {
        case .both: channelCode = 0
        case .pixelsOnly: channelCode = 1
        case .keysOnly: channelCode = 2
        }
        return UUID(uuid: (
            0x59, 0x4F, 0x47, 0x4F, 0x41, 0x49, 0x00, 0x01,
            stateCode, sourceCode, channelCode, 0x00,
            0x00, 0x00, 0x00, UInt8(truncatingIfNeeded: index)
        ))
    }

    private static func makeFrame(
        pixels: [RGBColor],
        keys: [RGBColor],
        channels: AILightingChannelMode
    ) throws -> LightingFrame {
        switch channels {
        case .both:
            return try LightingFrame(pixels: pixels, keys: keys)
        case .pixelsOnly:
            return try LightingFrame(pixels: pixels, keys: nil)
        case .keysOnly:
            return try LightingFrame(pixels: nil, keys: keys)
        }
    }

    private static func patternPixels(indices: Set<Int>, on: RGBColor, off: RGBColor) -> [RGBColor] {
        (0..<pixelCount).map { indices.contains($0) ? on : off }
    }

    private static func scaled(_ color: RGBColor, by factor: Double) -> RGBColor {
        let clamped = min(1, max(0, factor))
        return RGBColor(
            red: UInt8((Double(color.red) * clamped).rounded()),
            green: UInt8((Double(color.green) * clamped).rounded()),
            blue: UInt8((Double(color.blue) * clamped).rounded())
        )
    }
}
