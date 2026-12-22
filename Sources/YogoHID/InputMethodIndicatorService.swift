import Foundation
import os
import YogoCore

#if canImport(Carbon)
import Carbon.HIToolbox
#endif

#if canImport(AppKit)
import AppKit
#endif

public protocol InputMethodMonitoring: Sendable {
    func currentDescriptor() async -> InputMethodSourceDescriptor?
    func start() async
    func stop() async
    func events() async -> AsyncStream<InputMethodSourceDescriptor>
}

public struct InputMethodIndicatorSnapshot: Equatable, Sendable {
    public let enabled: Bool
    public let mode: InputMethodIndicatorMode
    public let state: InputMethodState?
    public let descriptor: InputMethodSourceDescriptor?
    public let previewFrame: LightingFrame?

    public init(
        enabled: Bool,
        mode: InputMethodIndicatorMode,
        state: InputMethodState?,
        descriptor: InputMethodSourceDescriptor?,
        previewFrame: LightingFrame?
    ) {
        self.enabled = enabled
        self.mode = mode
        self.state = state
        self.descriptor = descriptor
        self.previewFrame = previewFrame
    }
}

/// Pure Apple Carbon HIToolbox input-source observer. Uses only
/// `TISCopyCurrentKeyboardInputSource` and `kTISNotifySelectedKeyboardInputSourceChanged`
/// — zero Input Monitoring, zero Accessibility permission, zero keystroke recording.
public final class CarbonInputMethodMonitor: InputMethodMonitoring, @unchecked Sendable {
    private final class ObserverTokenBox: @unchecked Sendable {
        let token: any NSObjectProtocol
        init(_ token: any NSObjectProtocol) { self.token = token }
    }

    private struct ObserverState: Sendable {
        var continuations: [UUID: AsyncStream<InputMethodSourceDescriptor>.Continuation] = [:]
        var isStarted = false
        var distributedObserver: ObserverTokenBox?
        var workspaceObserver: ObserverTokenBox?
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: ObserverState())

    public init() {}

    deinit {
        let (distributed, workspace) = stateLock.withLock { state -> (ObserverTokenBox?, ObserverTokenBox?) in
            state.isStarted = false
            let d = state.distributedObserver
            let w = state.workspaceObserver
            state.distributedObserver = nil
            state.workspaceObserver = nil
            let continuations = Array(state.continuations.values)
            state.continuations.removeAll()
            for continuation in continuations {
                continuation.finish()
            }
            return (d, w)
        }
        if let distributed {
            DistributedNotificationCenter.default().removeObserver(distributed.token)
        }
        #if canImport(AppKit)
        if let workspace {
            NSWorkspace.shared.notificationCenter.removeObserver(workspace.token)
        }
        #endif
    }

    public func currentDescriptor() async -> InputMethodSourceDescriptor? {
        await MainActor.run {
            Self.readCurrentDescriptorOnMain()
        }
    }

    public func events() async -> AsyncStream<InputMethodSourceDescriptor> {
        let id = UUID()
        return AsyncStream { continuation in
            stateLock.withLock { state in
                state.continuations[id] = continuation
            }
            continuation.onTermination = { [weak self] _ in
                self?.stateLock.withLock { state in
                    _ = state.continuations.removeValue(forKey: id)
                }
            }
        }
    }

