import Foundation

public enum AIEventSource: String, Codable, Hashable, Sendable {
    case codex
    case antigravity
    case custom
}

public enum AITaskState: String, Codable, CaseIterable, Sendable {
    case working
    case awaitingUser
    case completed
    case failed
    case cancelled

    /// Higher-priority visible notifications win while concurrent tasks remain tracked.
    public var priority: Int {
        switch self {
        case .awaitingUser: 4
        case .failed: 3
        case .completed: 2
        case .working: 1
        case .cancelled: 0
        }
    }

    public var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled: true
        case .working, .awaitingUser: false
        }
    }
}

public struct AITaskID: Codable, Hashable, Sendable {
    public let source: AIEventSource
    public let identifier: String

    public init(source: AIEventSource, identifier: String) {
        self.source = source
        self.identifier = identifier
    }
}

public struct AIEvent: Codable, Equatable, Sendable, Identifiable {
    /// Stable, adapter-assigned ID. The same source event must produce the same ID on replay.
    public let id: String
    public let task: AITaskID
    public let state: AITaskState
    public let occurredAt: Date
    public let title: String?
    /// Optional delay (in seconds) after which a `.working` tool event that may block
    /// for user permission (such as Antigravity `run_command` with `BypassSandbox: true`)
    /// escalates to `.awaitingUser` unless superseded by a newer event.
    public let awaitingApprovalAfter: TimeInterval?

    private enum CodingKeys: String, CodingKey {
        case id
        case task
        case state
        case occurredAt
        case title
        case awaitingApprovalAfter
    }

    public init(
        id: String,
        task: AITaskID,
        state: AITaskState,
        occurredAt: Date,
        title: String? = nil,
        awaitingApprovalAfter: TimeInterval? = nil
    ) {
        self.id = id
        self.task = task
        self.state = state
        self.occurredAt = occurredAt
        self.title = title
        self.awaitingApprovalAfter = awaitingApprovalAfter
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.task = try container.decode(AITaskID.self, forKey: .task)
        self.state = try container.decode(AITaskState.self, forKey: .state)
        self.occurredAt = try container.decode(Date.self, forKey: .occurredAt)
        self.title = try container.decodeIfPresent(String.self, forKey: .title)
        self.awaitingApprovalAfter = try container.decodeIfPresent(TimeInterval.self, forKey: .awaitingApprovalAfter)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(task, forKey: .task)
        try container.encode(state, forKey: .state)
        try container.encode(occurredAt, forKey: .occurredAt)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(awaitingApprovalAfter, forKey: .awaitingApprovalAfter)
    }
}

public struct AIEventDisplayPolicy: Sendable {
    public static let defaultMaxSeenEntries = 4_096
    public static let defaultMaxTrackedTasks = 256

    public let terminalVisibility: TimeInterval
    /// Retention window for `.failed` alerts (including quota/rate-limit errors) so
    /// unacknowledged red failures stay visible on the keyboard instead of vanishing after 12s.
    public let failedVisibility: TimeInterval
    /// Heartbeat expiry window for `.working` tasks so silently abandoned threads stop animating.
    public let workingTimeout: TimeInterval
    public let activeTimeout: TimeInterval
    public let historyRetention: TimeInterval
    public let maxSeenEntries: Int
    public let maxTrackedTasks: Int

    public init(
        terminalVisibility: TimeInterval = 12,
        failedVisibility: TimeInterval = 5 * 60,
        workingTimeout: TimeInterval = 10 * 60,
        activeTimeout: TimeInterval = 60 * 60,
        historyRetention: TimeInterval = 24 * 60 * 60,
        maxSeenEntries: Int = AIEventDisplayPolicy.defaultMaxSeenEntries,
        maxTrackedTasks: Int = AIEventDisplayPolicy.defaultMaxTrackedTasks
    ) {
        self.terminalVisibility = max(0, terminalVisibility)
        self.failedVisibility = max(self.terminalVisibility, failedVisibility)
        self.activeTimeout = max(0, activeTimeout)
        self.workingTimeout = min(max(0, workingTimeout), self.activeTimeout)
        self.historyRetention = max(self.terminalVisibility, self.failedVisibility, self.activeTimeout, historyRetention)
        self.maxSeenEntries = max(1, maxSeenEntries)
        self.maxTrackedTasks = max(1, maxTrackedTasks)
    }
}

/// Pure deterministic state reducer. One task may update independently of all others.
/// Older events do not replace newer state, duplicated events never re-alert.
public struct AITaskAggregator: Sendable {
    private struct SeenEvent: Hashable, Sendable {
        let source: AIEventSource
        let id: String
    }

    private var latest: [AITaskID: AIEvent] = [:]
    private var seen: [SeenEvent: Date] = [:]
    public let policy: AIEventDisplayPolicy

    public init(policy: AIEventDisplayPolicy = AIEventDisplayPolicy()) { self.policy = policy }

    public var trackedTaskCount: Int { latest.count }
    public var seenEventCount: Int { seen.count }

