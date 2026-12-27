import Foundation

public enum KeyGesture: String, CaseIterable, Codable, Hashable, Sendable {
    case singlePress
    case doublePress
    case longPress

    public var label: String {
        switch self {
        case .singlePress: "单击"
        case .doublePress: "双击"
        case .longPress: "长按"
        }
    }
}

public struct GestureActionRule: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var control: KeyboardControl
    public var gesture: KeyGesture
    public var scope: ActionScope
    public var action: KeyboardAction
    public var priority: Int
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        control: KeyboardControl,
        gesture: KeyGesture = .singlePress,
        scope: ActionScope = .global,
        action: KeyboardAction,
        priority: Int = 0,
        enabled: Bool = true
    ) {
        self.id = id
        self.control = control
        self.gesture = gesture
        self.scope = scope
        self.action = action
        self.priority = priority
        self.enabled = enabled
    }
}

public struct SceneProfile: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var appBundleIdentifiers: [String]
    public var actionRules: [GestureActionRule]
    public var ambientAnimationID: UUID?
    public var disturbanceOverride: LightingDisturbancePolicy?

    public init(
        id: String,
        name: String,
        appBundleIdentifiers: [String] = [],
        actionRules: [GestureActionRule] = [],
        ambientAnimationID: UUID? = nil,
        disturbanceOverride: LightingDisturbancePolicy? = nil
    ) {
        self.id = id
        self.name = name
        self.appBundleIdentifiers = appBundleIdentifiers
        self.actionRules = actionRules
        self.ambientAnimationID = ambientAnimationID
        self.disturbanceOverride = disturbanceOverride
    }
}

public struct SavedLightingAnimation: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var animation: LightingAnimation
    public var updatedAt: Date

    public init(id: UUID = UUID(), animation: LightingAnimation, updatedAt: Date = Date()) {
        self.id = id
        self.animation = animation
        self.updatedAt = updatedAt
    }
}

public enum InputMethodIndicatorMode: String, CaseIterable, Codable, Hashable, Sendable {
    case transientOnSwitch
    case persistent

    public var label: String {
        switch self {
        case .transientOnSwitch: "切换时瞬时提示 1.5s（默认）"
        case .persistent: "常驻显示"
        }
    }
}

public enum BacklightCalibrationPreset: String, CaseIterable, Codable, Hashable, Sendable {
    case neutral
    case blueTranslucentSwitch
    case warmTintedKeycap
    case custom

    public var label: String {
        switch self {
        case .neutral: "标准直出"
        case .blueTranslucentSwitch: "粉孤岛轴"
        case .warmTintedKeycap: "茶灰/深色键帽"
        case .custom: "自定义"
        }
    }

    public var defaultGains: (red: Double, green: Double, blue: Double) {
        switch self {
        case .neutral: (1.00, 1.00, 1.00)
        case .blueTranslucentSwitch: (1.00, 0.40, 0.45)
        case .warmTintedKeycap: (1.00, 0.72, 0.65)
        case .custom: (1.00, 1.00, 1.00)
        }
    }
}

/// Optional per-channel white-balance compensation applied exclusively to
/// per-key backlight (`0x2E`) frames. Never mutates the unobstructed 6×6 dot matrix (`0x3C`).
public struct BacklightColorCalibration: Codable, Equatable, Sendable {
    public static let minGain: Double = 0.20
    public static let maxGain: Double = 1.00

    public var preset: BacklightCalibrationPreset
    public var redGain: Double
    public var greenGain: Double
    public var blueGain: Double

    public static let neutral = BacklightColorCalibration(
        preset: .neutral, redGain: 1.00, greenGain: 1.00, blueGain: 1.00
    )
    public static let blueTranslucentSwitch = BacklightColorCalibration(
        preset: .blueTranslucentSwitch, redGain: 1.00, greenGain: 0.40, blueGain: 0.45
    )
    public static let warmTintedKeycap = BacklightColorCalibration(
        preset: .warmTintedKeycap, redGain: 1.00, greenGain: 0.72, blueGain: 0.65
    )

    public init(
        preset: BacklightCalibrationPreset = .neutral,
        redGain: Double = 1.00,
        greenGain: Double = 1.00,
        blueGain: Double = 1.00
    ) {
        self.preset = preset
        self.redGain = Self.clamp(redGain)
        self.greenGain = Self.clamp(greenGain)
        self.blueGain = Self.clamp(blueGain)
    }

    public init(preset: BacklightCalibrationPreset) {
        let g = preset.defaultGains
        self.init(preset: preset, redGain: g.red, greenGain: g.green, blueGain: g.blue)
    }

    private enum CodingKeys: String, CodingKey {
        case preset, redGain, greenGain, blueGain
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let preset = try container.decodeIfPresent(BacklightCalibrationPreset.self, forKey: .preset) ?? .neutral
        let defaults = preset.defaultGains
        self.init(
            preset: preset,
            redGain: try container.decodeIfPresent(Double.self, forKey: .redGain) ?? defaults.red,
            greenGain: try container.decodeIfPresent(Double.self, forKey: .greenGain) ?? defaults.green,
            blueGain: try container.decodeIfPresent(Double.self, forKey: .blueGain) ?? defaults.blue
        )
    }

    public var isIdentity: Bool {
        abs(redGain - 1.0) < 0.001 && abs(greenGain - 1.0) < 0.001 && abs(blueGain - 1.0) < 0.001
    }

    public func apply(to color: RGBColor) -> RGBColor {
        guard !isIdentity else { return color }
        return RGBColor(
            red: UInt8(min(255.0, max(0.0, (Double(color.red) * redGain).rounded()))),
            green: UInt8(min(255.0, max(0.0, (Double(color.green) * greenGain).rounded()))),
            blue: UInt8(min(255.0, max(0.0, (Double(color.blue) * blueGain).rounded())))
        )
    }

