import Foundation
import YogoCore

public struct AIMonitorPreferences: Equatable, Sendable {
    public var enableAIMonitoring: Bool
    public var enableMultiTaskDashboard: Bool
    public var disturbancePolicy: LightingDisturbancePolicy
    public var aiLightingStyle: AILightingStyleConfig
    public var customAnimations: [UUID: LightingAnimation]

    public init(
        enableAIMonitoring: Bool = true,
        enableMultiTaskDashboard: Bool = true,
        disturbancePolicy: LightingDisturbancePolicy = .dotMatrixWithUrgentBacklight,
        aiLightingStyle: AILightingStyleConfig = .default,
        customAnimations: [UUID: LightingAnimation] = [:]
    ) {
        self.enableAIMonitoring = enableAIMonitoring
        self.enableMultiTaskDashboard = enableMultiTaskDashboard
        self.disturbancePolicy = disturbancePolicy
        self.aiLightingStyle = aiLightingStyle
        self.customAnimations = customAnimations
    }
}

public struct DashboardVisualSignature: Equatable, Sendable {
    public struct TaskRow: Equatable, Sendable {
        public let task: AITaskID
        public let state: AITaskState
        public let isAcknowledged: Bool

        public init(task: AITaskID, state: AITaskState, isAcknowledged: Bool) {
            self.task = task
            self.state = state
            self.isAcknowledged = isAcknowledged
        }
    }

    public let enableAIMonitoring: Bool
    public let enableMultiTaskDashboard: Bool
    public let rows: [TaskRow]
    public let focusedTaskID: AITaskID?
    public let urgentAlertState: AITaskState?
    public let style: AILightingStyleConfig
    public let customAnimationRevision: Int

    public init(
        enableAIMonitoring: Bool,
        enableMultiTaskDashboard: Bool,
        rows: [TaskRow],
        focusedTaskID: AITaskID?,
        urgentAlertState: AITaskState?,
        style: AILightingStyleConfig = .default,
        customAnimationRevision: Int = 0
    ) {
        self.enableAIMonitoring = enableAIMonitoring
        self.enableMultiTaskDashboard = enableMultiTaskDashboard
        self.rows = rows
        self.focusedTaskID = focusedTaskID
        self.urgentAlertState = urgentAlertState
        self.style = style
        self.customAnimationRevision = customAnimationRevision
    }
}

public struct AIMonitorSnapshot: Equatable, Sendable {
    public let enableAIMonitoring: Bool
    public let enableMultiTaskDashboard: Bool
    public let visibleTasks: [AIEvent]
    public let displayedTasks: [AIEvent]
    public let focusedTaskID: AITaskID?
    public let focusedTask: AIEvent?
    public let prominentTask: AIEvent?
    public let acknowledgedEventIDs: [AITaskID: String]
    public let hasInteractableTasks: Bool
    public let hasUnacknowledgedAlert: Bool
    public let matrixPreviewFrame: LightingFrame?

    public init(
        enableAIMonitoring: Bool,
        enableMultiTaskDashboard: Bool,
        visibleTasks: [AIEvent],
        displayedTasks: [AIEvent],
        focusedTaskID: AITaskID?,
        focusedTask: AIEvent?,
        prominentTask: AIEvent?,
        acknowledgedEventIDs: [AITaskID: String],
        hasInteractableTasks: Bool,
        hasUnacknowledgedAlert: Bool,
        matrixPreviewFrame: LightingFrame?
    ) {
        self.enableAIMonitoring = enableAIMonitoring
        self.enableMultiTaskDashboard = enableMultiTaskDashboard
        self.visibleTasks = visibleTasks
        self.displayedTasks = displayedTasks
        self.focusedTaskID = focusedTaskID
        self.focusedTask = focusedTask
        self.prominentTask = prominentTask
        self.acknowledgedEventIDs = acknowledgedEventIDs
        self.hasInteractableTasks = hasInteractableTasks
        self.hasUnacknowledgedAlert = hasUnacknowledgedAlert
        self.matrixPreviewFrame = matrixPreviewFrame
    }
}

