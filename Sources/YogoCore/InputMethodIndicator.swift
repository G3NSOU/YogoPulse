import Foundation

public enum InputMethodState: String, CaseIterable, Codable, Hashable, Sendable {
    case chinese
    case english
    case other

    public var label: String {
        switch self {
        case .chinese: "中文"
        case .english: "英文"
        case .other: "其他"
        }
    }
}

public struct InputMethodSourceDescriptor: Equatable, Hashable, Sendable {
    public let sourceID: String
    public let inputModeID: String?
    public let localizedName: String?
    public let languages: [String]
    public let isASCIICapable: Bool

    public init(
        sourceID: String,
        inputModeID: String? = nil,
        localizedName: String? = nil,
        languages: [String] = [],
        isASCIICapable: Bool = false
    ) {
        self.sourceID = sourceID
        self.inputModeID = inputModeID
        self.localizedName = localizedName
        self.languages = languages
        self.isASCIICapable = isASCIICapable
    }
}

/// Pure, deterministic classifier converting macOS Carbon TIS input source metadata
/// into `.chinese`, `.english`, or `.other` without touching any keystrokes.
public enum InputMethodClassifier {
    private static let englishSubmodeTokens = [".english", ".abc", ".latin", ".ascii"]
    private static let chineseIDTokens = [
        "scim", "tcim", "pinyin", "shuangpin", "wubi", "wbx", "wbh",
        "cangjie", "zhuyin", "sucheng", "sogou", "baiduim", "wetype",
        "rime", "squirrel", "iflytek", "fcitx", "chinese", "zh-hans", "zh-hant"
    ]
    private static let chineseNameTokens = [
        "中文", "拼音", "五笔", "双拼", "仓颉", "注音", "简体", "繁体"
    ]

    public static func classify(_ descriptor: InputMethodSourceDescriptor) -> InputMethodState {
        let lowerID = descriptor.sourceID.lowercased()
        let lowerMode = descriptor.inputModeID?.lowercased() ?? ""
        let lowerName = descriptor.localizedName?.lowercased() ?? ""
        let lowerLangs = descriptor.languages.map { $0.lowercased() }

        let hasZHLanguage = lowerLangs.contains { $0.hasPrefix("zh") }

        // 1. Explicit English submode always wins (e.g. Apple SCIM / WeType in English mode).
        if englishSubmodeTokens.contains(where: { lowerMode.contains($0) || lowerID.contains($0) }) {
            return .english
        }
        if lowerID.hasPrefix("com.apple.keylayout.") && !hasZHLanguage {
            return .english
        }

        // 2. Chinese input methods.
        if hasZHLanguage
            || chineseIDTokens.contains(where: { lowerID.contains($0) || lowerMode.contains($0) })
            || chineseNameTokens.contains(where: { lowerName.contains($0) }) {
            return .chinese
        }

        // 3. English fallback (languages or ASCII-capable Latin layout).
        if lowerLangs.contains(where: { $0.hasPrefix("en") }) || descriptor.isASCIICapable {
            return .english
        }

        return .other
    }
}

/// Renders compact, high-contrast 6×6 dot-matrix badges (`keys == nil`) for input method state.
public enum InputMethodIndicatorRenderer {
    public static let pixelCount = 36
    public static let defaultTransientDuration: TimeInterval = 1.5
    public static let chineseColor = RGBColor(red: 255, green: 72, blue: 52)
    public static let englishColor = RGBColor(red: 0, green: 200, blue: 255)
    public static let otherColor = RGBColor(red: 190, green: 190, blue: 210)

    private static let black = RGBColor(red: 0, green: 0, blue: 0)

    /// 「中」 anchored in cols 1...5 with explicit hollow openings at `(2,2)` and `(2,4)`.
    public static let chinesePixels: Set<Int> = [
        3,
        7, 8, 9, 10, 11,
        13, 15, 17,
        19, 20, 21, 22, 23,
        27,
        33
    ]

    /// 「A」 glyph representing English/ABC mode.
    public static let englishPixels: Set<Int> = [
        2, 3,
        7, 10,
        13, 16,
        19, 20, 21, 22,
        25, 28,
        31, 34
    ]

    /// 「?」 glyph for other non-Chinese/non-English input sources (e.g. Japanese/Korean).
    public static let otherPixels: Set<Int> = [
        2, 3,
        7, 10,
        15, 16,
        20,
        32
    ]

    public static func frame(for state: InputMethodState) throws -> LightingFrame {
        let indices: Set<Int>
        let color: RGBColor
        switch state {
        case .chinese:
            indices = chinesePixels
            color = chineseColor
        case .english:
            indices = englishPixels
            color = englishColor
        case .other:
            indices = otherPixels
            color = otherColor
        }
        let pixels = (0..<pixelCount).map { indices.contains($0) ? color : black }
        return try LightingFrame(pixels: pixels, keys: nil)
    }
}