    public func apply(to frame: LightingFrame) -> LightingFrame {
        guard !isIdentity, let keys = frame.keys else { return frame }
        let calibratedKeys = keys.map { apply(to: $0) }
        return (try? LightingFrame(pixels: frame.pixels, keys: calibratedKeys)) ?? frame
    }

    /// Approximate inverse mapping from hardware-calibrated RGB back to logical uncalibrated RGB
    /// so Lighting Studio can always present clean user-facing colors.
    public func invert(_ hardwareColor: RGBColor) -> RGBColor {
        guard !isIdentity else { return hardwareColor }
        return RGBColor(
            red: UInt8(min(255.0, max(0.0, (Double(hardwareColor.red) / redGain).rounded()))),
            green: UInt8(min(255.0, max(0.0, (Double(hardwareColor.green) / greenGain).rounded()))),
            blue: UInt8(min(255.0, max(0.0, (Double(hardwareColor.blue) / blueGain).rounded())))
        )
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(maxGain, max(minGain, value))
    }
}

/// Standard 7-color per-row + rightmost-column calibration pattern matching ATK YOGO 75 PRO
/// physical rows (R0 F-row White → R5 Space-row Blue, rightmost column Magenta/Purple).
public enum BacklightCalibrationTestPattern {
    public struct Band: Identifiable, Equatable, Sendable {
        public let id: String
        public let label: String
        public let regionHint: String
        public let color: RGBColor

        public init(id: String, label: String, regionHint: String, color: RGBColor) {
            self.id = id
            self.label = label
            self.regionHint = regionHint
            self.color = color
        }
    }

    public static let rightmostColumnIndices: Set<Int> = [15, 30, 45, 59, 73, 83]

    public static let bands: [Band] = [
        Band(id: "white", label: "纯白", regionHint: "F 行", color: RGBColor(red: 255, green: 255, blue: 255)),
        Band(id: "red", label: "红 R", regionHint: "数字行", color: RGBColor(red: 255, green: 0, blue: 0)),
        Band(id: "yellow", label: "黄 Y", regionHint: "Q 行", color: RGBColor(red: 255, green: 255, blue: 0)),
        Band(id: "green", label: "绿 G", regionHint: "A 行", color: RGBColor(red: 0, green: 255, blue: 0)),
        Band(id: "cyan", label: "青 C", regionHint: "Z 行", color: RGBColor(red: 0, green: 255, blue: 255)),
        Band(id: "blue", label: "蓝 B", regionHint: "Space 行", color: RGBColor(red: 0, green: 0, blue: 255)),
        Band(id: "magenta", label: "紫 M", regionHint: "最右列", color: RGBColor(red: 255, green: 0, blue: 255))
    ]

    public static func sevenColorKeys() -> [RGBColor] {
        var keys = [RGBColor](repeating: RGBColor(red: 0, green: 0, blue: 0), count: YogoKeyLayout.keyCount)
        let magenta = bands[6].color
        for pos in YogoKeyLayout.positions {
            if rightmostColumnIndices.contains(pos.index) {
                keys[pos.index] = magenta
            } else if (0..<6).contains(pos.row) {
                keys[pos.index] = bands[pos.row].color
            }
        }
        return keys
    }

    public static func sevenColorFrame() throws -> LightingFrame {
        try LightingFrame(pixels: nil, keys: sevenColorKeys())
    }
}

public enum AIMatrixLayoutStyle: String, CaseIterable, Codable, Hashable, Sendable {
    case multiTaskRows
    case centeredIcon
    case cornerBadge

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case Self.multiTaskRows.rawValue, "progressBar":
            self = .multiTaskRows
        case Self.centeredIcon.rawValue:
            self = .centeredIcon
        case Self.cornerBadge.rawValue, "compactGrid":
            self = .cornerBadge
        default:
            self = .multiTaskRows
        }
    }

    public var label: String {
        switch self {
        case .multiTaskRows: "多任务逐行看板"
        case .centeredIcon: "居中状态图标"
        case .cornerBadge: "九宫格多任务矩阵"
        }
    }

    public var summary: String {
        switch self {
        case .multiTaskRows: "最多 6 行任务：左列来源色、其余 5 列完整动效，焦点白点叠加在最后一列"
        case .centeredIcon: "前 5 行（6×5）展示焦点任务赛博波纹 / 状态图标，底行完整显示多任务序列（紫/白/蓝）随旋钮切换"
        case .cornerBadge: "9 个 2×2 像素矩阵同屏最多 9 任务：左上焦点白灯、左下等待/失败状态灯"
        }
    }

    public var maxVisibleTasks: Int {
        switch self {
        case .multiTaskRows, .centeredIcon: 6
        case .cornerBadge: 9
        }
    }
}

public enum AIAnimationSlot: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case working
    case awaitingUser
    case failed
    case completed

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .working: "进行中"
        case .awaitingUser: "等待确认"
        case .failed: "失败 / 限额"
        case .completed: "任务完成"
        }
    }

    public var shortBadge: String {
        switch self {
        case .working: "AI·进行中"
        case .awaitingUser: "AI·等待"
        case .failed: "AI·失败"
        case .completed: "AI·完成"
        }
    }
}

public enum AIWorkingAnimationStyle: String, CaseIterable, Codable, Hashable, Sendable {
    case scanRunner
    case cometTrail
    case breathe
    case steady

    public var label: String {
        switch self {
        case .scanRunner: "扫描跑马灯"
        case .cometTrail: "彗星拖尾"
        case .breathe: "柔和呼吸"
        case .steady: "常亮静态"
        }
    }
}

public enum AIAlertAnimationStyle: String, CaseIterable, Codable, Hashable, Sendable {
    case breathe
    case urgentFlash
    case steady

    public var label: String {
        switch self {
        case .breathe: "柔和呼吸"
        case .urgentFlash: "急促闪烁"
        case .steady: "常亮提醒"
        }
    }
}

public enum AICompletionEffectStyle: String, CaseIterable, Codable, Hashable, Sendable {
    case rightToLeftRipple
    case leftToRightRipple
    case doublePulse
    case none

