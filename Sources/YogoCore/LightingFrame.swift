import Foundation

public enum LightingFrameError: Error, LocalizedError, Equatable {
    case invalidPixelCount(Int)
    case invalidKeyCount(Int)
    case emptyFrame
    case invalidDuration
    case invalidPlayback
    case inconsistentChannels

    public var errorDescription: String? {
        switch self {
        case .invalidPixelCount(let count): "点阵需要 36 个像素（当前 \(count)）"
        case .invalidKeyCount(let count): "背光需要 84 个按键颜色（当前 \(count)）"
        case .emptyFrame: "没有用于预览的灯效"
        case .invalidDuration: "预览应持续 0 到 10 秒"
        case .invalidPlayback: "播放需包含帧，帧率应为 1 到 6 FPS，时长须为正数"
        case .inconsistentChannels: "同一播放会话中的所有帧必须使用相同灯效通道"
        }
    }
}

public struct LightingFrame: Codable, Equatable, Sendable {
    public let pixels: [RGBColor]?
    public let keys: [RGBColor]?

    public init(pixels: [RGBColor]? = nil, keys: [RGBColor]? = nil) throws {
        guard pixels != nil || keys != nil else { throw LightingFrameError.emptyFrame }
        if let pixels, pixels.count != 36 { throw LightingFrameError.invalidPixelCount(pixels.count) }
        if let keys, keys.count != 84 { throw LightingFrameError.invalidKeyCount(keys.count) }
        self.pixels = pixels
        self.keys = keys
    }

    private enum CodingKeys: String, CodingKey { case pixels, keys }

    public init(from decoder: Decoder) throws {
        let body = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(pixels: body.decodeIfPresent([RGBColor].self, forKey: .pixels),
                      keys: body.decodeIfPresent([RGBColor].self, forKey: .keys))
    }

    public var pixelPayload: [UInt8]? { pixels?.flatMap(\.rgb565) }
    /// The verified YOGO 75 PRO music-sync layout ends with one unused RGB565 entry.
    public var keyPayload: [UInt8]? { keys.map { $0.flatMap(\.rgb565) + [0, 0] } }
}

public struct LightingPreviewResult: Equatable, Sendable {
    public let configurationWasRestored: Bool
    public let originalKeyMode: UInt8
    public let originalDotMode: UInt8
    public let framesSent: Int
    public let cancelled: Bool

    public init(configurationWasRestored: Bool, originalKeyMode: UInt8, originalDotMode: UInt8, framesSent: Int = 0, cancelled: Bool = false) {
        self.configurationWasRestored = configurationWasRestored
        self.originalKeyMode = originalKeyMode
        self.originalDotMode = originalDotMode
        self.framesSent = framesSent
        self.cancelled = cancelled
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


/// A looping sequence, delivered as complete frames. Every frame owns the same
/// channels for the lifetime of the session so cleanup is deterministic.
public struct LightingPlayback: Sendable {
    public let frames: [LightingFrame]
    public let framesPerSecond: Double
    public let duration: TimeInterval?

    public init(frames: [LightingFrame], framesPerSecond: Double = 3, duration: TimeInterval? = nil) throws {
        guard let first = frames.first, framesPerSecond.isFinite,
              (1...6).contains(framesPerSecond),
              duration.map({ $0.isFinite && $0 > 0 }) ?? true else {
            throw LightingFrameError.invalidPlayback
        }
        guard frames.allSatisfy({ ($0.pixels != nil) == (first.pixels != nil) && ($0.keys != nil) == (first.keys != nil) }) else {
            throw LightingFrameError.inconsistentChannels
        }
        self.frames = frames
        self.framesPerSecond = framesPerSecond
        self.duration = duration
    }

    public static func diagnosticAnimation(duration: TimeInterval = 12) throws -> LightingPlayback {
        let black = RGBColor(red: 0, green: 0, blue: 0)
        let colors = [RGBColor(red: 0, green: 100, blue: 180), RGBColor(red: 100, green: 0, blue: 180),
                      RGBColor(red: 0, green: 150, blue: 70)]
        let frames = try (0..<6).map { step in
            let pixels = (0..<36).map { $0 % 6 == step ? colors[step % colors.count] : black }
            let keys = (0..<84).map { colors[($0 / 7 + step) % colors.count] }
            return try LightingFrame(pixels: pixels, keys: keys)
        }
        return try LightingPlayback(frames: frames, duration: duration)
    }
}
