import Foundation

/// Configurable 2.4G wireless animation cap. Default is `.adaptive`, smoothly
/// scaling between 6 and 20 FPS based on host load, RTT, and typing activity.
public enum WirelessSmoothnessTier: String, CaseIterable, Codable, Hashable, Sendable {
    case adaptive
    case conservative
    case balanced
    case smooth

    public var label: String {
        switch self {
        case .adaptive: "自适应（6–20 FPS）"
        case .conservative: "保守（6 / 3 FPS）"
        case .balanced: "均衡（12 / 6 FPS）"
        case .smooth: "固定高速（20 / 10 FPS）"
        }
    }

    public var shortLabel: String {
        switch self {
        case .adaptive: "自适应"
        case .conservative: "保守"
        case .balanced: "均衡"
        case .smooth: "固定高速"
        }
    }

    public var summary: String {
        switch self {
        case .adaptive: "推荐默认：纯点阵 6–20 FPS（含背光 3–6 FPS）自动调节，打字或系统繁忙时自动放慢保护输入"
        case .conservative: "低帧率稳态：纯点阵最高 6 FPS，含背光最高 3 FPS，无线通道余量最大"
        case .balanced: "中等帧率上限：纯点阵最高 12 FPS，含背光最高 6 FPS，打字时自动让位保护"
        case .smooth: "固定高速上限：纯点阵最高 20 FPS，含背光最高 10 FPS（重负载下可能掉帧或影响输入，建议优先使用自适应）"
        }
    }

    public func maxFPS(includesBacklight: Bool) -> Double {
        switch self {
        case .adaptive: includesBacklight ? 6.0 : 20.0
        case .conservative: includesBacklight ? 3.0 : 6.0
        case .balanced: includesBacklight ? 6.0 : 12.0
        case .smooth: includesBacklight ? 10.0 : 20.0
        }
    }
}

public enum YogoTransport: String, CaseIterable, Codable, Sendable {
    case wired
    case wireless

    public static let vendorID = 0x373B
    public static let usagePage = 0xFF60
    public static let usage = 0x61

    public var productID: Int { self == .wired ? 0x119B : 0x11FF }
    public var reportSize: Int { self == .wired ? 64 : 32 }
    public var payloadCapacity: Int { reportSize - 8 }
    public var configurationSize: Int { self == .wired ? 56 : 64 }
    public var label: String { self == .wired ? "有线 USB" : "2.4G 接收器" }

    /// Maximum safe animation refresh rate per transport and channel configuration.
    /// Wired USB carries 56B payloads; 2.4G defaults to `.conservative` (6 / 3 FPS)
    /// and may be raised via `WirelessSmoothnessTier` once verified on hardware.
    public func maxAnimationFPS(includesBacklight: Bool) -> Double {
        maxAnimationFPS(includesBacklight: includesBacklight, wirelessTier: .conservative)
    }

    public func maxAnimationFPS(includesBacklight: Bool, wirelessTier: WirelessSmoothnessTier) -> Double {
        switch self {
        case .wired:
            30.0
        case .wireless:
            wirelessTier.maxFPS(includesBacklight: includesBacklight)
        }
    }
}

public enum TransportSwitchDecision: Equatable, Sendable {
    case keepCurrent
    case probeAndSwitch(target: YogoTransport, retryDelaysSeconds: [TimeInterval])
}

/// Wired-preferred dual-mode auto-switching policy.
/// - Prefers wired USB whenever it is present and healthy (unless user explicitly overrode to `.wireless`).
/// - Automatically probes and falls back to 2.4G with backoff retries when wired disappears or fails.
public enum WiredPreferredTransportPolicy {
    public static let wirelessFallbackRetryDelays: [TimeInterval] = [0.8, 1.2, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0]
    public static let wiredAttachRetryDelays: [TimeInterval] = [0.4, 1.0, 1.8]