    public var label: String {
        switch self {
        case .rightToLeftRipple: "右→左波纹"
        case .leftToRightRipple: "左→右波纹"
        case .doublePulse: "全键双呼吸"
        case .none: "关闭完成背光"
        }
    }
}

/// Customizable AI event dot-matrix / backlight color, layout, motion, and
/// optional `LightingLibrary` animation bindings. Fully backward-compatible
/// with older `config.json` files via `decodeIfPresent`.
public struct AILightingStyleConfig: Codable, Equatable, Sendable {
    public var codexColor: RGBColor
    public var antigravityColor: RGBColor
    public var customColor: RGBColor

    public var awaitingMatrixColor: RGBColor
    public var awaitingBacklightColor: RGBColor
    public var failedColor: RGBColor
    public var completedMatrixColor: RGBColor
    public var completedBacklightColor: RGBColor
    public var cancelledColor: RGBColor

    public var matrixLayout: AIMatrixLayoutStyle
    public var workingAnimation: AIWorkingAnimationStyle
    public var alertAnimation: AIAlertAnimationStyle
    public var completionEffect: AICompletionEffectStyle

    public var customWorkingAnimationID: UUID?
    public var customAwaitingAnimationID: UUID?
    public var customFailedAnimationID: UUID?
    public var customCompletionAnimationID: UUID?
    public var centeredRippleCustomColor: RGBColor?

    public static let `default` = AILightingStyleConfig()

    private enum CodingKeys: String, CodingKey {
        case codexColor
        case antigravityColor
        case customColor
        case awaitingMatrixColor
        case awaitingBacklightColor
        case failedColor
        case completedMatrixColor
        case completedBacklightColor
        case cancelledColor
        case matrixLayout
        case workingAnimation
        case alertAnimation
        case completionEffect
        case customWorkingAnimationID
        case customAwaitingAnimationID
        case customFailedAnimationID
        case customCompletionAnimationID
        case centeredRippleCustomColor
    }

    public init(
        codexColor: RGBColor = RGBColor(red: 190, green: 30, blue: 255),
        antigravityColor: RGBColor = RGBColor(red: 0, green: 110, blue: 255),
        customColor: RGBColor = RGBColor(red: 0, green: 215, blue: 175),
        awaitingMatrixColor: RGBColor = RGBColor(red: 255, green: 168, blue: 0),
        awaitingBacklightColor: RGBColor = RGBColor(red: 255, green: 52, blue: 0),
        failedColor: RGBColor = RGBColor(red: 255, green: 0, blue: 0),
        completedMatrixColor: RGBColor = RGBColor(red: 0, green: 210, blue: 95),
        completedBacklightColor: RGBColor = RGBColor(red: 0, green: 235, blue: 175),
        cancelledColor: RGBColor = RGBColor(red: 255, green: 0, blue: 0),
        matrixLayout: AIMatrixLayoutStyle = .multiTaskRows,
        workingAnimation: AIWorkingAnimationStyle = .scanRunner,
        alertAnimation: AIAlertAnimationStyle = .breathe,
        completionEffect: AICompletionEffectStyle = .rightToLeftRipple,
        customWorkingAnimationID: UUID? = nil,
        customAwaitingAnimationID: UUID? = nil,
        customFailedAnimationID: UUID? = nil,
        customCompletionAnimationID: UUID? = nil,
        centeredRippleCustomColor: RGBColor? = nil
    ) {
        self.codexColor = codexColor
        self.antigravityColor = antigravityColor
        self.customColor = customColor
        self.awaitingMatrixColor = awaitingMatrixColor
        self.awaitingBacklightColor = awaitingBacklightColor
        self.failedColor = failedColor
        self.completedMatrixColor = completedMatrixColor
        self.completedBacklightColor = completedBacklightColor
        self.cancelledColor = cancelledColor
        self.matrixLayout = matrixLayout
        self.workingAnimation = workingAnimation
        self.alertAnimation = alertAnimation
        self.completionEffect = completionEffect
        self.customWorkingAnimationID = customWorkingAnimationID
        self.customAwaitingAnimationID = customAwaitingAnimationID
        self.customFailedAnimationID = customFailedAnimationID
        self.customCompletionAnimationID = customCompletionAnimationID
        self.centeredRippleCustomColor = centeredRippleCustomColor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        self.codexColor = try c.decodeIfPresent(RGBColor.self, forKey: .codexColor) ?? d.codexColor
        self.antigravityColor = try c.decodeIfPresent(RGBColor.self, forKey: .antigravityColor) ?? d.antigravityColor
        self.customColor = try c.decodeIfPresent(RGBColor.self, forKey: .customColor) ?? d.customColor
        self.awaitingMatrixColor = try c.decodeIfPresent(RGBColor.self, forKey: .awaitingMatrixColor) ?? d.awaitingMatrixColor
        self.awaitingBacklightColor = try c.decodeIfPresent(RGBColor.self, forKey: .awaitingBacklightColor) ?? d.awaitingBacklightColor
        self.failedColor = try c.decodeIfPresent(RGBColor.self, forKey: .failedColor) ?? d.failedColor
        self.completedMatrixColor = try c.decodeIfPresent(RGBColor.self, forKey: .completedMatrixColor) ?? d.completedMatrixColor
        self.completedBacklightColor = try c.decodeIfPresent(RGBColor.self, forKey: .completedBacklightColor) ?? d.completedBacklightColor
        self.cancelledColor = try c.decodeIfPresent(RGBColor.self, forKey: .cancelledColor) ?? d.cancelledColor
        self.matrixLayout = try c.decodeIfPresent(AIMatrixLayoutStyle.self, forKey: .matrixLayout) ?? d.matrixLayout
        self.workingAnimation = try c.decodeIfPresent(AIWorkingAnimationStyle.self, forKey: .workingAnimation) ?? d.workingAnimation
        self.alertAnimation = try c.decodeIfPresent(AIAlertAnimationStyle.self, forKey: .alertAnimation) ?? d.alertAnimation
        self.completionEffect = try c.decodeIfPresent(AICompletionEffectStyle.self, forKey: .completionEffect) ?? d.completionEffect
        self.customWorkingAnimationID = try c.decodeIfPresent(UUID.self, forKey: .customWorkingAnimationID)
        self.customAwaitingAnimationID = try c.decodeIfPresent(UUID.self, forKey: .customAwaitingAnimationID)
        self.customFailedAnimationID = try c.decodeIfPresent(UUID.self, forKey: .customFailedAnimationID)
        self.customCompletionAnimationID = try c.decodeIfPresent(UUID.self, forKey: .customCompletionAnimationID)
        self.centeredRippleCustomColor = try c.decodeIfPresent(RGBColor.self, forKey: .centeredRippleCustomColor)
    }

