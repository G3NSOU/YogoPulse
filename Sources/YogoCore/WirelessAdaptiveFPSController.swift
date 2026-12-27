import Foundation

public enum WirelessLoadState: String, Equatable, Sendable {
    case light
    case moderate
    case heavy
    case typingYield

    public var label: String {
        switch self {
        case .light: "轻载"
        case .moderate: "中载"
        case .heavy: "高负载保护"
        case .typingYield: "打字让位"
        }
    }
}

public struct WirelessAdaptiveSnapshot: Equatable, Sendable {
    public let effectiveFPS: Double
    public let loadState: WirelessLoadState
    public let emaFrameDurationMs: Double
    public let emaSchedulerLagMs: Double
    public let transientDropCount: Int

    public init(
        effectiveFPS: Double,
        loadState: WirelessLoadState,
        emaFrameDurationMs: Double,
        emaSchedulerLagMs: Double,
        transientDropCount: Int
    ) {
        self.effectiveFPS = effectiveFPS
        self.loadState = loadState
        self.emaFrameDurationMs = emaFrameDurationMs
        self.emaSchedulerLagMs = emaSchedulerLagMs
        self.transientDropCount = transientDropCount
    }
}

/// Closed-loop AIMD rate controller for 2.4G wireless HID animations.
/// Uses observed HID round-trip time, scheduler wakeup lag, transient timeouts,
/// and typing-activity uptime (never keycodes or text) to adapt dot-matrix FPS
/// smoothly between 6 and 20 FPS while protecting keyboard input airtime.
public struct WirelessAdaptiveFPSController: Sendable {
    public static let minPixelsFPS: Double = 6.0
    public static let maxPixelsFPS: Double = 20.0
    public static let initialPixelsFPS: Double = 14.0
    public static let minBacklightFPS: Double = 3.0
    public static let maxBacklightFPS: Double = 6.0
    public static let typingYieldWindow: TimeInterval = 0.40
    public static let timeoutCooldown: TimeInterval = 2.0
    public static let heavyCooldown: TimeInterval = 0.8
    public static let healthyFramesPerStep: Int = 4
    public static let interFragmentYieldDelay: TimeInterval = 0.0015

    private static let emaAlpha: Double = 0.30

    public private(set) var currentPixelsFPS: Double = WirelessAdaptiveFPSController.initialPixelsFPS
    public private(set) var emaFrameDuration: TimeInterval = 0
    public private(set) var emaPacketRTT: TimeInterval = 0
    public private(set) var emaSchedulerLag: TimeInterval = 0
    public private(set) var healthyStreak: Int = 0
    public private(set) var cooldownUntil: TimeInterval = 0
    public private(set) var transientDropCount: Int = 0
    public private(set) var lastLoadState: WirelessLoadState = .light
    private var hasSample = false

    public init() {}

    public mutating func reset(now: TimeInterval = 0) {
        currentPixelsFPS = Self.initialPixelsFPS
        emaFrameDuration = 0
        emaPacketRTT = 0
        emaSchedulerLag = 0
        healthyStreak = 0
        cooldownUntil = 0
        transientDropCount = 0
        lastLoadState = .light
        hasSample = false
    }

    public func isTypingActive(now: TimeInterval, lastTypingActivityUptime: TimeInterval?) -> Bool {
        guard let lastTyping = lastTypingActivityUptime,
              lastTyping > 0,
              now >= lastTyping else {
            return false
        }
        return (now - lastTyping) < Self.typingYieldWindow
    }

