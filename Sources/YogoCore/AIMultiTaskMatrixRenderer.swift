import Foundation

/// Deterministic 6×6 multi-task dot-matrix renderer and urgent backlight alert
/// animation builder for `AIMonitorService` and the Verification UI preview.
public enum AIMultiTaskMatrixRenderer {
    public static let rows = 6
    public static let columns = 6
    public static let pixelCount = 36
    public static let keyCount = 84
    public static let animationDuration: TimeInterval = 1.6
    public static let defaultAnimationFPS: Double = 5.0

    private static let black = RGBColor(red: 0, green: 0, blue: 0)
    private static let white = RGBColor(red: 255, green: 255, blue: 255)
    private static let amber = RGBColor(red: 255, green: 168, blue: 0)
    private static let red = RGBColor(red: 235, green: 32, blue: 32)
    private static let green = RGBColor(red: 0, green: 210, blue: 95)
    private static let slate = RGBColor(red: 55, green: 60, blue: 70)

    public static func sourceColor(for source: AIEventSource) -> RGBColor {
        switch source {
        case .codex:
            RGBColor(red: 190, green: 30, blue: 255) // vivid purple
        case .antigravity:
            RGBColor(red: 0, green: 110, blue: 255) // pure vivid blue
        case .custom:
            RGBColor(red: 0, green: 215, blue: 175) // vivid teal-cyan
        }
    }

    /// Returns the 6-row slice currently visible on the 6×6 matrix, shifting
    /// the viewport window downward whenever `focusedTaskID` sits at index `>= 6`.
    public static func displayedTasks(
        from tasks: [AIEvent],
        focusedTaskID: AITaskID?
    ) -> [AIEvent] {
        guard !tasks.isEmpty else { return [] }
        guard tasks.count > rows else { return tasks }
        if let focusedTaskID,
           let focusedIndex = tasks.firstIndex(where: { $0.task == focusedTaskID }),
           focusedIndex >= rows {
            let start = focusedIndex - (rows - 1)
            return Array(tasks[start..<(start + rows)])
        }
        return Array(tasks.prefix(rows))
    }

    /// Returns `true` when at least one displayed row requires animated playback
    /// (`.working` runner dot or unacknowledged `.awaitingUser` / `.failed` pulse).
    public static func requiresAnimation(
        tasks: [AIEvent],
        focusedTaskID: AITaskID?,
        acknowledgedEventIDs: [AITaskID: String]
    ) -> Bool {
        let displayed = displayedTasks(from: tasks, focusedTaskID: focusedTaskID)
        return displayed.contains { event in
            switch event.state {
            case .working:
                return true
            case .awaitingUser, .failed:
                return acknowledgedEventIDs[event.task] != event.id
            case .completed, .cancelled:
                return false
            }
        }
    }

    /// Renders a single deterministic `pixels`-only 6×6 `LightingFrame` (`keys: nil`)
    /// at animation time `phase` (seconds). Returns `nil` when `tasks` is empty.
    public static func frame(
        tasks: [AIEvent],
        focusedTaskID: AITaskID? = nil,
        acknowledgedEventIDs: [AITaskID: String] = [:],
        phase: TimeInterval = 0
    ) -> LightingFrame? {
        let displayed = displayedTasks(from: tasks, focusedTaskID: focusedTaskID)
        guard !displayed.isEmpty else { return nil }

        let wrappedPhase = normalizedPhase(phase)
        let stepInterval = animationDuration / 8.0 // 0.2s per step -> 8 steps per 1.6s cycle
        let step = Int(floor((wrappedPhase + 1e-9) / stepInterval)) % 8
        let activeWorkingCol = 1 + (step % 4)
        let pulse = 0.5 + 0.5 * cos((wrappedPhase / animationDuration) * 2.0 * .pi)

        var pixels = [RGBColor](repeating: black, count: pixelCount)

        for (row, event) in displayed.enumerated() {
            let rowStart = row * columns
            let isFocused = (event.task == focusedTaskID)
            let isAcknowledged = (acknowledgedEventIDs[event.task] == event.id)
            let srcColor = sourceColor(for: event.task.source)

            // Col 0: always show source identity badge (Codex purple / AGY blue / Custom teal)
            pixels[rowStart] = srcColor

            // Cols 1...4: lifecycle state indicator
            switch event.state {
            case .working:
                let trailColor = scaled(srcColor, by: 0.20)
                for col in 1...4 {
                    pixels[rowStart + col] = (col == activeWorkingCol) ? srcColor : trailColor
                }
            case .awaitingUser:
                let factor = isAcknowledged ? 0.55 : (0.35 + 0.65 * pulse)
                let color = scaled(amber, by: factor)
                for col in 1...4 {
                    pixels[rowStart + col] = color
                }
            case .failed:
                let factor = isAcknowledged ? 0.45 : (0.30 + 0.70 * pulse)
                let color = scaled(red, by: factor)
                for col in 1...4 {
                    pixels[rowStart + col] = color
                }
            case .completed:
                for col in 1...4 {
                    pixels[rowStart + col] = green
                }
            case .cancelled:
                for col in 1...4 {
                    pixels[rowStart + col] = slate
                }
            }

            // Col 5: focus endcap or unacknowledged alert attention dot
            if isFocused {
                pixels[rowStart + 5] = white
            } else if !isAcknowledged && event.state == .awaitingUser {
                pixels[rowStart + 5] = scaled(amber, by: 0.35 + 0.65 * pulse)
            } else if !isAcknowledged && event.state == .failed {
                pixels[rowStart + 5] = scaled(red, by: 0.30 + 0.70 * pulse)
            } else {
                pixels[rowStart + 5] = black
            }
        }

        return try? LightingFrame(pixels: pixels, keys: nil)
    }