    public func color(for source: AIEventSource) -> RGBColor {
        switch source {
        case .codex: codexColor
        case .antigravity: antigravityColor
        case .custom: customColor
        }
    }

    public func resolvedCenteredRippleColor(for source: AIEventSource) -> RGBColor {
        centeredRippleCustomColor ?? color(for: source)
    }

    @discardableResult
    public mutating func clearCustomAnimationReference(_ id: UUID) -> Bool {
        var cleared = false
        if customWorkingAnimationID == id {
            customWorkingAnimationID = nil
            cleared = true
        }
        if customAwaitingAnimationID == id {
            customAwaitingAnimationID = nil
            cleared = true
        }
        if customFailedAnimationID == id {
            customFailedAnimationID = nil
            cleared = true
        }
        if customCompletionAnimationID == id {
            customCompletionAnimationID = nil
            cleared = true
        }
        return cleared
    }

    public mutating func pruneDanglingCustomAnimations(validIDs: Set<UUID>) {
        if let id = customWorkingAnimationID, !validIDs.contains(id) { customWorkingAnimationID = nil }
        if let id = customAwaitingAnimationID, !validIDs.contains(id) { customAwaitingAnimationID = nil }
        if let id = customFailedAnimationID, !validIDs.contains(id) { customFailedAnimationID = nil }
        if let id = customCompletionAnimationID, !validIDs.contains(id) { customCompletionAnimationID = nil }
    }

    public func customAnimationID(for slot: AIAnimationSlot) -> UUID? {
        switch slot {
        case .working: customWorkingAnimationID
        case .awaitingUser: customAwaitingAnimationID
        case .failed: customFailedAnimationID
        case .completed: customCompletionAnimationID
        }
    }

    public mutating func setCustomAnimationID(_ id: UUID?, for slot: AIAnimationSlot) {
        switch slot {
        case .working: customWorkingAnimationID = id
        case .awaitingUser: customAwaitingAnimationID = id
        case .failed: customFailedAnimationID = id
        case .completed: customCompletionAnimationID = id
        }
    }

    public func boundSlots(for animationID: UUID) -> [AIAnimationSlot] {
        AIAnimationSlot.allCases.filter { customAnimationID(for: $0) == animationID }
    }
}

public enum DotMatrixBrightness {
    public static let minLevel: Double = 0.0
    public static let maxLevel: Double = 1.0
    public static let defaultStep: Double = 0.10

    public static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return maxLevel }
        return min(maxLevel, max(minLevel, value))
    }

    public static func apply(_ brightness: Double, to color: RGBColor) -> RGBColor {
        let clamped = clamp(brightness)
        if clamped >= 0.999 { return color }
        if clamped <= 0.001 { return RGBColor(red: 0, green: 0, blue: 0) }
        // Never lift colors that are already black / invisible in 16-bit RGB565.
        if color.red < 8 && color.green < 4 && color.blue < 8 {
            return RGBColor(red: 0, green: 0, blue: 0)
        }

        let effectiveScale = max(clamped, 8.0 / 255.0)
        var red = UInt8(min(255.0, max(0.0, (Double(color.red) * effectiveScale).rounded())))
        var green = UInt8(min(255.0, max(0.0, (Double(color.green) * effectiveScale).rounded())))
        var blue = UInt8(min(255.0, max(0.0, (Double(color.blue) * effectiveScale).rounded())))

        let allZeroInRGB565 = (red >> 3) == 0 && (green >> 2) == 0 && (blue >> 3) == 0
        let lostDominantRB = (color.red >= 8 || color.blue >= 8)
            && max(color.red, color.blue) >= color.green
            && (red >> 3) == 0
            && (blue >> 3) == 0

        if allZeroInRGB565 || lostDominantRB {
            if color.red >= 8 || color.blue >= 8 {
                let peak = Double(max(color.red, max(color.green, color.blue)))
                let floorScale = min(1.0, 8.0 / peak)
                red = UInt8(min(Double(color.red), max(0.0, (Double(color.red) * floorScale).rounded())))
                green = UInt8(min(Double(color.green), max(0.0, (Double(color.green) * floorScale).rounded())))
                blue = UInt8(min(Double(color.blue), max(0.0, (Double(color.blue) * floorScale).rounded())))
            } else {
                green = max(green, 4)
            }
        }
        return RGBColor(red: red, green: green, blue: blue)
    }

    /// Scales only the 6×6 dot-matrix (`0x3C`) pixels; never mutates per-key backlight (`0x2E`).
    public static func apply(_ brightness: Double, to frame: LightingFrame) -> LightingFrame {
        let clamped = clamp(brightness)
        guard clamped < 0.999, let pixels = frame.pixels else { return frame }
        let scaledPixels = pixels.map { apply(clamped, to: $0) }
        return (try? LightingFrame(pixels: scaledPixels, keys: frame.keys)) ?? frame
    }
}

public enum DotMatrixBrightnessShortcutMode: String, CaseIterable, Codable, Hashable, Sendable {
    case disabled
    case systemKeyboardBrightness
    case displayBrightnessF1F2
    case bothSystemBrightnessKeys
    case customShortcut