    public func currentMaxFPS(
        includesBacklight: Bool,
        tier: WirelessSmoothnessTier,
        now: TimeInterval,
        lastTypingActivityUptime: TimeInterval?
    ) -> Double {
        let typing = isTypingActive(now: now, lastTypingActivityUptime: lastTypingActivityUptime)
        if tier != .adaptive {
            let tierCap = tier.maxFPS(includesBacklight: includesBacklight)
            if typing {
                return min(tierCap, includesBacklight ? Self.minBacklightFPS : 8.0)
            }
            return tierCap
        }
        if typing {
            return includesBacklight ? Self.minBacklightFPS : Self.minPixelsFPS
        }
        let clampedPixels = min(Self.maxPixelsFPS, max(Self.minPixelsFPS, currentPixelsFPS))
        if includesBacklight {
            let ratio = (clampedPixels - Self.minPixelsFPS) / (Self.maxPixelsFPS - Self.minPixelsFPS)
            return Self.minBacklightFPS + ratio * (Self.maxBacklightFPS - Self.minBacklightFPS)
        }
        return clampedPixels
    }

    public mutating func recordFrame(
        sendDuration: TimeInterval,
        packetCount: Int,
        schedulerLag: TimeInterval,
        now: TimeInterval,
        isTypingActive: Bool
    ) {
        let safeDuration = max(0, sendDuration)
        let safeLag = max(0, schedulerLag)
        let perPacketRTT = safeDuration / Double(max(1, packetCount))

        if !hasSample {
            emaFrameDuration = safeDuration
            emaPacketRTT = perPacketRTT
            emaSchedulerLag = safeLag
            hasSample = true
        } else {
            let a = Self.emaAlpha
            emaFrameDuration = a * safeDuration + (1.0 - a) * emaFrameDuration
            emaPacketRTT = a * perPacketRTT + (1.0 - a) * emaPacketRTT
            emaSchedulerLag = a * safeLag + (1.0 - a) * emaSchedulerLag
        }

        if safeLag > 0.035 || safeDuration > 0.035 || perPacketRTT > 0.014 {
            currentPixelsFPS = max(Self.minPixelsFPS, currentPixelsFPS * 0.72)
            healthyStreak = 0
            cooldownUntil = max(cooldownUntil, now + Self.heavyCooldown)
            lastLoadState = .heavy
        } else if safeLag > 0.018 || safeDuration > 0.024 || perPacketRTT > 0.010 {
            currentPixelsFPS = max(Self.minPixelsFPS, currentPixelsFPS - 1.5)
            healthyStreak = 0
            lastLoadState = .moderate
        } else if isTypingActive {
            healthyStreak = 0
        } else if now >= cooldownUntil && safeLag < 0.012 && safeDuration < 0.018 && perPacketRTT < 0.008 {
            healthyStreak += 1
            lastLoadState = .light
            if healthyStreak >= Self.healthyFramesPerStep {
                currentPixelsFPS = min(Self.maxPixelsFPS, currentPixelsFPS + 1.5)
                healthyStreak = 0
            }
        }
    }

    public mutating func recordTransientTimeout(now: TimeInterval) {
        transientDropCount += 1
        currentPixelsFPS = Self.minPixelsFPS
        healthyStreak = 0
        cooldownUntil = now + Self.timeoutCooldown
        lastLoadState = .heavy
    }

    public func recommendedInterFragmentDelay(isTypingActive: Bool, now: TimeInterval) -> TimeInterval {
        if isTypingActive || lastLoadState == .heavy || now < cooldownUntil {
            return Self.interFragmentYieldDelay
        }
        return 0
    }

    public func snapshot(
        includesBacklight: Bool,
        tier: WirelessSmoothnessTier,
        now: TimeInterval,
        lastTypingActivityUptime: TimeInterval?
    ) -> WirelessAdaptiveSnapshot {
        let typing = isTypingActive(now: now, lastTypingActivityUptime: lastTypingActivityUptime)
        let effectiveFPS = currentMaxFPS(
            includesBacklight: includesBacklight,
            tier: tier,
            now: now,
            lastTypingActivityUptime: lastTypingActivityUptime
        )
        let state: WirelessLoadState = typing ? .typingYield : lastLoadState
        return WirelessAdaptiveSnapshot(
            effectiveFPS: effectiveFPS,
            loadState: state,
            emaFrameDurationMs: emaFrameDuration * 1000.0,
            emaSchedulerLagMs: emaSchedulerLag * 1000.0,
            transientDropCount: transientDropCount
        )
    }
}
