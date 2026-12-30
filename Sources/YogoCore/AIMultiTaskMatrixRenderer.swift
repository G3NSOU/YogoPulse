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

    public static func recommendedAnimationFPS(for style: AILightingStyleConfig) -> Double {
        switch style.matrixLayout {
        case .centeredIcon:
            return 30.0
        case .multiTaskRows, .cornerBadge:
            return (style.workingAnimation == .breathe || style.alertAnimation == .breathe) ? 16.0 : 12.0
        }
    }

    private static let black = RGBColor(red: 0, green: 0, blue: 0)
    private static let white = RGBColor(red: 255, green: 255, blue: 255)
    private static let amber = RGBColor(red: 255, green: 168, blue: 0)
    /// Switch-compensated warm amber-orange for full-keyboard backlight (nudged warmer
    /// from the `0x14` `RGB(255, 76, 0)` yellow baseline for blue-translucent switches).
    public static let backlightAmber = RGBColor(red: 255, green: 52, blue: 0)
    private static let red = RGBColor(red: 255, green: 0, blue: 0)
    private static let green = RGBColor(red: 0, green: 210, blue: 95)
    private static let completionCyanGreen = RGBColor(red: 0, green: 235, blue: 175)
    private static let completionMintCore = RGBColor(red: 70, green: 255, blue: 215)

    public static func sourceColor(
        for source: AIEventSource,
        style: AILightingStyleConfig = .default
    ) -> RGBColor {
        style.color(for: source)
    }

    /// Returns the visible task slice for the given layout capacity (6 for row/centered
    /// layouts, 9 for the 3×3 nine-grid layout), shifting the viewport window whenever
    /// `focusedTaskID` sits beyond the initial page.
    public static func displayedTasks(
        from tasks: [AIEvent],
        focusedTaskID: AITaskID?,
        capacity: Int = rows
    ) -> [AIEvent] {
        let limit = max(1, capacity)
        guard !tasks.isEmpty else { return [] }
        guard tasks.count > limit else { return tasks }
        if let focusedTaskID,
           let focusedIndex = tasks.firstIndex(where: { $0.task == focusedTaskID }),
           focusedIndex >= limit {
            let start = focusedIndex - (limit - 1)
            return Array(tasks[start..<(start + limit)])
        }
        return Array(tasks.prefix(limit))
    }

    /// Returns `true` when at least one displayed task requires animated playback
    /// (`.working` with a non-steady animation or unacknowledged `.awaitingUser` / `.failed` pulse).
    public static func requiresAnimation(
        tasks: [AIEvent],
        focusedTaskID: AITaskID?,
        acknowledgedEventIDs: [AITaskID: String],
        style: AILightingStyleConfig = .default
    ) -> Bool {
        let displayed = displayedTasks(
            from: tasks,
            focusedTaskID: focusedTaskID,
            capacity: style.matrixLayout.maxVisibleTasks
        )
        let relevant: [AIEvent]
        switch style.matrixLayout {
        case .multiTaskRows, .cornerBadge:
            relevant = displayed
        case .centeredIcon:
            if let primary = displayed.first(where: { $0.task == focusedTaskID }) ?? displayed.first {
                relevant = [primary]
            } else {
                relevant = []
            }
        }
        return relevant.contains { event in
            switch event.state {
            case .working:
                return style.workingAnimation != .steady
            case .awaitingUser, .failed:
                return acknowledgedEventIDs[event.task] != event.id && style.alertAnimation != .steady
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
        phase: TimeInterval = 0,
        style: AILightingStyleConfig = .default
    ) -> LightingFrame? {
        let displayed = displayedTasks(
            from: tasks,
            focusedTaskID: focusedTaskID,
            capacity: style.matrixLayout.maxVisibleTasks
        )
        guard !displayed.isEmpty else { return nil }

        let wrappedPhase = normalizedPhase(phase)
        let pulse = 0.5 + 0.5 * cos((wrappedPhase / animationDuration) * 2.0 * .pi)
        let step8 = Int(floor((wrappedPhase + 1e-9) / (animationDuration / 8.0))) % 8
        let step10 = Int(floor((wrappedPhase + 1e-9) / (animationDuration / 10.0))) % 10
        let flashOn = (step8 % 2) == 0

        let pixels: [RGBColor]
        switch style.matrixLayout {
        case .multiTaskRows:
            pixels = renderMultiTaskRows(
                displayed: displayed,
                focusedTaskID: focusedTaskID,
                acknowledgedEventIDs: acknowledgedEventIDs,
                step: step10,
                pulse: pulse,
                flashOn: flashOn,
                style: style
            )
        case .centeredIcon:
            pixels = renderCenteredIcon(
                displayed: displayed,
                focusedTaskID: focusedTaskID,
                acknowledgedEventIDs: acknowledgedEventIDs,
                wrappedPhase: wrappedPhase,
                pulse: pulse,
                flashOn: flashOn,
                style: style
            )
        case .cornerBadge:
            pixels = renderNineGrid(
                displayed: displayed,
                focusedTaskID: focusedTaskID,
                acknowledgedEventIDs: acknowledgedEventIDs,
                step: step8,
                pulse: pulse,
                flashOn: flashOn,
                style: style
            )
        }

        return try? LightingFrame(pixels: pixels, keys: nil)
    }

    private static func alertFactor(
        isAcknowledged: Bool,
        acknowledgedFactor: Double,
        breatheLow: Double,
        breatheHigh: Double,
        pulse: Double,
        flashOn: Bool,
        style: AILightingStyleConfig
    ) -> Double {
        guard !isAcknowledged else { return acknowledgedFactor }
        switch style.alertAnimation {
        case .breathe:
            return breatheLow + (breatheHigh - breatheLow) * pulse
        case .urgentFlash:
            return flashOn ? 1.0 : 0.14
        case .steady:
            return 0.85
        }
    }

    private static func renderMultiTaskRows(
        displayed: [AIEvent],
        focusedTaskID: AITaskID?,
        acknowledgedEventIDs: [AITaskID: String],
        step: Int,
        pulse: Double,
        flashOn: Bool,
        style: AILightingStyleConfig
    ) -> [RGBColor] {
        // Animation sweeps cleanly across all 5 trailing columns (cols 1...5).
        // Focus white dot is overlaid onto col 5 only for the focused row;
        // non-focused rows continue running cleanly through col 5.
        let activeWorkingCol = 1 + (step % 5)
        var pixels = [RGBColor](repeating: black, count: pixelCount)

        for (row, event) in displayed.prefix(rows).enumerated() {
            let rowStart = row * columns
            let isFocused = (event.task == focusedTaskID)
            let isAcknowledged = (acknowledgedEventIDs[event.task] == event.id)
            let srcColor = sourceColor(for: event.task.source, style: style)

            // Col 0: always show source identity badge
            pixels[rowStart] = srcColor

            // Cols 1...5: full-width lifecycle state / animation
            switch event.state {
            case .working:
                switch style.workingAnimation {
                case .scanRunner:
                    let trailColor = scaled(srcColor, by: 0.20)
                    for col in 1...5 {
                        pixels[rowStart + col] = (col == activeWorkingCol) ? srcColor : trailColor
                    }
                case .cometTrail:
                    let head = step % 5
                    for offset in 0..<5 {
                        let dist = (head - offset + 5) % 5
                        let gain: Double = switch dist {
                        case 0: 1.0
                        case 1: 0.60
                        case 2: 0.32
                        case 3: 0.16
                        default: 0.08
                        }
                        pixels[rowStart + 1 + offset] = scaled(srcColor, by: gain)
                    }
                case .breathe:
                    let color = scaled(srcColor, by: 0.22 + 0.78 * pulse)
                    for col in 1...5 {
                        pixels[rowStart + col] = color
                    }
                case .steady:
                    let color = scaled(srcColor, by: 0.78)
                    for col in 1...5 {
                        pixels[rowStart + col] = color
                    }
                }
            case .awaitingUser:
                let factor = alertFactor(
                    isAcknowledged: isAcknowledged,
                    acknowledgedFactor: 0.55,
                    breatheLow: 0.35,
                    breatheHigh: 1.0,
                    pulse: pulse,
                    flashOn: flashOn,
                    style: style
                )
                let color = scaled(style.awaitingMatrixColor, by: factor)
                for col in 1...5 {
                    pixels[rowStart + col] = color
                }
            case .failed:
                let factor = alertFactor(
                    isAcknowledged: isAcknowledged,
                    acknowledgedFactor: 0.45,
                    breatheLow: 0.30,
                    breatheHigh: 1.0,
                    pulse: pulse,
                    flashOn: flashOn,
                    style: style
                )
                let color = scaled(style.failedColor, by: factor)
                for col in 1...5 {
                    pixels[rowStart + col] = color
                }
            case .completed:
                for col in 1...5 {
                    pixels[rowStart + col] = style.completedMatrixColor
                }
            case .cancelled:
                for col in 1...5 {
                    pixels[rowStart + col] = style.cancelledColor
                }
            }

            // Focus white pixel overlays col 5 without reserving a dead column for non-focused rows
            if isFocused {
                pixels[rowStart + 5] = white
            }
        }

        return pixels
    }

    private static func renderCenteredIcon(
        displayed: [AIEvent],
        focusedTaskID: AITaskID?,
        acknowledgedEventIDs: [AITaskID: String],
        wrappedPhase: TimeInterval,
        pulse: Double,
        flashOn: Bool,
        style: AILightingStyleConfig
    ) -> [RGBColor] {
        var pixels = [RGBColor](repeating: black, count: pixelCount)
        guard let primary = displayed.first(where: { $0.task == focusedTaskID }) ?? displayed.first else {
            return pixels
        }
        let srcColor = sourceColor(for: primary.task.source, style: style)
        let isAcknowledged = (acknowledgedEventIDs[primary.task] == primary.id)

        func setPixel(row: Int, col: Int, color: RGBColor) {
            guard row >= 0, row < rows, col >= 0, col < columns else { return }
            pixels[row * columns + col] = color
        }

        // Upper 6×5 stage (rows 0...4, cols 0...5) renders the focused task's cyber ripple
        // or status glyph directly above the bottom task-sequence strip (row 5) with no empty gap.
        switch primary.state {
        case .working:
            let baseColor = style.resolvedCenteredRippleColor(for: primary.task.source)
            let phaseAngle = (wrappedPhase / animationDuration) * 2.0 * .pi
            let rowCenter = 2.0
            let colCenter = 2.5
            switch style.workingAnimation {
            case .scanRunner:
                let waveCenter = 1.60 + 1.30 * sin(phaseAngle)
                for row in 0..<5 {
                    for col in 0..<columns {
                        let dist = hypot(Double(row) - rowCenter, Double(col) - colCenter)
                        let ring = exp(-pow(dist - waveCenter, 2.0) / 0.68)
                        let shimmer = 0.5 + 0.5 * cos(phaseAngle - dist * 1.15)
                        let whiteMix = min(0.76, pow(ring, 2.6) * 0.62 + shimmer * ring * 0.18)
                        let tinted = blended(baseColor, to: white, fraction: whiteMix)
                        setPixel(row: row, col: col, color: scaled(tinted, by: 0.14 + 0.86 * ring))
                    }
                }
            case .cometTrail:
                for row in 0..<5 {
                    for col in 0..<columns {
                        let dist = hypot(Double(row) - rowCenter, Double(col) - colCenter)
                        let wave = 0.5 + 0.5 * cos(dist * 1.9 - phaseAngle)
                        let ring = pow(wave, 1.8)
                        let whiteMix = pow(wave, 3.0) * 0.78
                        let tinted = blended(baseColor, to: white, fraction: whiteMix)
                        setPixel(row: row, col: col, color: scaled(tinted, by: 0.12 + 0.88 * ring))
                    }
                }
            case .breathe:
                for row in 0..<5 {
                    for col in 0..<columns {
                        let dist = hypot(Double(row) - rowCenter, Double(col) - colCenter)
                        let radial = exp(-pow(dist, 2.0) / 5.5)
                        let whiteMix = radial * pulse * 0.72
                        let tinted = blended(baseColor, to: white, fraction: whiteMix)
                        setPixel(row: row, col: col, color: scaled(tinted, by: (0.18 + 0.82 * pulse) * (0.35 + 0.65 * radial)))
                    }
                }
            case .steady:
                let waveCenter = 1.60
                for row in 0..<5 {
                    for col in 0..<columns {
                        let dist = hypot(Double(row) - rowCenter, Double(col) - colCenter)
                        let ring = exp(-pow(dist - waveCenter, 2.0) / 0.68)
                        let whiteMix = pow(ring, 2.6) * 0.68
                        let tinted = blended(baseColor, to: white, fraction: whiteMix)
                        setPixel(row: row, col: col, color: scaled(tinted, by: 0.14 + 0.86 * ring))
                    }
                }
            }

        case .awaitingUser:
            let factor = alertFactor(
                isAcknowledged: isAcknowledged,
                acknowledgedFactor: 0.55,
                breatheLow: 0.35,
                breatheHigh: 1.0,
                pulse: pulse,
                flashOn: flashOn,
                style: style
            )
            let color = scaled(style.awaitingMatrixColor, by: factor)
            for coord in [(0, 2), (0, 3), (1, 2), (1, 3), (2, 2), (2, 3), (4, 2), (4, 3)] {
                setPixel(row: coord.0, col: coord.1, color: color)
            }
            setPixel(row: 0, col: 0, color: srcColor)

        case .failed:
            let factor = alertFactor(
                isAcknowledged: isAcknowledged,
                acknowledgedFactor: 0.45,
                breatheLow: 0.30,
                breatheHigh: 1.0,
                pulse: pulse,
                flashOn: flashOn,
                style: style
            )
            let color = scaled(style.failedColor, by: factor)
            for coord in [(0, 1), (0, 5), (1, 2), (1, 4), (2, 3), (3, 2), (3, 4), (4, 1), (4, 5)] {
                setPixel(row: coord.0, col: coord.1, color: color)
            }
            setPixel(row: 0, col: 0, color: srcColor)

        case .completed:
            for coord in [(2, 0), (3, 1), (4, 2), (3, 3), (2, 4), (1, 5)] {
                setPixel(row: coord.0, col: coord.1, color: style.completedMatrixColor)
            }
            setPixel(row: 0, col: 0, color: srcColor)

        case .cancelled:
            for col in 1...4 {
                setPixel(row: 2, col: col, color: style.cancelledColor)
            }
            setPixel(row: 0, col: 0, color: srcColor)
        }

        // Row 5: always render the full visible task sequence — focused slot is pure white,
        // non-focused slots show their full-brightness source color (e.g. Purple, White, Blue).
        for (idx, event) in displayed.prefix(columns).enumerated() {
            let slotColor = (event.task == primary.task)
                ? white
                : sourceColor(for: event.task.source, style: style)
            setPixel(row: 5, col: idx, color: slotColor)
        }

        return pixels
    }

    /// 3×3 grid of independent 2×2 pixel cells (up to 9 concurrent tasks on a 6×6 matrix):
    /// - All 4 pixels animate the task in its source color.
    /// - Top-left pixel `(r0, c0)` overlays white when the task is focused.
    /// - Bottom-left pixel `(r0 + 1, c0)` highlights awaiting/failed state.
    private static func renderNineGrid(
        displayed: [AIEvent],
        focusedTaskID: AITaskID?,
        acknowledgedEventIDs: [AITaskID: String],
        step: Int,
        pulse: Double,
        flashOn: Bool,
        style: AILightingStyleConfig
    ) -> [RGBColor] {
        var pixels = [RGBColor](repeating: black, count: pixelCount)

        func setPixel(row: Int, col: Int, color: RGBColor) {
            guard row >= 0, row < rows, col >= 0, col < columns else { return }
            pixels[row * columns + col] = color
        }

        for (slotIndex, event) in displayed.prefix(9).enumerated() {
            let r0 = (slotIndex / 3) * 2
            let c0 = (slotIndex % 3) * 2
            let cellOrder: [(Int, Int)] = [
                (r0, c0),
                (r0, c0 + 1),
                (r0 + 1, c0 + 1),
                (r0 + 1, c0)
            ]
            let srcColor = sourceColor(for: event.task.source, style: style)
            let isFocused = (event.task == focusedTaskID)
            let isAcknowledged = (acknowledgedEventIDs[event.task] == event.id)

            switch event.state {
            case .working:
                let head = step % 4
                switch style.workingAnimation {
                case .scanRunner:
                    let dim = scaled(srcColor, by: 0.22)
                    for (idx, coord) in cellOrder.enumerated() {
                        setPixel(row: coord.0, col: coord.1, color: idx == head ? srcColor : dim)
                    }
                case .cometTrail:
                    for (idx, coord) in cellOrder.enumerated() {
                        let dist = (head - idx + 4) % 4
                        let gain: Double = switch dist {
                        case 0: 1.0
                        case 1: 0.58
                        case 2: 0.28
                        default: 0.10
                        }
                        setPixel(row: coord.0, col: coord.1, color: scaled(srcColor, by: gain))
                    }
                case .breathe:
                    let c = scaled(srcColor, by: 0.24 + 0.76 * pulse)
                    for coord in cellOrder { setPixel(row: coord.0, col: coord.1, color: c) }
                case .steady:
                    let c = scaled(srcColor, by: 0.80)
                    for coord in cellOrder { setPixel(row: coord.0, col: coord.1, color: c) }
                }

            case .awaitingUser:
                let bodyColor = scaled(srcColor, by: 0.36)
                for coord in cellOrder { setPixel(row: coord.0, col: coord.1, color: bodyColor) }
                let factor = alertFactor(
                    isAcknowledged: isAcknowledged,
                    acknowledgedFactor: 0.55,
                    breatheLow: 0.35,
                    breatheHigh: 1.0,
                    pulse: pulse,
                    flashOn: flashOn,
                    style: style
                )
                setPixel(row: r0 + 1, col: c0, color: scaled(style.awaitingMatrixColor, by: factor))

            case .failed:
                let bodyColor = scaled(srcColor, by: 0.36)
                for coord in cellOrder { setPixel(row: coord.0, col: coord.1, color: bodyColor) }
                let factor = alertFactor(
                    isAcknowledged: isAcknowledged,
                    acknowledgedFactor: 0.45,
                    breatheLow: 0.30,
                    breatheHigh: 1.0,
                    pulse: pulse,
                    flashOn: flashOn,
                    style: style
                )
                setPixel(row: r0 + 1, col: c0, color: scaled(style.failedColor, by: factor))

            case .completed:
                let bodyColor = scaled(srcColor, by: 0.32)
                for coord in cellOrder { setPixel(row: coord.0, col: coord.1, color: bodyColor) }
                setPixel(row: r0 + 1, col: c0, color: style.completedMatrixColor)
                setPixel(row: r0 + 1, col: c0 + 1, color: style.completedMatrixColor)

            case .cancelled:
                let bodyColor = scaled(srcColor, by: 0.26)
                for coord in cellOrder { setPixel(row: coord.0, col: coord.1, color: bodyColor) }
                setPixel(row: r0 + 1, col: c0, color: style.cancelledColor)
            }

            // Top-left pixel of the 2×2 cell overlays pure white when focused.
            if isFocused {
                setPixel(row: r0, col: c0, color: white)
            }
        }

        return pixels
    }

    /// Builds a `pixels`-only `LightingAnimation` for `LightingEngine`.
    /// When any displayed row is `.working` or an unacknowledged alert, returns a
    /// closed-loop (`t == 0` matching `t == duration`) animation over `1.6s`.
    /// When all displayed rows are calm, returns a single-keyframe non-looping animation.
    public static func animation(
        tasks: [AIEvent],
        focusedTaskID: AITaskID? = nil,
        acknowledgedEventIDs: [AITaskID: String] = [:],
        style: AILightingStyleConfig = .default
    ) throws -> LightingAnimation? {
        guard !tasks.isEmpty else { return nil }

        guard requiresAnimation(
            tasks: tasks,
            focusedTaskID: focusedTaskID,
            acknowledgedEventIDs: acknowledgedEventIDs,
            style: style
        ) else {
            guard let calmFrame = frame(
                tasks: tasks,
                focusedTaskID: focusedTaskID,
                acknowledgedEventIDs: acknowledgedEventIDs,
                phase: 0,
                style: style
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

        let stepCount: Int
        switch style.matrixLayout {
        case .centeredIcon:
            stepCount = 32
        case .multiTaskRows:
            stepCount = (style.workingAnimation == .breathe) ? 12 : 10
        case .cornerBadge:
            stepCount = (style.workingAnimation == .breathe) ? 12 : 8
        }
        let stepInterval = animationDuration / Double(stepCount)
        let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
            let time = step == stepCount ? animationDuration : Double(step) * stepInterval
            guard let rendered = frame(
                tasks: tasks,
                focusedTaskID: focusedTaskID,
                acknowledgedEventIDs: acknowledgedEventIDs,
                phase: time,
                style: style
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
    /// for `.awaitingUser` or `.failed`. Returns `nil` for all other states.
    public static func urgentAlertAnimation(
        for state: AITaskState,
        style: AILightingStyleConfig = .default
    ) throws -> LightingAnimation? {
        let baseColor: RGBColor
        let name: String
        let duration: TimeInterval
        let highFactor: Double
        let kind: UInt8

        switch state {
        case .awaitingUser:
            baseColor = style.awaitingBacklightColor
            name = "ai.urgentAlert.awaitingUser"
            duration = 1.8
            highFactor = 0.88
            kind = 0x11
        case .failed:
            baseColor = style.failedColor
            name = "ai.urgentAlert.failed"
            duration = 1.4
            highFactor = 0.68
            kind = 0x12
        case .working, .completed, .cancelled:
            return nil
        }

        switch style.alertAnimation {
        case .breathe:
            let stepCount = 32
            let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
                let progress = Double(step) / Double(stepCount)
                let time = step == stepCount ? duration : progress * duration
                let keys: [RGBColor]
                if step == 0 || step == stepCount {
                    keys = [RGBColor](repeating: black, count: keyCount)
                } else {
                    let rawCos = 0.5 - 0.5 * cos(progress * 2.0 * .pi)
                    let eased = pow(rawCos, 1.35)
                    let factor = highFactor * eased
                    keys = [RGBColor](repeating: scaled(baseColor, by: factor), count: keyCount)
                }
                let frame = try LightingFrame(
                    pixels: nil,
                    keys: keys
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

        case .urgentFlash:
            let flashDuration: TimeInterval = 0.72
            let stepCount = 12
            let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
                let progress = Double(step) / Double(stepCount)
                let time = step == stepCount ? flashDuration : progress * flashDuration
                let keys: [RGBColor]
                if step == 0 || step == stepCount {
                    keys = [RGBColor](repeating: black, count: keyCount)
                } else {
                    let raw = 0.5 - 0.5 * cos(progress * 2.0 * .pi)
                    let sharp = raw > 0.45 ? 1.0 : (raw * 0.25)
                    let factor = highFactor * sharp
                    keys = [RGBColor](repeating: scaled(baseColor, by: factor), count: keyCount)
                }
                let frame = try LightingFrame(
                    pixels: nil,
                    keys: keys
                )
                return LightingKeyframe(
                    id: keyframeID(kind: kind, index: step),
                    time: time,
                    frame: frame
                )
            }
            return try LightingAnimation(
                name: "\(name).flash",
                duration: flashDuration,
                loops: true,
                interpolation: .linear,
                keyframes: keyframes
            )

        case .steady:
            let solid = try LightingFrame(
                pixels: nil,
                keys: [RGBColor](repeating: scaled(baseColor, by: highFactor * 0.82), count: keyCount)
            )
            return try LightingAnimation(
                name: "\(name).steady",
                duration: 1.0,
                loops: false,
                interpolation: .step,
                keyframes: [
                    LightingKeyframe(id: keyframeID(kind: kind, index: 0), time: 0.0, frame: solid)
                ]
            )
        }
    }

    /// Backlight celebration style triggered once when an AI task reaches `.completed`.
    public enum AICompletionBacklightStyle: String, CaseIterable, Codable, Hashable, Sendable {
        case rightToLeftRipple
        case doublePulse
    }

    /// Builds a one-shot `keys`-only (84-key) backlight animation using the user's
    /// `AILightingStyleConfig` (returns `nil` when `completionEffect == .none`).
    public static func completionBacklightAnimation(
        config: AILightingStyleConfig
    ) throws -> LightingAnimation? {
        switch config.completionEffect {
        case .none:
            return nil
        case .rightToLeftRipple:
            return try buildRippleCompletionAnimation(
                baseColor: config.completedBacklightColor,
                leftToRight: false
            )
        case .leftToRightRipple:
            return try buildRippleCompletionAnimation(
                baseColor: config.completedBacklightColor,
                leftToRight: true
            )
        case .doublePulse:
            return try buildDoublePulseCompletionAnimation(
                baseColor: config.completedBacklightColor
            )
        }
    }

    /// Builds a one-shot `keys`-only (84-key) cyan-green backlight animation for task completion.
    public static func completionBacklightAnimation(
        style: AICompletionBacklightStyle = .rightToLeftRipple
    ) throws -> LightingAnimation {
        switch style {
        case .rightToLeftRipple:
            return try buildRippleCompletionAnimation(
                baseColor: completionCyanGreen,
                coreColor: completionMintCore,
                leftToRight: false
            )
        case .doublePulse:
            return try buildDoublePulseCompletionAnimation(baseColor: completionCyanGreen)
        }
    }

    private static func buildRippleCompletionAnimation(
        baseColor: RGBColor,
        coreColor: RGBColor? = nil,
        leftToRight: Bool
    ) throws -> LightingAnimation {
        let resolvedCore = coreColor ?? blended(baseColor, to: white, fraction: 0.35)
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
                    let originX = leftToRight ? pos.x : (1.0 - pos.x)
                    let dist = hypot(originX, pos.y * 0.22)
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
                            scaled(baseColor, by: intensity),
                            to: resolvedCore,
                            fraction: blendFactor
                        )
                    }
                    return scaled(baseColor, by: intensity)
                }
            }
            let frame = try LightingFrame(pixels: nil, keys: keys)
            return LightingKeyframe(
                id: keyframeID(kind: leftToRight ? 0x23 : 0x21, index: step),
                time: time,
                frame: frame
            )
        }
        return try LightingAnimation(
            name: leftToRight ? "ai.completion.leftToRightRipple" : "ai.completion.rightToLeftRipple",
            duration: duration,
            loops: false,
            interpolation: .linear,
            keyframes: keyframes
        )
    }

    private static func buildDoublePulseCompletionAnimation(
        baseColor: RGBColor
    ) throws -> LightingAnimation {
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
                keys = [RGBColor](repeating: scaled(baseColor, by: factor), count: keyCount)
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

/// Shared synthetic task sample used simultaneously by the AI Style UI preview canvas
/// and the hardware `.manualPreview` layer so both displays match pixel-for-pixel.
public struct AIStylePreviewSample: Equatable, Sendable {
    public let tasks: [AIEvent]
    public let focusedTaskID: AITaskID
    public let focusedIndex: Int

    public init(tasks: [AIEvent], focusedTaskID: AITaskID, focusedIndex: Int) {
        self.tasks = tasks
        self.focusedTaskID = focusedTaskID
        self.focusedIndex = focusedIndex
    }

    public static func build(
        source: AIEventSource,
        state: AITaskState,
        focusIndex: Int,
        layout: AIMatrixLayoutStyle,
        now: Date = Date()
    ) -> AIStylePreviewSample {
        let secondSource: AIEventSource = source == .codex ? .antigravity : .codex
        var tasks: [AIEvent] = [
            AIEvent(
                id: "preview-1",
                task: AITaskID(source: source, identifier: "preview-primary"),
                state: state,
                occurredAt: now
            ),
            AIEvent(
                id: "preview-2",
                task: AITaskID(source: secondSource, identifier: "preview-secondary"),
                state: .working,
                occurredAt: now.addingTimeInterval(-1)
            ),
            AIEvent(
                id: "preview-3",
                task: AITaskID(source: .codex, identifier: "preview-third"),
                state: .working,
                occurredAt: now.addingTimeInterval(-2)
            )
        ]
        if layout == .cornerBadge {
            tasks.append(contentsOf: [
                AIEvent(
                    id: "preview-4",
                    task: AITaskID(source: .antigravity, identifier: "preview-fourth"),
                    state: .awaitingUser,
                    occurredAt: now.addingTimeInterval(-3)
                ),
                AIEvent(
                    id: "preview-5",
                    task: AITaskID(source: .custom, identifier: "preview-fifth"),
                    state: .failed,
                    occurredAt: now.addingTimeInterval(-4)
                )
            ])
        }
        let count = tasks.count
        let safeIndex = ((focusIndex % count) + count) % count
        return AIStylePreviewSample(
            tasks: tasks,
            focusedTaskID: tasks[safeIndex].task,
            focusedIndex: safeIndex
        )
    }
}