    public var label: String {
        switch self {
        case .disabled: "关闭"
        case .systemKeyboardBrightness: "系统键盘亮度键（推荐）"
        case .displayBrightnessF1F2: "屏幕亮度键（F1 / F2）"
        case .bothSystemBrightnessKeys: "系统键盘亮度 + F1 / F2"
        case .customShortcut: "自定义快捷键"
        }
    }
}

public enum DotMatrixBrightnessKeyInput: Equatable, Sendable {
    case systemMediaKey(code: Int, isKeyDown: Bool)
    case keyEvent(keyCode: UInt16, modifiers: Set<ActionModifier>, isKeyDown: Bool)
}

public enum DotMatrixBrightnessMatch: Equatable, Sendable {
    case ignore
    case consumeOnly
    case adjust(delta: Double)
}

public struct DotMatrixBrightnessShortcutConfig: Codable, Equatable, Sendable {
    public static let mediaBrightnessUp = 2
    public static let mediaBrightnessDown = 3
    public static let mediaIlluminationUp = 21
    public static let mediaIlluminationDown = 22
    public static let f1KeyCode: UInt16 = 122
    public static let f2KeyCode: UInt16 = 120

    public var mode: DotMatrixBrightnessShortcutMode
    public var decreaseKeyCode: UInt16
    public var increaseKeyCode: UInt16
    public var modifiers: Set<ActionModifier>
    public var step: Double

    public static let `default` = DotMatrixBrightnessShortcutConfig()

    private enum CodingKeys: String, CodingKey {
        case mode, decreaseKeyCode, increaseKeyCode, modifiers, step
    }

    public init(
        mode: DotMatrixBrightnessShortcutMode = .disabled,
        decreaseKeyCode: UInt16 = Self.f1KeyCode,
        increaseKeyCode: UInt16 = Self.f2KeyCode,
        modifiers: Set<ActionModifier> = [.option],
        step: Double = DotMatrixBrightness.defaultStep
    ) {
        self.mode = mode
        self.decreaseKeyCode = decreaseKeyCode
        self.increaseKeyCode = increaseKeyCode
        self.modifiers = modifiers
        self.step = step.isFinite ? min(0.25, max(0.05, step)) : DotMatrixBrightness.defaultStep
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        self.init(
            mode: try c.decodeIfPresent(DotMatrixBrightnessShortcutMode.self, forKey: .mode) ?? d.mode,
            decreaseKeyCode: try c.decodeIfPresent(UInt16.self, forKey: .decreaseKeyCode) ?? d.decreaseKeyCode,
            increaseKeyCode: try c.decodeIfPresent(UInt16.self, forKey: .increaseKeyCode) ?? d.increaseKeyCode,
            modifiers: try c.decodeIfPresent(Set<ActionModifier>.self, forKey: .modifiers) ?? d.modifiers,
            step: try c.decodeIfPresent(Double.self, forKey: .step) ?? d.step
        )
    }

    public var handlesDisplayBrightnessKeys: Bool {
        mode == .displayBrightnessF1F2 || mode == .bothSystemBrightnessKeys
    }

    public var summaryLabel: String {
        switch mode {
        case .disabled: "未绑键"
        case .systemKeyboardBrightness: "键盘亮度键"
        case .displayBrightnessF1F2: "F1 / F2"
        case .bothSystemBrightnessKeys: "亮度键全映射"
        case .customShortcut: "自定义"
        }
    }

    public func match(_ input: DotMatrixBrightnessKeyInput) -> DotMatrixBrightnessMatch {
        func outcome(delta: Double, isKeyDown: Bool) -> DotMatrixBrightnessMatch {
            isKeyDown ? .adjust(delta: delta) : .consumeOnly
        }

        switch mode {
        case .disabled:
            return .ignore

        case .systemKeyboardBrightness:
            guard case .systemMediaKey(let code, let isKeyDown) = input else { return .ignore }
            switch code {
            case Self.mediaIlluminationDown: return outcome(delta: -step, isKeyDown: isKeyDown)
            case Self.mediaIlluminationUp: return outcome(delta: step, isKeyDown: isKeyDown)
            default: return .ignore
            }

        case .displayBrightnessF1F2:
            switch input {
            case .systemMediaKey(let code, let isKeyDown):
                switch code {
                case Self.mediaBrightnessDown: return outcome(delta: -step, isKeyDown: isKeyDown)
                case Self.mediaBrightnessUp: return outcome(delta: step, isKeyDown: isKeyDown)
                default: return .ignore
                }
            case .keyEvent(let keyCode, let mods, let isKeyDown):
                guard mods.isEmpty else { return .ignore }
                if keyCode == Self.f1KeyCode { return outcome(delta: -step, isKeyDown: isKeyDown) }
                if keyCode == Self.f2KeyCode { return outcome(delta: step, isKeyDown: isKeyDown) }
                return .ignore
            }

        case .bothSystemBrightnessKeys:
            switch input {
            case .systemMediaKey(let code, let isKeyDown):
                switch code {
                case Self.mediaIlluminationDown, Self.mediaBrightnessDown:
                    return outcome(delta: -step, isKeyDown: isKeyDown)
                case Self.mediaIlluminationUp, Self.mediaBrightnessUp:
                    return outcome(delta: step, isKeyDown: isKeyDown)
                default:
                    return .ignore
                }
            case .keyEvent(let keyCode, let mods, let isKeyDown):
                guard mods.isEmpty else { return .ignore }
                if keyCode == Self.f1KeyCode { return outcome(delta: -step, isKeyDown: isKeyDown) }
                if keyCode == Self.f2KeyCode { return outcome(delta: step, isKeyDown: isKeyDown) }
                return .ignore
            }

        case .customShortcut:
            guard case .keyEvent(let keyCode, let mods, let isKeyDown) = input,
                  mods == modifiers else {
                return .ignore
            }
            if keyCode == decreaseKeyCode { return outcome(delta: -step, isKeyDown: isKeyDown) }
            if keyCode == increaseKeyCode { return outcome(delta: step, isKeyDown: isKeyDown) }
            return .ignore
        }
    }
}