    public func start() async {
        await MainActor.run {
            let alreadyStarted = stateLock.withLock { state -> Bool in
                if state.isStarted { return true }
                state.isStarted = true
                return false
            }
            guard !alreadyStarted else { return }

            var newDistributed: ObserverTokenBox?
            #if canImport(Carbon)
            let notificationName = NSNotification.Name(rawValue: kTISNotifySelectedKeyboardInputSourceChanged as String)
            let distToken = DistributedNotificationCenter.default().addObserver(
                forName: notificationName,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.emitCurrentDescriptorOnMain()
                }
            }
            newDistributed = ObserverTokenBox(distToken)
            #endif

            var newWorkspace: ObserverTokenBox?
            #if canImport(AppKit)
            let wsToken = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.emitCurrentDescriptorOnMain()
                }
            }
            newWorkspace = ObserverTokenBox(wsToken)
            #endif

            let distToStore = newDistributed
            let wsToStore = newWorkspace
            let stillStarted = stateLock.withLock { state -> Bool in
                guard state.isStarted else { return false }
                state.distributedObserver = distToStore
                state.workspaceObserver = wsToStore
                return true
            }
            if !stillStarted {
                if let newDistributed {
                    DistributedNotificationCenter.default().removeObserver(newDistributed.token)
                }
                #if canImport(AppKit)
                if let newWorkspace {
                    NSWorkspace.shared.notificationCenter.removeObserver(newWorkspace.token)
                }
                #endif
            }
        }
    }

    public func stop() async {
        await MainActor.run {
            let (continuations, distributed, workspace) = stateLock.withLock {
                state -> ([AsyncStream<InputMethodSourceDescriptor>.Continuation], ObserverTokenBox?, ObserverTokenBox?) in
                state.isStarted = false
                let values = Array(state.continuations.values)
                state.continuations.removeAll()
                let d = state.distributedObserver
                let w = state.workspaceObserver
                state.distributedObserver = nil
                state.workspaceObserver = nil
                return (values, d, w)
            }

            if let distributed {
                DistributedNotificationCenter.default().removeObserver(distributed.token)
            }
            #if canImport(AppKit)
            if let workspace {
                NSWorkspace.shared.notificationCenter.removeObserver(workspace.token)
            }
            #endif
            for continuation in continuations {
                continuation.finish()
            }
        }
    }

    @MainActor
    private func emitCurrentDescriptorOnMain() {
        guard let descriptor = Self.readCurrentDescriptorOnMain() else { return }
        let continuations = stateLock.withLock { Array($0.continuations.values) }
        for continuation in continuations {
            continuation.yield(descriptor)
        }
    }

    @MainActor
    private static func readCurrentDescriptorOnMain() -> InputMethodSourceDescriptor? {
        #if canImport(Carbon)
        guard let rawSource = TISCopyCurrentKeyboardInputSource() else { return nil }
        let source = rawSource.takeRetainedValue()

        func stringProperty(_ key: CFString) -> String? {
            guard let ptr = TISGetInputSourceProperty(source, key) else { return nil }
            let value = Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue()
            return value as String
        }

        func stringArrayProperty(_ key: CFString) -> [String] {
            guard let ptr = TISGetInputSourceProperty(source, key) else { return [] }
            let array = Unmanaged<CFArray>.fromOpaque(ptr).takeUnretainedValue()
            return (array as? [String]) ?? []
        }

        func boolProperty(_ key: CFString) -> Bool {
            guard let ptr = TISGetInputSourceProperty(source, key) else { return false }
            let flag = Unmanaged<CFBoolean>.fromOpaque(ptr).takeUnretainedValue()
            return CFBooleanGetValue(flag)
        }

        guard let sourceID = stringProperty(kTISPropertyInputSourceID), !sourceID.isEmpty else {
            return nil
        }
        return InputMethodSourceDescriptor(
            sourceID: sourceID,
            inputModeID: stringProperty(kTISPropertyInputModeID),
            localizedName: stringProperty(kTISPropertyLocalizedName),
            languages: stringArrayProperty(kTISPropertyInputSourceLanguages),
            isASCIICapable: boolProperty(kTISPropertyInputSourceIsASCIICapable)
        )
        #else
        return nil
        #endif
    }
}

