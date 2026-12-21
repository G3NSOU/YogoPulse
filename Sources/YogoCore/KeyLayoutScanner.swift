import Foundation

public enum KeyLayoutScanMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case rowByRow
    case columnByColumn
    case keyByKey
    case allKeysCheck

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .rowByRow: "逐行扫灯 (R0→R5)"
        case .columnByColumn: "逐列扫灯 (C0→C15)"
        case .keyByKey: "逐键扫灯 (#0→#83)"
        case .allKeysCheck: "全 84 键点亮（核对旋钮/侧灯）"
        }
    }

    public var stepCount: Int {
        switch self {
        case .rowByRow: YogoKeyLayout.rowCount
        case .columnByColumn: YogoKeyLayout.columnCount
        case .keyByKey: YogoKeyLayout.keyCount
        case .allKeysCheck: 1
        }
    }
}

public enum KeyLayoutScannerError: Error, LocalizedError, Equatable, Sendable {
    case invalidKeyIndex(Int)
    case invalidRow(Int)
    case invalidColumn(Int)
    case invalidStepDuration

    public var errorDescription: String? {
        switch self {
        case .invalidKeyIndex(let index): "无效的 LED 索引：\(index)（有效范围 0–83）"
        case .invalidRow(let row): "无效的物理行号：\(row)（有效范围 0–5）"
        case .invalidColumn(let column): "无效的逻辑列号：\(column)（有效范围 0–15）"
        case .invalidStepDuration: "扫灯单步时长必须为正且满足传输帧率下限"
        }
    }
}

/// Generates keys-only (`pixels == nil`) hardware verification frames and
/// bounded non-looping sweep animations grounded in `YogoKeyLayout` (firmware 1.26).
public enum KeyLayoutScanner {
    public static let defaultHighlight = RGBColor(red: 255, green: 255, blue: 255)
    public static let defaultDimAnchor = RGBColor(red: 6, green: 10, blue: 16)
    public static let defaultColumnColor = RGBColor(red: 0, green: 215, blue: 235)
    public static let defaultAllKeysColor = RGBColor(red: 160, green: 210, blue: 220)

    /// Distinct high-contrast color per physical row (R0–R5).
    public static let rowPalette: [RGBColor] = [
        RGBColor(red: 235, green: 36, blue: 36),   // R0: Red
        RGBColor(red: 255, green: 72, blue: 0),    // R1: Warm Orange-Amber
        RGBColor(red: 0, green: 220, blue: 85),    // R2: Green
        RGBColor(red: 0, green: 210, blue: 235),   // R3: Cyan
        RGBColor(red: 25, green: 110, blue: 255),  // R4: Blue
        RGBColor(red: 190, green: 35, blue: 255)   // R5: Purple
    ]

    public static func rowColor(for row: Int) -> RGBColor {
        guard (0..<rowPalette.count).contains(row) else {
            return defaultAllKeysColor
        }
        return rowPalette[row]
    }

    public static func recommendedPlaybackFPS(for transport: YogoTransport) -> Double {
        switch transport {
        case .wired: 10.0
        case .wireless: transport.maxAnimationFPS(includesBacklight: true)
        }
    }

    public static func recommendedStepDuration(
        for mode: KeyLayoutScanMode,
        transport: YogoTransport
    ) -> TimeInterval {
        let base: TimeInterval
        switch (mode, transport) {
        case (.rowByRow, .wired): base = 0.80
        case (.columnByColumn, .wired): base = 0.35
        case (.keyByKey, .wired): base = 0.25
        case (.allKeysCheck, .wired): base = 4.0
        case (.rowByRow, .wireless): base = 0.90
        case (.columnByColumn, .wireless): base = 0.50
        case (.keyByKey, .wireless): base = 0.45
        case (.allKeysCheck, .wireless): base = 4.0
        }
        let minSafe = 1.25 / transport.maxAnimationFPS(includesBacklight: true)
        return max(base, minSafe)
    }