/// Background dual-source AI event daemon correlating Codex JSONL sessions and
/// `ai-events.ndjson` hook events into `AITaskAggregator` and `LightingEngine`.
public actor AIMonitorService {
    public static let dashboardLayerID = "ai.dashboard"
    public static let urgentAlertLayerID = "ai.urgentAlert"
    public static let completionRippleLayerID = "ai.completionRipple"
    public static let prominentLayerID = "ai.prominent"

    private static let syntheticHookRunMarker = "#hook-run-"

    private enum CodexTaskKind: Equatable {
        case syntheticHookRun(sessionPrefix: String)
        case canonicalTurn(sessionPrefix: String)
        case bareSession(sessionPrefix: String)
    }

    private let lightingEngine: LightingEngine
    private let codexWatcher: CodexSessionWatcher
    private let streamWatcher: AIEventStreamWatcher
    private let activePollInterval: TimeInterval
    private let idlePollInterval: TimeInterval
    private let nowProvider: @Sendable () -> Date
    private let sleepClock: @Sendable (TimeInterval) async throws -> Void
    private let diagnosticsLog: YogoDiagnosticsLog

    private struct PendingApprovalEscalation: Equatable, Sendable {
        let task: AITaskID
        let triggerEventID: String
        let escalateAt: Date
    }

    private var aggregator: AITaskAggregator
    private var preferences: AIMonitorPreferences
    private var customAnimationRevision = 0
    private var acknowledgedEventIDs: [AITaskID: String] = [:]
    private var pendingApprovalEscalations: [AITaskID: PendingApprovalEscalation] = [:]
    private var syntheticTaskIDs: Set<AITaskID> = []
    private var focusedTaskID: AITaskID?

    private var activeCodexTurnBySession: [String: AITaskID] = [:]
    private var recentTerminalCodexTurnBySession: [String: AITaskID] = [:]

    private var lastVisualSignature: DashboardVisualSignature?
    private var activeManagedLayerIDs: Set<String> = []
    private var dashboardStartedAt: Date?
    private var urgentAlertStartedAt: Date?
    private var activeUrgentAlertState: AITaskState?
    private var prominentStartedAt: Date?
    private var lastProminentTask: AITaskID?
    private var lastProminentEventID: String?

    private var isStarted = false
    private var startedAt: Date?
    private var triggeredCompletionEventIDs: Set<String> = []
    private var pollTask: Task<Void, Never>?
    private var onSnapshotChanged: (@Sendable (AIMonitorSnapshot) -> Void)?
    private var snapshotContinuations: [UUID: AsyncStream<AIMonitorSnapshot>.Continuation] = [:]
    private var lastEmittedSnapshot: AIMonitorSnapshot?

    public init(
        lightingEngine: LightingEngine,
        codexWatcher: CodexSessionWatcher = CodexSessionWatcher(),
        streamWatcher: AIEventStreamWatcher = AIEventStreamWatcher(),
        displayPolicy: AIEventDisplayPolicy = AIEventDisplayPolicy(),
        initialPreferences: AIMonitorPreferences = AIMonitorPreferences(),
        activePollInterval: TimeInterval = 0.5,
        idlePollInterval: TimeInterval = 1.0,
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        sleepClock: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        diagnosticsLog: YogoDiagnosticsLog = .shared,
        onSnapshotChanged: (@Sendable (AIMonitorSnapshot) -> Void)? = nil
    ) {
        self.lightingEngine = lightingEngine
        self.codexWatcher = codexWatcher
        self.streamWatcher = streamWatcher
        self.aggregator = AITaskAggregator(policy: displayPolicy)
        self.preferences = initialPreferences
        self.activePollInterval = max(0.05, activePollInterval)
        self.idlePollInterval = max(0.05, idlePollInterval)
        self.nowProvider = nowProvider
        self.sleepClock = sleepClock
        self.diagnosticsLog = diagnosticsLog
        self.onSnapshotChanged = onSnapshotChanged
    }

    public func setOnSnapshotChanged(_ handler: (@Sendable (AIMonitorSnapshot) -> Void)?) {
        onSnapshotChanged = handler
    }

    public func start() async {
        guard !isStarted else { return }
        isStarted = true
        startedAt = nowProvider()
        await pollNow()
        guard isStarted else { return }
        startPollingLoop()
    }

    public func stop() async {
        guard isStarted || !activeManagedLayerIDs.isEmpty else { return }
        isStarted = false
        pollTask?.cancel()
        pollTask = nil
        await removeAllManagedLayers()
        lastVisualSignature = nil
        emitSnapshotIfChanged(at: nowProvider(), force: true)
    }

    @discardableResult
    public func pollNow() async -> AIMonitorSnapshot {
        let now = nowProvider()
        let codexEvents = await codexWatcher.poll(now: now)
        let streamEvents = await streamWatcher.poll(now: now)

        let combined = (codexEvents + streamEvents).sorted { left, right in
            if left.occurredAt != right.occurredAt {
                return left.occurredAt < right.occurredAt
            }
            let leftSynthetic = isSyntheticCodexTask(left.task)
            let rightSynthetic = isSyntheticCodexTask(right.task)
            if leftSynthetic != rightSynthetic {
                return !leftSynthetic
            }
            return left.id < right.id
        }

        for event in combined {
            ingestEventWithCorrelation(event, now: now)
        }

        let snapshot = await reconcileStateAndLighting(at: now, forceRefresh: false)
        return snapshot
    }

    @discardableResult
    public func updatePreferences(
        enableAIMonitoring: Bool? = nil,
        enableMultiTaskDashboard: Bool? = nil,
        disturbancePolicy: LightingDisturbancePolicy? = nil,
        aiLightingStyle: AILightingStyleConfig? = nil,
        customAnimations: [UUID: LightingAnimation]? = nil
    ) async -> AIMonitorSnapshot {
        var styleChanged = false
        if let enableAIMonitoring {
            preferences.enableAIMonitoring = enableAIMonitoring
        }
        if let enableMultiTaskDashboard {
            preferences.enableMultiTaskDashboard = enableMultiTaskDashboard
        }
        if let disturbancePolicy {
            preferences.disturbancePolicy = disturbancePolicy
            await lightingEngine.setPolicy(disturbancePolicy)
        }
        if let aiLightingStyle, preferences.aiLightingStyle != aiLightingStyle {
            preferences.aiLightingStyle = aiLightingStyle
            styleChanged = true
        }
        if let customAnimations, preferences.customAnimations != customAnimations {
            preferences.customAnimations = customAnimations
            customAnimationRevision &+= 1
            styleChanged = true
        }
        return await reconcileStateAndLighting(at: nowProvider(), forceRefresh: styleChanged)
    }

    public func snapshot() -> AIMonitorSnapshot {
        makeSnapshot(at: nowProvider())
    }

    public func snapshotStream() -> AsyncStream<AIMonitorSnapshot> {
        let id = UUID()
        let current = snapshot()
        return AsyncStream { continuation in
            snapshotContinuations[id] = continuation
            continuation.yield(current)
            continuation.onTermination = { [weak self] _ in
                Task {
                    await self?.removeSnapshotContinuation(id)
                }
            }
        }
    }

    public func hasInteractableTasks() -> Bool {
        let now = nowProvider()
        return preferences.enableAIMonitoring && !aggregator.visibleTasks(now: now).isEmpty
    }

    public func visibleTasks() -> [AIEvent] {
        aggregator.visibleTasks(now: nowProvider())
    }

    public func focusedTask() -> AIEvent? {
        let visible = visibleTasks()
        return resolveFocusedTask(in: visible)
    }

    public func prominentTask() -> AIEvent? {
        aggregator.prominentTask(now: nowProvider())
    }

    @discardableResult
    public func cycleFocus(clockwise: Bool) async -> AIMonitorSnapshot {
        let now = nowProvider()
        let visible = aggregator.visibleTasks(now: now)
        if visible.isEmpty {
            focusedTaskID = nil
        } else {
            let currentIndex = visible.firstIndex(where: { $0.task == focusedTaskID }) ?? 0
            let count = visible.count
            let nextIndex = clockwise
                ? (currentIndex + 1) % count
                : (currentIndex - 1 + count) % count
            focusedTaskID = visible[nextIndex].task
        }
        return await reconcileStateAndLighting(at: now, forceRefresh: true)
    }

    @discardableResult
    public func focusTask(_ taskID: AITaskID) async -> AIMonitorSnapshot {
        let now = nowProvider()
        let visible = aggregator.visibleTasks(now: now)
        if visible.contains(where: { $0.task == taskID }) {
            focusedTaskID = taskID
        }
        return await reconcileStateAndLighting(at: now, forceRefresh: true)
    }

    @discardableResult
    public func acknowledge(taskID: AITaskID) async -> AIEvent? {
        let now = nowProvider()
        let visible = aggregator.visibleTasks(now: now)
        guard let target = visible.first(where: { $0.task == taskID }) else {
            return nil
        }
        acknowledgedEventIDs[target.task] = target.id
        _ = await reconcileStateAndLighting(at: now, forceRefresh: false)
        return target
    }

    @discardableResult
    public func acknowledgeAlertForDoublePress() async -> AIEvent? {
        let now = nowProvider()
        let visible = aggregator.visibleTasks(now: now)
        guard !visible.isEmpty else { return nil }

        let focused = resolveFocusedTask(in: visible)
        let target: AIEvent?
        if let focused, isUnacknowledgedAlert(focused) {
            target = focused
        } else if let highestAlert = visible.first(where: { isUnacknowledgedAlert($0) }) {
            target = highestAlert
        } else {
            target = focused ?? visible.first
        }

        guard let target else { return nil }
        acknowledgedEventIDs[target.task] = target.id
        _ = await reconcileStateAndLighting(at: now, forceRefresh: false)
        return target
    }

    @discardableResult
    public func injectSyntheticEvent(_ event: AIEvent) async -> AIMonitorSnapshot {
        let now = max(nowProvider(), event.occurredAt)
        if event.task.identifier.hasPrefix("sim-") {
            syntheticTaskIDs.insert(event.task)
        }
        ingestEventWithCorrelation(event, now: now)
        return await reconcileStateAndLighting(at: now, forceRefresh: false)
    }

    @discardableResult
    public func clearSyntheticTasks(prefix: String = "sim-") async -> AIMonitorSnapshot {
        let now = nowProvider()
        let visibleMatches = aggregator.visibleTasks(now: now)
            .map(\.task)
            .filter { $0.identifier.hasPrefix(prefix) }
        let targets = syntheticTaskIDs.filter { $0.identifier.hasPrefix(prefix) }.union(visibleMatches)
        let removedAny = !targets.isEmpty
        for taskID in targets {
            aggregator.removeTask(taskID)
            acknowledgedEventIDs.removeValue(forKey: taskID)
            pendingApprovalEscalations.removeValue(forKey: taskID)
            if focusedTaskID == taskID {
                focusedTaskID = nil
            }
            syntheticTaskIDs.remove(taskID)
        }
        if removedAny && activeManagedLayerIDs.contains(Self.completionRippleLayerID) {
            await removeLayerIfManaged(Self.completionRippleLayerID)
        }
        return await reconcileStateAndLighting(at: now, forceRefresh: true)
    }

    public func currentVisualSignature() -> DashboardVisualSignature? {
        lastVisualSignature
    }

    // MARK: - Polling Loop

    private func startPollingLoop() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let interval = await self.currentPollInterval()
                do {
                    try await self.sleepClock(interval)
                } catch {
                    break
                }
                guard !Task.isCancelled else { break }
                let shouldContinue = await self.pollIfStarted()
                if !shouldContinue { break }
            }
        }
    }

    private func currentPollInterval() -> TimeInterval {
        let now = nowProvider()
        let visible = aggregator.visibleTasks(now: now)
        let baseInterval = visible.isEmpty ? idlePollInterval : activePollInterval
        if let earliestEscalation = pendingApprovalEscalations.values.map(\.escalateAt).min() {
            let remaining = earliestEscalation.timeIntervalSince(now)
            return min(baseInterval, max(0.05, remaining))
        }
        return baseInterval
    }

    private func pollIfStarted() async -> Bool {
        guard isStarted else { return false }
        _ = await pollNow()
        return isStarted
    }

    // MARK: - Codex Dual-Source Correlation

    private func ingestEventWithCorrelation(_ rawEvent: AIEvent, now: Date) {
        guard rawEvent.task.source == .codex else {
            guard supersedePriorTurnsInSameSession(for: rawEvent, now: now) else {
                return
            }
            let accepted = aggregator.ingest(rawEvent, now: now)
            updatePendingApprovalEscalation(for: rawEvent, accepted: accepted)
            return
        }

        switch classifyCodexTask(rawEvent.task) {
        case .syntheticHookRun(let sessionPrefix):
            if let activeCanonical = activeCodexTurnBySession[sessionPrefix] {
                let rebound = AIEvent(
                    id: rawEvent.id,
                    task: activeCanonical,
                    state: rawEvent.state,
                    occurredAt: rawEvent.occurredAt,
                    title: rawEvent.title
                )
                if aggregator.ingest(rebound, now: now) && rebound.state.isTerminal {
                    activeCodexTurnBySession.removeValue(forKey: sessionPrefix)
                    recentTerminalCodexTurnBySession[sessionPrefix] = activeCanonical
                }
                return
            }

            let currentlyVisible = aggregator.visibleTasks(now: now)
            let syntheticExists = currentlyVisible.contains { $0.task == rawEvent.task }
            if !syntheticExists,
               rawEvent.state.isTerminal,
               let recentCanonical = recentTerminalCodexTurnBySession[sessionPrefix] {
                let rebound = AIEvent(
                    id: rawEvent.id,
                    task: recentCanonical,
                    state: rawEvent.state,
                    occurredAt: rawEvent.occurredAt,
                    title: rawEvent.title
                )
                aggregator.ingest(rebound, now: now)
                return
            }

            guard supersedePriorTurnsInSameSession(for: rawEvent, now: now) else {
                return
            }
            aggregator.ingest(rawEvent, now: now)

        case .canonicalTurn(let sessionPrefix):
            migrateSyntheticCodexTasks(
                sessionPrefix: sessionPrefix,
                to: rawEvent.task,
                incomingEvent: rawEvent,
                now: now
            )
            guard supersedePriorTurnsInSameSession(for: rawEvent, now: now) else {
                return
            }
            let accepted = aggregator.ingest(rawEvent, now: now)
            if accepted || !rawEvent.state.isTerminal {
                if rawEvent.state.isTerminal {
                    if activeCodexTurnBySession[sessionPrefix] == rawEvent.task {
                        activeCodexTurnBySession.removeValue(forKey: sessionPrefix)
                    }
                    recentTerminalCodexTurnBySession[sessionPrefix] = rawEvent.task
                } else {
                    // Only track as active if the task is not already terminal in aggregator.
                    let currentState = aggregator.visibleTasks(now: now)
                        .first(where: { $0.task == rawEvent.task })?.state
                    if currentState?.isTerminal != true {
                        activeCodexTurnBySession[sessionPrefix] = rawEvent.task
                    }
                }
            }

        case .bareSession:
            guard supersedePriorTurnsInSameSession(for: rawEvent, now: now) else {
                return
            }
            aggregator.ingest(rawEvent, now: now)
        }
    }

    private func sessionGroupKey(for task: AITaskID) -> String? {
        guard !task.identifier.hasPrefix("sim-") else { return nil }
        switch task.source {
        case .codex:
            switch classifyCodexTask(task) {
            case .syntheticHookRun(let sessionPrefix),
                 .canonicalTurn(let sessionPrefix),
                 .bareSession(let sessionPrefix):
                return sessionPrefix
            }
        case .antigravity:
            if let hashIndex = task.identifier.firstIndex(of: "#") {
                return String(task.identifier[..<hashIndex])
            }
            return task.identifier
        case .custom:
            return nil
        }
    }

    private func supersedePriorTurnsInSameSession(for incoming: AIEvent, now: Date) -> Bool {
        guard !incoming.id.isEmpty,
              !incoming.task.identifier.isEmpty,
              incoming.occurredAt.timeIntervalSinceReferenceDate.isFinite,
              incoming.occurredAt <= now,
              now.timeIntervalSince(incoming.occurredAt) <= aggregator.policy.historyRetention else {
            return false
        }
        guard let groupKey = sessionGroupKey(for: incoming.task) else {
            return true
        }
        let sameSessionOthers = aggregator.visibleTasks(now: now).filter { existing in
            existing.task.source == incoming.task.source
                && existing.task != incoming.task
                && sessionGroupKey(for: existing.task) == groupKey
        }
        guard !sameSessionOthers.isEmpty else {
            return true
        }
        if sameSessionOthers.contains(where: { $0.occurredAt > incoming.occurredAt }) {
            return false
        }

        for existing in sameSessionOthers {
            aggregator.removeTask(existing.task)
            acknowledgedEventIDs.removeValue(forKey: existing.task)
            pendingApprovalEscalations.removeValue(forKey: existing.task)
            if focusedTaskID == existing.task {
                focusedTaskID = incoming.task
            }
            if activeCodexTurnBySession[groupKey] == existing.task {
                activeCodexTurnBySession.removeValue(forKey: groupKey)
            }
            if recentTerminalCodexTurnBySession[groupKey] == existing.task {
                recentTerminalCodexTurnBySession.removeValue(forKey: groupKey)
            }
        }
        return true
    }

    private func migrateSyntheticCodexTasks(
        sessionPrefix: String,
        to canonicalTaskID: AITaskID,
        incomingEvent: AIEvent,
        now: Date
    ) {
        let visible = aggregator.visibleTasks(now: now)
        let matchingSynthetics = visible.filter { event in
            guard event.task.source == .codex,
                  case .syntheticHookRun(let prefix) = classifyCodexTask(event.task) else {
                return false
            }
            return prefix == sessionPrefix
        }
        guard !matchingSynthetics.isEmpty else { return }

        for synthetic in matchingSynthetics {
            let syntheticTaskID = synthetic.task
            let wasAcknowledged = (acknowledgedEventIDs[syntheticTaskID] == synthetic.id)

            // Preserve a newer or higher-priority state from the synthetic hook event
            // (e.g. an already-received PermissionRequest) if the incoming JSONL line
            // has an older timestamp or lower priority at equal timestamp.
            let shouldCarryState: Bool = {
                if incomingEvent.state.isTerminal && !synthetic.state.isTerminal {
                    return false
                }
                if synthetic.occurredAt > incomingEvent.occurredAt {
                    return true
                }
                if synthetic.occurredAt == incomingEvent.occurredAt
                    && synthetic.state.priority > incomingEvent.state.priority {
                    return true
                }
                return false
            }()

            if shouldCarryState {
                let migratedID = "\(synthetic.id)#migrated:\(canonicalTaskID.identifier)"
                let migrated = AIEvent(
                    id: migratedID,
                    task: canonicalTaskID,
                    state: synthetic.state,
                    occurredAt: synthetic.occurredAt,
                    title: synthetic.title
                )
                _ = aggregator.ingest(migrated, now: now)
                if wasAcknowledged {
                    acknowledgedEventIDs[canonicalTaskID] = migratedID
                }
            } else if wasAcknowledged {
                acknowledgedEventIDs[canonicalTaskID] = incomingEvent.id
            }

            if focusedTaskID == syntheticTaskID {
                focusedTaskID = canonicalTaskID
            }
            acknowledgedEventIDs.removeValue(forKey: syntheticTaskID)
            aggregator.removeTask(syntheticTaskID)
        }
    }

    private func classifyCodexTask(_ task: AITaskID) -> CodexTaskKind {
        let id = task.identifier
        if let range = id.range(of: Self.syntheticHookRunMarker) {
            return .syntheticHookRun(sessionPrefix: String(id[..<range.lowerBound]))
        }
        if let colonIndex = id.lastIndex(of: ":") {
            return .canonicalTurn(sessionPrefix: String(id[..<colonIndex]))
        }
        return .bareSession(sessionPrefix: id)
    }

    private func isSyntheticCodexTask(_ task: AITaskID) -> Bool {
        guard task.source == .codex else { return false }
        if case .syntheticHookRun = classifyCodexTask(task) {
            return true
        }
        return false
    }

    private func updatePendingApprovalEscalation(for event: AIEvent, accepted: Bool) {
        guard accepted else { return }
        if event.state == .working,
           let delay = event.awaitingApprovalAfter,
           delay > 0,
           delay.isFinite {
            pendingApprovalEscalations[event.task] = PendingApprovalEscalation(
                task: event.task,
                triggerEventID: event.id,
                escalateAt: event.occurredAt.addingTimeInterval(delay)
            )
        } else {
            pendingApprovalEscalations.removeValue(forKey: event.task)
        }
    }

    private func promotePendingApprovalEscalations(at now: Date) {
        guard !pendingApprovalEscalations.isEmpty else { return }
        let visibleByTask = Dictionary(
            uniqueKeysWithValues: aggregator.visibleTasks(now: now).map { ($0.task, $0) }
        )
        let startupCutoff = startedAt?.addingTimeInterval(-30) ?? .distantPast

        for (taskID, pending) in pendingApprovalEscalations {
            guard let current = visibleByTask[taskID],
                  current.id == pending.triggerEventID,
                  current.state == .working else {
                pendingApprovalEscalations.removeValue(forKey: taskID)
                continue
            }
            guard now >= pending.escalateAt else { continue }
            pendingApprovalEscalations.removeValue(forKey: taskID)

            // Guard against ancient pre-launch historical NDJSON entries triggering stale alerts on startup.
            let isSynthetic = taskID.identifier.hasPrefix("sim-")
            guard isSynthetic || pending.escalateAt >= startupCutoff else { continue }

            let escalated = AIEvent(
                id: "\(pending.triggerEventID)#approval-timeout",
                task: taskID,
                state: .awaitingUser,
                occurredAt: pending.escalateAt,
                title: current.title
            )
            _ = aggregator.ingest(escalated, now: now)
        }
    }

    // MARK: - State Reconciliation & LightingEngine Sync

    private func reconcileStateAndLighting(at now: Date, forceRefresh: Bool) async -> AIMonitorSnapshot {
        aggregator.prune(now: now)
        promotePendingApprovalEscalations(at: now)
        let visible = aggregator.visibleTasks(now: now)

        // Prune stale acknowledgements and expired session turn references.
        let visibleTaskSet = Set(visible.map(\.task))
        acknowledgedEventIDs = acknowledgedEventIDs.filter { visibleTaskSet.contains($0.key) }
        pendingApprovalEscalations = pendingApprovalEscalations.filter { visibleTaskSet.contains($0.key) }
        activeCodexTurnBySession = activeCodexTurnBySession.filter { visibleTaskSet.contains($0.value) }
        recentTerminalCodexTurnBySession = recentTerminalCodexTurnBySession.filter { visibleTaskSet.contains($0.value) }

        if visible.isEmpty {
            focusedTaskID = nil
        } else if focusedTaskID == nil || !visibleTaskSet.contains(focusedTaskID!) {
            focusedTaskID = visible.first?.task
        }

        await syncLightingLayers(visible: visible, at: now, forceRefresh: forceRefresh)
        let currentSnapshot = makeSnapshot(visible: visible)
        emitSnapshotIfChanged(snapshot: currentSnapshot, force: false)
        return currentSnapshot
    }

    private func syncLightingLayers(visible: [AIEvent], at now: Date, forceRefresh: Bool) async {
        let style = preferences.aiLightingStyle
        guard preferences.enableAIMonitoring, !visible.isEmpty else {
            let idleSignature = DashboardVisualSignature(
                enableAIMonitoring: preferences.enableAIMonitoring,
                enableMultiTaskDashboard: preferences.enableMultiTaskDashboard,
                rows: [],
                focusedTaskID: nil,
                urgentAlertState: nil,
                style: style,
                customAnimationRevision: customAnimationRevision
            )
            if forceRefresh || lastVisualSignature != idleSignature || !activeManagedLayerIDs.isEmpty {
                await removeAllManagedLayers()
                lastVisualSignature = idleSignature
            }
            return
        }

        let rows = visible.map { event in
            DashboardVisualSignature.TaskRow(
                task: event.task,
                state: event.state,
                isAcknowledged: acknowledgedEventIDs[event.task] == event.id
            )
        }

        let urgentAlertState: AITaskState?
        if preferences.enableMultiTaskDashboard {
            urgentAlertState = visible.first(where: { isUnacknowledgedAlert($0) })?.state
        } else if let prominent = visible.first, isUnacknowledgedAlert(prominent) {
            urgentAlertState = prominent.state
        } else {
            urgentAlertState = nil
        }

        let signature = DashboardVisualSignature(
            enableAIMonitoring: preferences.enableAIMonitoring,
            enableMultiTaskDashboard: preferences.enableMultiTaskDashboard,
            rows: rows,
            focusedTaskID: focusedTaskID,
            urgentAlertState: urgentAlertState,
            style: style,
            customAnimationRevision: customAnimationRevision
        )

        var shouldTriggerCompletionRipple = false
        for event in visible where event.state == .completed && !triggeredCompletionEventIDs.contains(event.id) {
            triggeredCompletionEventIDs.insert(event.id)
            let isFresh = now.timeIntervalSince(event.occurredAt) <= 5.0
            let isAfterStartup = event.task.identifier.hasPrefix("sim-")
                || (startedAt.map { event.occurredAt >= $0 } ?? true)
            if isFresh && isAfterStartup {
                shouldTriggerCompletionRipple = true
            }
        }
        if triggeredCompletionEventIDs.count > 256 {
            let visibleIDs = Set(visible.map(\.id))
            triggeredCompletionEventIDs = triggeredCompletionEventIDs.intersection(visibleIDs)
        }

        if shouldTriggerCompletionRipple && urgentAlertState == nil {
            let customCompletion = style.customCompletionAnimationID.flatMap { preferences.customAnimations[$0] }
            let completionAnim: LightingAnimation?
            if let customCompletion {
                completionAnim = customCompletion
            } else {
                completionAnim = try? AIMultiTaskMatrixRenderer.completionBacklightAnimation(config: style)
            }
            if let completionAnim {
                let effectiveDuration = completionAnim.loops ? min(completionAnim.duration, 4.0) : completionAnim.duration
                activeManagedLayerIDs.insert(Self.completionRippleLayerID)
                await lightingEngine.upsertLayer(
                    EngineLayerSpec(
                        id: Self.completionRippleLayerID,
                        priority: .aiCompletion,
                        content: completionAnim.keyframes.count == 1
                            ? .staticFrame(completionAnim.keyframes[0].frame)
                            : .animation(completionAnim, framesPerSecond: 30.0),
                        expiresAt: now.addingTimeInterval(effectiveDuration + 0.05),
                        startedAt: now
                    ),
                    forceRefresh: true
                )
            }
        }

        guard forceRefresh || signature != lastVisualSignature else {
            return
        }

        if preferences.enableMultiTaskDashboard {
            await removeLayerIfManaged(Self.prominentLayerID)
            prominentStartedAt = nil
            lastProminentTask = nil
            lastProminentEventID = nil

            let dashboardPriority: LightingLayerPriority
            if urgentAlertState != nil {
                dashboardPriority = .urgentAlert
            } else if visible.contains(where: { $0.state == .working || $0.state == .completed }) {
                dashboardPriority = .aiWorking
            } else {
                dashboardPriority = .widget
            }

            let customWorkingAnim: LightingAnimation? = (
                urgentAlertState == nil
                && visible.contains(where: { $0.state == .working })
            ) ? style.customWorkingAnimationID.flatMap { preferences.customAnimations[$0] } : nil

            let dashboardContent: LightingContent?
            if let customWorkingAnim {
                dashboardStartedAt = dashboardStartedAt ?? now
                if customWorkingAnim.keyframes.count == 1 {
                    dashboardContent = .staticFrame(customWorkingAnim.keyframes[0].frame)
                } else {
                    dashboardContent = .animation(customWorkingAnim, framesPerSecond: 20.0)
                }
            } else {
                let isAnimated = AIMultiTaskMatrixRenderer.requiresAnimation(
                    tasks: visible,
                    focusedTaskID: focusedTaskID,
                    acknowledgedEventIDs: acknowledgedEventIDs,
                    style: style
                )
                if isAnimated {
                    if let anim = try? AIMultiTaskMatrixRenderer.animation(
                        tasks: visible,
                        focusedTaskID: focusedTaskID,
                        acknowledgedEventIDs: acknowledgedEventIDs,
                        style: style
                    ) {
                        dashboardStartedAt = dashboardStartedAt ?? now
                        dashboardContent = .animation(
                            anim,
                            framesPerSecond: AIMultiTaskMatrixRenderer.recommendedAnimationFPS(for: style)
                        )
                    } else {
                        dashboardContent = nil
                    }
                } else {
                    dashboardStartedAt = nil
                    if let staticFrame = AIMultiTaskMatrixRenderer.frame(
                        tasks: visible,
                        focusedTaskID: focusedTaskID,
                        acknowledgedEventIDs: acknowledgedEventIDs,
                        phase: 0,
                        style: style
                    ) {
                        dashboardContent = .staticFrame(staticFrame)
                    } else {
                        dashboardContent = nil
                    }
                }
            }

            if let dashboardContent {
                activeManagedLayerIDs.insert(Self.dashboardLayerID)
                await lightingEngine.upsertLayer(
                    EngineLayerSpec(
                        id: Self.dashboardLayerID,
                        priority: dashboardPriority,
                        content: dashboardContent,
                        startedAt: dashboardStartedAt ?? now
                    ),
                    forceRefresh: forceRefresh
                )
            } else {
                await removeLayerIfManaged(Self.dashboardLayerID)
                dashboardStartedAt = nil
            }

            if let alertState = urgentAlertState {
                let customAlertAnim: LightingAnimation? = switch alertState {
                case .awaitingUser:
                    style.customAwaitingAnimationID.flatMap { preferences.customAnimations[$0] }
                case .failed:
                    style.customFailedAnimationID.flatMap { preferences.customAnimations[$0] }
                default:
                    nil
                }
                let resolvedAlertAnim = customAlertAnim ?? (try? AIMultiTaskMatrixRenderer.urgentAlertAnimation(for: alertState, style: style))
                if let alertAnim = resolvedAlertAnim {
                    let needsAlertUpsert = forceRefresh
                        || activeUrgentAlertState != alertState
                        || !activeManagedLayerIDs.contains(Self.urgentAlertLayerID)
                    if needsAlertUpsert {
                        let startedAt = (activeUrgentAlertState == alertState ? urgentAlertStartedAt : nil) ?? now
                        urgentAlertStartedAt = startedAt
                        activeUrgentAlertState = alertState
                        activeManagedLayerIDs.insert(Self.urgentAlertLayerID)
                        let alertContent: LightingContent = alertAnim.keyframes.count == 1
                            ? .staticFrame(alertAnim.keyframes[0].frame)
                            : .animation(alertAnim, framesPerSecond: 30.0)
                        await lightingEngine.upsertLayer(
                            EngineLayerSpec(
                                id: Self.urgentAlertLayerID,
                                priority: .urgentAlert,
                                content: alertContent,
                                startedAt: startedAt
                            ),
                            forceRefresh: forceRefresh
                        )
                    }
                }
            } else {
                await removeLayerIfManaged(Self.urgentAlertLayerID)
                urgentAlertStartedAt = nil
                activeUrgentAlertState = nil
            }
        } else {
            await removeLayerIfManaged(Self.dashboardLayerID)
            await removeLayerIfManaged(Self.urgentAlertLayerID)
            dashboardStartedAt = nil
            urgentAlertStartedAt = nil
            activeUrgentAlertState = nil

            if let prominent = visible.first,
               let anim = try? AILightingPresetLibrary.animation(for: prominent, channels: .both) {
                let priority: LightingLayerPriority
                switch prominent.state {
                case .awaitingUser, .failed:
                    priority = isUnacknowledgedAlert(prominent) ? .urgentAlert : .widget
                case .working, .completed:
                    priority = .aiWorking
                case .cancelled:
                    priority = .widget
                }
                let sameProminent = (lastProminentTask == prominent.task && lastProminentEventID == prominent.id)
                let startedAt = (sameProminent ? prominentStartedAt : nil) ?? now
                prominentStartedAt = startedAt
                lastProminentTask = prominent.task
                lastProminentEventID = prominent.id
                activeManagedLayerIDs.insert(Self.prominentLayerID)
                await lightingEngine.upsertLayer(
                    EngineLayerSpec(
                        id: Self.prominentLayerID,
                        priority: priority,
                        content: .animation(anim, framesPerSecond: 3.0),
                        startedAt: startedAt
                    ),
                    forceRefresh: forceRefresh
                )
            } else {
                await removeLayerIfManaged(Self.prominentLayerID)
                prominentStartedAt = nil
                lastProminentTask = nil
                lastProminentEventID = nil
            }
        }

        lastVisualSignature = signature
    }

    private func removeLayerIfManaged(_ id: String) async {
        guard activeManagedLayerIDs.remove(id) != nil else { return }
        await lightingEngine.removeLayer(id: id)
    }

    private func removeAllManagedLayers() async {
        let toRemove = [
            Self.dashboardLayerID,
            Self.urgentAlertLayerID,
            Self.completionRippleLayerID,
            Self.prominentLayerID
        ].filter { activeManagedLayerIDs.contains($0) }
        activeManagedLayerIDs.removeAll()
        dashboardStartedAt = nil
        urgentAlertStartedAt = nil
        activeUrgentAlertState = nil
        prominentStartedAt = nil
        lastProminentTask = nil
        lastProminentEventID = nil
        for id in toRemove {
            await lightingEngine.removeLayer(id: id)
        }
    }

    // MARK: - Helpers & Snapshots

    private func isUnacknowledgedAlert(_ event: AIEvent) -> Bool {
        guard event.state == .awaitingUser || event.state == .failed else { return false }
        return acknowledgedEventIDs[event.task] != event.id
    }

    private func resolveFocusedTask(in visible: [AIEvent]) -> AIEvent? {
        if let focusedTaskID, let match = visible.first(where: { $0.task == focusedTaskID }) {
            return match
        }
        return visible.first
    }

    private func makeSnapshot(at now: Date) -> AIMonitorSnapshot {
        makeSnapshot(visible: aggregator.visibleTasks(now: now))
    }

    private func makeSnapshot(visible: [AIEvent]) -> AIMonitorSnapshot {
        let effectiveFocused = resolveFocusedTask(in: visible)
        let effectiveFocusedID = effectiveFocused?.task
        let displayed = AIMultiTaskMatrixRenderer.displayedTasks(
            from: visible,
            focusedTaskID: effectiveFocusedID,
            capacity: preferences.aiLightingStyle.matrixLayout.maxVisibleTasks
        )
        let preview = AIMultiTaskMatrixRenderer.frame(
            tasks: visible,
            focusedTaskID: effectiveFocusedID,
            acknowledgedEventIDs: acknowledgedEventIDs,
            phase: 0,
            style: preferences.aiLightingStyle
        )
        return AIMonitorSnapshot(
            enableAIMonitoring: preferences.enableAIMonitoring,
            enableMultiTaskDashboard: preferences.enableMultiTaskDashboard,
            visibleTasks: visible,
            displayedTasks: displayed,
            focusedTaskID: effectiveFocusedID,
            focusedTask: effectiveFocused,
            prominentTask: visible.first,
            acknowledgedEventIDs: acknowledgedEventIDs,
            hasInteractableTasks: preferences.enableAIMonitoring && !visible.isEmpty,
            hasUnacknowledgedAlert: visible.contains(where: { isUnacknowledgedAlert($0) }),
            matrixPreviewFrame: preview
        )
    }

    private func emitSnapshotIfChanged(at now: Date, force: Bool) {
        emitSnapshotIfChanged(snapshot: makeSnapshot(at: now), force: force)
    }

    private func emitSnapshotIfChanged(snapshot: AIMonitorSnapshot, force: Bool) {
        guard force || lastEmittedSnapshot != snapshot else { return }
        lastEmittedSnapshot = snapshot
        onSnapshotChanged?(snapshot)
        for continuation in snapshotContinuations.values {
            continuation.yield(snapshot)
        }
    }

    private func removeSnapshotContinuation(_ id: UUID) {
        snapshotContinuations.removeValue(forKey: id)
    }
}