public enum KeyboardVisualStyle: String, CaseIterable, Codable, Hashable, Sendable {
    case realistic
    case schematic2D

    public var label: String {
        switch self {
        case .realistic: "实景键盘"
        case .schematic2D: "2D 示意图"
        }
    }
}

public struct AppPreferences: Codable, Equatable, Sendable {
    public var preferredTransport: YogoTransport
    public var disturbancePolicy: LightingDisturbancePolicy
    public var enableAIMonitoring: Bool
    public var enableInputActions: Bool
    public var enableKnobFeedback: Bool
    public var enableInputMethodIndicator: Bool
    public var inputMethodIndicatorMode: InputMethodIndicatorMode
    public var enableMultiTaskDashboard: Bool
    public var launchAtLogin: Bool
    public var allowKnobLongPressConfirmation: Bool
    public var knobConfirmationKeyCode: UInt16
    public var knobConfirmationModifiers: Set<ActionModifier>
    public var backlightColorCalibration: BacklightColorCalibration
    public var aiLightingStyle: AILightingStyleConfig
    public var dotMatrixBrightness: Double
    public var dotMatrixBrightnessShortcut: DotMatrixBrightnessShortcutConfig
    public var hasCompletedOnboarding: Bool
    public var keyboardVisualStyle: KeyboardVisualStyle
    public var enable3DDotMatrixCloseUp: Bool
    public var wirelessSmoothnessTier: WirelessSmoothnessTier

    private enum CodingKeys: String, CodingKey {
        case preferredTransport
        case disturbancePolicy
        case enableAIMonitoring
        case enableInputActions
        case enableKnobFeedback
        case enableInputMethodIndicator
        case inputMethodIndicatorMode
        case enableMultiTaskDashboard
        case launchAtLogin
        case allowKnobLongPressConfirmation
        case knobConfirmationKeyCode
        case knobConfirmationModifiers
        case backlightColorCalibration
        case aiLightingStyle
        case dotMatrixBrightness
        case dotMatrixBrightnessShortcut
        case hasCompletedOnboarding
        case keyboardVisualStyle
        case enable3DDotMatrixCloseUp
        case wirelessSmoothnessTier
    }

    public init(
        preferredTransport: YogoTransport = .wireless,
        disturbancePolicy: LightingDisturbancePolicy = .dotMatrixWithUrgentBacklight,
        enableAIMonitoring: Bool = true,
        enableInputActions: Bool = false,
        enableKnobFeedback: Bool = true,
        enableInputMethodIndicator: Bool = true,
        inputMethodIndicatorMode: InputMethodIndicatorMode = .transientOnSwitch,
        enableMultiTaskDashboard: Bool = true,
        launchAtLogin: Bool = false,
        allowKnobLongPressConfirmation: Bool = false,
        knobConfirmationKeyCode: UInt16 = 36,
        knobConfirmationModifiers: Set<ActionModifier> = [],
        backlightColorCalibration: BacklightColorCalibration = .neutral,
        aiLightingStyle: AILightingStyleConfig = .default,
        dotMatrixBrightness: Double = 1.0,
        dotMatrixBrightnessShortcut: DotMatrixBrightnessShortcutConfig = .default,
        hasCompletedOnboarding: Bool = false,
        keyboardVisualStyle: KeyboardVisualStyle = .realistic,
        enable3DDotMatrixCloseUp: Bool = true,
        wirelessSmoothnessTier: WirelessSmoothnessTier = .adaptive
    ) {
        self.preferredTransport = preferredTransport
        self.disturbancePolicy = disturbancePolicy
        self.enableAIMonitoring = enableAIMonitoring
        self.enableInputActions = enableInputActions
        self.enableKnobFeedback = enableKnobFeedback
        self.enableInputMethodIndicator = enableInputMethodIndicator
        self.inputMethodIndicatorMode = inputMethodIndicatorMode
        self.enableMultiTaskDashboard = enableMultiTaskDashboard
        self.launchAtLogin = launchAtLogin
        self.allowKnobLongPressConfirmation = allowKnobLongPressConfirmation
        self.knobConfirmationKeyCode = knobConfirmationKeyCode
        self.knobConfirmationModifiers = knobConfirmationModifiers
        self.backlightColorCalibration = backlightColorCalibration
        self.aiLightingStyle = aiLightingStyle
        self.dotMatrixBrightness = DotMatrixBrightness.clamp(dotMatrixBrightness)
        self.dotMatrixBrightnessShortcut = dotMatrixBrightnessShortcut
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.keyboardVisualStyle = keyboardVisualStyle
        self.enable3DDotMatrixCloseUp = enable3DDotMatrixCloseUp
        self.wirelessSmoothnessTier = wirelessSmoothnessTier
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.preferredTransport = try container.decodeIfPresent(YogoTransport.self, forKey: .preferredTransport) ?? .wireless
        self.disturbancePolicy = try container.decodeIfPresent(LightingDisturbancePolicy.self, forKey: .disturbancePolicy) ?? .dotMatrixWithUrgentBacklight
        self.enableAIMonitoring = try container.decodeIfPresent(Bool.self, forKey: .enableAIMonitoring) ?? true
        self.enableInputActions = try container.decodeIfPresent(Bool.self, forKey: .enableInputActions) ?? false
        self.enableKnobFeedback = try container.decodeIfPresent(Bool.self, forKey: .enableKnobFeedback) ?? true
        self.enableInputMethodIndicator = try container.decodeIfPresent(Bool.self, forKey: .enableInputMethodIndicator) ?? true
        self.inputMethodIndicatorMode = try container.decodeIfPresent(InputMethodIndicatorMode.self, forKey: .inputMethodIndicatorMode) ?? .transientOnSwitch
        self.enableMultiTaskDashboard = try container.decodeIfPresent(Bool.self, forKey: .enableMultiTaskDashboard) ?? true
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.allowKnobLongPressConfirmation = try container.decodeIfPresent(Bool.self, forKey: .allowKnobLongPressConfirmation) ?? false
        self.knobConfirmationKeyCode = try container.decodeIfPresent(UInt16.self, forKey: .knobConfirmationKeyCode) ?? 36
        self.knobConfirmationModifiers = try container.decodeIfPresent(Set<ActionModifier>.self, forKey: .knobConfirmationModifiers) ?? []
        self.backlightColorCalibration = try container.decodeIfPresent(BacklightColorCalibration.self, forKey: .backlightColorCalibration) ?? .neutral
        self.aiLightingStyle = try container.decodeIfPresent(AILightingStyleConfig.self, forKey: .aiLightingStyle) ?? .default
        self.dotMatrixBrightness = DotMatrixBrightness.clamp(
            try container.decodeIfPresent(Double.self, forKey: .dotMatrixBrightness) ?? 1.0
        )
        self.dotMatrixBrightnessShortcut = try container.decodeIfPresent(
            DotMatrixBrightnessShortcutConfig.self,
            forKey: .dotMatrixBrightnessShortcut
        ) ?? .default
        self.hasCompletedOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        self.keyboardVisualStyle = try container.decodeIfPresent(KeyboardVisualStyle.self, forKey: .keyboardVisualStyle) ?? .realistic
        self.enable3DDotMatrixCloseUp = try container.decodeIfPresent(Bool.self, forKey: .enable3DDotMatrixCloseUp) ?? true
        self.wirelessSmoothnessTier = try container.decodeIfPresent(WirelessSmoothnessTier.self, forKey: .wirelessSmoothnessTier) ?? .adaptive
    }
}

