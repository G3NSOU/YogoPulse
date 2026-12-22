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
    /// Switch-compensated warm amber-orange for full-keyboard backlight (nudged warmer
    /// from the `0x14` `RGB(255, 76, 0)` yellow baseline for blue-translucent switches).
    public static let backlightAmber = RGBColor(red: 255, green: 52, blue: 0)
    private static let red = RGBColor(red: 235, green: 32, blue: 32)
    private static let green = RGBColor(red: 0, green: 210, blue: 95)
    private static let completionCyanGreen = RGBColor(red: 0, green: 235, blue: 175)
    private static let completionMintCore = RGBColor(red: 70, green: 255, blue: 215)

    public static func sourceColor(
        for source: AIEventSource,
        style: AILightingStyleConfig = .default
    ) -> RGBColor {
        style.color(for: source)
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
    /// (`.working` with a non-steady animation or unacknowledged `.awaitingUser` / `.failed` pulse).
    public static func requiresAnimation(
        tasks: [AIEvent],
        focusedTaskID: AITaskID?,
        acknowledgedEventIDs: [AITaskID: String],
        style: AILightingStyleConfig = .default
    ) -> Bool {
        let displayed = displayedTasks(from: tasks, focusedTaskID: focusedTaskID)
        let relevant: [AIEvent]
        switch style.matrixLayout {
        case .multiTaskRows, .progressBar:
            relevant = displayed
        case .centeredIcon, .cornerBadge:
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
        let displayed = displayedTasks(from: tasks, focusedTaskID: focusedTaskID)
        guard !displayed.isEmpty else { return nil }

        let wrappedPhase = normalizedPhase(phase)
        let stepInterval = animationDuration / 8.0 // 0.2s per step -> 8 steps per 1.6s cycle
        let step = Int(floor((wrappedPhase + 1e-9) / stepInterval)) % 8
        let pulse = 0.5 + 0.5 * cos((wrappedPhase / animationDuration) * 2.0 * .pi)
        let flashOn = (step % 2) == 0

        let pixels: [RGBColor]
        switch style.matrixLayout {
        case .multiTaskRows:
            pixels = renderMultiTaskRows(
                displayed: displayed,
                focusedTaskID: focusedTaskID,
                acknowledgedEventIDs: acknowledgedEventIDs,
                step: step,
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
            pixels = renderCornerBadge(
                displayed: displayed,
                focusedTaskID: focusedTaskID,
                acknowledgedEventIDs: acknowledgedEventIDs,
                step: step,
                pulse: pulse,
                flashOn: flashOn,
                style: style
            )
        case .progressBar:
            pixels = renderProgressBar(
                displayed: displayed,
                focusedTaskID: focusedTaskID,
                acknowledgedEventIDs: acknowledgedEventIDs,
                wrappedPhase: wrappedPhase,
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
        let activeWorkingCol = 1 + (step % 4)
        var pixels = [RGBColor](repeating: black, count: pixelCount)

        for (row, event) in displayed.enumerated() {
            let rowStart = row * columns
            let isFocused = (event.task == focusedTaskID)
            let isAcknowledged = (acknowledgedEventIDs[event.task] == event.id)
            let srcColor = sourceColor(for: event.task.source, style: style)

            // Col 0: always show source identity badge
            pixels[rowStart] = srcColor

            // Cols 1...4: lifecycle state indicator
            switch event.state {
            case .working:
                switch style.workingAnimation {
                case .scanRunner:
                    let trailColor = scaled(srcColor, by: 0.20)
                    for col in 1...4 {
                        pixels[rowStart + col] = (col == activeWorkingCol) ? srcColor : trailColor
                    }
                case .cometTrail:
                    let head = step % 4
                    for offset in 0..<4 {
                        let dist = (head - offset + 4) % 4
                        let gain: Double = switch dist {
                        case 0: 1.0
                        case 1: 0.55
                        case 2: 0.24
                        default: 0.08
                        }
                        pixels[rowStart + 1 + offset] = scaled(srcColor, by: gain)
                    }
                case .breathe:
                    let color = scaled(srcColor, by: 0.22 + 0.78 * pulse)
                    for col in 1...4 {
                        pixels[rowStart + col] = color
                    }
                case .steady:
                    let color = scaled(srcColor, by: 0.78)
                    for col in 1...4 {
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
                for col in 1...4 {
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
                for col in 1...4 {
                    pixels[rowStart + col] = color
                }
            case .completed:
                for col in 1...4 {
                    pixels[rowStart + col] = style.completedMatrixColor
                }
            case .cancelled:
                for col in 1...4 {
                    pixels[rowStart + col] = style.cancelledColor
                }
            }

            // Col 5: focus endcap or unacknowledged alert attention dot
            if isFocused {
                pixels[rowStart + 5] = white
            } else if !isAcknowledged && event.state == .awaitingUser {
                let factor = alertFactor(
                    isAcknowledged: false,
                    acknowledgedFactor: 0.55,
                    breatheLow: 0.35,
                    breatheHigh: 1.0,
                    pulse: pulse,
                    flashOn: flashOn,
                    style: style
                )
                pixels[rowStart + 5] = scaled(style.awaitingMatrixColor, by: factor)
            } else if !isAcknowledged && event.state == .failed {
                let factor = alertFactor(
                    isAcknowledged: false,
                    acknowledgedFactor: 0.45,
                    breatheLow: 0.30,
                    breatheHigh: 1.0,
                    pulse: pulse,
                    flashOn: flashOn,
                    style: style
                )
                pixels[rowStart + 5] = scaled(style.failedColor, by: factor)
            } else {
                pixels[rowStart + 5] = black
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

        switch primary.state {
        case .working:
            // 12-pixel clockwise orbital ring around rows 1...4, cols 1...4
            let ring: [(Int, Int)] = [
                (1, 1), (1, 2), (1, 3), (1, 4),
                (2, 4), (3, 4), (4, 4), (4, 3),
                (4, 2), (4, 1), (3, 1), (2, 1)
            ]
            let head = Int(floor((wrappedPhase / animationDuration) * Double(ring.count) + 1e-9)) % ring.count
            switch style.workingAnimation {
            case .scanRunner:
                let dim = scaled(srcColor, by: 0.22)
                for (idx, coord) in ring.enumerated() {
                    let bright = (idx == head || idx == (head + 1) % ring.count)
                    setPixel(row: coord.0, col: coord.1, color: bright ? srcColor : dim)
                }
            case .cometTrail:
                for (idx, coord) in ring.enumerated() {
                    let dist = (head - idx + ring.count) % ring.count
                    let gain: Double = switch dist {
                    case 0: 1.0
                    case 1: 0.72
                    case 2: 0.45
                    case 3: 0.25
                    default: 0.10
                    }
                    setPixel(row: coord.0, col: coord.1, color: scaled(srcColor, by: gain))
                }
            case .breathe:
                let color = scaled(srcColor, by: 0.24 + 0.76 * pulse)
                for coord in ring {
                    setPixel(row: coord.0, col: coord.1, color: color)
                }
            case .steady:
                let color = scaled(srcColor, by: 0.85)
                for coord in ring {
                    setPixel(row: coord.0, col: coord.1, color: color)
                }
            }
            // Center core dot
            setPixel(row: 2, col: 2, color: scaled(srcColor, by: 0.35))
            setPixel(row: 2, col: 3, color: scaled(srcColor, by: 0.35))
            setPixel(row: 3, col: 2, color: scaled(srcColor, by: 0.35))
            setPixel(row: 3, col: 3, color: scaled(srcColor, by: 0.35))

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
            // Bold '!' glyph centered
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
            // Bold '×' glyph centered
            for coord in [(1, 1), (1, 4), (2, 2), (2, 3), (3, 2), (3, 3), (4, 1), (4, 4)] {
                setPixel(row: coord.0, col: coord.1, color: color)
            }
            setPixel(row: 0, col: 0, color: srcColor)

        case .completed:
            // Crisp '✓' checkmark
            for coord in [(3, 1), (4, 2), (3, 3), (2, 4), (1, 5)] {
                setPixel(row: coord.0, col: coord.1, color: style.completedMatrixColor)
            }
            setPixel(row: 0, col: 0, color: srcColor)

        case .cancelled:
            // Clean horizontal pause/cancel bar
            for col in 1...4 {
                setPixel(row: 2, col: col, color: style.cancelledColor)
                setPixel(row: 3, col: col, color: style.cancelledColor)
            }
            setPixel(row: 0, col: 0, color: srcColor)
        }

        // Bottom row mini task indicator strip when multiple tasks are active
        if displayed.count > 1 {
            for (idx, event) in displayed.prefix(columns).enumerated() {
                let c = (event.task == primary.task) ? white : scaled(sourceColor(for: event.task.source, style: style), by: 0.45)
                setPixel(row: 5, col: idx, color: c)
            }
        }

        return pixels
    }

    private static func renderCornerBadge(
        displayed: [AIEvent],
        focusedTaskID: AITaskID?,
        acknowledgedEventIDs: [AITaskID: String],
        step: Int,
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
            pixels[row * columns + col] = color
        }

        // Top-right 3×3 minimalist zone (rows 0...2, cols 3...5)
        let outerRing: [(Int, Int)] = [(0, 3), (0, 4), (1, 5), (2, 5), (2, 4), (2, 3), (1, 3)]
        setPixel(row: 0, col: 5, color: srcColor)

        switch primary.state {
        case .working:
            let inner: [(Int, Int)] = [(0, 3), (0, 4), (1, 4), (1, 3)]
            let head = step % inner.count
            switch style.workingAnimation {
            case .scanRunner:
                let dim = scaled(srcColor, by: 0.22)
                for (idx, coord) in inner.enumerated() {
                    setPixel(row: coord.0, col: coord.1, color: idx == head ? srcColor : dim)
                }
            case .cometTrail:
                for (idx, coord) in inner.enumerated() {
                    let dist = (head - idx + inner.count) % inner.count
                    let gain: Double = switch dist {
                    case 0: 1.0
                    case 1: 0.55
                    case 2: 0.25
                    default: 0.10
                    }
                    setPixel(row: coord.0, col: coord.1, color: scaled(srcColor, by: gain))
                }
            case .breathe:
                let c = scaled(srcColor, by: 0.25 + 0.75 * pulse)
                for coord in inner { setPixel(row: coord.0, col: coord.1, color: c) }
            case .steady:
                let c = scaled(srcColor, by: 0.80)
                for coord in inner { setPixel(row: coord.0, col: coord.1, color: c) }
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
            let c = scaled(style.awaitingMatrixColor, by: factor)
            for coord in outerRing { setPixel(row: coord.0, col: coord.1, color: c) }
            setPixel(row: 1, col: 4, color: c)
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
            let c = scaled(style.failedColor, by: factor)
            for coord in outerRing { setPixel(row: coord.0, col: coord.1, color: c) }
            setPixel(row: 1, col: 4, color: c)
        case .completed:
            for coord in [(1, 3), (2, 4), (1, 5), (0, 4)] {
                setPixel(row: coord.0, col: coord.1, color: style.completedMatrixColor)
            }
        case .cancelled:
            for coord in [(1, 3), (1, 4), (1, 5)] {
                setPixel(row: coord.0, col: coord.1, color: style.cancelledColor)
            }
        }

        return pixels
    }

    private static func renderProgressBar(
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

        // Row 0: task source roster, Row 1: focused task marker
        for (idx, event) in displayed.prefix(columns).enumerated() {
            pixels[idx] = sourceColor(for: event.task.source, style: style)
            if event.task == primary.task {
                pixels[columns + idx] = white
            }
        }

        // Rows 4 & 5: full-width 6-column progress / status bar
        func setBar(col: Int, color: RGBColor) {
            pixels[4 * columns + col] = color
            pixels[5 * columns + col] = color
        }

        switch primary.state {
        case .working:
            let head = Int(floor((wrappedPhase / animationDuration) * Double(columns) + 1e-9)) % columns
            switch style.workingAnimation {
            case .scanRunner:
                let dim = scaled(srcColor, by: 0.20)
                for col in 0..<columns {
                    setBar(col: col, color: col == head ? srcColor : dim)
                }
            case .cometTrail:
                for col in 0..<columns {
                    let dist = (head - col + columns) % columns
                    let gain: Double = switch dist {
                    case 0: 1.0
                    case 1: 0.62
                    case 2: 0.30
                    case 3: 0.14
                    default: 0.06
                    }
                    setBar(col: col, color: scaled(srcColor, by: gain))
                }
            case .breathe:
                let c = scaled(srcColor, by: 0.22 + 0.78 * pulse)
                for col in 0..<columns { setBar(col: col, color: c) }
            case .steady:
                let c = scaled(srcColor, by: 0.80)
                for col in 0..<columns { setBar(col: col, color: c) }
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
            let c = scaled(style.awaitingMatrixColor, by: factor)
            for col in 0..<columns { setBar(col: col, color: c) }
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
            let c = scaled(style.failedColor, by: factor)
            for col in 0..<columns { setBar(col: col, color: c) }
        case .completed:
            for col in 0..<columns { setBar(col: col, color: style.completedMatrixColor) }
        case .cancelled:
            for col in 0..<columns { setBar(col: col, color: style.cancelledColor) }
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
        case .centeredIcon, .progressBar:
            stepCount = 12
        case .multiTaskRows, .cornerBadge:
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
        let lowFactor: Double
        let highFactor: Double
        let kind: UInt8

        switch state {
        case .awaitingUser:
            baseColor = style.awaitingBacklightColor
            name = "ai.urgentAlert.awaitingUser"
            duration = 1.8
            lowFactor = 0.22
            highFactor = 0.88
            kind = 0x11
        case .failed:
            baseColor = style.failedColor
            name = "ai.urgentAlert.failed"
            duration = 1.4
            lowFactor = 0.16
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

        case .urgentFlash:
            let flashDuration: TimeInterval = 0.72
            let stepCount = 12
            let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
                let progress = Double(step) / Double(stepCount)
                let time = step == stepCount ? flashDuration : progress * flashDuration
                let raw = (step == 0 || step == stepCount) ? 1.0 : (0.5 + 0.5 * cos(progress * 2.0 * .pi))
                let sharp = raw > 0.45 ? 1.0 : 0.08
                let factor = lowFactor * 0.5 + (highFactor - lowFactor * 0.5) * sharp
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
