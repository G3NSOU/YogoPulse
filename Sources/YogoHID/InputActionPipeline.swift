import Foundation
import YogoCore

public struct SystemAudioLevel: Equatable, Sendable {
    public let level: Double
    public let isMuted: Bool

    public init(level: Double, isMuted: Bool) {
        self.level = min(1.0, max(0.0, level))
        self.isMuted = isMuted
    }
}

public protocol SystemLevelReading: Sendable {
    func readAudioLevel() -> SystemAudioLevel?
}

public protocol ActionExecuting: Sendable {
    func execute(_ action: KeyboardAction) async throws
}

public protocol FeedbackLayerSink: Sendable {
    func upsertFeedbackLayer(_ spec: EngineLayerSpec, forceRefresh: Bool) async
}

public extension FeedbackLayerSink {
    func upsertFeedbackLayer(_ spec: EngineLayerSpec) async {
        await upsertFeedbackLayer(spec, forceRefresh: false)
    }
}

extension LightingEngine: FeedbackLayerSink {
    public func upsertFeedbackLayer(_ spec: EngineLayerSpec, forceRefresh: Bool) async {
        await upsertLayer(spec, forceRefresh: forceRefresh)
    }
}

public struct InputPipelineCallbacks: Sendable {
    public var onLearnedTrigger: (@Sendable (KeyboardControl, ActionTrigger) async -> Void)?
    public var onRecognizedGesture: (@Sendable (RecognizedGesture) async -> Void)?
    public var onExecutedRule: (@Sendable (GestureActionRule) async -> Void)?
    public var onKnobFeedback: (@Sendable (KnobFeedbackKind) async -> Void)?
    public var onRawEvent: (@Sendable (YogoInputEvent) async -> Void)?
    public var onError: (@Sendable (String) async -> Void)?

    public init(
        onLearnedTrigger: (@Sendable (KeyboardControl, ActionTrigger) async -> Void)? = nil,
        onRecognizedGesture: (@Sendable (RecognizedGesture) async -> Void)? = nil,
        onExecutedRule: (@Sendable (GestureActionRule) async -> Void)? = nil,
        onKnobFeedback: (@Sendable (KnobFeedbackKind) async -> Void)? = nil,
        onRawEvent: (@Sendable (YogoInputEvent) async -> Void)? = nil,
        onError: (@Sendable (String) async -> Void)? = nil
    ) {
        self.onLearnedTrigger = onLearnedTrigger
        self.onRecognizedGesture = onRecognizedGesture
        self.onExecutedRule = onExecutedRule
        self.onKnobFeedback = onKnobFeedback
        self.onRawEvent = onRawEvent
        self.onError = onError
    }
}