public enum YogoConfigurationError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedVersion(Int)
    case emptyScenes
    case duplicateSceneID(String)
    case missingDefaultScene(String)
    case duplicateAnimationID(UUID)
    case missingAnimationReference(UUID)
    case duplicateRule
    case duplicateTrigger
    case invalidIdentifier

    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version): "不支持的配置版本：\(version)"
        case .emptyScenes: "配置至少需要包含一个场景"
        case .duplicateSceneID(let id): "存在重复的场景标识：\(id)"
        case .missingDefaultScene(let id): "默认场景不存在：\(id)"
        case .duplicateAnimationID(let id): "存在重复的动画标识：\(id.uuidString)"
        case .missingAnimationReference(let id): "场景引用的动画不存在：\(id.uuidString)"
        case .duplicateRule: "存在重复 ID 或同一控件、手势、作用域和优先级的规则"
        case .duplicateTrigger: "存在重复的控件或触发键绑定"
        case .invalidIdentifier: "场景或应用标识不能为空"
        }
    }
}

/// Versioned single source of truth for preferences, control triggers, scenes,
/// gesture action rules, and the user's lighting animation library.
public struct YogoConfiguration: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let defaultSceneID = "default"

    public let version: Int
    public var preferences: AppPreferences
    public var triggers: [ControlTrigger]
    public var animations: [SavedLightingAnimation]
    public var scenes: [SceneProfile]
    public var defaultSceneID: String

    private enum CodingKeys: String, CodingKey {
        case version, preferences, triggers, animations, scenes, defaultSceneID
    }

    private struct RuleKey: Hashable {
        let control: KeyboardControl
        let gesture: KeyGesture
        let scope: ActionScope
        let priority: Int
    }

    public init(
        preferences: AppPreferences = AppPreferences(),
        triggers: [ControlTrigger] = [],
        animations: [SavedLightingAnimation] = [],
        scenes: [SceneProfile],
        defaultSceneID: String = Self.defaultSceneID
    ) throws {
        guard !scenes.isEmpty else { throw YogoConfigurationError.emptyScenes }
        guard Set(triggers.map(\.control)).count == triggers.count,
              Set(triggers.map(\.trigger)).count == triggers.count else {
            throw YogoConfigurationError.duplicateTrigger
        }

        var animationIDs = Set<UUID>()
        for saved in animations {
            guard animationIDs.insert(saved.id).inserted else {
                throw YogoConfigurationError.duplicateAnimationID(saved.id)
            }
        }

        var sceneIDs = Set<String>()
        for scene in scenes {
            try Self.validateIdentifier(scene.id)
            try Self.validateIdentifier(scene.name)
            guard sceneIDs.insert(scene.id).inserted else {
                throw YogoConfigurationError.duplicateSceneID(scene.id)
            }
            for bundleID in scene.appBundleIdentifiers {
                try Self.validateIdentifier(bundleID)
            }
            if let refID = scene.ambientAnimationID, !animationIDs.contains(refID) {
                throw YogoConfigurationError.missingAnimationReference(refID)
            }
            var ruleIDs = Set<UUID>()
            var ruleKeys = Set<RuleKey>()
            for rule in scene.actionRules {
                let key = RuleKey(control: rule.control, gesture: rule.gesture, scope: rule.scope, priority: rule.priority)
                guard ruleIDs.insert(rule.id).inserted, ruleKeys.insert(key).inserted else {
                    throw YogoConfigurationError.duplicateRule
                }
                if case .application(let bundleID) = rule.scope {
                    try Self.validateIdentifier(bundleID)
                }
                switch rule.action {
                case .openApplication(let bundleID): try Self.validateIdentifier(bundleID)
                case .switchScene(let identifier): try Self.validateIdentifier(identifier)
                case .openPath(let path): try Self.validateIdentifier(path)
                case .shortcut, .adjustDotMatrixBrightness, .systemCommand: break
                }
            }
        }

        guard sceneIDs.contains(defaultSceneID) else {
            throw YogoConfigurationError.missingDefaultScene(defaultSceneID)
        }

        self.version = Self.currentVersion
        self.preferences = preferences
        self.triggers = triggers
        self.animations = animations
        self.scenes = scenes
        self.defaultSceneID = defaultSceneID
    }

    public init(from decoder: Decoder) throws {
        let body = try decoder.container(keyedBy: CodingKeys.self)
        let version = try body.decode(Int.self, forKey: .version)
        guard version == Self.currentVersion else {
            throw YogoConfigurationError.unsupportedVersion(version)
        }
        try self.init(
            preferences: body.decode(AppPreferences.self, forKey: .preferences),
            triggers: body.decode([ControlTrigger].self, forKey: .triggers),
            animations: body.decode([SavedLightingAnimation].self, forKey: .animations),
            scenes: body.decode([SceneProfile].self, forKey: .scenes),
            defaultSceneID: body.decode(String.self, forKey: .defaultSceneID)
        )
    }

    private static func validateIdentifier(_ value: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw YogoConfigurationError.invalidIdentifier
        }
    }

    public static func defaultConfiguration() -> YogoConfiguration {
        let defaultScene = SceneProfile(id: Self.defaultSceneID, name: "默认场景")
        return try! YogoConfiguration(scenes: [defaultScene], defaultSceneID: Self.defaultSceneID)
    }

    public func resolveScene(foregroundBundleID: String?) -> SceneProfile {
        if let foregroundBundleID,
           let matched = scenes.first(where: { $0.appBundleIdentifiers.contains(foregroundBundleID) }) {
            return matched
        }
        return scenes.first { $0.id == defaultSceneID } ?? scenes[0]
    }

    public func resolveAction(
        control: KeyboardControl,
        gesture: KeyGesture = .singlePress,
        foregroundBundleID: String?
    ) -> GestureActionRule? {
        let activeScene = resolveScene(foregroundBundleID: foregroundBundleID)
        let fallbackScene = scenes.first { $0.id == defaultSceneID }

        func pick(in scene: SceneProfile) -> GestureActionRule? {
            let candidates = scene.actionRules.filter {
                $0.enabled && $0.control == control && $0.gesture == gesture
            }
            if let foregroundBundleID,
               let scoped = candidates
                .filter({ $0.scope == .application(bundleIdentifier: foregroundBundleID) })
                .max(by: { $0.priority < $1.priority }) {
                return scoped
            }
            return candidates.filter { $0.scope == .global }.max { $0.priority < $1.priority }
        }

        if let rule = pick(in: activeScene) {
            return rule
        }
        if let fallbackScene, fallbackScene.id != activeScene.id {
            return pick(in: fallbackScene)
        }
        return nil
    }

    /// Migrates legacy `actions.json` and single `lighting-animation.json` files losslessly.
    public static func migrate(
        legacyActions: ActionConfiguration?,
        legacyAnimation: LightingAnimation?,
        now: Date = Date()
    ) throws -> YogoConfiguration {
        let migratedRules: [GestureActionRule] = legacyActions?.mapping.rules.map { rule in
            GestureActionRule(
                id: rule.id,
                control: rule.control,
                gesture: .singlePress,
                scope: rule.scope,
                action: rule.action,
                priority: rule.priority,
                enabled: rule.enabled
            )
        } ?? []

        let animations: [SavedLightingAnimation] = legacyAnimation.map {
            [SavedLightingAnimation(animation: $0, updatedAt: now)]
        } ?? []

        let defaultScene = SceneProfile(
            id: Self.defaultSceneID,
            name: "默认场景",
            actionRules: migratedRules
        )

        return try YogoConfiguration(
            preferences: AppPreferences(),
            triggers: legacyActions?.triggers ?? [],
            animations: animations,
            scenes: [defaultScene],
            defaultSceneID: Self.defaultSceneID
        )
    }
}