    public static func decide(
        selected: YogoTransport,
        available: [YogoTransport],
        manualOverride: YogoTransport?,
        isWiredHealthy: Bool
    ) -> TransportSwitchDecision {
        guard !available.isEmpty else { return .keepCurrent }

        let wiredAvailable = available.contains(.wired)
        let wirelessAvailable = available.contains(.wireless)

        if manualOverride == selected && available.contains(selected) {
            if !(selected == .wired && !isWiredHealthy) {
                return .keepCurrent
            }
        }

        // Wired preferred whenever wired is attached and healthy, unless explicitly overridden to wireless.
        if wiredAvailable && isWiredHealthy && selected != .wired && manualOverride != .wireless {
            return .probeAndSwitch(target: .wired, retryDelaysSeconds: wiredAttachRetryDelays)
        }

        // Auto fallback to 2.4G when wired is absent or unhealthy and 2.4G receiver is present.
        if selected == .wired && (!wiredAvailable || !isWiredHealthy) && wirelessAvailable {
            return .probeAndSwitch(target: .wireless, retryDelaysSeconds: wirelessFallbackRetryDelays)
        }

        // Single-endpoint fallback when the selected transport is absent.
        if !available.contains(selected) {
            if wiredAvailable && isWiredHealthy {
                return .probeAndSwitch(target: .wired, retryDelaysSeconds: wiredAttachRetryDelays)
            }
            if wirelessAvailable {
                return .probeAndSwitch(target: .wireless, retryDelaysSeconds: wirelessFallbackRetryDelays)
            }
        }

        return .keepCurrent
    }
}

public enum YogoProtocolError: Error, LocalizedError, Equatable {
    case invalidRequest
    case malformedResponse
    case unexpectedResponse
    case rejected(command: UInt8, status: UInt8)
    case shortPayload

    public var errorDescription: String? {
        switch self {
        case .invalidRequest: "HID 请求参数无效"
        case .malformedResponse: "HID 回包格式无效"
        case .unexpectedResponse: "HID 回包与请求不匹配"
        case let .rejected(command, status): String(format: "指令 0x%02X 被拒绝，状态 0x%02X", command, status)
        case .shortPayload: "HID 数据长度不足"
        }
    }
}

public struct HIDRequest: Sendable, Equatable {
    public let command: UInt8
    public let offset: Int
    public let length: Int
    public let sequence: UInt8
    public let payload: [UInt8]

    public init(command: UInt8, offset: Int = 0, length: Int = 0, sequence: UInt8, payload: [UInt8] = []) {
        self.command = command
        self.offset = offset
        self.length = length
        self.sequence = sequence
        self.payload = payload
    }

    public func bytes(for transport: YogoTransport) throws -> [UInt8] {
        guard (0...0xFFFF).contains(offset), (0...transport.payloadCapacity).contains(length),
              payload.isEmpty || payload.count == length else { throw YogoProtocolError.invalidRequest }
        var bytes = [UInt8](repeating: 0, count: transport.reportSize)
        bytes[0] = 0xAA
        bytes[1] = command
        bytes[2] = UInt8(truncatingIfNeeded: offset)
        bytes[3] = UInt8(truncatingIfNeeded: offset >> 8)
        bytes[4] = UInt8(length)
        bytes[5] = sequence
        bytes.replaceSubrange(8..<(8 + payload.count), with: payload)
        return bytes
    }

    public func responsePayload(from raw: [UInt8]) throws -> [UInt8] {
        let bytes = raw.count >= 9 && raw[0] != 0xAA && raw[1] == 0xAA ? Array(raw.dropFirst()) : raw
        guard bytes.count >= 8, bytes[0] == 0xAA else { throw YogoProtocolError.malformedResponse }
        guard bytes[1] == command, bytes[5] == sequence,
              Int(bytes[2]) | (Int(bytes[3]) << 8) == offset else { throw YogoProtocolError.unexpectedResponse }
        guard bytes[7] == 0x55 else { throw YogoProtocolError.rejected(command: command, status: bytes[7]) }
        guard Int(bytes[4]) == length, bytes.count >= 8 + length else { throw YogoProtocolError.shortPayload }
        return Array(bytes[8..<(8 + length)])
    }