/// Coordinates device-scoped input events, key-gesture disambiguation, F13–F24 trigger
/// learning, contextual rule execution, and transient 6x6 knob feedback layers.
public actor InputActionPipeline {
    public static let knobLayerID = "widget.knobFeedback"
    public static let knobFeedbackDuration: TimeInterval = 0.5

    private let inputMonitor: any DeviceInputMonitoring
    private let executor: any ActionExecuting
    private let levelReader: (any SystemLevelReading)?
    private let feedbackSink: (any FeedbackLayerSink)?
    private let diagnosticsLog: YogoDiagnosticsLog
    private let nowProvider: @Sendable () -> Date
    private let uptimeProvider: @Sendable () -> TimeInterval
    private let sleepClock: @Sendable (TimeInterval) async throws -> Void
    private let foregroundBundleIDProvider: (@Sendable () -> String?)?

    private var configuration: YogoConfiguration
    private var foregroundBundleID: String?
    private var dynamicMultiGestureControls: Set<KeyboardControl> = []
    private var recognizer: GestureRecognizer
    private var learningControl: KeyboardControl?
    private var enableKnobFeedback: Bool
    private var suppressDisplayBrightnessConsumerFeedback = false
    private var callbacks: InputPipelineCallbacks
    private var gestureInterceptor: (@Sendable (RecognizedGesture) async -> Bool)?

    private var isRunning = false
    private var eventTask: Task<Void, Never>?
    private var deadlineTask: Task<Void, Never>?
    private var deadlineGeneration: UInt64 = 0
    private var estimatedBrightness: Double = 0.6

    public init(
        configuration: YogoConfiguration,
        inputMonitor: any DeviceInputMonitoring,
        executor: any ActionExecuting,
        levelReader: (any SystemLevelReading)? = nil,
        feedbackSink: (any FeedbackLayerSink)? = nil,
        diagnosticsLog: YogoDiagnosticsLog = .shared,
        timing: GestureTimingConfig = GestureTimingConfig(),
        foregroundBundleIDProvider: (@Sendable () -> String?)? = nil,
        initialForegroundBundleID: String? = nil,
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        uptimeProvider: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleepClock: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        callbacks: InputPipelineCallbacks = InputPipelineCallbacks(),
        gestureInterceptor: (@Sendable (RecognizedGesture) async -> Bool)? = nil
    ) {
        self.configuration = configuration
        self.inputMonitor = inputMonitor
        self.executor = executor
        self.levelReader = levelReader
        self.feedbackSink = feedbackSink
        self.diagnosticsLog = diagnosticsLog
        self.recognizer = GestureRecognizer(config: timing)
        self.enableKnobFeedback = configuration.preferences.enableKnobFeedback
        self.foregroundBundleIDProvider = foregroundBundleIDProvider
        self.foregroundBundleID = initialForegroundBundleID
        self.nowProvider = nowProvider
        self.uptimeProvider = uptimeProvider
        self.sleepClock = sleepClock
        self.callbacks = callbacks
        self.gestureInterceptor = gestureInterceptor
    }

    public func updateForegroundBundleID(_ bundleID: String?) {
        self.foregroundBundleID = bundleID
    }

    public func setDynamicMultiGestureControls(_ controls: Set<KeyboardControl>) {
        self.dynamicMultiGestureControls = controls
    }

    public func setGestureInterceptor(_ interceptor: (@Sendable (RecognizedGesture) async -> Bool)?) {
        self.gestureInterceptor = interceptor
    }

    public func setCallbacks(_ callbacks: InputPipelineCallbacks) {
        self.callbacks = callbacks
    }

    public func updateConfiguration(_ configuration: YogoConfiguration) {
        self.configuration = configuration
        self.enableKnobFeedback = configuration.preferences.enableKnobFeedback
    }

    public func setKnobFeedbackEnabled(_ enabled: Bool) {
        self.enableKnobFeedback = enabled
    }

    public func setSuppressDisplayBrightnessConsumerFeedback(_ suppress: Bool) {
        self.suppressDisplayBrightnessConsumerFeedback = suppress
    }

    public func beginLearning(for control: KeyboardControl) {
        learningControl = control
        recognizer.reset()
        cancelDeadlineTask()
    }

    public func cancelLearning() {
        learningControl = nil
    }

    public func start(transports: [YogoTransport] = YogoTransport.allCases) throws {
        guard !isRunning else { return }
        try inputMonitor.start(transports: transports)
        isRunning = true
        let stream = inputMonitor.events()
        eventTask = Task { [weak self] in
            for await event in stream {
                guard let self, !Task.isCancelled else { break }
                await self.process(event)
            }
        }
    }

    public func stop() {
        guard isRunning || eventTask != nil else { return }
        isRunning = false
        learningControl = nil
        eventTask?.cancel()
        eventTask = nil
        cancelDeadlineTask()
        recognizer.reset()
        inputMonitor.stop()
    }

    public func process(_ event: YogoInputEvent) async {
        await callbacks.onRawEvent?(event)

        // Consumer controls (rotary knob volume/mute/brightness)
        if event.usagePage == 0x0C {
            guard event.pressed else { return }
            await handleConsumerControl(usage: event.usage)
            return
        }

        guard event.usagePage == 0x07, let usage = UInt16(exactly: event.usage) else {
            return
        }

        guard let trigger = try? ActionTrigger(usage: usage) else {
            return
        }

        if let targetControl = learningControl {
            guard event.pressed else { return }
            learningControl = nil
            await callbacks.onLearnedTrigger?(targetControl, trigger)
            return
        }

        guard let control = configuration.triggers.first(where: { $0.trigger == trigger })?.control else {
            return
        }

        let multiGesture = supportsMultiGesture(for: control)
        let recognized: [RecognizedGesture]
        if event.pressed {
            recognized = recognizer.press(control: control, at: event.timestamp, supportsMultiGesture: multiGesture)
        } else {
            recognized = recognizer.release(control: control, at: event.timestamp)
        }

        for gesture in recognized {
            await dispatch(gesture)
        }
        rescheduleDeadline(from: event.timestamp)
    }

    /// Manually injects a recognized gesture (used by dev verification UI and tests).
    public func triggerSimulatedGesture(control: KeyboardControl, gesture: KeyGesture) async {
        await dispatch(RecognizedGesture(control: control, gesture: gesture, timestamp: uptimeProvider()))
    }

    /// Manually emits a knob feedback frame (used by dev verification UI and tests).
    public func emitKnobFeedback(_ kind: KnobFeedbackKind) async {
        await callbacks.onKnobFeedback?(kind)
        guard let sink = feedbackSink else { return }
        do {
            let frame = try KnobFeedbackRenderer.frame(for: kind)
            let now = nowProvider()
            await sink.upsertFeedbackLayer(EngineLayerSpec(
                id: Self.knobLayerID,
                priority: .transientFeedback,
                content: .staticFrame(frame),
                expiresAt: now.addingTimeInterval(Self.knobFeedbackDuration),
                startedAt: now
            ), forceRefresh: true)
        } catch {
            await diagnosticsLog.log(
                "生成旋钮反馈帧失败: \(error.localizedDescription)",
                category: .lighting,
                level: .error,
                timestamp: nowProvider()
            )
        }
    }

    private func handleConsumerControl(usage: UInt32) async {
        guard enableKnobFeedback else { return }
        switch usage {
        case 0xE9, 0xEA, 0xE2: // Volume Up / Down / Mute
            if let audio = levelReader?.readAudioLevel() {
                await emitKnobFeedback(.volume(level: audio.level, muted: audio.isMuted))
            } else if usage == 0xE2 {
                await emitKnobFeedback(.volume(level: 0.0, muted: true))
            } else {
                await emitKnobFeedback(.step(clockwise: usage == 0xE9))
            }
        case 0x6F: // Brightness Increment
            guard !suppressDisplayBrightnessConsumerFeedback else { break }
            estimatedBrightness = min(1.0, estimatedBrightness + 0.08)
            await emitKnobFeedback(.brightness(level: estimatedBrightness))
        case 0x70: // Brightness Decrement
            guard !suppressDisplayBrightnessConsumerFeedback else { break }
            estimatedBrightness = max(0.0, estimatedBrightness - 0.08)
            await emitKnobFeedback(.brightness(level: estimatedBrightness))
        default:
            break
        }
    }

    private func currentForegroundBundleID() -> String? {
        foregroundBundleIDProvider?() ?? foregroundBundleID
    }

    private func supportsMultiGesture(for control: KeyboardControl) -> Bool {
        if dynamicMultiGestureControls.contains(control) {
            return true
        }
        let foreground = currentForegroundBundleID()
        let activeScene = configuration.resolveScene(foregroundBundleID: foreground)
        let defaultScene = configuration.scenes.first { $0.id == configuration.defaultSceneID }
        let rules = activeScene.actionRules + (defaultScene.map { $0.id == activeScene.id ? [] : $0.actionRules } ?? [])
        return rules.contains {
            $0.enabled && $0.control == control && ($0.gesture == .doublePress || $0.gesture == .longPress)
        }
    }

    private func dispatch(_ recognized: RecognizedGesture) async {
        await callbacks.onRecognizedGesture?(recognized)
        if let gestureInterceptor, await gestureInterceptor(recognized) {
            return
        }
        if enableKnobFeedback,
           recognized.control == .rotaryClockwise || recognized.control == .rotaryCounterclockwise {
            await emitKnobFeedback(.step(clockwise: recognized.control == .rotaryClockwise))
        }
        let foreground = currentForegroundBundleID()
        guard let rule = configuration.resolveAction(
            control: recognized.control,
            gesture: recognized.gesture,
            foregroundBundleID: foreground
        ) else {
            return
        }
        do {
            try await executor.execute(rule.action)
            await diagnosticsLog.log(
                "已执行动作（\(recognized.gesture.label)）",
                category: .actions,
                level: .info,
                timestamp: nowProvider()
            )
            await callbacks.onExecutedRule?(rule)
        } catch {
            let message = "执行动作失败：\(error.localizedDescription)"
            await diagnosticsLog.log(message, category: .actions, level: .error, timestamp: nowProvider())
            await callbacks.onError?(message)
        }
    }

    private func rescheduleDeadline(from currentUptime: TimeInterval) {
        cancelDeadlineTask()
        guard let next = recognizer.nextDeadline() else { return }
        let delay = max(0.001, next - currentUptime)
        let generation = deadlineGeneration
        let clock = sleepClock
        deadlineTask = Task { [weak self] in
            do {
                try await clock(delay)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.onDeadlineTick(generation: generation)
        }
    }

    private func onDeadlineTick(generation: UInt64) async {
        guard generation == deadlineGeneration, !Task.isCancelled else { return }
        deadlineTask = nil
        let nowUptime = uptimeProvider()
        let recognized = recognizer.advance(to: nowUptime)
        for gesture in recognized {
            await dispatch(gesture)
        }
        rescheduleDeadline(from: nowUptime)
    }

    private func cancelDeadlineTask() {
        deadlineGeneration &+= 1
        deadlineTask?.cancel()
        deadlineTask = nil
    }
}

public enum AIAppBundlePolicy {
    public static func allowedBundleIDs(for source: AIEventSource) -> [String] {
        switch source {
        case .codex:
            ["com.openai.codex"]
        case .antigravity:
            ["com.google.antigravity", "com.google.antigravity-ide"]
        case .custom:
            []
        }
    }

    public static func isBundleID(_ bundleID: String?, allowedFor source: AIEventSource) -> Bool {
        guard let bundleID else { return false }
        return allowedBundleIDs(for: source).contains(bundleID)
    }
}

public protocol AIWindowActivating: Sendable {
    func activateAIApplication(for source: AIEventSource) async throws
}

public protocol AIConfirmationSending: Sendable {
    func frontmostBundleIdentifier() async -> String?
    func sendConfirmationShortcut(
        for source: AIEventSource,
        keyCode: UInt16,
        modifiers: Set<ActionModifier>
    ) async throws
}

public struct KnobConfirmationShortcut: Equatable, Sendable {
    public let keyCode: UInt16
    public let modifiers: Set<ActionModifier>

    public init(keyCode: UInt16 = 36, modifiers: Set<ActionModifier> = []) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

public enum KnobAIRoutingOutcome: Equatable, Sendable {
    case ignored
    case focusCycled(clockwise: Bool, focusedTask: AIEvent?)
    case singlePressActivated(task: AIEvent, switchedWindow: Bool)
    case doublePressSilenced(task: AIEvent?)
    case longPressBlockedDisabled
    case longPressBlockedCustomTask(task: AIEvent)
    case longPressBlockedNotFrontmost(task: AIEvent, frontmostBundleID: String?)
    case longPressConfirmed(task: AIEvent)
    case failed(message: String)
}

public struct KnobAIRouter: Sendable {
    private let aiMonitor: AIMonitorService
    private let windowActivator: any AIWindowActivating
    private let confirmationSender: any AIConfirmationSending
    private let allowLongPressConfirmationProvider: @Sendable () -> Bool
    private let confirmationShortcutProvider: @Sendable () -> KnobConfirmationShortcut
    private let onOutcome: (@Sendable (KnobAIRoutingOutcome) async -> Void)?

    public init(
        aiMonitor: AIMonitorService,
        windowActivator: any AIWindowActivating,
        confirmationSender: any AIConfirmationSending,
        allowLongPressConfirmationProvider: @escaping @Sendable () -> Bool,
        confirmationShortcutProvider: @escaping @Sendable () -> KnobConfirmationShortcut = { KnobConfirmationShortcut() },
        onOutcome: (@Sendable (KnobAIRoutingOutcome) async -> Void)? = nil
    ) {
        self.aiMonitor = aiMonitor
        self.windowActivator = windowActivator
        self.confirmationSender = confirmationSender
        self.allowLongPressConfirmationProvider = allowLongPressConfirmationProvider
        self.confirmationShortcutProvider = confirmationShortcutProvider
        self.onOutcome = onOutcome
    }

    public func handle(_ recognized: RecognizedGesture) async -> Bool {
        let outcome = await route(recognized)
        if outcome != .ignored {
            await onOutcome?(outcome)
            return true
        }
        return false
    }

    public func route(_ recognized: RecognizedGesture) async -> KnobAIRoutingOutcome {
        switch recognized.control {
        case .rotaryClockwise, .rotaryCounterclockwise:
            let snapshot = await aiMonitor.snapshot()
            guard snapshot.hasInteractableTasks else { return .ignored }
            let clockwise = (recognized.control == .rotaryClockwise)
            let updated = await aiMonitor.cycleFocus(clockwise: clockwise)
            return .focusCycled(clockwise: clockwise, focusedTask: updated.focusedTask)

        case .rotaryPress:
            let snapshot = await aiMonitor.snapshot()
            guard snapshot.hasInteractableTasks else { return .ignored }

            switch recognized.gesture {
            case .singlePress:
                guard let target = snapshot.focusedTask ?? snapshot.prominentTask else {
                    return .ignored
                }
                _ = await aiMonitor.acknowledge(taskID: target.task)
                if target.task.source == .custom {
                    return .singlePressActivated(task: target, switchedWindow: false)
                }
                do {
                    try await windowActivator.activateAIApplication(for: target.task.source)
                    return .singlePressActivated(task: target, switchedWindow: true)
                } catch {
                    return .failed(message: "切换 AI 窗口失败：\(error.localizedDescription)")
                }

            case .doublePress:
                let dismissed = await aiMonitor.acknowledgeAlertForDoublePress()
                return .doublePressSilenced(task: dismissed)

            case .longPress:
                guard allowLongPressConfirmationProvider() else {
                    return .longPressBlockedDisabled
                }
                guard let target = snapshot.focusedTask ?? snapshot.prominentTask else {
                    return .ignored
                }
                if target.task.source == .custom {
                    return .longPressBlockedCustomTask(task: target)
                }
                let frontmost = await confirmationSender.frontmostBundleIdentifier()
                guard AIAppBundlePolicy.isBundleID(frontmost, allowedFor: target.task.source) else {
                    return .longPressBlockedNotFrontmost(task: target, frontmostBundleID: frontmost)
                }
                let shortcut = confirmationShortcutProvider()
                do {
                    try await confirmationSender.sendConfirmationShortcut(
                        for: target.task.source,
                        keyCode: shortcut.keyCode,
                        modifiers: shortcut.modifiers
                    )
                    _ = await aiMonitor.acknowledge(taskID: target.task)
                    return .longPressConfirmed(task: target)
                } catch {
                    return .failed(message: "发送旋钮长按确认失败：\(error.localizedDescription)")
                }
            }

        case .sideUpper, .sideLower, .key:
            return .ignored
        }
    }
}