/// Manages the 6×6 input-method indicator widget layer (`.widget`, priority 20, `keys == nil`).
/// Automatically yields to AI dashboard (30), completion (35), manual preview (40),
/// knob feedback (50), and urgent alerts (60).
public actor InputMethodIndicatorService {
    public static let layerID = "widget.inputMethod"

    private let lightingEngine: LightingEngine
    private let monitor: any InputMethodMonitoring
    private let transientDuration: TimeInterval
    private let nowProvider: @Sendable () -> Date
    private let diagnosticsLog: YogoDiagnosticsLog

    private var enabled: Bool
    private var mode: InputMethodIndicatorMode
    private var currentDescriptor: InputMethodSourceDescriptor?
    private var currentState: InputMethodState?
    private var isStarted = false
    private var eventTask: Task<Void, Never>?
    private var snapshotContinuations: [UUID: AsyncStream<InputMethodIndicatorSnapshot>.Continuation] = [:]

    public init(
        lightingEngine: LightingEngine,
        monitor: any InputMethodMonitoring,
        initialEnabled: Bool = true,
        initialMode: InputMethodIndicatorMode = .transientOnSwitch,
        transientDuration: TimeInterval = InputMethodIndicatorRenderer.defaultTransientDuration,
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        diagnosticsLog: YogoDiagnosticsLog = .shared
    ) {
        self.lightingEngine = lightingEngine
        self.monitor = monitor
        self.enabled = initialEnabled
        self.mode = initialMode
        self.transientDuration = transientDuration
        self.nowProvider = nowProvider
        self.diagnosticsLog = diagnosticsLog
    }

    public func snapshot() -> InputMethodIndicatorSnapshot {
        let frame = currentState.flatMap { try? InputMethodIndicatorRenderer.frame(for: $0) }
        return InputMethodIndicatorSnapshot(
            enabled: enabled,
            mode: mode,
            state: currentState,
            descriptor: currentDescriptor,
            previewFrame: frame
        )
    }

    public func snapshotStream() -> AsyncStream<InputMethodIndicatorSnapshot> {
        let id = UUID()
        let initial = snapshot()
        return AsyncStream { continuation in
            snapshotContinuations[id] = continuation
            continuation.yield(initial)
            continuation.onTermination = { [weak self] _ in
                Task {
                    await self?.removeSnapshotContinuation(id)
                }
            }
        }
    }

    public func start() async {
        guard !isStarted else { return }
        isStarted = true

        if let descriptor = await monitor.currentDescriptor() {
            currentDescriptor = descriptor
            currentState = InputMethodClassifier.classify(descriptor)
        }
        emitSnapshot()

        // Zero startup disturbance in transient mode; persistent mode displays immediately if enabled.
        if enabled && mode == .persistent, let state = currentState {
            await pushLayer(state: state, expiresAt: nil, forceRefresh: false)
        }

        let stream = await monitor.events()
        eventTask = Task { [weak self] in
            for await descriptor in stream {
                guard let self, !Task.isCancelled else { break }
                await self.handleDescriptor(descriptor)
            }
        }
        await monitor.start()
    }

    public func stop() async {
        guard isStarted || eventTask != nil else { return }
        isStarted = false
        eventTask?.cancel()
        eventTask = nil
        await monitor.stop()
        await lightingEngine.removeLayer(id: Self.layerID)
        emitSnapshot()
    }

    @discardableResult
    public func updatePreferences(
        enabled newEnabled: Bool? = nil,
        mode newMode: InputMethodIndicatorMode? = nil
    ) async -> InputMethodIndicatorSnapshot {
        let previousMode = mode
        if let newEnabled { enabled = newEnabled }
        if let newMode { mode = newMode }

        if !enabled {
            await lightingEngine.removeLayer(id: Self.layerID)
        } else if mode == .persistent {
            if let state = currentState {
                await pushLayer(state: state, expiresAt: nil, forceRefresh: true)
            }
        } else if previousMode == .persistent && mode == .transientOnSwitch {
            await lightingEngine.removeLayer(id: Self.layerID)
        }

        let snap = snapshot()
        emitSnapshot()
        return snap
    }

    @discardableResult
    public func refreshNow() async -> InputMethodIndicatorSnapshot {
        if let descriptor = await monitor.currentDescriptor() {
            await handleDescriptor(descriptor)
        }
        return snapshot()
    }

    public func preview(state: InputMethodState) async {
        let now = nowProvider()
        await pushLayer(
            state: state,
            expiresAt: now.addingTimeInterval(transientDuration),
            forceRefresh: true
        )
        await diagnosticsLog.log(
            "手动预览输入法角标：\(state.label)",
            category: .lighting,
            level: .info,
            timestamp: now
        )
    }

    // MARK: - Private

    private func handleDescriptor(_ descriptor: InputMethodSourceDescriptor) async {
        let previousState = currentState
        let newState = InputMethodClassifier.classify(descriptor)
        currentDescriptor = descriptor
        currentState = newState
        emitSnapshot()

        guard enabled else { return }

        switch mode {
        case .transientOnSwitch:
            guard newState != previousState else { return }
            let now = nowProvider()
            await pushLayer(
                state: newState,
                expiresAt: now.addingTimeInterval(transientDuration),
                forceRefresh: true
            )
            await diagnosticsLog.log(
                "输入法切换为 \(newState.label)（\(descriptor.sourceID)），瞬时提示 \(transientDuration)s",
                category: .lighting,
                level: .info,
                timestamp: now
            )

        case .persistent:
            await pushLayer(
                state: newState,
                expiresAt: nil,
                forceRefresh: newState != previousState
            )
        }
    }

    private func pushLayer(state: InputMethodState, expiresAt: Date?, forceRefresh: Bool) async {
        do {
            let frame = try InputMethodIndicatorRenderer.frame(for: state)
            let now = nowProvider()
            await lightingEngine.upsertLayer(
                EngineLayerSpec(
                    id: Self.layerID,
                    priority: .widget,
                    content: .staticFrame(frame),
                    expiresAt: expiresAt,
                    startedAt: now
                ),
                forceRefresh: forceRefresh
            )
        } catch {
            await diagnosticsLog.log(
                "生成输入法角标帧失败：\(error.localizedDescription)",
                category: .lighting,
                level: .error,
                timestamp: nowProvider()
            )
        }
    }

    private func emitSnapshot() {
        let snap = snapshot()
        for continuation in snapshotContinuations.values {
            continuation.yield(snap)
        }
    }

    private func removeSnapshotContinuation(_ id: UUID) {
        snapshotContinuations.removeValue(forKey: id)
    }
}