    /// Parses responses whose firmware leaves header byte 4 (`length`) echoed from the request
    /// (for example command `0x30 power_info` sent with `length = 0`) while placing payload bytes
    /// starting at offset 8.
    public func responseBody(from raw: [UInt8], minimumPayloadCount: Int) throws -> [UInt8] {
        guard minimumPayloadCount >= 0 else { throw YogoProtocolError.invalidRequest }
        let bytes = raw.count >= 9 && raw[0] != 0xAA && raw[1] == 0xAA ? Array(raw.dropFirst()) : raw
        guard bytes.count >= 8, bytes[0] == 0xAA else { throw YogoProtocolError.malformedResponse }
        guard bytes[1] == command, bytes[5] == sequence,
              Int(bytes[2]) | (Int(bytes[3]) << 8) == offset else { throw YogoProtocolError.unexpectedResponse }
        guard bytes[7] == 0x55 else { throw YogoProtocolError.rejected(command: command, status: bytes[7]) }
        guard bytes.count >= 8 + minimumPayloadCount else { throw YogoProtocolError.shortPayload }
        return Array(bytes[8..<(8 + minimumPayloadCount)])
    }

    public static func fragments(command: UInt8, payload: [UInt8], transport: YogoTransport, startingSequence: UInt8) -> [HIDRequest] {
        stride(from: 0, to: payload.count, by: transport.payloadCapacity).enumerated().map { index, offset in
            let chunk = Array(payload[offset..<min(payload.count, offset + transport.payloadCapacity)])
            return HIDRequest(command: command, offset: offset, length: chunk.count,
                              sequence: startingSequence &+ UInt8(truncatingIfNeeded: index), payload: chunk)
        }
    }

    /// Computes minimal even-aligned (2-byte RGB565 pixel boundary) dirty-range fragments
    /// between `previous` and `current` within `0..<activeByteCount`.
    /// Falls back to full-frame fragments when `previous` is absent or differs in length.
    public static func differentialFragments(
        command: UInt8,
        previous: [UInt8]?,
        current: [UInt8],
        activeByteCount: Int,
        transport: YogoTransport,
        startingSequence: UInt8 = 0
    ) -> [HIDRequest] {
        guard let previous,
              previous.count == current.count,
              !current.isEmpty else {
            return fragments(command: command, payload: current, transport: transport, startingSequence: startingSequence)
        }
        let maxSpan = (transport.payloadCapacity / 2) * 2
        let clampedActive = (min(activeByteCount, current.count) / 2) * 2
        guard maxSpan >= 2, clampedActive >= 2 else {
            return fragments(command: command, payload: current, transport: transport, startingSequence: startingSequence)
        }

        var result: [HIDRequest] = []
        var seq = startingSequence
        var index = 0
        while index < clampedActive {
            if previous[index] == current[index] && previous[index + 1] == current[index + 1] {
                index += 2
                continue
            }
            let start = index
            let windowLimit = min(clampedActive, start + maxSpan)
            var lastDiffEnd = start + 2
            var cursor = start + 2
            while cursor < windowLimit {
                if previous[cursor] != current[cursor] || previous[cursor + 1] != current[cursor + 1] {
                    lastDiffEnd = cursor + 2
                }
                cursor += 2
            }
            let chunk = Array(current[start..<lastDiffEnd])
            result.append(HIDRequest(command: command, offset: start, length: chunk.count, sequence: seq, payload: chunk))
            seq &+= 1
            index = lastDiffEnd
        }
        return result
    }

    /// Single 2-byte packet at offset 0 that resets firmware 1.26's streaming watchdog
    /// (`0x18da2` for `0x3C`, `0x1892e` for `0x2E`) without retransmitting an entire static frame.
    public static func watchdogKeepaliveFragment(
        command: UInt8,
        payload: [UInt8],
        sequence: UInt8 = 0
    ) -> HIDRequest? {
        guard payload.count >= 2 else { return nil }
        return HIDRequest(command: command, offset: 0, length: 2, sequence: sequence, payload: Array(payload.prefix(2)))
    }
}

public struct RGBColor: Codable, Equatable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public var rgb565: [UInt8] {
        let value = UInt16(red >> 3) << 11 | UInt16(green >> 2) << 5 | UInt16(blue >> 3)
        return [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
    }
}