    /// Builds a `pixels`-only `LightingAnimation` for `LightingEngine`.
    /// When any displayed row is `.working` or an unacknowledged alert, returns a
    /// closed-loop (`t == 0` matching `t == duration`) animation over `1.6s`.
    /// When all displayed rows are calm, returns a single-keyframe non-looping animation.
    public static func animation(
        tasks: [AIEvent],
        focusedTaskID: AITaskID? = nil,
        acknowledgedEventIDs: [AITaskID: String] = [:]
    ) throws -> LightingAnimation? {
        guard !tasks.isEmpty else { return nil }

        guard requiresAnimation(
            tasks: tasks,
            focusedTaskID: focusedTaskID,
            acknowledgedEventIDs: acknowledgedEventIDs
        ) else {
            guard let calmFrame = frame(
                tasks: tasks,
                focusedTaskID: focusedTaskID,
                acknowledgedEventIDs: acknowledgedEventIDs,
                phase: 0
            ) else {
                return nil
            }
            return try LightingAnimation(
                name: "ai.dashboard.static",
                duration: 1.0,
                loops: false,
                interpolation: .step,
                keyframes: [
                    LightingKeyframe(
                        id: keyframeID(kind: 0x01, index: 0),
                        time: 0.0,
                        frame: calmFrame
                    )
                ]
            )
        }

        let stepCount = 8
        let stepInterval = animationDuration / Double(stepCount)
        let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
            let time = step == stepCount ? animationDuration : Double(step) * stepInterval
            guard let rendered = frame(
                tasks: tasks,
                focusedTaskID: focusedTaskID,
                acknowledgedEventIDs: acknowledgedEventIDs,
                phase: time
            ) else {
                throw LightingFrameError.emptyFrame
            }
            return LightingKeyframe(
                id: keyframeID(kind: 0x02, index: step),
                time: time,
                frame: rendered
            )
        }

        return try LightingAnimation(
            name: "ai.dashboard.active",
            duration: animationDuration,
            loops: true,
            interpolation: .linear,
            keyframes: keyframes
        )
    }

    /// Builds a closed-loop `keys`-only (84-key) urgent backlight alert animation
    /// for `.awaitingUser` (amber) or `.failed` (red). Returns `nil` for all other states.
    public static func urgentAlertAnimation(for state: AITaskState) throws -> LightingAnimation? {
        switch state {
        case .awaitingUser:
            let high = try LightingFrame(
                pixels: nil,
                keys: [RGBColor](repeating: scaled(amber, by: 0.72), count: keyCount)
            )
            let low = try LightingFrame(
                pixels: nil,
                keys: [RGBColor](repeating: scaled(amber, by: 0.22), count: keyCount)
            )
            return try LightingAnimation(
                name: "ai.urgentAlert.awaitingUser",
                duration: 1.5,
                loops: true,
                interpolation: .linear,
                keyframes: [
                    LightingKeyframe(id: keyframeID(kind: 0x11, index: 0), time: 0.0, frame: high),
                    LightingKeyframe(id: keyframeID(kind: 0x11, index: 1), time: 0.75, frame: low),
                    LightingKeyframe(id: keyframeID(kind: 0x11, index: 2), time: 1.5, frame: high)
                ]
            )
        case .failed:
            let high = try LightingFrame(
                pixels: nil,
                keys: [RGBColor](repeating: scaled(red, by: 0.62), count: keyCount)
            )
            let low = try LightingFrame(
                pixels: nil,
                keys: [RGBColor](repeating: scaled(red, by: 0.20), count: keyCount)
            )
            return try LightingAnimation(
                name: "ai.urgentAlert.failed",
                duration: 1.2,
                loops: true,
                interpolation: .linear,
                keyframes: [
                    LightingKeyframe(id: keyframeID(kind: 0x12, index: 0), time: 0.0, frame: high),
                    LightingKeyframe(id: keyframeID(kind: 0x12, index: 1), time: 0.6, frame: low),
                    LightingKeyframe(id: keyframeID(kind: 0x12, index: 2), time: 1.2, frame: high)
                ]
            )
        case .working, .completed, .cancelled:
            return nil
        }
    }

    // MARK: - Helpers

    private static func normalizedPhase(_ phase: TimeInterval) -> TimeInterval {
        guard phase.isFinite else { return 0 }
        let rem = phase.truncatingRemainder(dividingBy: animationDuration)
        let wrapped = rem < 0 ? rem + animationDuration : rem
        // Snap values within epsilon of animationDuration back to 0 so t == duration matches t == 0.
        if abs(wrapped - animationDuration) < 1e-9 || wrapped < 1e-9 {
            return 0
        }
        return wrapped
    }

    private static func scaled(_ color: RGBColor, by factor: Double) -> RGBColor {
        let clamped = min(1.0, max(0.0, factor))
        return RGBColor(
            red: UInt8((Double(color.red) * clamped).rounded()),
            green: UInt8((Double(color.green) * clamped).rounded()),
            blue: UInt8((Double(color.blue) * clamped).rounded())
        )
    }

    private static func keyframeID(kind: UInt8, index: Int) -> UUID {
        UUID(uuid: (
            0x59, 0x4F, 0x47, 0x4F, 0x4D, 0x54, 0x00, 0x01,
            kind, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, UInt8(truncatingIfNeeded: index)
        ))
    }
}
