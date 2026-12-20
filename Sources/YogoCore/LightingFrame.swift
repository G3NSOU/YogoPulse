import Foundation

public enum LightingFrameError: Error, LocalizedError, Equatable {
    case invalidPixelCount(Int)
    case invalidKeyCount(Int)
    case emptyFrame
    case invalidDuration

    public var errorDescription: String? {
        switch self {
        case .invalidPixelCount(let count): "点阵需要 36 个像素（当前 \(count)）"
        case .invalidKeyCount(let count): "背光需要 84 个按键颜色（当前 \(count)）"
        case .emptyFrame: "没有用于预览的灯效"
        case .invalidDuration: "预览应持续 0 到 10 秒"
        }
    }
}

public struct LightingFrame: Equatable, Sendable {
    public let pixels: [RGBColor]?
    public let keys: [RGBColor]?

    public init(pixels: [RGBColor]? = nil, keys: [RGBColor]? = nil) throws {
        guard pixels != nil || keys != nil else { throw LightingFrameError.emptyFrame }
        if let pixels, pixels.count != 36 { throw LightingFrameError.invalidPixelCount(pixels.count) }
        if let keys, keys.count != 84 { throw LightingFrameError.invalidKeyCount(keys.count) }
        self.pixels = pixels
        self.keys = keys
    }

    public var pixelPayload: [UInt8]? { pixels?.flatMap(\.rgb565) }
    /// The verified YOGO 75 PRO music-sync layout ends with one unused RGB565 entry.
    public var keyPayload: [UInt8]? { keys.map { $0.flatMap(\.rgb565) + [0, 0] } }
}

public struct LightingPreviewResult: Equatable, Sendable {
    public let configurationWasRestored: Bool
    public let originalKeyMode: UInt8
    public let originalDotMode: UInt8

    public init(configurationWasRestored: Bool, originalKeyMode: UInt8, originalDotMode: UInt8) {
        self.configurationWasRestored = configurationWasRestored
        self.originalKeyMode = originalKeyMode
        self.originalDotMode = originalDotMode
    }
}

public enum LightingConfigurationRestore {
    /// Firmware 1.26 has been observed to reset the backlight mode to 4 and the
    /// dot display mode to 0 when a corresponding stream ends. Other changes
    /// cannot safely be attributed to those commands.
    public static func permitsRestore(original: [UInt8], current: [UInt8], keysStarted: Bool, pixelsStarted: Bool) -> Bool {
        guard [56, 64].contains(original.count), current.count == original.count else { return false }
        return zip(original, current).enumerated().allSatisfy { index, pair in
            if pair.0 == pair.1 { return true }
            if index == 2 && keysStarted && pair.1 == 4 { return true }
            if index == 30 && pixelsStarted && pair.1 == 0 { return true }
            return false
        }
    }
}

extension LightingFrame {
    public static func diagnosticPattern() throws -> LightingFrame {
        let green = RGBColor(red: 0, green: 180, blue: 0)
        let black = RGBColor(red: 0, green: 0, blue: 0)
        let red = RGBColor(red: 180, green: 0, blue: 0)
        let blue = RGBColor(red: 0, green: 0, blue: 180)
        let pixels = (0..<36).map { i in i / 6 == i % 6 || i / 6 + i % 6 == 5 ? green : black }
        let keys = (0..<84).map { $0.isMultiple(of: 2) ? red : blue }
        return try LightingFrame(pixels: pixels, keys: keys)
    }
}