    public static func singleKeyFrame(
        index: Int,
        highlight: RGBColor = defaultHighlight,
        dimAnchor: RGBColor = defaultDimAnchor
    ) throws -> LightingFrame {
        guard (0..<YogoKeyLayout.keyCount).contains(index) else {
            throw KeyLayoutScannerError.invalidKeyIndex(index)
        }
        var keys = Array(repeating: dimAnchor, count: YogoKeyLayout.keyCount)
        keys[index] = highlight
        return try LightingFrame(pixels: nil, keys: keys)
    }

    public static func singleRowFrame(
        row: Int,
        color: RGBColor? = nil
    ) throws -> LightingFrame {
        guard (0..<YogoKeyLayout.rowCount).contains(row) else {
            throw KeyLayoutScannerError.invalidRow(row)
        }
        let litColor = color ?? rowColor(for: row)
        let black = RGBColor(red: 0, green: 0, blue: 0)
        let keys = YogoKeyLayout.positions.map { position in
            position.row == row ? litColor : black
        }
        return try LightingFrame(pixels: nil, keys: keys)
    }

    public static func singleColumnFrame(
        column: Int,
        color: RGBColor = defaultColumnColor
    ) throws -> LightingFrame {
        guard (0..<YogoKeyLayout.columnCount).contains(column) else {
            throw KeyLayoutScannerError.invalidColumn(column)
        }
        let black = RGBColor(red: 0, green: 0, blue: 0)
        let keys = YogoKeyLayout.positions.map { position in
            position.column == column ? color : black
        }
        return try LightingFrame(pixels: nil, keys: keys)
    }

    public static func allKeysCheckFrame(
        color: RGBColor = defaultAllKeysColor
    ) throws -> LightingFrame {
        try LightingFrame(
            pixels: nil,
            keys: Array(repeating: color, count: YogoKeyLayout.keyCount)
        )
    }

    public static func scanAnimation(
        mode: KeyLayoutScanMode,
        transport: YogoTransport,
        stepDuration: TimeInterval? = nil
    ) throws -> LightingAnimation {
        let resolvedStep = stepDuration ?? recommendedStepDuration(for: mode, transport: transport)
        let minAllowed = 1.0 / transport.maxAnimationFPS(includesBacklight: true)
        guard resolvedStep.isFinite, resolvedStep > 0, resolvedStep + 1e-9 >= minAllowed else {
            throw KeyLayoutScannerError.invalidStepDuration
        }

        let steps = mode.stepCount
        let keyframes: [LightingKeyframe] = try (0..<steps).map { step in
            let frame: LightingFrame
            switch mode {
            case .rowByRow:
                frame = try singleRowFrame(row: step)
            case .columnByColumn:
                frame = try singleColumnFrame(column: step)
            case .keyByKey:
                frame = try singleKeyFrame(index: step)
            case .allKeysCheck:
                frame = try allKeysCheckFrame()
            }
            return LightingKeyframe(
                id: keyframeID(mode: mode, index: step),
                time: Double(step) * resolvedStep,
                frame: frame
            )
        }

        return try LightingAnimation(
            name: "scanner.\(mode.rawValue).\(transport.rawValue)",
            duration: Double(steps) * resolvedStep,
            loops: false,
            interpolation: .step,
            keyframes: keyframes
        )
    }

    public static func activeStepIndex(
        mode: KeyLayoutScanMode,
        elapsed: TimeInterval,
        stepDuration: TimeInterval
    ) -> Int? {
        guard elapsed.isFinite, elapsed >= 0, stepDuration.isFinite, stepDuration > 0 else {
            return nil
        }
        let step = Int(floor((elapsed + 1e-9) / stepDuration))
        guard (0..<mode.stepCount).contains(step) else {
            return nil
        }
        return step
    }

    private static func keyframeID(mode: KeyLayoutScanMode, index: Int) -> UUID {
        let modeCode: UInt8
        switch mode {
        case .rowByRow: modeCode = 0x01
        case .columnByColumn: modeCode = 0x02
        case .keyByKey: modeCode = 0x03
        case .allKeysCheck: modeCode = 0x04
        }
        return UUID(uuid: (
            0x59, 0x4F, 0x47, 0x4F, 0x53, 0x43, 0x00, 0x01,
            modeCode, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, UInt8(truncatingIfNeeded: index)
        ))
    }
}
