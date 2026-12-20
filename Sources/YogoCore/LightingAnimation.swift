import Foundation

public enum LightingInterpolation: String, Codable, Sendable {
    case step
    case linear
}

public enum LightingAnimationError: Error, LocalizedError, Equatable {
    case invalidDuration
    case invalidKeyframes
    case inconsistentChannels
    case invalidSampleTime

    public var errorDescription: String? {
        switch self {
        case .invalidDuration: "动画时长必须大于零"
        case .invalidKeyframes: "关键帧从 0 秒开始，时间严格递增并位于动画时长内"
        case .inconsistentChannels: "所有关键帧须使用相同灯效通道"
        case .invalidSampleTime: "采样时间无效"
        }
    }
}

public struct LightingKeyframe: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let time: TimeInterval
    public let frame: LightingFrame

    public init(id: UUID = UUID(), time: TimeInterval, frame: LightingFrame) {
        self.id = id
        self.time = time
        self.frame = frame
    }
}

/// The editable timeline with explicit duration, channels, interpolation and loop
/// behavior. Construction and decoding enforce identical validation.
public struct LightingAnimation: Codable, Equatable, Sendable {
    public let name: String
    public let duration: TimeInterval
    public let loops: Bool
    public let interpolation: LightingInterpolation
    public let keyframes: [LightingKeyframe]

    public init(name: String, duration: TimeInterval, loops: Bool = true,
                interpolation: LightingInterpolation = .linear, keyframes: [LightingKeyframe]) throws {
        guard duration.isFinite, duration > 0 else { throw LightingAnimationError.invalidDuration }
        guard let first = keyframes.first, first.time == 0,
              keyframes.allSatisfy({ $0.time.isFinite && $0.time >= 0 && $0.time <= duration }),
              Set(keyframes.map(\.id)).count == keyframes.count,
              zip(keyframes, keyframes.dropFirst()).allSatisfy({ $0.0.time < $0.1.time }) else {
            throw LightingAnimationError.invalidKeyframes
        }
        guard keyframes.allSatisfy({
            ($0.frame.pixels != nil) == (first.frame.pixels != nil) &&
            ($0.frame.keys != nil) == (first.frame.keys != nil)
        }) else { throw LightingAnimationError.inconsistentChannels }
        self.name = name
        self.duration = duration
        self.loops = loops
        self.interpolation = interpolation
        self.keyframes = keyframes
    }

    private enum CodingKeys: String, CodingKey { case name, duration, loops, interpolation, keyframes }
    public init(from decoder: Decoder) throws {
        let body = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(name: body.decode(String.self, forKey: .name),
                      duration: body.decode(TimeInterval.self, forKey: .duration),
                      loops: body.decode(Bool.self, forKey: .loops),
                      interpolation: body.decode(LightingInterpolation.self, forKey: .interpolation),
                      keyframes: body.decode([LightingKeyframe].self, forKey: .keyframes))
    }

    public func frame(at elapsed: TimeInterval) throws -> LightingFrame {
        guard elapsed.isFinite, elapsed >= 0 else { throw LightingAnimationError.invalidSampleTime }
        let time = loops ? elapsed.truncatingRemainder(dividingBy: duration) : min(elapsed, duration)
        // The final keyframe holds its value until the end of a cycle.
        guard let next = keyframes.firstIndex(where: { $0.time > time }) else { return keyframes[keyframes.count - 1].frame }
        let previous = keyframes[next - 1]
        guard interpolation == .linear else { return previous.frame }
        let following = keyframes[next]
        let progress = (time - previous.time) / (following.time - previous.time)

        func blend(_ a: [RGBColor]?, _ b: [RGBColor]?) -> [RGBColor]? {
            guard let a, let b else { return nil }
            return zip(a, b).map { left, right in
                func mix(_ x: UInt8, _ y: UInt8) -> UInt8 {
                    UInt8((Double(x) + (Double(y) - Double(x)) * progress).rounded())
                }
                return RGBColor(red: mix(left.red, right.red), green: mix(left.green, right.green),
                                blue: mix(left.blue, right.blue))
            }
        }
        return try LightingFrame(pixels: blend(previous.frame.pixels, following.frame.pixels),
                                 keys: blend(previous.frame.keys, following.frame.keys))
    }

    /// Samples one cycle for the serial HID engine. Callers can override total
    /// playback time to produce a bounded preview of a looping animation.
    public func playback(framesPerSecond: Double = 3, previewDuration: TimeInterval? = nil) throws -> LightingPlayback {
        guard framesPerSecond.isFinite, (1...6).contains(framesPerSecond),
              duration * framesPerSecond <= 3600 else {
            throw LightingFrameError.invalidPlayback
        }
        let count = max(1, Int(ceil(duration * framesPerSecond)))
        let frames = try (0..<count).map { try frame(at: Double($0) / framesPerSecond) }
        let playbackDuration = loops ? previewDuration : min(previewDuration ?? duration, duration)
        return try LightingPlayback(frames: frames, framesPerSecond: framesPerSecond, duration: playbackDuration)
    }
}
