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
    /// Switch-compensated amber for full-keyboard backlight (`0x14` observed ratio:
    /// backlight `RGB(255, 80, 76)` vs dot-matrix `RGB(255, 178, 115)` -> `168 * 80 / 178 ≈ 76`).
    public static let backlightAmber = RGBColor(red: 255, green: 76, blue: 0)
    private static let red = RGBColor(red: 235, green: 32, blue: 32)
    private static let green = RGBColor(red: 0, green: 210, blue: 95)
    private static let completionCyanGreen = RGBColor(red: 0, green: 235, blue: 175)
    private static let completionMintCore = RGBColor(red: 70, green: 255, blue: 215)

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
                    pixels[rowStart + col] = red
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
    /// for `.awaitingUser` (amber) or `.failed` (red) using a high-resolution
    /// raised-cosine + perceptual-gamma curve. Returns `nil` for all other states.
    public static func urgentAlertAnimation(for state: AITaskState) throws -> LightingAnimation? {
        let baseColor: RGBColor
        let name: String
        let duration: TimeInterval
        let lowFactor: Double
        let highFactor: Double
        let kind: UInt8

        switch state {
        case .awaitingUser:
            baseColor = backlightAmber
            name = "ai.urgentAlert.awaitingUser"
            duration = 1.8
            lowFactor = 0.22
            highFactor = 0.88
            kind = 0x11
        case .failed:
            baseColor = red
            name = "ai.urgentAlert.failed"
            duration = 1.4
            lowFactor = 0.16
            highFactor = 0.68
            kind = 0x12
        case .working, .completed, .cancelled:
            return nil
        }

        let stepCount = 32
        let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
            let progress = Double(step) / Double(stepCount)
            let time = step == stepCount ? duration : progress * duration
            let rawCos = (step == 0 || step == stepCount) ? 1.0 : (0.5 + 0.5 * cos(progress * 2.0 * .pi))
            let eased = pow(rawCos, 1.45)
            let factor = lowFactor + (highFactor - lowFactor) * eased
            let frame = try LightingFrame(
                pixels: nil,
                keys: [RGBColor](repeating: scaled(baseColor, by: factor), count: keyCount)
            )
            return LightingKeyframe(
                id: keyframeID(kind: kind, index: step),
                time: time,
                frame: frame
            )
        }

        return try LightingAnimation(
            name: name,
            duration: duration,
            loops: true,
            interpolation: .linear,
            keyframes: keyframes
        )
    }

    /// Backlight celebration style triggered once when an AI task reaches `.completed`.
    public enum AICompletionBacklightStyle: String, CaseIterable, Codable, Hashable, Sendable {
        case rightToLeftRipple
        case doublePulse
    }

    /// Builds a one-shot `keys`-only (84-key) cyan-green backlight animation for task completion.
    public static func completionBacklightAnimation(
        style: AICompletionBacklightStyle = .rightToLeftRipple
    ) throws -> LightingAnimation {
        switch style {
        case .rightToLeftRipple:
            let duration: TimeInterval = 1.35
            let stepCount = 48
            let positions = YogoKeyLayout.positions
            let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
                let progress = Double(step) / Double(stepCount)
                let time = step == stepCount ? duration : progress * duration
                let keys: [RGBColor]
                if step == 0 || step == stepCount {
                    keys = [RGBColor](repeating: black, count: keyCount)
                } else {
                    let front = -0.38 + progress * 2.12
                    let fadeIn = min(1.0, progress / 0.05)
                    let fadeOut = progress > 0.92 ? max(0.0, (1.0 - progress) / 0.08) : 1.0
                    let envelope = fadeIn * fadeOut
                    keys = positions.map { pos in
                        let dist = hypot(1.0 - pos.x, pos.y * 0.22)
                        let delta = front - dist
                        let sigma = delta < 0 ? 0.12 : 0.22
                        let rawWave = exp(-(delta * delta) / (2.0 * sigma * sigma))
                        let intensity = min(1.0, max(0.0, pow(rawWave, 1.35) * envelope))
                        if intensity <= 0.008 {
                            return black
                        }
                        if intensity > 0.80 {
                            let blendFactor = min(1.0, (intensity - 0.80) / 0.20) * 0.65
                            return blended(
                                scaled(completionCyanGreen, by: intensity),
                                to: completionMintCore,
                                fraction: blendFactor
                            )
                        }
                        return scaled(completionCyanGreen, by: intensity)
                    }
                }
                let frame = try LightingFrame(pixels: nil, keys: keys)
                return LightingKeyframe(
                    id: keyframeID(kind: 0x21, index: step),
                    time: time,
                    frame: frame
                )
            }
            return try LightingAnimation(
                name: "ai.completion.rightToLeftRipple",
                duration: duration,
                loops: false,
                interpolation: .linear,
                keyframes: keyframes
            )

        case .doublePulse:
            let duration: TimeInterval = 1.25
            let stepCount = 44
            let midpointStep = stepCount / 2
            let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
                let progress = Double(step) / Double(stepCount)
                let time = step == stepCount ? duration : progress * duration
                let keys: [RGBColor]
                if step == 0 || step == midpointStep || step == stepCount {
                    keys = [RGBColor](repeating: black, count: keyCount)
                } else {
                    let local = (progress * 2.0).truncatingRemainder(dividingBy: 1.0)
                    let breath = pow(0.5 - 0.5 * cos(local * 2.0 * .pi), 1.45)
                    let factor = min(1.0, max(0.0, breath * 0.85))
                    keys = [RGBColor](repeating: scaled(completionCyanGreen, by: factor), count: keyCount)
                }
                let frame = try LightingFrame(pixels: nil, keys: keys)
                return LightingKeyframe(
                    id: keyframeID(kind: 0x22, index: step),
                    time: time,
                    frame: frame
                )
            }
            return try LightingAnimation(
                name: "ai.completion.doublePulse",
                duration: duration,
                loops: false,
                interpolation: .linear,
                keyframes: keyframes
            )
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

    private static func blended(_ base: RGBColor, to target: RGBColor, fraction: Double) -> RGBColor {
        let t = min(1.0, max(0.0, fraction))
        func mix(_ a: UInt8, _ b: UInt8) -> UInt8 {
            UInt8((Double(a) + (Double(b) - Double(a)) * t).rounded())
        }
        return RGBColor(
            red: mix(base.red, target.red),
            green: mix(base.green, target.green),
            blue: mix(base.blue, target.blue)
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
