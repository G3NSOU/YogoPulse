import Foundation
import YogoCore

public enum LightingContent: Equatable, Sendable {
    case staticFrame(LightingFrame)
    case animation(LightingAnimation, framesPerSecond: Double = 3.0)
}

public struct EngineLayerSpec: Equatable, Identifiable, Sendable {
    public let id: String
    public let priority: LightingLayerPriority
    public let content: LightingContent
    public let expiresAt: Date?
    public let startedAt: Date

    public init(
        id: String,
        priority: LightingLayerPriority,
        content: LightingContent,
        expiresAt: Date? = nil,
        startedAt: Date = Date()
    ) {
        self.id = id
        self.priority = priority
        self.content = content
        self.expiresAt = expiresAt
        self.startedAt = startedAt
    }
}

public enum LightingEnginePhase: String, Equatable, Sendable {
    case idle
    case active
    case recoveryPending
    case suspendedForSleep
    case error
}

public struct LightingEngineStatus: Equatable, Sendable {
    public var phase: LightingEnginePhase
    public var selectedTransport: YogoTransport
    public var availableTransports: [YogoTransport]
    public var policy: LightingDisturbancePolicy
    public var activePixelLayerID: String?
    public var activeKeyLayerID: String?
    public var activeCompositeFrame: LightingFrame?
    public var layerCount: Int
    public var activeLayerIDs: [String]
    public var hasPendingRecovery: Bool
    public var pendingRecoveryTransport: YogoTransport?
    public var isSessionOpen: Bool
    public var isStreamingPaused: Bool
    public var wirelessAdaptive: WirelessAdaptiveSnapshot?
    public var lastErrorMessage: String?
    public var lastUpdatedAt: Date

    public init(
        phase: LightingEnginePhase,
        selectedTransport: YogoTransport,
        availableTransports: [YogoTransport],
        policy: LightingDisturbancePolicy,
        activePixelLayerID: String? = nil,
        activeKeyLayerID: String? = nil,
        activeCompositeFrame: LightingFrame? = nil,
        layerCount: Int = 0,
        activeLayerIDs: [String] = [],
        hasPendingRecovery: Bool = false,
        pendingRecoveryTransport: YogoTransport? = nil,
        isSessionOpen: Bool = false,
        isStreamingPaused: Bool = false,
        wirelessAdaptive: WirelessAdaptiveSnapshot? = nil,
        lastErrorMessage: String? = nil,
        lastUpdatedAt: Date = Date()
    ) {
        self.phase = phase
        self.selectedTransport = selectedTransport
        self.availableTransports = availableTransports
        self.policy = policy
        self.activePixelLayerID = activePixelLayerID
        self.activeKeyLayerID = activeKeyLayerID
        self.activeCompositeFrame = activeCompositeFrame
        self.layerCount = layerCount
        self.activeLayerIDs = activeLayerIDs
        self.hasPendingRecovery = hasPendingRecovery
        self.pendingRecoveryTransport = pendingRecoveryTransport
        self.isSessionOpen = isSessionOpen
        self.isStreamingPaused = isStreamingPaused
        self.wirelessAdaptive = wirelessAdaptive
        self.lastErrorMessage = lastErrorMessage
        self.lastUpdatedAt = lastUpdatedAt
    }
}

public struct BatteryAndOnboardSyncResult: Equatable, Sendable {
    public let battery: YogoBatteryStatus
    public let deviceInfo: YogoDeviceInfo?
    public let onboardSettings: YogoOnboardSettings?

    public init(
        battery: YogoBatteryStatus,
        deviceInfo: YogoDeviceInfo? = nil,
        onboardSettings: YogoOnboardSettings? = nil
    ) {
        self.battery = battery
        self.deviceInfo = deviceInfo
        self.onboardSettings = onboardSettings
    }
}

public typealias HIDSessionFactory = @Sendable (YogoTransport) -> sending any HIDTransportSession

