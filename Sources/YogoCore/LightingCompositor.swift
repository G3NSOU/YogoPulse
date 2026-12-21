import Foundation

/// Controls which physical channels background layers are allowed to occupy.
public enum LightingDisturbancePolicy: String, CaseIterable, Codable, Hashable, Sendable {
    /// Plan A (default): 6x6 dot matrix displays AI/widgets; per-key backlight stays
    /// on hardware preset except for urgent alerts, explicit manual previews, and
    /// explicit scene ambient layers.
    case dotMatrixWithUrgentBacklight
    /// Both dot matrix and per-key backlight follow active layers.
    case bothChannels
    /// Dot matrix only; backlight is never claimed by host layers.
    case pixelsOnly

    public var label: String {
        switch self {
        case .dotMatrixWithUrgentBacklight: "仅点阵（紧急时联动背光）"
        case .bothChannels: "点阵与背光均联动"
        case .pixelsOnly: "仅点阵（永不接管背光）"
        }
    }

    public func allowsBacklight(for priority: LightingLayerPriority) -> Bool {
        switch self {
        case .bothChannels:
            true
        case .pixelsOnly:
            false
        case .dotMatrixWithUrgentBacklight:
            switch priority {
            case .urgentAlert, .manualPreview, .aiCompletion, .sceneAmbient: true
            case .transientFeedback, .aiWorking, .widget: false
            }
        }
    }
}

/// Higher raw values take precedence independently on each lighting channel.
public enum LightingLayerPriority: Int, CaseIterable, Codable, Hashable, Comparable, Sendable {
    case sceneAmbient = 10
    case widget = 20
    case aiWorking = 30
    case aiCompletion = 35
    case manualPreview = 40
    case transientFeedback = 50
    case urgentAlert = 60

    public static func < (lhs: LightingLayerPriority, rhs: LightingLayerPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct LightingLayer: Equatable, Identifiable, Sendable {
    public let id: String
    public let priority: LightingLayerPriority
    public let frame: LightingFrame
    public let expiresAt: Date?

    public init(id: String, priority: LightingLayerPriority, frame: LightingFrame, expiresAt: Date? = nil) {
        self.id = id
        self.priority = priority
        self.frame = frame
        self.expiresAt = expiresAt
    }

    public func isExpired(at now: Date) -> Bool {
        guard let expiresAt else { return false }
        return now >= expiresAt
    }
}

public struct LightingCompositeResult: Equatable, Sendable {
    public let frame: LightingFrame?
    public let activePixelLayerID: String?
    public let activeKeyLayerID: String?

    public var isIdle: Bool { frame == nil }

    public init(frame: LightingFrame?, activePixelLayerID: String?, activeKeyLayerID: String?) {
        self.frame = frame
        self.activePixelLayerID = activePixelLayerID
        self.activeKeyLayerID = activeKeyLayerID
    }
}

/// Deterministic priority compositor with per-channel arbitration and disturbance policy filtering.
public struct LightingLayerStack: Sendable {
    private struct Entry: Sendable {
        var layer: LightingLayer
        var revision: UInt64
    }

    private var entries: [String: Entry] = [:]
    private var nextRevision: UInt64 = 0
    public var policy: LightingDisturbancePolicy

    public init(policy: LightingDisturbancePolicy = .dotMatrixWithUrgentBacklight) {
        self.policy = policy
    }

    public var count: Int { entries.count }

    public mutating func upsert(_ layer: LightingLayer) {
        nextRevision &+= 1
        entries[layer.id] = Entry(layer: layer, revision: nextRevision)
    }

    @discardableResult
    public mutating func remove(id: String) -> Bool {
        entries.removeValue(forKey: id) != nil
    }

    public mutating func removeAll() {
        entries.removeAll()
    }

    @discardableResult
    public mutating func pruneExpired(at now: Date) -> [String] {
        var removed: [String] = []
        for (id, entry) in entries where entry.layer.isExpired(at: now) {
            removed.append(id)
        }
        for id in removed {
            entries.removeValue(forKey: id)
        }
        return removed.sorted()
    }

    public func composite(at now: Date) -> LightingCompositeResult {
        let active = entries.values
            .filter { !$0.layer.isExpired(at: now) }
            .sorted { left, right in
                if left.layer.priority != right.layer.priority {
                    return left.layer.priority > right.layer.priority
                }
                return left.revision > right.revision
            }

        var pixels: [RGBColor]?
        var activePixelLayerID: String?
        var keys: [RGBColor]?
        var activeKeyLayerID: String?

        for entry in active {
            if pixels == nil, let candidate = entry.layer.frame.pixels {
                pixels = candidate
                activePixelLayerID = entry.layer.id
            }
            if keys == nil, policy.allowsBacklight(for: entry.layer.priority), let candidate = entry.layer.frame.keys {
                keys = candidate
                activeKeyLayerID = entry.layer.id
            }
            if pixels != nil && keys != nil { break }
        }

        let frame: LightingFrame?
        if pixels != nil || keys != nil {
            frame = try? LightingFrame(pixels: pixels, keys: keys)
        } else {
            frame = nil
        }

        return LightingCompositeResult(
            frame: frame,
            activePixelLayerID: activePixelLayerID,
            activeKeyLayerID: activeKeyLayerID
        )
    }
}