public struct YogoConfigurationStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() throws -> YogoConfiguration? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(YogoConfiguration.self, from: Data(contentsOf: fileURL))
    }

    public func save(_ configuration: YogoConfiguration) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(configuration).write(to: fileURL, options: .atomic)
    }

    /// Loads the unified config file; if missing, migrates any legacy files without deleting
    /// them. If the unified file is corrupted, backs it up before returning defaults.
    public func loadOrMigrate(
        legacyActionsURL: URL? = nil,
        legacyAnimationURL: URL? = nil,
        now: Date = Date()
    ) throws -> (configuration: YogoConfiguration, backedUpCorruptFile: URL?) {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                if let loaded = try load() {
                    return (loaded, nil)
                }
            } catch {
                let backupURL = try backupCorruptFile(now: now)
                let fallback = YogoConfiguration.defaultConfiguration()
                try save(fallback)
                return (fallback, backupURL)
            }
        }

        let decoder = JSONDecoder()
        let legacyActions: ActionConfiguration? = legacyActionsURL.flatMap { url in
            guard FileManager.default.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(ActionConfiguration.self, from: data)
        }
        let legacyAnimation: LightingAnimation? = legacyAnimationURL.flatMap { url in
            guard FileManager.default.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(LightingAnimation.self, from: data)
        }

        let migrated = try YogoConfiguration.migrate(
            legacyActions: legacyActions,
            legacyAnimation: legacyAnimation,
            now: now
        )
        return (migrated, nil)
    }

    private func backupCorruptFile(now: Date) throws -> URL {
        let stamp = Int64(now.timeIntervalSince1970)
        let baseName = fileURL.deletingPathExtension().lastPathComponent
        let ext = fileURL.pathExtension.isEmpty ? "json" : fileURL.pathExtension
        let directory = fileURL.deletingLastPathComponent()
        var candidate = directory.appendingPathComponent("\(baseName).corrupt-\(stamp).\(ext)")
        var suffix = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName).corrupt-\(stamp)-\(suffix).\(ext)")
            suffix += 1
        }
        try FileManager.default.moveItem(at: fileURL, to: candidate)
        return candidate
    }
}