public actor LightingEngine {
    public static let defaultSessionFactory: HIDSessionFactory = { HIDSession(transport: $0) }

    private struct LayerEntry {
        var spec: EngineLayerSpec
        var revision: UInt64
    }

    private enum RecoveryInspection {
        case none
        case pending(SessionRecoveryRecord)
        case corrupt(Error)
    }

    private let transportMonitor: any DeviceTransportMonitoring
    private let recoveryStore: any RecoveryStore
    private let deviceLock: any DeviceLocking
    private let lifecycleObserver: any SystemLifecycleObserving
    private let diagnosticsLog: YogoDiagnosticsLog
    private let sessionFactory: HIDSessionFactory
    private let nowProvider: @Sendable () -> Date
    private let uptimeProvider: @Sendable () -> TimeInterval
    private let sleepClock: @Sendable (TimeInterval) async throws -> Void
    private let streamRefreshInterval: TimeInterval?

    private var selectedTransport: YogoTransport
    private var currentPolicy: LightingDisturbancePolicy
    private var availableTransports: [YogoTransport] = []

    private var layerEntries: [String: LayerEntry] = [:]
    private var nextRevision: UInt64 = 0

    private var activeMachine: LightingSessionStateMachine?
    private var activeTransport: YogoTransport?
    private var lockToken: (any DeviceLockToken)?
    private var lastKeepaliveUptime: TimeInterval?
    private var lastAppliedHasPixels = false
    private var lastAppliedHasKeys = false

    private var phase: LightingEnginePhase = .idle
    private var activePixelLayerID: String?
    private var activeKeyLayerID: String?
    private var activeCompositeFrame: LightingFrame?
    private var backlightCalibration: BacklightColorCalibration = .neutral
    private var dotMatrixBrightness: Double = 1.0
    private var wirelessSmoothnessTier: WirelessSmoothnessTier = .conservative
    private var adaptiveFPSController = WirelessAdaptiveFPSController()
    private var typingActivityProvider: (@Sendable () -> TimeInterval)?
    private var liveFrameMirrorEnabled: Bool = true
    private var consecutiveTransientTimeouts: Int = 0
    private var expectedWakeUptime: TimeInterval?
    private var lastEmittedRoundedFPS: Int?
    private var lastEmittedLoadState: WirelessLoadState?
    private var lastEmittedStructuralKey: StructuralStatusKey?
    private var isStreamingPaused = false

    private struct StructuralStatusKey: Equatable {
        let phase: LightingEnginePhase
        let selectedTransport: YogoTransport
        let availableTransports: [YogoTransport]
        let policy: LightingDisturbancePolicy
        let activePixelLayerID: String?
        let activeKeyLayerID: String?
        let layerCount: Int
        let activeLayerIDs: [String]
        let hasPendingRecovery: Bool
        let pendingRecoveryTransport: YogoTransport?
        let isSessionOpen: Bool
        let isStreamingPaused: Bool
        let lastErrorMessage: String?
    }
    private var hasPendingRecovery = false
    private var pendingRecoveryTransport: YogoTransport?
    private var lastErrorMessage: String?
    private var monitorStartErrorMessage: String?
    private var isCorruptRecoveryError = false

    private var isStarted = false
    private var suspendedForSleep = false
    private var isTerminating = false
    private var startupRecoveryAttempted = false

    private var transportEventsTask: Task<Void, Never>?
    private var schedulerTask: Task<Void, Never>?
    private var scheduleGeneration: UInt64 = 0

    private var statusContinuations: [UUID: AsyncStream<LightingEngineStatus>.Continuation] = [:]
    private var lastStatus: LightingEngineStatus

    #if canImport(AppKit)
    public init(
        initialTransport: YogoTransport = .wireless,
        initialPolicy: LightingDisturbancePolicy = .dotMatrixWithUrgentBacklight,
        transportMonitor: any DeviceTransportMonitoring,
        recoveryStore: sending any RecoveryStore = FileRecoveryStore(),
        deviceLock: any DeviceLocking = FileDeviceOperationLock(),
        lifecycleObserver: any SystemLifecycleObserving = AppKitSystemLifecycleObserver(),
        diagnosticsLog: YogoDiagnosticsLog = .shared,
        sessionFactory: @escaping HIDSessionFactory = LightingEngine.defaultSessionFactory,
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        uptimeProvider: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleepClock: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        streamRefreshInterval: TimeInterval? = LightingSessionStateMachine.defaultStreamRefreshInterval
    ) {
        self.selectedTransport = initialTransport
        self.currentPolicy = initialPolicy
        self.transportMonitor = transportMonitor
        self.recoveryStore = recoveryStore
        self.deviceLock = deviceLock
        self.lifecycleObserver = lifecycleObserver
        self.diagnosticsLog = diagnosticsLog
        self.sessionFactory = sessionFactory
        self.nowProvider = nowProvider
        self.uptimeProvider = uptimeProvider
        self.sleepClock = sleepClock
        self.streamRefreshInterval = streamRefreshInterval
        self.lastStatus = LightingEngineStatus(
            phase: .idle,
            selectedTransport: initialTransport,
            availableTransports: [],
            policy: initialPolicy,
            lastUpdatedAt: nowProvider()
        )
    }
    #else
    public init(
        initialTransport: YogoTransport = .wireless,
        initialPolicy: LightingDisturbancePolicy = .dotMatrixWithUrgentBacklight,
        transportMonitor: any DeviceTransportMonitoring,
        recoveryStore: sending any RecoveryStore = FileRecoveryStore(),
        deviceLock: any DeviceLocking = FileDeviceOperationLock(),
        lifecycleObserver: any SystemLifecycleObserving,
        diagnosticsLog: YogoDiagnosticsLog = .shared,
        sessionFactory: @escaping HIDSessionFactory = LightingEngine.defaultSessionFactory,
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        uptimeProvider: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleepClock: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        streamRefreshInterval: TimeInterval? = LightingSessionStateMachine.defaultStreamRefreshInterval
    ) {
        self.selectedTransport = initialTransport
        self.currentPolicy = initialPolicy
        self.transportMonitor = transportMonitor
        self.recoveryStore = recoveryStore
        self.deviceLock = deviceLock
        self.lifecycleObserver = lifecycleObserver
        self.diagnosticsLog = diagnosticsLog
        self.sessionFactory = sessionFactory
        self.nowProvider = nowProvider
        self.uptimeProvider = uptimeProvider
        self.sleepClock = sleepClock
        self.streamRefreshInterval = streamRefreshInterval
        self.lastStatus = LightingEngineStatus(
            phase: .idle,
            selectedTransport: initialTransport,
            availableTransports: [],
            policy: initialPolicy,
            lastUpdatedAt: nowProvider()
        )
    }
    #endif

    public func start() async {
        guard !isStarted else { return }
        isStarted = true
        isTerminating = false
        suspendedForSleep = false
        startupRecoveryAttempted = false
        monitorStartErrorMessage = nil
        isCorruptRecoveryError = false

        availableTransports = transportMonitor.currentTransports

        var monitorError: Error?
        do {
            try transportMonitor.start()
        } catch {
            monitorError = error
        }
        availableTransports = transportMonitor.currentTransports

        lifecycleObserver.start { [weak self] event in
            guard let self else { return }
            switch event {
            case .willSleep, .willTerminate:
                let semaphore = DispatchSemaphore(value: 0)
                Task.detached {
                    await self.handleLifecycleEvent(event)
                    semaphore.signal()
                }
                _ = semaphore.wait(timeout: .now() + 4.0)
            case .didWake:
                Task.detached {
                    await self.handleLifecycleEvent(event)
                }
            }
        }

        let stream = transportMonitor.events()
        transportEventsTask = Task { [weak self] in
            for await event in stream {
                guard let self else { break }
                await self.handleTransportEvent(event)
            }
        }

        if let monitorError {
            monitorStartErrorMessage = monitorError.localizedDescription
            phase = .error
            lastErrorMessage = monitorStartErrorMessage
            emitStatus(at: nowProvider())
            await diagnosticsLog.log(
                "设备热插拔监听启动失败: \(monitorError.localizedDescription)",
                category: .hid,
                level: .error,
                timestamp: nowProvider()
            )
        }

        switch inspectRecoveryStore() {
        case .corrupt(let error):
            startupRecoveryAttempted = true
            isCorruptRecoveryError = true
            phase = .error
            hasPendingRecovery = false
            pendingRecoveryTransport = nil
            lastErrorMessage = error.localizedDescription
            emitStatus(at: nowProvider())
            await diagnosticsLog.log(
                "启动检测到损坏的灯效恢复快照: \(error.localizedDescription)",
                category: .lighting,
                level: .error,
                timestamp: nowProvider()
            )

        case .pending(let record):
            isCorruptRecoveryError = false
            hasPendingRecovery = true
            pendingRecoveryTransport = record.transport
            phase = .recoveryPending
            emitStatus(at: nowProvider())
            if !recoveryCandidateTransports(for: record).isEmpty {
                startupRecoveryAttempted = true
                do {
                    _ = try await recoverPending()
                } catch {
                    // recoverPending already updates phase, lastErrorMessage, and diagnosticsLog.
                }
            }

        case .none:
            startupRecoveryAttempted = true
            isCorruptRecoveryError = false
            hasPendingRecovery = false
            pendingRecoveryTransport = nil
            if monitorError == nil {
                await reconcile()
            }
        }
    }

    public func stop() async {
        guard isStarted || activeMachine != nil else { return }

        cancelScheduler()
        transportEventsTask?.cancel()
        transportEventsTask = nil

        lifecycleObserver.stop()
        transportMonitor.stop()

        var restoreError: Error?
        if let machine = activeMachine {
            do {
                try machine.endAndRestore()
            } catch {
                machine.handleDisconnect()
                restoreError = error
            }
            resetActiveSessionState()
        }

        isStarted = false
        suspendedForSleep = false
        isTerminating = false
        monitorStartErrorMessage = nil
        isCorruptRecoveryError = false

        if let restoreError {
            updateStateAfterSessionFailure(error: restoreError)
            emitStatus(at: nowProvider())
            await diagnosticsLog.log(
                "停止引擎时恢复灯效配置失败: \(restoreError.localizedDescription)",
                category: .lighting,
                level: .error,
                timestamp: nowProvider()
            )
        } else {
            switch inspectRecoveryStore() {
            case .pending(let record):
                hasPendingRecovery = true
                pendingRecoveryTransport = record.transport
                phase = .recoveryPending
            case .corrupt(let error):
                hasPendingRecovery = false
                pendingRecoveryTransport = nil
                phase = .error
                lastErrorMessage = error.localizedDescription
            case .none:
                hasPendingRecovery = false
                pendingRecoveryTransport = nil
                phase = .idle
                lastErrorMessage = nil
            }
            emitStatus(at: nowProvider())
        }
    }

    public func status() -> LightingEngineStatus {
        lastStatus
    }

    public func statusStream() -> AsyncStream<LightingEngineStatus> {
        let id = UUID()
        return AsyncStream { continuation in
            statusContinuations[id] = continuation
            continuation.yield(lastStatus)
            continuation.onTermination = { [weak self] _ in
                Task {
                    await self?.removeStatusContinuation(id)
                }
            }
        }
    }

    public func setPolicy(_ policy: LightingDisturbancePolicy) async {
        guard currentPolicy != policy else { return }
        currentPolicy = policy
        await reconcile()
    }

    public func setBacklightCalibration(_ calibration: BacklightColorCalibration) async {
        guard backlightCalibration != calibration else { return }
        backlightCalibration = calibration
        await reconcile(forceRefresh: true)
    }

    public func setDotMatrixBrightness(_ brightness: Double) async {
        let clamped = DotMatrixBrightness.clamp(brightness)
        guard abs(dotMatrixBrightness - clamped) >= 0.001 else { return }
        dotMatrixBrightness = clamped
        await reconcile(forceRefresh: true)
    }

    public func setSelectedTransport(_ transport: YogoTransport) async {
        guard selectedTransport != transport else { return }

        if let machine = activeMachine, activeTransport != transport {
            var restoreError: Error?
            do {
                try machine.endAndRestore()
            } catch {
                machine.handleDisconnect()
                restoreError = error
            }
            resetActiveSessionState()

            if let restoreError {
                selectedTransport = transport
                cancelScheduler()
                updateStateAfterSessionFailure(error: restoreError)
                emitStatus(at: nowProvider())
                await diagnosticsLog.log(
                    "切换接口前恢复原接口配置失败: \(restoreError.localizedDescription)",
                    category: .lighting,
                    level: .error,
                    timestamp: nowProvider()
                )
                return
            }
        }

        selectedTransport = transport
        if activeMachine == nil,
           case .pending(let record) = inspectRecoveryStore(),
           availableTransports.contains(transport),
           (transport == record.transport || !(record.serialNumber?.isEmpty ?? true)) {
            _ = try? await recoverPending()
            return
        }
        await reconcile()
    }

    public func upsertLayer(_ layer: EngineLayerSpec, forceRefresh: Bool = false) async {
        nextRevision &+= 1
        layerEntries[layer.id] = LayerEntry(spec: layer, revision: nextRevision)
        await reconcile(forceRefresh: forceRefresh)
    }

    public func removeLayer(id: String) async {
        layerEntries.removeValue(forKey: id)
        await reconcile()
    }

    public func clearLayersAndRestore() async {
        layerEntries.removeAll()
        await reconcile()
    }

    @discardableResult
    public func recoverPending() async throws -> SessionRecoveryRecord? {
        guard activeMachine == nil else {
            throw YogoHIDError.busy
        }

        let record: SessionRecoveryRecord?
        do {
            record = try recoveryStore.load()
        } catch {
            isCorruptRecoveryError = true
            phase = .error
            hasPendingRecovery = false
            pendingRecoveryTransport = nil
            lastErrorMessage = error.localizedDescription
            emitStatus(at: nowProvider())
            await diagnosticsLog.log(
                "读取待恢复灯效记录失败: \(error.localizedDescription)",
                category: .lighting,
                level: .error,
                timestamp: nowProvider()
            )
            throw error
        }

        guard let record else {
            isCorruptRecoveryError = false
            hasPendingRecovery = false
            pendingRecoveryTransport = nil
            if let monitorMsg = monitorStartErrorMessage {
                phase = .error
                lastErrorMessage = monitorMsg
            } else {
                lastErrorMessage = nil
                if phase == .recoveryPending || phase == .error {
                    phase = .idle
                }
            }
            if isStarted && !layerEntries.isEmpty && !suspendedForSleep && !isTerminating {
                await reconcile()
            } else {
                emitStatus(at: nowProvider())
            }
            return nil
        }

        let candidates = recoveryCandidateTransports(for: record)
        guard !candidates.isEmpty else {
            let error = LightingSessionError.unavailable(record.transport)
            hasPendingRecovery = true
            pendingRecoveryTransport = record.transport
            phase = .recoveryPending
            lastErrorMessage = error.localizedDescription
            emitStatus(at: nowProvider())
            await diagnosticsLog.log(
                "待恢复接口尚未连接: \(error.localizedDescription)",
                category: .lighting,
                level: .notice,
                timestamp: nowProvider()
            )
            throw error
        }

        var recoveredResult: SessionRecoveryRecord?
        var usedTransport = record.transport
        var usedCrossTransport = false
        var lastError: Error = LightingSessionError.unavailable(record.transport)

        for candidate in candidates {
            do {
                recoveredResult = try performRecovery(
                    for: candidate.transport,
                    allowCrossTransport: candidate.allowCrossTransport
                )
                usedTransport = candidate.transport
                usedCrossTransport = candidate.allowCrossTransport
                break
            } catch {
                lastError = error
                if case .corrupt = inspectRecoveryStore() {
                    break
                }
            }
        }

        if let recovered = recoveredResult {
            isCorruptRecoveryError = false
            hasPendingRecovery = false
            pendingRecoveryTransport = nil
            lastErrorMessage = monitorStartErrorMessage
            let logText = usedCrossTransport
                ? "已跨接口恢复待处理灯效配置（原 \(record.transport.label) → 经 \(usedTransport.label)）"
                : "已恢复待处理灯效配置（\(usedTransport.label)）"
            await diagnosticsLog.log(
                logText,
                category: .lighting,
                level: .info,
                timestamp: nowProvider()
            )
            if isStarted && !suspendedForSleep && !isTerminating {
                phase = monitorStartErrorMessage == nil ? .idle : .error
                await reconcile()
            } else {
                if let monitorStartErrorMessage {
                    phase = .error
                    lastErrorMessage = monitorStartErrorMessage
                } else {
                    phase = suspendedForSleep ? .suspendedForSleep : .idle
                }
                emitStatus(at: nowProvider())
            }
            return recovered
        } else {
            let error = lastError
            var overrideError: Error = error
            switch inspectRecoveryStore() {
            case .pending(let remaining):
                hasPendingRecovery = true
                pendingRecoveryTransport = remaining.transport
                phase = .recoveryPending
                lastErrorMessage = error.localizedDescription
            case .corrupt(let loadError):
                isCorruptRecoveryError = true
                hasPendingRecovery = false
                pendingRecoveryTransport = nil
                phase = .error
                lastErrorMessage = loadError.localizedDescription
                overrideError = loadError
            case .none:
                isCorruptRecoveryError = false
                hasPendingRecovery = false
                pendingRecoveryTransport = nil
                phase = .error
                lastErrorMessage = error.localizedDescription
            }
            emitStatus(at: nowProvider())
            await diagnosticsLog.log(
                "恢复待处理灯效配置失败: \(overrideError.localizedDescription)",
                category: .lighting,
                level: .error,
                timestamp: nowProvider()
            )
            throw overrideError
        }
    }

    public func readReadOnlySnapshot(transport: YogoTransport) async throws -> YogoDeviceSnapshot {
        guard activeMachine == nil else {
            throw YogoHIDError.busy
        }
        return try performReadOnlySnapshot(transport: transport)
    }

    /// Reads battery status (`0x30`) and, when idle, piggybacks a read-only `0x14` 64B onboard settings
    /// refresh inside the same single session and lock so external ATK HUB changes stay synchronized.
    /// - When streaming is active on `transport`, only reads `0x30` inline (zero flicker) and leaves `onboardSettings == nil`.
    /// - Returns `nil` when asleep, recovery-pending, locked by another operation, or streaming on another transport.
    public func readBatteryAndOnboardState(transport: YogoTransport) async throws -> BatteryAndOnboardSyncResult? {
        if suspendedForSleep || hasPendingRecovery || phase == .recoveryPending {
            return nil
        }
        if let machine = activeMachine {
            guard activeTransport == transport else {
                return nil
            }
            let battery = try machine.readBattery(now: nowProvider())
            return BatteryAndOnboardSyncResult(battery: battery, deviceInfo: nil, onboardSettings: nil)
        }
        do {
            return try performBatteryAndOnboardSync(transport: transport)
        } catch YogoHIDError.busy {
            return nil
        }
    }

    /// Reads keyboard battery status without lock contention or stream flicker:
    /// - When streaming is active on `transport`, reuses the already-open `HIDSession` inline inside the actor.
    /// - When idle, opens a short serialized session via `deviceLock` and releases immediately.
    /// - Returns `nil` (skips without retrying) when asleep, recovery-pending, locked by another operation, or streaming on another transport.
    public func readBattery(transport: YogoTransport) async throws -> YogoBatteryStatus? {
        if suspendedForSleep || hasPendingRecovery || phase == .recoveryPending {
            return nil
        }
        if let machine = activeMachine {
            guard activeTransport == transport else {
                return nil
            }
            return try machine.readBattery(now: nowProvider())
        }
        do {
            return try performBatteryRead(transport: transport)
        } catch YogoHIDError.busy {
            return nil
        }
    }

    public func setWirelessSmoothnessTier(_ tier: WirelessSmoothnessTier) async {
        guard wirelessSmoothnessTier != tier else { return }
        wirelessSmoothnessTier = tier
        adaptiveFPSController.reset(now: uptimeProvider())
        if activeMachine != nil {
            await reconcile()
        } else {
            emitStatus(at: nowProvider())
        }
    }

    public func setTypingActivityProvider(_ provider: (@Sendable () -> TimeInterval)?) {
        typingActivityProvider = provider
    }

    public func setLiveFrameMirrorEnabled(_ enabled: Bool) {
        guard liveFrameMirrorEnabled != enabled else { return }
        liveFrameMirrorEnabled = enabled
        if enabled {
            emitStatus(at: nowProvider())
        }
    }

    public func setStreamingPaused(_ paused: Bool) async {
        guard isStreamingPaused != paused else { return }
        isStreamingPaused = paused
        if paused {
            cancelScheduler()
            if let machine = activeMachine {
                var restoreError: Error?
                do {
                    try machine.endAndRestore()
                } catch {
                    machine.handleDisconnect()
                    restoreError = error
                }
                resetActiveSessionState()
                if let restoreError {
                    updateStateAfterSessionFailure(error: restoreError)
                } else {
                    phase = .idle
                    lastErrorMessage = nil
                }
            } else if phase == .active {
                phase = .idle
            }
            activePixelLayerID = nil
            activeKeyLayerID = nil
            activeCompositeFrame = nil
            emitStatus(at: nowProvider())
        } else {
            await reconcile(forceRefresh: true)
        }
    }

    /// Serializes a persistent onboard write transaction (`0x15` / `0x23` / `0x3B`):
    /// stops and restores any active lighting session first, verifies device online & no pending recovery,
    /// holds `deviceLock` for the caller's operation, verifies the device stayed online,
    /// and optionally resumes lighting reconciliation afterward.
    public func performOnboardWriteTransaction<T: Sendable>(
        transport: YogoTransport,
        pauseResumeAfter: Bool = false,
        operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        guard !suspendedForSleep, !hasPendingRecovery, phase != .recoveryPending else {
            throw YogoHIDError.recoveryPending
        }
        guard availableTransports.contains(transport) else {
            throw YogoHIDError.unavailable(transport)
        }
        if let machine = activeMachine {
            cancelScheduler()
            do {
                try machine.endAndRestore()
            } catch {
                machine.handleDisconnect()
                resetActiveSessionState()
                updateStateAfterSessionFailure(error: error)
                emitStatus(at: nowProvider())
                throw error
            }
            resetActiveSessionState()
            phase = .idle
            emitStatus(at: nowProvider())
        }
        guard !hasPendingRecovery, phase != .recoveryPending else {
            throw YogoHIDError.recoveryPending
        }
        guard availableTransports.contains(transport) else {
            throw YogoHIDError.unavailable(transport)
        }

        let token = try deviceLock.acquire()
        let result: Result<T, Error>
        do {
            let value = try operation()
            guard availableTransports.contains(transport) else {
                throw OnboardSettingsError.deviceDisconnectedDuringWrite
            }
            result = .success(value)
        } catch {
            result = .failure(error)
        }
        token.release()

        if !pauseResumeAfter && !isStreamingPaused {
            await reconcile()
        } else {
            emitStatus(at: nowProvider())
        }
        return try result.get()
    }

    /// Serializes a persistent onboard keymap transaction (`0x1A / 0x1B`):
    /// stops and restores any active lighting session first, aborts if recovery is pending,
    /// holds `deviceLock` for the caller's operation, then reconciles lighting layers afterward.
    public func performOnboardKeymapTransaction<T: Sendable>(
        transport: YogoTransport,
        operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try await performOnboardWriteTransaction(transport: transport, pauseResumeAfter: false, operation: operation)
    }

    public func handleLifecycleEvent(_ event: SystemLifecycleEvent) async {
        switch event {
        case .willSleep:
            suspendedForSleep = true
            cancelScheduler()
            var restoreError: Error?
            if let machine = activeMachine {
                do {
                    try machine.endAndRestore()
                } catch {
                    machine.handleDisconnect()
                    restoreError = error
                }
                resetActiveSessionState()
            }

            if let restoreError {
                switch inspectRecoveryStore() {
                case .pending(let record):
                    hasPendingRecovery = true
                    pendingRecoveryTransport = record.transport
                    phase = .recoveryPending
                    lastErrorMessage = restoreError.localizedDescription
                case .corrupt(let loadError):
                    isCorruptRecoveryError = true
                    hasPendingRecovery = false
                    pendingRecoveryTransport = nil
                    phase = .error
                    lastErrorMessage = loadError.localizedDescription
                case .none:
                    isCorruptRecoveryError = false
                    hasPendingRecovery = false
                    pendingRecoveryTransport = nil
                    phase = .suspendedForSleep
                    lastErrorMessage = restoreError.localizedDescription
                }
                emitStatus(at: nowProvider())
                await diagnosticsLog.log(
                    "系统休眠前恢复灯效失败: \(restoreError.localizedDescription)",
                    category: .lighting,
                    level: .error,
                    timestamp: nowProvider()
                )
            } else {
                switch inspectRecoveryStore() {
                case .pending(let record):
                    isCorruptRecoveryError = false
                    hasPendingRecovery = true
                    pendingRecoveryTransport = record.transport
                    phase = .recoveryPending
                case .corrupt(let loadError):
                    isCorruptRecoveryError = true
                    hasPendingRecovery = false
                    pendingRecoveryTransport = nil
                    phase = .error
                    lastErrorMessage = loadError.localizedDescription
                case .none:
                    isCorruptRecoveryError = false
                    hasPendingRecovery = false
                    pendingRecoveryTransport = nil
                    phase = .suspendedForSleep
                    lastErrorMessage = nil
                }
                emitStatus(at: nowProvider())
                await diagnosticsLog.log(
                    "系统即将休眠，已暂停 HID 灯效会话",
                    category: .app,
                    level: .info,
                    timestamp: nowProvider()
                )
            }

        case .didWake:
            suspendedForSleep = false
            availableTransports = transportMonitor.currentTransports
            pruneExpiredLayers(at: nowProvider())

            switch inspectRecoveryStore() {
            case .corrupt(let error):
                isCorruptRecoveryError = true
                hasPendingRecovery = false
                pendingRecoveryTransport = nil
                phase = .error
                lastErrorMessage = error.localizedDescription
                emitStatus(at: nowProvider())
                await diagnosticsLog.log(
                    "系统唤醒后发现损坏的恢复记录: \(error.localizedDescription)",
                    category: .lighting,
                    level: .error,
                    timestamp: nowProvider()
                )
                return

            case .pending(let record):
                isCorruptRecoveryError = false
                hasPendingRecovery = true
                pendingRecoveryTransport = record.transport
                phase = .recoveryPending
                emitStatus(at: nowProvider())
                if !recoveryCandidateTransports(for: record).isEmpty {
                    do {
                        _ = try await recoverPending()
                    } catch {
                        // Error status already updated by recoverPending.
                    }
                }
                return

            case .none:
                if isCorruptRecoveryError || hasPendingRecovery {
                    isCorruptRecoveryError = false
                    hasPendingRecovery = false
                    pendingRecoveryTransport = nil
                    if let monitorStartErrorMessage {
                        phase = .error
                        lastErrorMessage = monitorStartErrorMessage
                    } else {
                        lastErrorMessage = nil
                        if phase == .suspendedForSleep || phase == .recoveryPending || phase == .error {
                            phase = .idle
                        }
                    }
                } else if let monitorStartErrorMessage {
                    phase = .error
                    lastErrorMessage = monitorStartErrorMessage
                } else if phase == .suspendedForSleep || phase == .recoveryPending {
                    phase = .idle
                }
            }

            await diagnosticsLog.log(
                "系统已唤醒，恢复引擎调度",
                category: .app,
                level: .info,
                timestamp: nowProvider()
            )
            await reconcile()

        case .willTerminate:
            isTerminating = true
            cancelScheduler()
            var restoreError: Error?
            if let machine = activeMachine {
                do {
                    try machine.endAndRestore()
                } catch {
                    machine.handleDisconnect()
                    restoreError = error
                }
                resetActiveSessionState()
            }

            if let restoreError {
                updateStateAfterSessionFailure(error: restoreError)
                emitStatus(at: nowProvider())
                await diagnosticsLog.log(
                    "应用退出前恢复灯效失败: \(restoreError.localizedDescription)",
                    category: .lighting,
                    level: .error,
                    timestamp: nowProvider()
                )
            } else {
                switch inspectRecoveryStore() {
                case .pending(let record):
                    hasPendingRecovery = true
                    pendingRecoveryTransport = record.transport
                    phase = .recoveryPending
                case .corrupt(let loadError):
                    isCorruptRecoveryError = true
                    hasPendingRecovery = false
                    pendingRecoveryTransport = nil
                    phase = .error
                    lastErrorMessage = loadError.localizedDescription
                case .none:
                    isCorruptRecoveryError = false
                    hasPendingRecovery = false
                    pendingRecoveryTransport = nil
                    if let monitorStartErrorMessage {
                        phase = .error
                        lastErrorMessage = monitorStartErrorMessage
                    } else {
                        phase = .idle
                    }
                }
                emitStatus(at: nowProvider())
            }
        }
    }

    public func handleTransportEvent(_ event: TransportEvent) async {
        switch event {
        case .initial(let transports):
            availableTransports = transports
            if !startupRecoveryAttempted {
                startupRecoveryAttempted = true
                switch inspectRecoveryStore() {
                case .corrupt(let error):
                    isCorruptRecoveryError = true
                    phase = .error
                    hasPendingRecovery = false
                    pendingRecoveryTransport = nil
                    lastErrorMessage = error.localizedDescription
                    emitStatus(at: nowProvider())
                    await diagnosticsLog.log(
                        "初始化设备枚举时发现损坏的恢复记录: \(error.localizedDescription)",
                        category: .lighting,
                        level: .error,
                        timestamp: nowProvider()
                    )
                    return

                case .pending(let record):
                    hasPendingRecovery = true
                    pendingRecoveryTransport = record.transport
                    phase = .recoveryPending
                    emitStatus(at: nowProvider())
                    if !recoveryCandidateTransports(for: record).isEmpty {
                        do {
                            _ = try await recoverPending()
                        } catch {
                            // Error status already updated by recoverPending.
                        }
                    }
                    return

                case .none:
                    break
                }
            }
            await reconcile()

        case .connected(let transport, available: let available):
            availableTransports = available
            await diagnosticsLog.log(
                "检测到设备接入：\(transport.label)",
                category: .hid,
                level: .info,
                timestamp: nowProvider()
            )

            switch inspectRecoveryStore() {
            case .corrupt(let error):
                isCorruptRecoveryError = true
                phase = .error
                hasPendingRecovery = false
                pendingRecoveryTransport = nil
                lastErrorMessage = error.localizedDescription
                emitStatus(at: nowProvider())
                await diagnosticsLog.log(
                    "设备接入时发现损坏的恢复记录: \(error.localizedDescription)",
                    category: .lighting,
                    level: .error,
                    timestamp: nowProvider()
                )
                return

            case .pending(let record):
                isCorruptRecoveryError = false
                if activeMachine == nil {
                    hasPendingRecovery = true
                    pendingRecoveryTransport = record.transport
                    phase = .recoveryPending
                    emitStatus(at: nowProvider())
                    let canCrossRecover = !(record.serialNumber?.isEmpty ?? true) && !availableTransports.contains(record.transport)
                    if (record.transport == transport || canCrossRecover) && !suspendedForSleep && !isTerminating {
                        do {
                            _ = try await recoverPending()
                        } catch {
                            // Error status already updated by recoverPending.
                        }
                    }
                    return
                }

            case .none:
                if hasPendingRecovery || isCorruptRecoveryError {
                    hasPendingRecovery = false
                    pendingRecoveryTransport = nil
                    isCorruptRecoveryError = false
                    if let monitorStartErrorMessage {
                        phase = .error
                        lastErrorMessage = monitorStartErrorMessage
                    } else {
                        lastErrorMessage = nil
                        if phase == .recoveryPending || phase == .error {
                            phase = .idle
                        }
                    }
                } else if phase == .recoveryPending {
                    phase = .idle
                }
            }

            if transport == selectedTransport || (activeMachine == nil && availableTransports.contains(selectedTransport)) {
                await reconcile()
            } else {
                emitStatus(at: nowProvider())
            }

        case .disconnected(let transport, available: let available):
            availableTransports = available
            await diagnosticsLog.log(
                "检测到设备断开：\(transport.label)",
                category: .hid,
                level: .notice,
                timestamp: nowProvider()
            )

            if let machine = activeMachine, activeTransport == transport {
                machine.handleDisconnect()
                resetActiveSessionState()
                cancelScheduler()

                switch inspectRecoveryStore() {
                case .pending(let record):
                    hasPendingRecovery = true
                    pendingRecoveryTransport = record.transport
                    phase = .recoveryPending
                    lastErrorMessage = LightingSessionError.unavailable(transport).localizedDescription
                case .corrupt(let error):
                    isCorruptRecoveryError = true
                    hasPendingRecovery = false
                    pendingRecoveryTransport = nil
                    phase = .error
                    lastErrorMessage = error.localizedDescription
                case .none:
                    isCorruptRecoveryError = false
                    hasPendingRecovery = false
                    pendingRecoveryTransport = nil
                    if let monitorStartErrorMessage {
                        phase = .error
                        lastErrorMessage = monitorStartErrorMessage
                    } else {
                        phase = .idle
                    }
                }
                scheduleExpiryOnlyIfNeeded(now: nowProvider())
                emitStatus(at: nowProvider())
            } else {
                emitStatus(at: nowProvider())
            }
        }
    }

    // MARK: - Private Reconciliation & Scheduling

    private func reconcile(forceRefresh: Bool = false, schedulerLag: TimeInterval = 0) async {
        let now = nowProvider()
        let uptime = uptimeProvider()

        pruneExpiredLayers(at: now)

        var stack = LightingLayerStack(policy: currentPolicy)
        let ordered = layerEntries.values.sorted { $0.revision < $1.revision }
        for entry in ordered {
            let frame: LightingFrame?
            switch entry.spec.content {
            case .staticFrame(let staticFrame):
                frame = staticFrame
            case .animation(let animation, _):
                let elapsed = max(0, now.timeIntervalSince(entry.spec.startedAt))
                frame = try? animation.frame(at: elapsed)
            }
            if let frame {
                stack.upsert(LightingLayer(
                    id: entry.spec.id,
                    priority: entry.spec.priority,
                    frame: frame,
                    expiresAt: entry.spec.expiresAt
                ))
            }
        }

        let composite = stack.composite(at: now)
        activePixelLayerID = composite.activePixelLayerID
        activeKeyLayerID = composite.activeKeyLayerID
        activeCompositeFrame = composite.frame

        // Skip synchronous disk recovery reads while an active in-memory session is streaming.
        if activeMachine == nil {
            switch inspectRecoveryStore() {
            case .corrupt(let error):
                let shouldLog = phase != .error || lastErrorMessage != error.localizedDescription
                cancelScheduler()
                isCorruptRecoveryError = true
                phase = .error
                hasPendingRecovery = false
                pendingRecoveryTransport = nil
                lastErrorMessage = error.localizedDescription
                emitStatus(at: now)
                if shouldLog {
                    await diagnosticsLog.log(
                        "恢复快照格式无效，已阻塞灯效会话: \(error.localizedDescription)",
                        category: .lighting,
                        level: .error,
                        timestamp: now
                    )
                }
                return

            case .none:
                if hasPendingRecovery || isCorruptRecoveryError {
                    hasPendingRecovery = false
                    pendingRecoveryTransport = nil
                    isCorruptRecoveryError = false
                    if let monitorStartErrorMessage {
                        phase = .error
                        lastErrorMessage = monitorStartErrorMessage
                    } else {
                        lastErrorMessage = nil
                        if phase == .recoveryPending || phase == .error {
                            phase = .idle
                        }
                    }
                }

            case .pending(let record):
                isCorruptRecoveryError = false
                cancelScheduler()
                hasPendingRecovery = true
                pendingRecoveryTransport = record.transport
                phase = .recoveryPending
                emitStatus(at: now)
                return
            }
        }

        guard let frame = composite.frame else {
            cancelScheduler()
            if let machine = activeMachine {
                var restoreError: Error?
                do {
                    try machine.endAndRestore()
                } catch {
                    machine.handleDisconnect()
                    restoreError = error
                }
                resetActiveSessionState()

                if let restoreError {
                    updateStateAfterSessionFailure(error: restoreError)
                    emitStatus(at: now)
                    await diagnosticsLog.log(
                        "空闲恢复硬件配置失败: \(restoreError.localizedDescription)",
                        category: .lighting,
                        level: .error,
                        timestamp: now
                    )
                    return
                }
            }

            if let monitorStartErrorMessage {
                phase = .error
                lastErrorMessage = monitorStartErrorMessage
            } else if suspendedForSleep {
                phase = .suspendedForSleep
            } else {
                phase = .idle
                lastErrorMessage = nil
            }
            emitStatus(at: now)
            return
        }

        if suspendedForSleep || isTerminating || isStreamingPaused {
            cancelScheduler()
            if suspendedForSleep {
                phase = .suspendedForSleep
            } else if isStreamingPaused {
                activePixelLayerID = nil
                activeKeyLayerID = nil
                activeCompositeFrame = nil
                if phase == .active {
                    phase = .idle
                }
            }
            emitStatus(at: now)
            return
        }

        guard isStarted else {
            cancelScheduler()
            emitStatus(at: now)
            return
        }

        guard availableTransports.contains(selectedTransport) else {
            var disconnectError: Error?
            if let machine = activeMachine {
                machine.handleDisconnect()
                resetActiveSessionState()
                disconnectError = LightingSessionError.unavailable(selectedTransport)
            }

            if let disconnectError {
                updateStateAfterSessionFailure(error: disconnectError)
                if case .none = inspectRecoveryStore() {
                    if let monitorStartErrorMessage {
                        phase = .error
                        lastErrorMessage = monitorStartErrorMessage
                    } else {
                        phase = .idle
                        lastErrorMessage = nil
                    }
                }
            } else if let monitorStartErrorMessage {
                phase = .error
                lastErrorMessage = monitorStartErrorMessage
            } else if phase == .error {
                if lastErrorMessage == nil {
                    phase = .idle
                }
            } else {
                phase = .idle
            }

            scheduleExpiryOnlyIfNeeded(now: now)
            emitStatus(at: now)
            if let disconnectError {
                await diagnosticsLog.log(
                    "目标接口不可用，已挂起活动会话: \(disconnectError.localizedDescription)",
                    category: .lighting,
                    level: .notice,
                    timestamp: now
                )
            }
            return
        }

        let refreshInterval = effectiveStreamRefreshInterval(for: frame, now: uptime)
        let isWireless = (selectedTransport == .wireless)
        let isTypingActive = isWireless && adaptiveFPSController.isTypingActive(
            now: uptime,
            lastTypingActivityUptime: typingActivityProvider?()
        )
        let interFragmentDelay = isWireless
            ? adaptiveFPSController.recommendedInterFragmentDelay(isTypingActive: isTypingActive, now: uptime)
            : 0
        var applyMetrics = LightingApplyMetrics(transmitted: false, packetCount: 0, usedKeepaliveOnly: false)
        do {
            if activeMachine == nil {
                let token = try deviceLock.acquire()
                lockToken = token
                let session = sessionFactory(selectedTransport)
                activeMachine = LightingSessionStateMachine(
                    session: session,
                    recoveryStore: recoveryStore,
                    sleepAction: { Thread.sleep(forTimeInterval: $0) }
                )
                activeTransport = selectedTransport
                lastKeepaliveUptime = uptime
                consecutiveTransientTimeouts = 0
                adaptiveFPSController.reset(now: uptime)
            }
            let calibratedFrame = backlightCalibration.apply(to: frame)
            let outputFrame = DotMatrixBrightness.apply(dotMatrixBrightness, to: calibratedFrame)
            let restartedFullSession = (lastAppliedHasPixels && outputFrame.pixels == nil)
            if let machine = activeMachine {
                applyMetrics = try machine.applyDetailed(
                    frame: outputFrame,
                    now: uptime,
                    refreshInterval: refreshInterval,
                    forceRefresh: forceRefresh,
                    interFragmentDelay: interFragmentDelay
                )
            }
            if restartedFullSession {
                lastKeepaliveUptime = uptime
            }
            consecutiveTransientTimeouts = 0
            lastAppliedHasPixels = outputFrame.pixels != nil
            lastAppliedHasKeys = outputFrame.keys != nil
            hasPendingRecovery = false
            pendingRecoveryTransport = nil
            lastErrorMessage = nil
            phase = .active
        } catch {
            if Self.isTransientStreamTimeout(error),
               (lastAppliedHasPixels || lastAppliedHasKeys),
               activeMachine?.hasOpenSession == true,
               availableTransports.contains(selectedTransport),
               consecutiveTransientTimeouts < 4 {
                consecutiveTransientTimeouts += 1
                let errorUptime = uptimeProvider()
                adaptiveFPSController.recordTransientTimeout(now: errorUptime)
                activeMachine?.invalidatePixelDiffBaseline()
                phase = .active
                lastErrorMessage = nil
                scheduleNextWake(after: 0.08)
                emitStatus(at: now, onlyIfStructuralOrMirrorEnabled: true)
                if consecutiveTransientTimeouts == 1 {
                    await diagnosticsLog.log(
                        "2.4G 灯效包偶发超时（已降频保同步重试）: \(error.localizedDescription)",
                        category: .lighting,
                        level: .notice,
                        timestamp: now
                    )
                }
                return
            }
            activeMachine?.handleDisconnect()
            resetActiveSessionState()
            updateStateAfterSessionFailure(error: error)
            scheduleExpiryOnlyIfNeeded(now: now)
            emitStatus(at: now)
            await diagnosticsLog.log(
                "应用 HID 灯效帧失败: \(error.localizedDescription)",
                category: .lighting,
                level: .error,
                timestamp: now
            )
            return
        }

        let postApplyUptime = uptimeProvider()
        let sendElapsed = max(0, postApplyUptime - uptime)
        if isWireless && applyMetrics.transmitted && applyMetrics.packetCount > 0 {
            adaptiveFPSController.recordFrame(
                sendDuration: sendElapsed,
                packetCount: applyMetrics.packetCount,
                schedulerLag: schedulerLag,
                now: postApplyUptime,
                isTypingActive: isTypingActive
            )
        }
        let updatedRefreshInterval = effectiveStreamRefreshInterval(for: frame, now: postApplyUptime)
        let keepaliveDelay = max(0.01, 2.0 - max(0, postApplyUptime - (lastKeepaliveUptime ?? postApplyUptime)))
        let expiryDelay = earliestExpiryDelay(now: nowProvider())
        let rawAnimationDelay = computeAnimationDelay(composite: composite, now: now, uptime: postApplyUptime)
        let animationDelay = rawAnimationDelay.isFinite ? max(0.005, rawAnimationDelay - sendElapsed) : .infinity
        let streamRefreshDelay = activeMachine?.nextStreamRefreshDelay(now: postApplyUptime, refreshInterval: updatedRefreshInterval) ?? .infinity
        let nextDelay = min(keepaliveDelay, expiryDelay, animationDelay, streamRefreshDelay)
        scheduleNextWake(after: nextDelay)
        emitStatus(at: now, onlyIfStructuralOrMirrorEnabled: true)
    }

    private func onSchedulerTick(generation: UInt64) async {
        guard generation == scheduleGeneration, !Task.isCancelled else { return }
        schedulerTask = nil
        let tickUptime = uptimeProvider()
        let schedulerLag: TimeInterval
        if let expected = expectedWakeUptime {
            schedulerLag = max(0, tickUptime - expected)
        } else {
            schedulerLag = 0
        }
        expectedWakeUptime = nil

        if let machine = activeMachine {
            let shouldUpdateKeepalive: Bool
            if let last = lastKeepaliveUptime {
                shouldUpdateKeepalive = (tickUptime - last) >= 2.0
            } else {
                shouldUpdateKeepalive = true
            }

            do {
                try machine.sendKeepaliveIfNeeded(now: tickUptime, interval: 2.0)
                if shouldUpdateKeepalive {
                    lastKeepaliveUptime = tickUptime
                }
            } catch {
                machine.handleDisconnect()
                resetActiveSessionState()
                cancelScheduler()
                updateStateAfterSessionFailure(error: error)
                let now = nowProvider()
                emitStatus(at: now)
                await diagnosticsLog.log(
                    "HID 保活心跳失败: \(error.localizedDescription)",
                    category: .lighting,
                    level: .error,
                    timestamp: now
                )
                return
            }
        }

        await reconcile(schedulerLag: schedulerLag)
    }

    private func recoveryCandidateTransports(for record: SessionRecoveryRecord) -> [(transport: YogoTransport, allowCrossTransport: Bool)] {
        var candidates: [(transport: YogoTransport, allowCrossTransport: Bool)] = []
        if availableTransports.contains(record.transport) {
            candidates.append((record.transport, false))
        }
        if let serial = record.serialNumber, !serial.isEmpty {
            if selectedTransport != record.transport && availableTransports.contains(selectedTransport) {
                candidates.append((selectedTransport, true))
            }
            for transport in availableTransports where transport != record.transport && transport != selectedTransport {
                candidates.append((transport, true))
            }
        }
        return candidates
    }

    private func performRecovery(for transport: YogoTransport, allowCrossTransport: Bool = false) throws -> SessionRecoveryRecord? {
        let token = try deviceLock.acquire()
        defer { token.release() }
        let session = sessionFactory(transport)
        let machine = LightingSessionStateMachine(
            session: session,
            recoveryStore: recoveryStore,
            sleepAction: { Thread.sleep(forTimeInterval: $0) }
        )
        return try machine.recoverPending(allowCrossTransport: allowCrossTransport)
    }

    private func performBatteryAndOnboardSync(transport: YogoTransport) throws -> BatteryAndOnboardSyncResult {
        let token = try deviceLock.acquire()
        defer { token.release() }

        let session = sessionFactory(transport)
        try session.open()
        defer { session.close() }

        try session.request(command: 0x10)
        do {
            let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
            guard info.matchesKeyboard(on: transport) else {
                throw YogoHIDError.mismatchedDevice
            }
            let body = try session.requestRaw(
                command: 0x30,
                offset: 0,
                length: 0,
                payload: [],
                minimumPayloadCount: 2
            )
            let battery = try YogoBatteryStatus(responseBytes: body, transport: transport, sampledAt: nowProvider())
            let onboardSettings = try? YogoOnboardSettings(rawBytes: OnboardSettingsTransaction.readFull64(session: session))
            try session.request(command: 0x11)
            return BatteryAndOnboardSyncResult(
                battery: battery,
                deviceInfo: info,
                onboardSettings: onboardSettings
            )
        } catch {
            _ = try? session.request(command: 0x11)
            throw error
        }
    }

    private func performBatteryRead(transport: YogoTransport) throws -> YogoBatteryStatus {
        let token = try deviceLock.acquire()
        defer { token.release() }

        let session = sessionFactory(transport)
        try session.open()
        defer { session.close() }

        try session.request(command: 0x10)
        do {
            let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
            guard info.matchesKeyboard(on: transport) else {
                throw YogoHIDError.mismatchedDevice
            }
            let body = try session.requestRaw(
                command: 0x30,
                offset: 0,
                length: 0,
                payload: [],
                minimumPayloadCount: 2
            )
            let battery = try YogoBatteryStatus(responseBytes: body, transport: transport, sampledAt: nowProvider())
            try session.request(command: 0x11)
            return battery
        } catch {
            _ = try? session.request(command: 0x11)
            throw error
        }
    }

    private func performReadOnlySnapshot(transport: YogoTransport) throws -> YogoDeviceSnapshot {
        let token = try deviceLock.acquire()
        defer { token.release() }

        let session = sessionFactory(transport)
        try session.open()
        defer { session.close() }

        try session.request(command: 0x10)
        do {
            let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
            guard info.matchesKeyboard(on: transport) else {
                throw YogoHIDError.mismatchedDevice
            }
            let configuration = try session.read(command: 0x14, count: transport.configurationSize)
            try session.request(command: 0x11)
            return YogoDeviceSnapshot(transport: transport, info: info, configuration: configuration)
        } catch {
            _ = try? session.request(command: 0x11)
            throw error
        }
    }

    private func inspectRecoveryStore() -> RecoveryInspection {
        do {
            if let record = try recoveryStore.load() {
                return .pending(record)
            } else {
                return .none
            }
        } catch {
            return .corrupt(error)
        }
    }

    private func updateStateAfterSessionFailure(error: Error) {
        switch inspectRecoveryStore() {
        case .pending(let record):
            hasPendingRecovery = true
            pendingRecoveryTransport = record.transport
            phase = .recoveryPending
            lastErrorMessage = error.localizedDescription
        case .corrupt(let loadError):
            isCorruptRecoveryError = true
            hasPendingRecovery = false
            pendingRecoveryTransport = nil
            phase = .error
            lastErrorMessage = loadError.localizedDescription
        case .none:
            hasPendingRecovery = false
            pendingRecoveryTransport = nil
            phase = .error
            lastErrorMessage = error.localizedDescription
        }
    }

    private func resetActiveSessionState() {
        activeMachine = nil
        activeTransport = nil
        activeCompositeFrame = nil
        lastKeepaliveUptime = nil
        lastAppliedHasPixels = false
        lastAppliedHasKeys = false
        consecutiveTransientTimeouts = 0
        expectedWakeUptime = nil
        adaptiveFPSController.reset(now: uptimeProvider())
        lockToken?.release()
        lockToken = nil
    }

    private static func isTransientStreamTimeout(_ error: Error) -> Bool {
        switch error {
        case YogoHIDError.timeout(0x3C), YogoHIDError.timeout(0x2E),
             LightingSessionError.timeout(0x3C), LightingSessionError.timeout(0x2E):
            return true
        default:
            return false
        }
    }

    private func pruneExpiredLayers(at now: Date) {
        layerEntries = layerEntries.filter { _, entry in
            guard let expiresAt = entry.spec.expiresAt else { return true }
            return now < expiresAt
        }
    }

    private func earliestExpiryDelay(now: Date) -> TimeInterval {
        var earliest: TimeInterval = .infinity
        for entry in layerEntries.values {
            guard let expiresAt = entry.spec.expiresAt else { continue }
            earliest = min(earliest, max(0.001, expiresAt.timeIntervalSince(now)))
        }
        return earliest
    }

    private func effectiveStreamRefreshInterval(for frame: LightingFrame, now: TimeInterval) -> TimeInterval? {
        guard let configured = streamRefreshInterval, configured.isFinite, configured > 0 else {
            return nil
        }
        let cappedConfigured = (selectedTransport == .wireless)
            ? min(configured, LightingSessionStateMachine.wirelessStreamRefreshInterval)
            : configured
        let maxFPS = currentMaxAnimationFPS(includesBacklight: frame.keys != nil, uptime: now)
        let minInterval = 1.0 / maxFPS
        return max(cappedConfigured, minInterval)
    }

    private func currentMaxAnimationFPS(includesBacklight: Bool, uptime: TimeInterval) -> Double {
        if selectedTransport == .wireless {
            return adaptiveFPSController.currentMaxFPS(
                includesBacklight: includesBacklight,
                tier: wirelessSmoothnessTier,
                now: uptime,
                lastTypingActivityUptime: typingActivityProvider?()
            )
        }
        return selectedTransport.maxAnimationFPS(
            includesBacklight: includesBacklight,
            wirelessTier: wirelessSmoothnessTier
        )
    }

    private func computeAnimationDelay(composite: LightingCompositeResult, now: Date, uptime: TimeInterval) -> TimeInterval {
        let winningIDs = Set([composite.activePixelLayerID, composite.activeKeyLayerID].compactMap { $0 })
        var minimumDelay: TimeInterval = .infinity
        for id in winningIDs {
            guard let spec = layerEntries[id]?.spec else { continue }
            guard case .animation(let anim, let fps) = spec.content else { continue }
            let elapsed = max(0, now.timeIntervalSince(spec.startedAt))
            let isAdvancing = anim.loops || elapsed < anim.duration
            guard isAdvancing else { continue }
            let safeFPS = fps.isFinite ? fps : 3.0
            let maxFPS = currentMaxAnimationFPS(includesBacklight: composite.frame?.keys != nil, uptime: uptime)
            let clampedFPS = min(maxFPS, max(1.0, safeFPS))
            minimumDelay = min(minimumDelay, 1.0 / clampedFPS)
        }
        return minimumDelay
    }

    private func scheduleExpiryOnlyIfNeeded(now: Date) {
        let expiryDelay = earliestExpiryDelay(now: now)
        if expiryDelay.isFinite {
            scheduleNextWake(after: expiryDelay)
        } else {
            cancelScheduler()
        }
    }

    private func cancelScheduler() {
        scheduleGeneration &+= 1
        schedulerTask?.cancel()
        schedulerTask = nil
        expectedWakeUptime = nil
    }

    private func scheduleNextWake(after delay: TimeInterval) {
        cancelScheduler()
        guard delay.isFinite else { return }
        let clampedDelay = max(0.001, delay)
        expectedWakeUptime = uptimeProvider() + clampedDelay
        let generation = scheduleGeneration
        let clock = sleepClock
        schedulerTask = Task(priority: .userInitiated) { [weak self] in
            do {
                try await clock(clampedDelay)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.onSchedulerTick(generation: generation)
        }
    }

    private func emitStatus(at date: Date, onlyIfStructuralOrMirrorEnabled: Bool = false) {
        let activeLayerIDs = layerEntries.values
            .sorted { left, right in
                if left.spec.priority != right.spec.priority {
                    return left.spec.priority > right.spec.priority
                }
                return left.revision > right.revision
            }
            .map(\.spec.id)

        let adaptiveSnapshot: WirelessAdaptiveSnapshot?
        if selectedTransport == .wireless && phase == .active {
            adaptiveSnapshot = adaptiveFPSController.snapshot(
                includesBacklight: activeCompositeFrame?.keys != nil,
                tier: wirelessSmoothnessTier,
                now: uptimeProvider(),
                lastTypingActivityUptime: typingActivityProvider?()
            )
        } else {
            adaptiveSnapshot = nil
        }

        let structuralKey = StructuralStatusKey(
            phase: phase,
            selectedTransport: selectedTransport,
            availableTransports: availableTransports,
            policy: currentPolicy,
            activePixelLayerID: activePixelLayerID,
            activeKeyLayerID: activeKeyLayerID,
            layerCount: layerEntries.count,
            activeLayerIDs: activeLayerIDs,
            hasPendingRecovery: hasPendingRecovery,
            pendingRecoveryTransport: pendingRecoveryTransport,
            isSessionOpen: activeMachine?.hasOpenSession ?? false,
            isStreamingPaused: isStreamingPaused,
            lastErrorMessage: lastErrorMessage
        )
        let roundedFPS = adaptiveSnapshot.map { Int($0.effectiveFPS.rounded()) }
        let loadState = adaptiveSnapshot?.loadState
        let adaptiveChangedSignificantly: Bool
        if lastEmittedLoadState != loadState {
            adaptiveChangedSignificantly = true
        } else if let prev = lastEmittedRoundedFPS, let next = roundedFPS {
            adaptiveChangedSignificantly = abs(next - prev) >= 2
        } else {
            adaptiveChangedSignificantly = (lastEmittedRoundedFPS != roundedFPS)
        }
        let structuralChanged = (lastEmittedStructuralKey != structuralKey) || adaptiveChangedSignificantly

        let status = LightingEngineStatus(
            phase: phase,
            selectedTransport: selectedTransport,
            availableTransports: availableTransports,
            policy: currentPolicy,
            activePixelLayerID: activePixelLayerID,
            activeKeyLayerID: activeKeyLayerID,
            activeCompositeFrame: activeCompositeFrame,
            layerCount: layerEntries.count,
            activeLayerIDs: activeLayerIDs,
            hasPendingRecovery: hasPendingRecovery,
            pendingRecoveryTransport: pendingRecoveryTransport,
            isSessionOpen: activeMachine?.hasOpenSession ?? false,
            isStreamingPaused: isStreamingPaused,
            wirelessAdaptive: adaptiveSnapshot,
            lastErrorMessage: lastErrorMessage,
            lastUpdatedAt: date
        )
        lastStatus = status

        if onlyIfStructuralOrMirrorEnabled && !liveFrameMirrorEnabled && !structuralChanged {
            return
        }

        lastEmittedStructuralKey = structuralKey
        lastEmittedRoundedFPS = roundedFPS
        lastEmittedLoadState = loadState
        for continuation in statusContinuations.values {
            continuation.yield(status)
        }
    }

    private func removeStatusContinuation(_ id: UUID) {
        statusContinuations.removeValue(forKey: id)
    }
}