    @discardableResult
    public mutating func ingest(_ event: AIEvent, now: Date) -> Bool {
        guard !event.id.isEmpty, !event.task.identifier.isEmpty,
              event.occurredAt.timeIntervalSinceReferenceDate.isFinite,
              event.occurredAt <= now,
              now.timeIntervalSince(event.occurredAt) <= policy.historyRetention else { return false }
        prune(now: now)
        let key = SeenEvent(source: event.task.source, id: event.id)
        guard seen[key] == nil else { return false }
        seen[key] = event.occurredAt
        enforceSeenLimit()
        if let previous = latest[event.task] {
            guard event.occurredAt >= previous.occurredAt else { return false }
            // A completed run must not return to working in response to a replay.
            guard !previous.state.isTerminal || event.state.isTerminal else { return false }
            // Never let a lower-priority terminal event (e.g. a Codex Stop hook without error metadata)
            // overwrite a recorded `.failed` state (e.g. JSONL `usage_limit_exceeded`).
            if previous.state == .failed && event.state != .failed {
                return false
            }
            if event.occurredAt == previous.occurredAt && event.state.priority < previous.state.priority {
                return false
            }
        }
        latest[event.task] = event
        enforceLatestLimit()
        return true
    }

    public mutating func prune(now: Date) {
        seen = seen.filter { now.timeIntervalSince($0.value) <= policy.historyRetention }
        latest = latest.filter { now.timeIntervalSince($0.value.occurredAt) <= policy.historyRetention }
        enforceSeenLimit()
        enforceLatestLimit()
    }

    private mutating func enforceSeenLimit() {
        let excess = seen.count - policy.maxSeenEntries
        guard excess > 0 else { return }
        if excess == 1 {
            if let victim = seen.min(by: Self.isOlderSeenEntry) {
                seen.removeValue(forKey: victim.key)
            }
            return
        }
        let sorted = seen.sorted(by: Self.isOlderSeenEntry)
        for entry in sorted.prefix(excess) {
            seen.removeValue(forKey: entry.key)
        }
    }

    private mutating func enforceLatestLimit() {
        let excess = latest.count - policy.maxTrackedTasks
        guard excess > 0 else { return }
        if excess == 1 {
            if let victim = latest.min(by: Self.isLowerRetentionTask) {
                latest.removeValue(forKey: victim.key)
            }
            return
        }
        let sorted = latest.sorted(by: Self.isLowerRetentionTask)
        for entry in sorted.prefix(excess) {
            latest.removeValue(forKey: entry.key)
        }
    }

    private static func isOlderSeenEntry(
        _ lhs: (key: SeenEvent, value: Date),
        _ rhs: (key: SeenEvent, value: Date)
    ) -> Bool {
        if lhs.value != rhs.value { return lhs.value < rhs.value }
        if lhs.key.source != rhs.key.source { return lhs.key.source.rawValue < rhs.key.source.rawValue }
        return lhs.key.id < rhs.key.id
    }

    private static func isLowerRetentionTask(
        _ lhs: (key: AITaskID, value: AIEvent),
        _ rhs: (key: AITaskID, value: AIEvent)
    ) -> Bool {
        // Evict terminal entries before active entries, then lower priority, then older timestamps.
        if lhs.value.state.isTerminal != rhs.value.state.isTerminal {
            return lhs.value.state.isTerminal && !rhs.value.state.isTerminal
        }
        if lhs.value.state.priority != rhs.value.state.priority {
            return lhs.value.state.priority < rhs.value.state.priority
        }
        if lhs.value.occurredAt != rhs.value.occurredAt {
            return lhs.value.occurredAt < rhs.value.occurredAt
        }
        if lhs.key.source != rhs.key.source { return lhs.key.source.rawValue < rhs.key.source.rawValue }
        return lhs.key.identifier < rhs.key.identifier
    }

    public mutating func removeTask(_ task: AITaskID) {
        latest.removeValue(forKey: task)
    }

    public func visibleTasks(now: Date) -> [AIEvent] {
        latest.values.filter { event in
            let age = now.timeIntervalSince(event.occurredAt)
            guard age >= 0 else { return false }
            let limit: TimeInterval
            switch event.state {
            case .failed:
                limit = policy.failedVisibility
            case .completed, .cancelled:
                limit = policy.terminalVisibility
            case .working:
                limit = policy.workingTimeout
            case .awaitingUser:
                limit = policy.activeTimeout
            }
            return age <= limit
        }.sorted { left, right in
            if left.state.priority != right.state.priority { return left.state.priority > right.state.priority }
            if left.occurredAt != right.occurredAt { return left.occurredAt > right.occurredAt }
            if left.task.source != right.task.source { return left.task.source.rawValue < right.task.source.rawValue }
            return left.task.identifier < right.task.identifier
        }
    }

    public func prominentTask(now: Date) -> AIEvent? { visibleTasks(now: now).first }
}
