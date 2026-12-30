import AppKit
import Foundation
import Observation
import os
import ServiceManagement
import UniformTypeIdentifiers
import YogoCore
import YogoHID

public enum ConsoleSection: String, CaseIterable, Identifiable, Sendable {
    case overview
    case controlsAndScenes
    case lightingStudio
    case aiAndWidgets
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: "概览"
        case .controlsAndScenes: "按键与场景"
        case .lightingStudio: "灯效工作室"
        case .aiAndWidgets: "AI 与小组件"
        case .settings: "设置与诊断"
        }
    }

    public var systemImage: String {
        switch self {
        case .overview: "square.grid.3x3.topleft.filled"
        case .controlsAndScenes: "command.square"
        case .lightingStudio: "sparkles.rectangle.stack"
        case .aiAndWidgets: "cpu"
        case .settings: "slider.horizontal.3"
        }
    }
}

public enum VerificationLayerPreset: String, CaseIterable, Identifiable, Sendable {
    case aiWorking
    case urgentAlert
    case transientFeedback
    case staticDiagnostic

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .aiWorking: "AI 进行中 (5s)"
        case .urgentAlert: "紧急提醒 (4s)"
        case .transientFeedback: "旋钮反馈 (1.5s)"
        case .staticDiagnostic: "静态诊断帧"
        }
    }
}

@MainActor
@Observable
public final class AppCoordinator {
    public static let sceneAmbientLayerID = "scene.ambient"
    public static let libraryPreviewLayerID = "preview.library"
    public static let keyScannerLayerID = "preview.keyScanner"
    public static let aiStylePreviewLayerID = "preview.aiStyle"
    public static let brightnessFeedbackLayerID = "widget.dotMatrixBrightness"

    public let configurationStore: YogoConfigurationStore
    public private(set) var configuration: YogoConfiguration
    public let transportMonitor: any DeviceTransportMonitoring
    public let lightingEngine: LightingEngine
    public let diagnosticsLog: YogoDiagnosticsLog

    public var selectedSection: ConsoleSection = .overview
    public private(set) var availableTransports: [YogoTransport] = []
    public private(set) var unsupportedATKDevices: [String] = []
    public private(set) var selectedTransport: YogoTransport
    public private(set) var disturbancePolicy: LightingDisturbancePolicy
    public private(set) var backlightColorCalibration: BacklightColorCalibration
    public private(set) var aiLightingStyle: AILightingStyleConfig
    public private(set) var dotMatrixBrightness: Double
    public private(set) var dotMatrixBrightnessShortcut: DotMatrixBrightnessShortcutConfig
    public private(set) var launchAtLogin: Bool
    public private(set) var hasCompletedOnboarding: Bool
    public private(set) var keyboardVisualStyle: KeyboardVisualStyle
    public private(set) var enable3DDotMatrixCloseUp: Bool
    public private(set) var wirelessSmoothnessTier: WirelessSmoothnessTier
    public private(set) var rotaryAngleDegrees: Double = 0
    public private(set) var recentTriggeredControl: KeyboardControl?
    public private(set) var engineStatus: LightingEngineStatus
    public private(set) var enginePhase: LightingEnginePhase = .idle
    public private(set) var engineHasPendingRecovery = false
    public private(set) var deviceSnapshot: YogoDeviceSnapshot?
    public private(set) var batteryStatus: YogoBatteryStatus?
    public private(set) var isRefreshingBattery = false
    public private(set) var isBatteryRefreshCoolingDown = false
    public private(set) var isOnboardKeymapBusy = false
    public private(set) var hasOnboardBackup = false
    public private(set) var lastOnboardBackupPath: String?
    public private(set) var onboardKeymapStatusMessage: String?

    // v1.3.0 Onboard Lighting / Performance / 5-Slot Dot Matrix state
    public private(set) var onboardSettingsDraft: YogoOnboardSettings? {
        didSet {
            if let s = onboardSettingsDraft {
                if s.backlightMode != 0 {
                    lastActiveBacklightMode = s.backlightMode
                }
                if s.dotMatrixMode != 0xFF {
                    lastActiveDotMatrixMode = s.dotMatrixMode
                }
            }
        }
    }
    public private(set) var lastActiveBacklightMode: UInt8 = 6
    public private(set) var lastActiveDotMatrixMode: UInt8 = 5
    public private(set) var onboardCustomBacklightKeys: [YogoCore.RGBColor] = BacklightCalibrationTestPattern.sevenColorKeys()
    public private(set) var onboardCustomBacklightBase384: [UInt8]?
    public private(set) var onboardBacklightSlots: [OnboardStaticBacklightSlot] = OnboardBacklightSlotStore.defaultSlots()
    public var selectedBacklightSlotIndex: Int = 1
    public var liveSyncCustomBacklight: Bool = true
    public private(set) var isBacklightCalibrationPreviewActive = false
    public private(set) var onboardDotSlots: [OnboardStaticDotSlot] = OnboardDotMatrixSlotStore.defaultSlots()
    public var selectedDotSlotIndex: Int = 1
    public private(set) var isLightingStreamingPaused = false
    public var isPausedForOnboardPreview: Bool { isLightingStreamingPaused }
    public private(set) var isAIStyleHardwarePreviewActive = false
    private var activeAIStylePreviewParams: (source: AIEventSource, state: AITaskState, focusIndex: Int)?
    public private(set) var isWritingOnboard = false
    public private(set) var onboardActionMessage: String?
    public private(set) var hasOnboardSettingsBackup = false
    public private(set) var hasCustomBacklightBackup = false
    public private(set) var hasDotMatrixBackup = false
    public private(set) var hasImportedHardwareDotToSlot1 = false
    public private(set) var hasPendingOnboardSave = false

    // v1.4.0 Onboard Keymap Remapping (Base 0x1A/0x1B, Fn 0x1C/0x1D) & Read-Only Macro (0x2C) state
    public private(set) var onboardSessionEntryBaseBytes: [UInt8]?
    public private(set) var onboardSessionEntryFnBytes: [UInt8]?
    public private(set) var onboardBaseLayerBytes: [UInt8]?
    public private(set) var onboardFnLayerBytes: [UInt8]?
    public private(set) var onboardBaseDraftBytes: [UInt8]?
    public private(set) var onboardFnDraftBytes: [UInt8]?
    public private(set) var onboardDefaultBaseBytes: [UInt8] = OnboardKeySlotCatalog.defaultLayerBytes(for: .base)
    public private(set) var onboardDefaultFnBytes: [UInt8] = OnboardKeySlotCatalog.defaultLayerBytes(for: .fn)
    public private(set) var onboardMacroLibrary: OnboardMacroLibrary?
    public private(set) var onboardMacroParseError: String?
    public private(set) var onboardSessionEntryMacroBytes: [UInt8]?
    public private(set) var onboardMacroDraftEntries: [OnboardMacroEntry] = []
    public private(set) var onboardMacroNames: [Int: String] = [:]
    public private(set) var hasOnboardMacroBackup = false
    public private(set) var isReadingOnboardMacros = false
    public private(set) var isWritingOnboardMacro = false
    public private(set) var onboardMacroActionMessage: String?
    public var pendingMacroJumpIndex: Int?
    public var pendingRemapJumpMacroIndex: Int?
    public private(set) var isReadingOnboardKeymap = false
    public private(set) var isWritingOnboardKeymap = false
    public private(set) var onboardKeymapActionMessage: String?
    public private(set) var hasOnboardFnBackup = false
    public private(set) var isBusy = false
    public private(set) var statusMessage: String?
    public private(set) var recentLogs: [YogoLogEntry] = []
    public private(set) var lastExportPath: String?
    public private(set) var activeSceneName: String
    public private(set) var activeSceneID: String
    public private(set) var manualSceneID: String?

    public let inputMonitor: any DeviceInputMonitoring
    public private(set) var isInputMonitoringAuthorized = false
    public private(set) var isAccessibilityAuthorized = false
    public private(set) var isInputListenerRunning = false
    public private(set) var isTriggerKeySuppressionActive = false
    public private(set) var isBrightnessShortcutActive = false
    public private(set) var learningControl: KeyboardControl?
    public private(set) var latestInputEventSummary: String?
    public private(set) var latestRecognizedGestureSummary: String?
    public private(set) var enableInputActions: Bool
    public private(set) var enableKnobFeedback: Bool
    public private(set) var enableAIMonitoring: Bool
    public private(set) var enableMultiTaskDashboard: Bool
    public private(set) var allowKnobLongPressConfirmation: Bool
    public private(set) var enableInputMethodIndicator: Bool
    public private(set) var inputMethodIndicatorMode: InputMethodIndicatorMode
    public private(set) var inputMethodSnapshot: InputMethodIndicatorSnapshot
    public private(set) var activeScannerSummary: String?
    public private(set) var aiSnapshot: AIMonitorSnapshot
    public private(set) var hookStatus: DualHookStatus
    public let hookConfigManager: HookConfigManager

    private struct KnobAIConfigSnapshot: Sendable {
        var allowLongPressConfirmation: Bool = false
        var confirmationKeyCode: UInt16 = 36
        var confirmationModifiers: Set<ActionModifier> = []
    }

    private let supportDirectoryURL: URL
    private let onboardDotSlotStore: OnboardDotMatrixSlotStore
    private let onboardBacklightSlotStore: OnboardBacklightSlotStore
    private let onboardMacroNameStore: OnboardMacroNameStore
    private var onboardDebouncer = OnboardSettingsDebouncer(delay: OnboardSettingsDebouncer.defaultDelaySeconds)
    private var onboardDebounceTask: Task<Void, Never>?
    private var customBacklightSyncTask: Task<Void, Never>?
    private var hasSessionCustomBacklightBackup = false
    private var hasPendingCustomBacklightResync = false
    private var backlightCalibrationPreviewTask: Task<Void, Never>?
    private let triggerKeySuppressor = BoundTriggerKeySuppressor()
    private let knobAIConfigLock = OSAllocatedUnfairLock(initialState: KnobAIConfigSnapshot())
    private var recognizedGestureCount = 0
    private var inputPipeline: InputActionPipeline?
    private var aiMonitorService: AIMonitorService?
    private var inputMethodService: InputMethodIndicatorService?
    private var isStarted = false
    private var isPreparedForTermination = false
    private var statusObservationTask: Task<Void, Never>?
    private var aiSnapshotObservationTask: Task<Void, Never>?
    private var inputMethodObservationTask: Task<Void, Never>?
    private var batteryPollTask: Task<Void, Never>?
    private var batteryCooldownTask: Task<Void, Never>?
    private var workspaceObserver: (any NSObjectProtocol)?
    private var wakeObserver: (any NSObjectProtocol)?
    private var activeSceneAmbientAnimationID: UUID?
    private var activeSceneAmbientTransport: YogoTransport?
    private var triggerHighlightClearTask: Task<Void, Never>?
    private var autoFallbackTask: Task<Void, Never>?
    private var autoSwitchTarget: YogoTransport?
    private var manualTransportOverride: YogoTransport?
    private var wiredMarkedUnhealthy = false
    private var lastNonZeroDotMatrixBrightness: Double = 1.0
    private var lastConfirmedHardwareOnboardSettings: YogoOnboardSettings?
    private var isConsoleWindowVisible = false
    private var isMenuBarPopoverVisible = false
    private var lastLoggedEngineSignature: EngineLogSignature?

    private struct EngineLogSignature: Equatable {
        let phase: LightingEnginePhase
        let selectedTransport: YogoTransport
        let availableTransports: [YogoTransport]
        let hasPendingRecovery: Bool
        let isStreamingPaused: Bool
        let lastErrorMessage: String?
        let activePixelLayerID: String?
        let activeKeyLayerID: String?
    }

    private static let batteryPollInterval: Duration = .seconds(BatteryPollingPolicy.pollIntervalSeconds)
    private static let batteryAttachDelay: Duration = .seconds(BatteryPollingPolicy.attachDelaySeconds)
    private static let batteryManualDebounce: Duration = .seconds(BatteryPollingPolicy.manualDebounceSeconds)

    public init(
        supportDirectoryURL: URL? = nil,
        transportMonitor: (any DeviceTransportMonitoring)? = nil,
        inputMonitor: (any DeviceInputMonitoring)? = nil,
        diagnosticsLog: YogoDiagnosticsLog = .shared,
        hookConfigManager: HookConfigManager? = nil
    ) {
        let resolvedSupportDir: URL
        if let supportDirectoryURL {
            resolvedSupportDir = supportDirectoryURL
        } else if let appSupport = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) {
            resolvedSupportDir = appSupport.appendingPathComponent("YogoPulse", isDirectory: true)
        } else {
            resolvedSupportDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/YogoPulse", isDirectory: true)
        }

        self.supportDirectoryURL = resolvedSupportDir
        self.onboardDotSlotStore = OnboardDotMatrixSlotStore(supportDirectoryURL: resolvedSupportDir)
        self.onboardBacklightSlotStore = OnboardBacklightSlotStore(supportDirectoryURL: resolvedSupportDir)
        self.onboardMacroNameStore = OnboardMacroNameStore(supportDirectoryURL: resolvedSupportDir)
        self.configurationStore = YogoConfigurationStore(
            fileURL: resolvedSupportDir.appendingPathComponent("config.json")
        )
        let defaultConfig = YogoConfiguration.defaultConfiguration()
        self.configuration = defaultConfig

        let resolvedHookManager = hookConfigManager ?? HookConfigManager(
            backupDirectoryURL: resolvedSupportDir.appendingPathComponent("backups", isDirectory: true)
        )
        self.hookConfigManager = resolvedHookManager
        self.hookStatus = resolvedHookManager.status()

        let monitor = transportMonitor ?? DeviceTransportMonitor()
        self.transportMonitor = monitor
        self.inputMonitor = inputMonitor ?? DeviceInputMonitor()
        self.diagnosticsLog = diagnosticsLog
        self.lightingEngine = LightingEngine(
            initialTransport: defaultConfig.preferences.preferredTransport,
            initialPolicy: defaultConfig.preferences.disturbancePolicy,
            transportMonitor: monitor,
            diagnosticsLog: diagnosticsLog
        )

        self.selectedTransport = defaultConfig.preferences.preferredTransport
        self.disturbancePolicy = defaultConfig.preferences.disturbancePolicy
        self.backlightColorCalibration = defaultConfig.preferences.backlightColorCalibration
        self.aiLightingStyle = defaultConfig.preferences.aiLightingStyle
        self.dotMatrixBrightness = defaultConfig.preferences.dotMatrixBrightness
        self.dotMatrixBrightnessShortcut = defaultConfig.preferences.dotMatrixBrightnessShortcut
        self.lastNonZeroDotMatrixBrightness = defaultConfig.preferences.dotMatrixBrightness > 0.01
            ? defaultConfig.preferences.dotMatrixBrightness
            : 1.0
        self.launchAtLogin = defaultConfig.preferences.launchAtLogin
        self.hasCompletedOnboarding = defaultConfig.preferences.hasCompletedOnboarding
        self.keyboardVisualStyle = defaultConfig.preferences.keyboardVisualStyle
        self.enable3DDotMatrixCloseUp = defaultConfig.preferences.enable3DDotMatrixCloseUp
        self.wirelessSmoothnessTier = defaultConfig.preferences.wirelessSmoothnessTier
        self.enableInputActions = defaultConfig.preferences.enableInputActions
        self.enableKnobFeedback = defaultConfig.preferences.enableKnobFeedback
        self.enableAIMonitoring = defaultConfig.preferences.enableAIMonitoring
        self.enableMultiTaskDashboard = defaultConfig.preferences.enableMultiTaskDashboard
        self.allowKnobLongPressConfirmation = defaultConfig.preferences.allowKnobLongPressConfirmation
        self.enableInputMethodIndicator = defaultConfig.preferences.enableInputMethodIndicator
        self.inputMethodIndicatorMode = defaultConfig.preferences.inputMethodIndicatorMode
        self.inputMethodSnapshot = InputMethodIndicatorSnapshot(
            enabled: defaultConfig.preferences.enableInputMethodIndicator,
            mode: defaultConfig.preferences.inputMethodIndicatorMode,
            state: nil,
            descriptor: nil,
            previewFrame: nil
        )
        self.aiSnapshot = AIMonitorSnapshot(
            enableAIMonitoring: defaultConfig.preferences.enableAIMonitoring,
            enableMultiTaskDashboard: defaultConfig.preferences.enableMultiTaskDashboard,
            visibleTasks: [],
            displayedTasks: [],
            focusedTaskID: nil,
            focusedTask: nil,
            prominentTask: nil,
            acknowledgedEventIDs: [:],
            hasInteractableTasks: false,
            hasUnacknowledgedAlert: false,
            matrixPreviewFrame: nil
        )
        self.engineStatus = LightingEngineStatus(
            phase: .idle,
            selectedTransport: defaultConfig.preferences.preferredTransport,
            availableTransports: [],
            policy: defaultConfig.preferences.disturbancePolicy
        )
        self.enginePhase = .idle
        self.engineHasPendingRecovery = false
        let frontmostID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let resolvedScene = defaultConfig.resolveScene(foregroundBundleID: frontmostID)
        self.activeSceneID = resolvedScene.id
        self.activeSceneName = resolvedScene.name
    }

    public func start() async {
        guard !isStarted else { return }
        isStarted = true

        let legacyActionsURL = supportDirectoryURL.appendingPathComponent("actions.json")
        let legacyAnimationURL = supportDirectoryURL.appendingPathComponent("lighting-animation.json")

        do {
            let loaded = try configurationStore.loadOrMigrate(
                legacyActionsURL: legacyActionsURL,
                legacyAnimationURL: legacyAnimationURL
            )
            configuration = loaded.configuration
            if !FileManager.default.fileExists(atPath: configurationStore.fileURL.path) {
                try configurationStore.save(configuration)
            }
            if let backupURL = loaded.backedUpCorruptFile {
                statusMessage = "原配置文件损坏，已备份至 \(backupURL.lastPathComponent) 并重置为默认配置。"
                await diagnosticsLog.log(
                    "配置文件损坏，已备份至 \(backupURL.path)",
                    category: .config,
                    level: .notice
                )
            }
        } catch {
            configuration = YogoConfiguration.defaultConfiguration()
            statusMessage = "配置加载失败，已回退默认配置：\(error.localizedDescription)"
            await diagnosticsLog.log(
                "配置加载或迁移失败，已回退默认配置：\(error.localizedDescription)",
                category: .config,
                level: .error
            )
        }

        updateActiveSceneName()
        observeWorkspaceActivation()
        observeSystemWake()
        onboardDotSlots = onboardDotSlotStore.load()
        onboardBacklightSlots = onboardBacklightSlotStore.load()
        onboardMacroNames = onboardMacroNameStore.load()
        onboardCustomBacklightKeys = selectedOnboardBacklightSlot.keys
        refreshOnboardBackupPresence()

        selectedTransport = configuration.preferences.preferredTransport
        disturbancePolicy = configuration.preferences.disturbancePolicy
        backlightColorCalibration = configuration.preferences.backlightColorCalibration
        aiLightingStyle = configuration.preferences.aiLightingStyle
        dotMatrixBrightness = configuration.preferences.dotMatrixBrightness
        dotMatrixBrightnessShortcut = configuration.preferences.dotMatrixBrightnessShortcut
        lastNonZeroDotMatrixBrightness = dotMatrixBrightness > 0.01 ? dotMatrixBrightness : 1.0
        launchAtLogin = configuration.preferences.launchAtLogin
        hasCompletedOnboarding = configuration.preferences.hasCompletedOnboarding
        keyboardVisualStyle = configuration.preferences.keyboardVisualStyle
        enable3DDotMatrixCloseUp = configuration.preferences.enable3DDotMatrixCloseUp
        wirelessSmoothnessTier = configuration.preferences.wirelessSmoothnessTier
        enableInputActions = configuration.preferences.enableInputActions
        enableKnobFeedback = configuration.preferences.enableKnobFeedback
        enableAIMonitoring = configuration.preferences.enableAIMonitoring
        enableMultiTaskDashboard = configuration.preferences.enableMultiTaskDashboard
        allowKnobLongPressConfirmation = configuration.preferences.allowKnobLongPressConfirmation
        enableInputMethodIndicator = configuration.preferences.enableInputMethodIndicator
        inputMethodIndicatorMode = configuration.preferences.inputMethodIndicatorMode
        syncKnobAIConfigLock()

        await lightingEngine.setSelectedTransport(configuration.preferences.preferredTransport)
        await lightingEngine.setPolicy(configuration.preferences.disturbancePolicy)
        await lightingEngine.setBacklightCalibration(configuration.preferences.backlightColorCalibration)
        await lightingEngine.setDotMatrixBrightness(configuration.preferences.dotMatrixBrightness)
        await lightingEngine.setWirelessSmoothnessTier(configuration.preferences.wirelessSmoothnessTier)
        await lightingEngine.setTypingActivityProvider { [triggerKeySuppressor] in
            triggerKeySuppressor.lastTypingActivityUptime
        }
        await lightingEngine.setLiveFrameMirrorEnabled(isConsoleWindowVisible || isMenuBarPopoverVisible)
        await lightingEngine.start()

        let imService = InputMethodIndicatorService(
            lightingEngine: lightingEngine,
            monitor: CarbonInputMethodMonitor(),
            initialEnabled: enableInputMethodIndicator,
            initialMode: inputMethodIndicatorMode,
            diagnosticsLog: diagnosticsLog
        )
        self.inputMethodService = imService
        let imStream = await imService.snapshotStream()
        inputMethodObservationTask?.cancel()
        inputMethodObservationTask = Task { [weak self] in
            for await snapshot in imStream {
                guard let self, !Task.isCancelled else { break }
                self.inputMethodSnapshot = snapshot
            }
        }
        await imService.start()
        await syncActiveSceneAmbientLayer(force: true)

        let monitorService = AIMonitorService(
            lightingEngine: lightingEngine,
            streamWatcher: AIEventStreamWatcher(
                fileURL: supportDirectoryURL.appendingPathComponent("ai-events.ndjson")
            ),
            initialPreferences: AIMonitorPreferences(
                enableAIMonitoring: enableAIMonitoring,
                enableMultiTaskDashboard: enableMultiTaskDashboard,
                disturbancePolicy: disturbancePolicy,
                aiLightingStyle: aiLightingStyle,
                customAnimations: customAnimationLookup()
            ),
            diagnosticsLog: diagnosticsLog
        )
        self.aiMonitorService = monitorService

        setupInputPipeline(aiMonitorService: monitorService)
        await inputPipeline?.setSuppressDisplayBrightnessConsumerFeedback(
            dotMatrixBrightnessShortcut.handlesDisplayBrightnessKeys
        )
        let initialBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        await inputPipeline?.updateForegroundBundleID(initialBundleID)
        refreshPermissions()
        if enableInputActions && isInputMonitoringAuthorized {
            await setInputListenerRunning(true)
        }
        syncTriggerKeySuppression()

        let aiStream = await monitorService.snapshotStream()
        aiSnapshotObservationTask?.cancel()
        aiSnapshotObservationTask = Task { [weak self] in
            for await snapshot in aiStream {
                guard let self, !Task.isCancelled else { break }
                await self.applyAISnapshot(snapshot)
            }
        }
        await monitorService.start()
        refreshHookStatus()

        let stream = await lightingEngine.statusStream()
        statusObservationTask?.cancel()
        autoFallbackTask?.cancel()
        autoFallbackTask = nil
        autoSwitchTarget = nil
        manualTransportOverride = nil
        wiredMarkedUnhealthy = false
        statusObservationTask = Task { [weak self] in
            for await status in stream {
                guard let self, !Task.isCancelled else { break }
                self.applyEngineStatus(status)
            }
        }

        await diagnosticsLog.log(
            "YogoPulse 已启动（接口：\(configuration.preferences.preferredTransport.label)，策略：\(configuration.preferences.disturbancePolicy.label)）",
            category: .app,
            level: .info
        )
        await refreshLogs()
    }

    public func selectTransport(_ transport: YogoTransport) async {
        autoFallbackTask?.cancel()
        autoFallbackTask = nil
        autoSwitchTarget = nil
        manualTransportOverride = transport
        wiredMarkedUnhealthy = false
        configuration.preferences.preferredTransport = transport
        selectedTransport = transport
        persistConfiguration(context: "保存目标接口偏好")
        batteryStatus = nil
        lastConfirmedHardwareOnboardSettings = nil
        await lightingEngine.setSelectedTransport(transport)
        await syncActiveSceneAmbientLayer(force: true)
        if availableTransports.contains(transport) {
            scheduleBatteryPolling(initialDelay: Self.batteryAttachDelay)
        } else {
            cancelBatteryPolling(clearCache: true)
        }
        await diagnosticsLog.log("切换目标接口为：\(transport.label)", category: .config, level: .info)
        await refreshLogs()
    }

    public func setDisturbancePolicy(_ policy: LightingDisturbancePolicy) async {
        configuration.preferences.disturbancePolicy = policy
        disturbancePolicy = policy
        persistConfiguration(context: "保存打扰策略偏好")
        if let aiMonitorService {
            let snapshot = await aiMonitorService.updatePreferences(disturbancePolicy: policy)
            await applyAISnapshot(snapshot)
        } else {
            await lightingEngine.setPolicy(policy)
        }
        await diagnosticsLog.log("切换打扰策略为：\(policy.label)", category: .config, level: .info)
        await refreshLogs()
    }

    public func cycleDisturbancePolicy() async {
        let all = LightingDisturbancePolicy.allCases
        let currentIndex = all.firstIndex(of: disturbancePolicy) ?? 0
        let next = all[(currentIndex + 1) % all.count]
        await setDisturbancePolicy(next)
    }

    public func applyBacklightCalibrationLive(_ calibration: BacklightColorCalibration) async {
        backlightColorCalibration = calibration
        await lightingEngine.setBacklightCalibration(calibration)
        if isBacklightCalibrationPreviewActive {
            await upsertSevenColorCalibrationFrame(duration: 15.0)
        }
    }

    public func applyDotMatrixBrightnessLive(_ brightness: Double, syncOnboardPreview: Bool = true) async {
        let clamped = DotMatrixBrightness.clamp(brightness)
        dotMatrixBrightness = clamped
        if clamped > 0.01 {
            lastNonZeroDotMatrixBrightness = clamped
        }
        if syncOnboardPreview {
            let percent = Int((clamped * 100.0).rounded())
            let raw = YogoOnboardSettings.rawDotMatrixBrightness(fromPercent: percent)
            previewOnboardSettingsPatch(OnboardSettingsPatch(dotMatrixBrightness: raw))
        }
        await lightingEngine.setDotMatrixBrightness(clamped)
    }

    public func setDotMatrixBrightness(
        _ brightness: Double,
        showFeedback: Bool = false,
        syncToOnboard: Bool = true
    ) async {
        let clamped = DotMatrixBrightness.clamp(brightness)
        configuration.preferences.dotMatrixBrightness = clamped
        dotMatrixBrightness = clamped
        if clamped > 0.01 {
            lastNonZeroDotMatrixBrightness = clamped
        }
        persistConfiguration(context: "保存点阵屏亮度")
        await lightingEngine.setDotMatrixBrightness(clamped)
        if syncToOnboard {
            let percent = Int((clamped * 100.0).rounded())
            let raw = YogoOnboardSettings.rawDotMatrixBrightness(fromPercent: percent)
            let confirmedHardwareRaw = lastConfirmedHardwareOnboardSettings?.dotMatrixBrightness
                ?? deviceSnapshot?.onboardSettings?.dotMatrixBrightness
            previewOnboardSettingsPatch(OnboardSettingsPatch(dotMatrixBrightness: raw))
            if availableTransports.contains(selectedTransport),
               !engineStatus.hasPendingRecovery,
               confirmedHardwareRaw.map(Int.init) != raw {
                commitOnboardSettingsPatch(
                    OnboardSettingsPatch(dotMatrixBrightness: raw),
                    debounceMilliseconds: showFeedback ? 950 : 400
                )
            }
        }
        if showFeedback {
            await emitDotMatrixBrightnessFeedback(level: clamped)
        }
        await diagnosticsLog.log(
            "更新点阵屏亮度：\(Int((clamped * 100).rounded()))%",
            category: .config,
            level: .info
        )
        await refreshLogs()
    }

    private func syncAppDotMatrixBrightnessFromOnboard(_ settings: YogoOnboardSettings) async {
        let normalized = DotMatrixBrightness.clamp(Double(settings.dotMatrixBrightnessPercent) / 100.0)
        guard abs(dotMatrixBrightness - normalized) >= 0.005 else { return }
        dotMatrixBrightness = normalized
        if normalized > 0.01 {
            lastNonZeroDotMatrixBrightness = normalized
        }
        configuration.preferences.dotMatrixBrightness = normalized
        persistConfiguration(context: "同步板载点阵屏亮度")
        await lightingEngine.setDotMatrixBrightness(normalized)
    }

    public func adjustDotMatrixBrightness(delta: Double, showFeedback: Bool = true) async {
        let raw = dotMatrixBrightness + delta
        let roundedPercent = (raw * 100.0).rounded()
        let clamped = DotMatrixBrightness.clamp(roundedPercent / 100.0)
        await setDotMatrixBrightness(clamped, showFeedback: showFeedback)
    }

    public func toggleDotMatrixBrightnessMute() async {
        if dotMatrixBrightness > 0.01 {
            lastNonZeroDotMatrixBrightness = dotMatrixBrightness
            await setDotMatrixBrightness(0.0, showFeedback: true)
        } else {
            let target = lastNonZeroDotMatrixBrightness > 0.01 ? lastNonZeroDotMatrixBrightness : 1.0
            await setDotMatrixBrightness(target, showFeedback: true)
        }
    }

    public func setDotMatrixBrightnessShortcut(_ config: DotMatrixBrightnessShortcutConfig) async {
        configuration.preferences.dotMatrixBrightnessShortcut = config
        dotMatrixBrightnessShortcut = config
        persistConfiguration(context: "保存点阵亮度快捷键")
        await inputPipeline?.setSuppressDisplayBrightnessConsumerFeedback(
            config.handlesDisplayBrightnessKeys
        )
        syncTriggerKeySuppression()
        statusMessage = config.mode == .disabled
            ? "已关闭点阵屏亮度全局快捷键。"
            : "已设置点阵屏亮度快捷键：\(config.mode.label)"
        await diagnosticsLog.log(
            "更新点阵亮度快捷键模式：\(config.mode.rawValue)",
            category: .config,
            level: .info
        )
        await refreshLogs()
    }

    private func emitDotMatrixBrightnessFeedback(level: Double) async {
        guard let frame = try? KnobFeedbackRenderer.frame(for: .brightness(level: level)) else { return }
        let now = Date()
        await lightingEngine.upsertLayer(
            EngineLayerSpec(
                id: Self.brightnessFeedbackLayerID,
                priority: .transientFeedback,
                content: .staticFrame(frame),
                expiresAt: now.addingTimeInterval(0.8),
                startedAt: now
            ),
            forceRefresh: true
        )
    }

    public func revealConfigDirectoryInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([supportDirectoryURL])
    }

    public func setBacklightColorCalibration(_ calibration: BacklightColorCalibration) async {
        configuration.preferences.backlightColorCalibration = calibration
        backlightColorCalibration = calibration
        persistConfiguration(context: "保存背光 RGB 白平衡校准")
        await lightingEngine.setBacklightCalibration(calibration)
        await diagnosticsLog.log(
            String(
                format: "更新背光白平衡校准：%@ (R%.2f G%.2f B%.2f)",
                calibration.preset.label,
                calibration.redGain,
                calibration.greenGain,
                calibration.blueGain
            ),
            category: .config,
            level: .info
        )
        await refreshLogs()
    }

    public func startBacklightCalibrationSevenColorPreview(duration: TimeInterval = 15.0) async {
        isBacklightCalibrationPreviewActive = true
        await upsertSevenColorCalibrationFrame(duration: duration)
        var note = "已开启全键七色分色测色（F 行白 / 数字红 / Q 黄 / A 绿 / Z 青 / Space 蓝 / 最右列紫），拖动 R/G/B 滑块可实时观察；\(Int(duration))s 自动恢复。"
        if disturbancePolicy == .pixelsOnly {
            note += "（当前为「仅点阵」策略，背光不会接管）"
        }
        statusMessage = note
        await diagnosticsLog.log("开启全键七色分色测色", category: .lighting, level: .info)
        backlightCalibrationPreviewTask?.cancel()
        backlightCalibrationPreviewTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self, !Task.isCancelled else { return }
            self.isBacklightCalibrationPreviewActive = false
        }
        await refreshLogs()
    }

    public func stopBacklightCalibrationPreview() async {
        backlightCalibrationPreviewTask?.cancel()
        backlightCalibrationPreviewTask = nil
        isBacklightCalibrationPreviewActive = false
        await lightingEngine.removeLayer(id: Self.libraryPreviewLayerID)
        statusMessage = "已停止全键七色测色并恢复原灯效。"
        await refreshLogs()
    }

    private func upsertSevenColorCalibrationFrame(duration: TimeInterval) async {
        guard let frame = try? BacklightCalibrationTestPattern.sevenColorFrame() else { return }
        let now = Date()
        await lightingEngine.upsertLayer(
            EngineLayerSpec(
                id: Self.libraryPreviewLayerID,
                priority: .manualPreview,
                content: .staticFrame(frame),
                expiresAt: now.addingTimeInterval(duration),
                startedAt: now
            ),
            forceRefresh: true
        )
    }

    public func previewBacklightCalibrationSwatch(_ color: YogoCore.RGBColor, label: String) async {
        backlightCalibrationPreviewTask?.cancel()
        backlightCalibrationPreviewTask = nil
        isBacklightCalibrationPreviewActive = false
        do {
            let frame = try LightingFrame(pixels: nil, keys: Array(repeating: color, count: YogoKeyLayout.keyCount))
            let now = Date()
            await lightingEngine.upsertLayer(
                EngineLayerSpec(
                    id: Self.libraryPreviewLayerID,
                    priority: .manualPreview,
                    content: .staticFrame(frame),
                    expiresAt: now.addingTimeInterval(3.0),
                    startedAt: now
                ),
                forceRefresh: true
            )
            let calibrated = backlightColorCalibration.apply(to: color)
            var note = "已预览背光测色「\(label)」：逻辑 (\(color.red),\(color.green),\(color.blue)) → 下发 (\(calibrated.red),\(calibrated.green),\(calibrated.blue))，3s 自动恢复。"
            if disturbancePolicy == .pixelsOnly {
                note += "（当前为「仅点阵」策略，背光不会接管）"
            }
            statusMessage = note
            await diagnosticsLog.log(note, category: .lighting, level: .info, timestamp: now)
        } catch {
            statusMessage = "背光测色失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func setLaunchAtLogin(_ enabled: Bool) async {
        configuration.preferences.launchAtLogin = enabled
        launchAtLogin = enabled
        persistConfiguration(context: "保存开机启动偏好")
        do {
            if enabled {
                try SMAppService.mainApp.register()
                statusMessage = "已注册开机自动启动（需在系统设置 → 登录项中保持允许）。"
            } else {
                try await SMAppService.mainApp.unregister()
                statusMessage = "已取消开机自动启动。"
            }
            await diagnosticsLog.log(statusMessage ?? "更新开机启动", category: .app, level: .info)
        } catch {
            statusMessage = "开机启动设置未生效：\(error.localizedDescription)"
            await diagnosticsLog.log(statusMessage ?? "开机启动异常", category: .app, level: .notice)
        }
        await refreshLogs()
    }

    public func readDeviceSnapshot() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        let target = selectedTransport
        do {
            let snapshot = try await lightingEngine.readReadOnlySnapshot(transport: target)
            if let battery = (try? await lightingEngine.readBattery(transport: target)) ?? snapshot.battery {
                batteryStatus = battery
                deviceSnapshot = YogoDeviceSnapshot(
                    transport: snapshot.transport,
                    info: snapshot.info,
                    configuration: snapshot.configuration,
                    battery: battery,
                    onboardSettings: snapshot.onboardSettings
                )
            } else {
                deviceSnapshot = snapshot
            }
            if !hasPendingOnboardSave, let settings = snapshot.onboardSettings {
                lastConfirmedHardwareOnboardSettings = settings
                onboardSettingsDraft = settings
                await syncAppDotMatrixBrightnessFromOnboard(settings)
            }
            statusMessage = "只读读取成功：固件 \(snapshot.info.firmwareVersion)，协议 \(snapshot.info.protocolVersion)。"
            await diagnosticsLog.log(
                "只读读取设备信息成功（\(target.label)，固件 \(snapshot.info.firmwareVersion)）",
                category: .hid,
                level: .info
            )
        } catch {
            statusMessage = error.localizedDescription
            await diagnosticsLog.log(
                "只读读取设备信息失败（\(target.label)）：\(error.localizedDescription)",
                category: .hid,
                level: .error
            )
        }
        await refreshLogs()
    }

    // MARK: - v1.2.0 Battery Polling & Manual Refresh

    public func backfillBatteryIfNeeded() async {
        guard BatteryPollingPolicy.shouldBackfillOnPopoverOpen(
            cachedBattery: batteryStatus,
            isOnline: availableTransports.contains(selectedTransport),
            isRefreshing: isRefreshingBattery
        ) else {
            return
        }
        await sampleBattery(reason: "打开控制中心补采", logSuccess: false)
    }

    public func refreshBatteryManually() async {
        guard availableTransports.contains(selectedTransport),
              !isRefreshingBattery,
              !isBatteryRefreshCoolingDown else {
            return
        }
        isBatteryRefreshCoolingDown = true
        batteryCooldownTask?.cancel()
        batteryCooldownTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.batteryManualDebounce)
            guard let self, !Task.isCancelled else { return }
            self.isBatteryRefreshCoolingDown = false
        }
        await sampleBattery(reason: "手动刷新", logSuccess: true)
    }

    public func applyExperimentalSideAndKnobMapping() async {
        guard !isOnboardKeymapBusy, !isBusy else { return }
        let target = selectedTransport
        guard availableTransports.contains(target) else {
            onboardKeymapStatusMessage = "未检测到在线的 \(target.label)，请先连接键盘。"
            statusMessage = onboardKeymapStatusMessage
            return
        }

        isOnboardKeymapBusy = true
        defer { isOnboardKeymapBusy = false }

        let backupDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        do {
            let result = try await lightingEngine.performOnboardKeymapTransaction(transport: target) {
                try YogoDeviceReader.writeOnboardNormalLayerSlots(
                    transport: target,
                    patches: OnboardNormalLayerCodec.yogoPulseRecommendedPatches,
                    backupDirectory: backupDir,
                    reason: "yogopulse-side-knob-remap"
                )
            }

            hasOnboardBackup = true
            lastOnboardBackupPath = result.latestBackupURL.path
            onboardBaseLayerBytes = result.appliedBytes
            onboardBaseDraftBytes = result.appliedBytes

            let recommended = OnboardNormalLayerCodec.yogoPulseHostTriggers
            let replacedControls = Set(recommended.map(\.control))
            let replacedTriggers = Set(recommended.map(\.trigger))
            var updated = configuration
            updated.triggers.removeAll { replacedControls.contains($0.control) || replacedTriggers.contains($0.trigger) }
            updated.triggers.append(contentsOf: recommended)
            let validated = try YogoConfiguration(
                preferences: updated.preferences,
                triggers: updated.triggers,
                animations: updated.animations,
                scenes: updated.scenes,
                defaultSceneID: updated.defaultSceneID
            )
            configuration = validated
            persistConfiguration(context: "同步侧键与旋钮触发键绑定（F16–F20）")
            await inputPipeline?.updateConfiguration(validated)
            syncTriggerKeySuppression()

            let msg = "已写入侧键与旋钮映射（F16–F20）并自动同步主机劫持，回读校验通过；原 384B 普通层已备份至 \(result.backupURL.lastPathComponent)。"
            onboardKeymapStatusMessage = msg
            statusMessage = msg
            await diagnosticsLog.log(msg, category: .hid, level: .info)
        } catch {
            let msg = "一键配置侧键与旋钮失败：\(error.localizedDescription)"
            onboardKeymapStatusMessage = msg
            statusMessage = msg
            await diagnosticsLog.log(msg, category: .hid, level: .error)
        }
        await refreshLogs()
    }

    public func restoreFactorySideAndKnobMapping() async {
        guard !isOnboardKeymapBusy, !isBusy else { return }
        let target = selectedTransport
        guard availableTransports.contains(target) else {
            onboardKeymapStatusMessage = "未检测到在线的 \(target.label)，请先连接键盘。"
            statusMessage = onboardKeymapStatusMessage
            return
        }

        isOnboardKeymapBusy = true
        defer { isOnboardKeymapBusy = false }

        let backupDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        do {
            let loadedBackup = try? OnboardNormalLayerCodec.loadLatestBackup(from: backupDir)
            if let loadedBackup {
                let previousBytes = onboardBaseLayerBytes
                let restoredBytes = loadedBackup.backup.originalBytes
                let readBefore = try await lightingEngine.performOnboardKeymapTransaction(transport: target) {
                    let before = previousBytes ?? (try? YogoDeviceReader.readOnboardKeyLayer(transport: target, layer: .base))
                    try YogoDeviceReader.restoreOnboardNormalLayer(
                        transport: target,
                        originalBytes: restoredBytes
                    )
                    return before
                }
                onboardBaseLayerBytes = restoredBytes
                onboardBaseDraftBytes = restoredBytes
                let syncNote = await applyHostTriggerSync(
                    layer: .base,
                    originalBytes: readBefore ?? OnboardKeySlotCatalog.defaultLayerBytes(for: .base),
                    appliedBytes: restoredBytes,
                    context: "还原备份后同步主机触发键"
                )
                let msg = "已从备份（\(loadedBackup.url.lastPathComponent)）完整还原 384B 普通层键位并通过回读校验\(syncNote.map { "；\($0)" } ?? "")。"
                onboardKeymapStatusMessage = msg
                statusMessage = msg
                await diagnosticsLog.log(msg, category: .hid, level: .info)
            } else {
                let result = try await lightingEngine.performOnboardKeymapTransaction(transport: target) {
                    try YogoDeviceReader.writeOnboardNormalLayerSlots(
                        transport: target,
                        patches: OnboardNormalLayerCodec.factoryDefaultPatches,
                        backupDirectory: backupDir,
                        reason: "yogopulse-factory-slot-restore"
                    )
                }
                hasOnboardBackup = true
                lastOnboardBackupPath = result.latestBackupURL.path
                onboardBaseLayerBytes = result.appliedBytes
                onboardBaseDraftBytes = result.appliedBytes
                let syncNote = await applyHostTriggerSync(
                    layer: .base,
                    originalBytes: result.originalBytes,
                    appliedBytes: result.appliedBytes,
                    context: "还原原厂侧键旋钮后同步主机触发键"
                )
                let msg = "未发现历史备份，已将 5 个目标槽位恢复为原厂默认值并通过回读校验\(syncNote.map { "；\($0)" } ?? "")。"
                onboardKeymapStatusMessage = msg
                statusMessage = msg
                await diagnosticsLog.log(msg, category: .hid, level: .info)
            }
        } catch {
            let msg = "还原原厂侧键与旋钮失败：\(error.localizedDescription)"
            onboardKeymapStatusMessage = msg
            statusMessage = msg
            await diagnosticsLog.log(msg, category: .hid, level: .error)
        }
        await refreshLogs()
    }

    private func sampleBattery(reason: String, logSuccess: Bool) async {
        let target = selectedTransport
        guard availableTransports.contains(target), !isRefreshingBattery, !isPreparedForTermination else { return }
        isRefreshingBattery = true
        defer { isRefreshingBattery = false }

        do {
            if let result = try await lightingEngine.readBatteryAndOnboardState(transport: target) {
                guard selectedTransport == target, availableTransports.contains(target) else { return }
                batteryStatus = result.battery
                var syncedOnboard = false
                if let settings = result.onboardSettings {
                    lastConfirmedHardwareOnboardSettings = settings
                    if let info = result.deviceInfo {
                        deviceSnapshot = YogoDeviceSnapshot(
                            transport: target,
                            info: info,
                            configuration: settings.rawBytes,
                            battery: result.battery,
                            onboardSettings: settings
                        )
                    } else if let existing = deviceSnapshot {
                        deviceSnapshot = YogoDeviceSnapshot(
                            transport: target,
                            info: existing.info,
                            configuration: settings.rawBytes,
                            battery: result.battery,
                            onboardSettings: settings
                        )
                    }
                    if !hasPendingOnboardSave && !isWritingOnboard {
                        onboardSettingsDraft = settings
                        await syncAppDotMatrixBrightnessFromOnboard(settings)
                    }
                    syncedOnboard = true
                }
                if logSuccess {
                    if syncedOnboard {
                        statusMessage = "已刷新电量与原厂板载状态：\(result.battery.detailText)（\(target.label)）"
                    } else {
                        statusMessage = "键盘电量：\(result.battery.detailText)（\(target.label)，推流中暂不同步原厂配置）"
                    }
                }
                await diagnosticsLog.log(
                    "电量采集（\(reason) · \(target.label)）：\(result.battery.detailText) [raw=\(result.battery.rawLevel), state=\(result.battery.rawChargeState), onboardSynced=\(syncedOnboard)]",
                    category: .hid,
                    level: .info
                )
            }
        } catch {
            if logSuccess {
                statusMessage = "读取电量失败：\(error.localizedDescription)"
            }
            await diagnosticsLog.log(
                "电量采集失败（\(reason) · \(target.label)）：\(error.localizedDescription)",
                category: .hid,
                level: .notice
            )
        }
        if logSuccess {
            await refreshLogs()
        }
    }

    private func scheduleBatteryPolling(initialDelay: Duration) {
        batteryPollTask?.cancel()
        batteryPollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: initialDelay)
            while !Task.isCancelled && !self.isPreparedForTermination {
                if self.availableTransports.contains(self.selectedTransport) {
                    await self.sampleBattery(reason: "定时低频采集", logSuccess: false)
                }
                try? await Task.sleep(for: Self.batteryPollInterval)
            }
        }
    }

    private func cancelBatteryPolling(clearCache: Bool) {
        batteryPollTask?.cancel()
        batteryPollTask = nil
        if clearCache {
            batteryStatus = nil
            lastConfirmedHardwareOnboardSettings = nil
        }
    }

    private func observeSystemWake() {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isPreparedForTermination else { return }
                self.wiredMarkedUnhealthy = false
                if self.availableTransports.contains(self.selectedTransport) {
                    self.scheduleBatteryPolling(initialDelay: Self.batteryAttachDelay)
                }
                self.reconcileAutoTransport(forceRestart: true)
            }
        }
    }

    private func refreshOnboardBackupPresence() {
        let backupsDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        let latestURL = backupsDir.appendingPathComponent(OnboardNormalLayerCodec.latestBackupFileName)
        let exists = FileManager.default.fileExists(atPath: latestURL.path)
        hasOnboardBackup = exists
        lastOnboardBackupPath = exists ? latestURL.path : nil
        hasOnboardSettingsBackup = FileManager.default.fileExists(
            atPath: backupsDir.appendingPathComponent(OnboardSettingsCodec.settingsLatestFileName).path
        )
        hasCustomBacklightBackup = FileManager.default.fileExists(
            atPath: backupsDir.appendingPathComponent(OnboardSettingsCodec.customBacklightLatestFileName).path
        )
        hasDotMatrixBackup = FileManager.default.fileExists(
            atPath: backupsDir.appendingPathComponent(OnboardSettingsCodec.dotMatrixLatestFileName).path
        )
        hasOnboardFnBackup = FileManager.default.fileExists(
            atPath: backupsDir.appendingPathComponent(OnboardKeyLayer.fn.latestBackupFileName).path
        )
        hasOnboardMacroBackup = FileManager.default.fileExists(
            atPath: backupsDir.appendingPathComponent(OnboardMacroBackupStore.latestFileName).path
        )
    }

    // MARK: - v1.4.0 Onboard Keymap Remapping (Base 0x1A/0x1B, Fn 0x1C/0x1D) & Read-Only Macro (0x2C)

    public func currentOnboardLayerBytes(for layer: OnboardKeyLayer) -> [UInt8]? {
        switch layer {
        case .base: onboardBaseLayerBytes
        case .fn: onboardFnLayerBytes
        }
    }

    public func sessionEntryOnboardLayerBytes(for layer: OnboardKeyLayer) -> [UInt8]? {
        switch layer {
        case .base: onboardSessionEntryBaseBytes
        case .fn: onboardSessionEntryFnBytes
        }
    }

    public func canRestoreOnboardLayerToSessionEntry(for layer: OnboardKeyLayer) -> Bool {
        guard let entry = sessionEntryOnboardLayerBytes(for: layer) else { return false }
        return draftOnboardLayerBytes(for: layer) != entry || currentOnboardLayerBytes(for: layer) != entry
    }

    public func draftOnboardLayerBytes(for layer: OnboardKeyLayer) -> [UInt8] {
        switch layer {
        case .base: onboardBaseDraftBytes ?? onboardBaseLayerBytes ?? onboardDefaultBaseBytes
        case .fn: onboardFnDraftBytes ?? onboardFnLayerBytes ?? onboardDefaultFnBytes
        }
    }

    public func defaultOnboardLayerBytes(for layer: OnboardKeyLayer) -> [UInt8] {
        switch layer {
        case .base: onboardDefaultBaseBytes
        case .fn: onboardDefaultFnBytes
        }
    }

    public func hasOnboardLayerBackup(for layer: OnboardKeyLayer) -> Bool {
        switch layer {
        case .base: hasOnboardBackup
        case .fn: hasOnboardFnBackup
        }
    }

    public func modifiedOnboardSlots(for layer: OnboardKeyLayer) -> [Int] {
        guard let original = currentOnboardLayerBytes(for: layer) else { return [] }
        let draft = draftOnboardLayerBytes(for: layer)
        return OnboardKeySlotCatalog.modifiedSlots(original: original, draft: draft)
    }

    public func onboardKeymapConflicts(
        for layer: OnboardKeyLayer,
        autoSyncHostTriggers: Bool = true
    ) -> [OnboardKeymapConflict] {
        guard let original = currentOnboardLayerBytes(for: layer) else { return [] }
        return OnboardKeySlotCatalog.detectConflicts(
            originalBytes: original,
            draftBytes: draftOnboardLayerBytes(for: layer),
            layer: layer,
            triggers: configuration.triggers,
            autoSyncHostTriggers: autoSyncHostTriggers
        )
    }

    private func applyHostTriggerSync(
        layer: OnboardKeyLayer,
        originalBytes: [UInt8],
        appliedBytes: [UInt8],
        context: String
    ) async -> String? {
        let plan = OnboardHostTriggerSyncPlan.compute(
            layer: layer,
            originalBytes: originalBytes,
            appliedBytes: appliedBytes,
            currentTriggers: configuration.triggers
        )
        guard !plan.changes.isEmpty else { return nil }

        let nextTriggers = plan.applying(to: configuration.triggers)
        if nextTriggers != configuration.triggers {
            var updated = configuration
            updated.triggers = nextTriggers
            do {
                let validated = try YogoConfiguration(
                    preferences: updated.preferences,
                    triggers: updated.triggers,
                    animations: updated.animations,
                    scenes: updated.scenes,
                    defaultSceneID: updated.defaultSceneID
                )
                configuration = validated
                persistConfiguration(context: context)
                await inputPipeline?.updateConfiguration(validated)
                syncTriggerKeySuppression()
            } catch {
                await diagnosticsLog.log("自动同步主机触发键校验失败：\(error.localizedDescription)", category: .actions, level: .error)
                return "主机触发键同步失败：\(error.localizedDescription)"
            }
        }

        var parts: [String] = []
        for change in plan.changes {
            switch change {
            case .bound(let control, _, let updated):
                parts.append("\(Self.controlLabel(control))→\(updated.label)")
            case .unbound(let control, let previous):
                parts.append("解除\(Self.controlLabel(control))(\(previous.label))")
            case .skippedDuplicate(let control, let attempted):
                parts.append("跳过重复\(Self.controlLabel(control))(\(attempted.label))")
            }
        }
        return "主机触发键已同步：\(parts.joined(separator: "、"))"
    }

    public func setOnboardDraftKey(layer: OnboardKeyLayer, slot: Int, keyCode: OnboardKeyCode) {
        let base = draftOnboardLayerBytes(for: layer)
        guard let updated = try? OnboardKeySlotCatalog.setting(slot: slot, keyCode: keyCode, in: base) else {
            return
        }
        switch layer {
        case .base: onboardBaseDraftBytes = updated
        case .fn: onboardFnDraftBytes = updated
        }
        onboardKeymapActionMessage = nil
    }

    public func revertOnboardDraftKey(layer: OnboardKeyLayer, slot: Int) {
        guard let original = currentOnboardLayerBytes(for: layer),
              let origCode = OnboardKeySlotCatalog.keyCode(at: slot, in: original) else {
            return
        }
        setOnboardDraftKey(layer: layer, slot: slot, keyCode: origCode)
    }

    public func resetOnboardDraftKeyToFactory(layer: OnboardKeyLayer, slot: Int) {
        let factory = defaultOnboardLayerBytes(for: layer)
        guard let factoryCode = OnboardKeySlotCatalog.keyCode(at: slot, in: factory) else { return }
        setOnboardDraftKey(layer: layer, slot: slot, keyCode: factoryCode)
    }

    public func discardOnboardDraft(layer: OnboardKeyLayer) {
        switch layer {
        case .base: onboardBaseDraftBytes = onboardBaseLayerBytes
        case .fn: onboardFnDraftBytes = onboardFnLayerBytes
        }
        onboardKeymapActionMessage = "已放弃「\(layer.label)」未保存的草稿改动。"
    }

    public func clearOnboardRemapSessionCache() {
        onboardSessionEntryBaseBytes = nil
        onboardSessionEntryFnBytes = nil
        onboardBaseLayerBytes = nil
        onboardFnLayerBytes = nil
        onboardBaseDraftBytes = nil
        onboardFnDraftBytes = nil
        onboardKeymapActionMessage = nil
    }

    public func restoreOnboardKeyLayerToSessionEntry(
        layer: OnboardKeyLayer,
        autoSyncHostTriggers: Bool = true
    ) async {
        guard let entry = sessionEntryOnboardLayerBytes(for: layer) else {
            onboardKeymapActionMessage = "当前未记录进入页面时的「\(layer.label)」配置。"
            return
        }
        // If hardware was not written during this session, restore the draft in memory with zero Flash writes.
        if currentOnboardLayerBytes(for: layer) == entry {
            switch layer {
            case .base: onboardBaseDraftBytes = entry
            case .fn: onboardFnDraftBytes = entry
            }
            onboardKeymapActionMessage = "已还原「\(layer.label)」为进入页面时的配置。"
            return
        }

        guard availableTransports.contains(selectedTransport) else {
            onboardKeymapActionMessage = "设备离线，无法将「\(layer.label)」写回进入页面时的配置。"
            return
        }
        guard !isWritingOnboardKeymap, !isReadingOnboardKeymap else { return }
        isWritingOnboardKeymap = true
        let transport = selectedTransport
        let backupsDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        onboardKeymapActionMessage = "正在将「\(layer.label)」还原为进入页面时的配置…"

        defer { isWritingOnboardKeymap = false }

        do {
            let result = try await lightingEngine.performOnboardKeymapTransaction(transport: transport) {
                try YogoDeviceReader.writeOnboardKeyLayer(
                    transport: transport,
                    layer: layer,
                    updatedBytes: entry,
                    backupDirectory: backupsDir,
                    reason: "yogopulse-restore-session-entry-\(layer.rawValue)"
                )
            }
            switch layer {
            case .base:
                onboardBaseLayerBytes = result.appliedBytes
                onboardBaseDraftBytes = result.appliedBytes
            case .fn:
                onboardFnLayerBytes = result.appliedBytes
                onboardFnDraftBytes = result.appliedBytes
            }
            var syncNote: String? = nil
            if layer == .base && autoSyncHostTriggers {
                syncNote = await applyHostTriggerSync(
                    layer: .base,
                    originalBytes: result.originalBytes,
                    appliedBytes: result.appliedBytes,
                    context: "还原进入时配置并同步主机触发键"
                )
            }
            refreshOnboardBackupPresence()
            onboardKeymapActionMessage = "已将「\(layer.label)」还原为进入页面时的配置并通过回读校验\(syncNote.map { "；\($0)" } ?? "")。"
            await diagnosticsLog.log("还原板载\(layer.label)至进入时配置成功", category: .lighting, level: .info)
        } catch {
            onboardKeymapActionMessage = "还原「\(layer.label)」失败（已尝试自动回滚）：\(error.localizedDescription)"
            await diagnosticsLog.log("还原板载\(layer.label)至进入时配置失败：\(error.localizedDescription)", category: .lighting, level: .error)
        }
        await refreshLogs()
    }

    public func writeSingleOnboardSlotDirectly(
        layer: OnboardKeyLayer,
        slot: Int,
        keyCode: OnboardKeyCode,
        autoSyncHostTriggers: Bool = true
    ) async {
        guard availableTransports.contains(selectedTransport) else {
            onboardKeymapActionMessage = "设备离线，无法直接写入键盘。"
            return
        }
        guard let current = currentOnboardLayerBytes(for: layer) else {
            onboardKeymapActionMessage = "请等待配置读取完成后再写入键盘。"
            return
        }
        guard !isWritingOnboardKeymap, !isReadingOnboardKeymap else { return }
        guard let updatedHardware = try? OnboardKeySlotCatalog.setting(slot: slot, keyCode: keyCode, in: current) else {
            onboardKeymapActionMessage = "生成槽位 #\(slot) 写入数据失败。"
            return
        }
        let slotName = OnboardKeySlotCatalog.info(forSlot: slot)?.displayName ?? "槽 #\(slot)"
        isWritingOnboardKeymap = true
        let transport = selectedTransport
        let backupsDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        onboardKeymapActionMessage = "正在将「\(slotName)」直接写入键盘（\(keyCode.displayTitle)）…"

        defer { isWritingOnboardKeymap = false }

        do {
            let result = try await lightingEngine.performOnboardKeymapTransaction(transport: transport) {
                try YogoDeviceReader.writeOnboardKeyLayer(
                    transport: transport,
                    layer: layer,
                    updatedBytes: updatedHardware,
                    backupDirectory: backupsDir,
                    reason: "yogopulse-direct-slot-\(layer.rawValue)-\(slot)"
                )
            }
            // Update hardware baseline and patch only the committed slot in the existing draft so unrelated edits remain intact.
            let nextDraftBase = draftOnboardLayerBytes(for: layer)
            let patchedDraft = (try? OnboardKeySlotCatalog.setting(slot: slot, keyCode: keyCode, in: nextDraftBase)) ?? result.appliedBytes
            switch layer {
            case .base:
                onboardBaseLayerBytes = result.appliedBytes
                onboardBaseDraftBytes = patchedDraft
            case .fn:
                onboardFnLayerBytes = result.appliedBytes
                onboardFnDraftBytes = patchedDraft
            }
            var syncNote: String? = nil
            if layer == .base && autoSyncHostTriggers {
                syncNote = await applyHostTriggerSync(
                    layer: .base,
                    originalBytes: result.originalBytes,
                    appliedBytes: result.appliedBytes,
                    context: "单槽直写自动同步主机触发键"
                )
            }
            refreshOnboardBackupPresence()
            onboardKeymapActionMessage = "已将「\(slotName)」直接写入键盘（\(keyCode.displayTitle)）并通过回读校验\(syncNote.map { "；\($0)" } ?? "")。"
            await diagnosticsLog.log("单槽直写板载\(layer.label)槽 #\(slot) 成功：\(keyCode.hexString)", category: .lighting, level: .info)
        } catch {
            onboardKeymapActionMessage = "直接写入「\(slotName)」失败（已尝试自动回滚）：\(error.localizedDescription)"
            await diagnosticsLog.log("单槽直写板载\(layer.label)槽 #\(slot) 失败：\(error.localizedDescription)", category: .lighting, level: .error)
        }
        await refreshLogs()
    }

    public func refreshOnboardKeymap(layer: OnboardKeyLayer) async {
        guard availableTransports.contains(selectedTransport) else {
            onboardKeymapActionMessage = "当前未检测到在线的 ATK YOGO 75 PRO，无法读取板载键位。"
            return
        }
        guard !isReadingOnboardKeymap, !isWritingOnboardKeymap else { return }
        isReadingOnboardKeymap = true
        onboardKeymapActionMessage = "正在只读获取「\(layer.label)」、出厂默认与宏数据…"
        let transport = selectedTransport

        defer { isReadingOnboardKeymap = false }

        do {
            let result = try await lightingEngine.performOnboardKeymapTransaction(transport: transport) {
                let current = try YogoDeviceReader.readOnboardKeyLayer(transport: transport, layer: layer)
                let factory = try? YogoDeviceReader.readOnboardDefaultKeyLayer(transport: transport, layer: layer)
                let macroRaw = try? YogoDeviceReader.readOnboardMacroBlock(transport: transport)
                return (current, factory, macroRaw)
            }
            switch layer {
            case .base:
                if onboardSessionEntryBaseBytes == nil {
                    onboardSessionEntryBaseBytes = result.0
                }
                onboardBaseLayerBytes = result.0
                onboardBaseDraftBytes = result.0
                if let factory = result.1, factory.count == OnboardNormalLayerCodec.layerByteCount {
                    onboardDefaultBaseBytes = factory
                }
            case .fn:
                if onboardSessionEntryFnBytes == nil {
                    onboardSessionEntryFnBytes = result.0
                }
                onboardFnLayerBytes = result.0
                onboardFnDraftBytes = result.0
                if let factory = result.1, factory.count == OnboardNormalLayerCodec.layerByteCount {
                    onboardDefaultFnBytes = factory
                }
            }
            if let macroRaw = result.2 {
                if OnboardMacroCodec.isAllZeroOrEmpty(macroRaw) {
                    if let emptyBytes = try? OnboardMacroCodec.encode(macros: []),
                       let emptyLib = try? OnboardMacroCodec.decode(emptyBytes) {
                        let nextDraft = OnboardMacroSyncPolicy.reconciledDraft(
                            existingBaseline: onboardMacroLibrary,
                            existingDraft: onboardMacroDraftEntries,
                            hardwareLibrary: emptyLib
                        )
                        onboardMacroLibrary = emptyLib
                        if onboardSessionEntryMacroBytes == nil {
                            onboardSessionEntryMacroBytes = emptyBytes
                        }
                        onboardMacroDraftEntries = nextDraft
                        onboardMacroParseError = nil
                    }
                } else {
                    do {
                        let lib = try OnboardMacroCodec.decode(macroRaw)
                        let nextDraft = OnboardMacroSyncPolicy.reconciledDraft(
                            existingBaseline: onboardMacroLibrary,
                            existingDraft: onboardMacroDraftEntries,
                            hardwareLibrary: lib
                        )
                        onboardMacroLibrary = lib
                        if onboardSessionEntryMacroBytes == nil {
                            onboardSessionEntryMacroBytes = lib.rawBytes
                        }
                        onboardMacroDraftEntries = nextDraft
                        onboardMacroParseError = nil
                    } catch {
                        onboardMacroLibrary = nil
                        onboardMacroParseError = error.localizedDescription
                    }
                }
            } else {
                onboardMacroLibrary = nil
                onboardMacroParseError = "未获取到 0x2C 宏块回包"
            }
            refreshOnboardBackupPresence()
            let macroSummary = onboardMacroLibrary.map { "宏 \($0.macroCount) 条（\($0.totalBytes)/1024 B）" } ?? "宏读取受限"
            onboardKeymapActionMessage = "已读取「\(layer.label)」384B（\(macroSummary)）。"
            await diagnosticsLog.log("只读读取板载\(layer.label)与宏完成：\(macroSummary)", category: .lighting, level: .info)
        } catch {
            onboardKeymapActionMessage = "读取板载键位失败：\(error.localizedDescription)"
            await diagnosticsLog.log("读取板载\(layer.label)失败：\(error.localizedDescription)", category: .lighting, level: .error)
        }
        await refreshLogs()
    }

    public func commitOnboardKeymapDraft(layer: OnboardKeyLayer, autoSyncHostTriggers: Bool = true) async {
        guard availableTransports.contains(selectedTransport) else {
            onboardKeymapActionMessage = "设备离线，无法写入板载键位。"
            return
        }
        guard let original = currentOnboardLayerBytes(for: layer) else {
            onboardKeymapActionMessage = "请先点击「从键盘读取」获取当前硬件基线。"
            return
        }
        let draft = draftOnboardLayerBytes(for: layer)
        let changed = OnboardKeySlotCatalog.modifiedSlots(original: original, draft: draft)
        guard !changed.isEmpty else {
            onboardKeymapActionMessage = "当前层没有待写入的改动。"
            return
        }
        guard !isWritingOnboardKeymap, !isReadingOnboardKeymap else { return }
        isWritingOnboardKeymap = true
        let transport = selectedTransport
        let backupsDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        onboardKeymapActionMessage = "正在备份并写入「\(layer.label)」（\(changed.count) 处改动）…"

        defer { isWritingOnboardKeymap = false }

        do {
            let result = try await lightingEngine.performOnboardKeymapTransaction(transport: transport) {
                try YogoDeviceReader.writeOnboardKeyLayer(
                    transport: transport,
                    layer: layer,
                    updatedBytes: draft,
                    backupDirectory: backupsDir,
                    reason: "yogopulse-onboard-remap-\(layer.rawValue)"
                )
            }
            switch layer {
            case .base:
                onboardBaseLayerBytes = result.appliedBytes
                onboardBaseDraftBytes = result.appliedBytes
            case .fn:
                onboardFnLayerBytes = result.appliedBytes
                onboardFnDraftBytes = result.appliedBytes
            }
            var syncSummary: String? = nil
            if layer == .base && autoSyncHostTriggers {
                syncSummary = await applyHostTriggerSync(
                    layer: .base,
                    originalBytes: result.originalBytes,
                    appliedBytes: result.appliedBytes,
                    context: "板载改键自动同步主机触发键"
                )
            }
            refreshOnboardBackupPresence()
            let message = "已成功写入「\(layer.label)」（\(changed.count) 处改动）并通过回读校验，旧配置已备份\(syncSummary.map { "；\($0)" } ?? "")。"
            onboardKeymapActionMessage = message
            await diagnosticsLog.log("写入板载\(layer.label)成功（\(changed.count) 槽）：\(result.backupURL.lastPathComponent)\(syncSummary.map { " | \($0)" } ?? "")", category: .lighting, level: .info)
        } catch {
            onboardKeymapActionMessage = "写入「\(layer.label)」失败（已尝试自动回滚）：\(error.localizedDescription)"
            await diagnosticsLog.log("写入板载\(layer.label)失败：\(error.localizedDescription)", category: .lighting, level: .error)
        }
        await refreshLogs()
    }

    public func restoreOnboardKeyLayerToFactory(layer: OnboardKeyLayer) async {
        guard availableTransports.contains(selectedTransport) else {
            onboardKeymapActionMessage = "设备离线，无法恢复出厂键位。"
            return
        }
        guard !isWritingOnboardKeymap, !isReadingOnboardKeymap else { return }
        isWritingOnboardKeymap = true
        let transport = selectedTransport
        let backupsDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        let fallbackFactory = defaultOnboardLayerBytes(for: layer)
        onboardKeymapActionMessage = "正在备份当前层并恢复「\(layer.label)」为出厂默认…"

        defer { isWritingOnboardKeymap = false }

        do {
            let result = try await lightingEngine.performOnboardKeymapTransaction(transport: transport) {
                let factory = (try? YogoDeviceReader.readOnboardDefaultKeyLayer(transport: transport, layer: layer)) ?? fallbackFactory
                let writeResult = try YogoDeviceReader.writeOnboardKeyLayer(
                    transport: transport,
                    layer: layer,
                    updatedBytes: factory,
                    backupDirectory: backupsDir,
                    reason: "yogopulse-restore-factory-\(layer.rawValue)"
                )
                return (factory, writeResult)
            }
            var syncNote: String? = nil
            switch layer {
            case .base:
                onboardDefaultBaseBytes = result.0
                onboardBaseLayerBytes = result.1.appliedBytes
                onboardBaseDraftBytes = result.1.appliedBytes
                syncNote = await applyHostTriggerSync(
                    layer: .base,
                    originalBytes: result.1.originalBytes,
                    appliedBytes: result.1.appliedBytes,
                    context: "恢复基础层出厂后同步主机触发键"
                )
            case .fn:
                onboardDefaultFnBytes = result.0
                onboardFnLayerBytes = result.1.appliedBytes
                onboardFnDraftBytes = result.1.appliedBytes
            }
            refreshOnboardBackupPresence()
            onboardKeymapActionMessage = "已将「\(layer.label)」恢复为出厂默认并通过回读校验（原层已自动备份）\(syncNote.map { "；\($0)" } ?? "")。"
            await diagnosticsLog.log("恢复板载\(layer.label)出厂默认成功", category: .lighting, level: .info)
        } catch {
            onboardKeymapActionMessage = "恢复「\(layer.label)」出厂默认失败：\(error.localizedDescription)"
            await diagnosticsLog.log("恢复板载\(layer.label)出厂默认失败：\(error.localizedDescription)", category: .lighting, level: .error)
        }
        await refreshLogs()
    }

    public func restoreOnboardKeyLayerFromBackup(layer: OnboardKeyLayer) async {
        guard availableTransports.contains(selectedTransport) else {
            onboardKeymapActionMessage = "设备离线，无法还原备份。"
            return
        }
        guard !isWritingOnboardKeymap, !isReadingOnboardKeymap else { return }
        let backupsDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        guard let loaded = try? OnboardNormalLayerCodec.loadLatestBackup(
            from: backupsDir,
            latestFileName: layer.latestBackupFileName
        ) else {
            onboardKeymapActionMessage = "未找到「\(layer.label)」可用的本地备份文件。"
            return
        }
        isWritingOnboardKeymap = true
        let transport = selectedTransport
        onboardKeymapActionMessage = "正在将「\(layer.label)」还原至上次备份…"

        defer { isWritingOnboardKeymap = false }

        do {
            let previousBase = (layer == .base) ? onboardBaseLayerBytes : nil
            let readBefore = try await lightingEngine.performOnboardKeymapTransaction(transport: transport) {
                let before = (layer == .base)
                    ? (previousBase ?? (try? YogoDeviceReader.readOnboardKeyLayer(transport: transport, layer: .base)))
                    : nil
                try YogoDeviceReader.restoreOnboardKeyLayer(
                    transport: transport,
                    layer: layer,
                    originalBytes: loaded.backup.originalBytes
                )
                return before
            }
            var syncNote: String? = nil
            switch layer {
            case .base:
                onboardBaseLayerBytes = loaded.backup.originalBytes
                onboardBaseDraftBytes = loaded.backup.originalBytes
                syncNote = await applyHostTriggerSync(
                    layer: .base,
                    originalBytes: readBefore ?? OnboardKeySlotCatalog.defaultLayerBytes(for: .base),
                    appliedBytes: loaded.backup.originalBytes,
                    context: "还原基础层备份后同步主机触发键"
                )
            case .fn:
                onboardFnLayerBytes = loaded.backup.originalBytes
                onboardFnDraftBytes = loaded.backup.originalBytes
            }
            onboardKeymapActionMessage = "已将「\(layer.label)」还原至上次备份并通过回读校验\(syncNote.map { "；\($0)" } ?? "")。"
            await diagnosticsLog.log("还原板载\(layer.label)备份成功：\(loaded.url.lastPathComponent)", category: .lighting, level: .info)
        } catch {
            onboardKeymapActionMessage = "还原「\(layer.label)」备份失败：\(error.localizedDescription)"
            await diagnosticsLog.log("还原板载\(layer.label)备份失败：\(error.localizedDescription)", category: .lighting, level: .error)
        }
        await refreshLogs()
    }

    // MARK: - v1.3.0 Onboard Lighting, Performance, Sleep & 2.4G Smoothness

    public static func defaultOnboardSettingsPreview() -> YogoOnboardSettings {
        var bytes = [UInt8](repeating: 0, count: YogoOnboardSettings.fullByteCount)
        bytes[1] = 0   // Active-Low: 0 = backlight ON
        bytes[2] = 4   // 彩虹
        bytes[3] = 90  // brightness 100%
        bytes[4] = 3   // speed UI 4/7 (50%)
        bytes[5] = 0   // full-color OFF
        bytes[7] = 0
        bytes[8] = 195
        bytes[9] = 255
        bytes[29] = 0  // Active-Low: 0 = dot matrix ON
        bytes[30] = 5  // 终端
        bytes[31] = 255 // dot-matrix brightness 100% (0...255)
        bytes[32] = 3  // speed UI 4/7 (50%)
        bytes[33] = 0  // full-color OFF
        bytes[35] = 0
        bytes[36] = 220
        bytes[37] = 255
        bytes[38] = 1  // NKRO
        bytes[39] = 1  // Mac mode
        bytes[42] = 2  // low latency off
        bytes[46] = 0xB4 // 180s
        return try! YogoOnboardSettings(rawBytes: bytes)
    }

    /// Scheme A top-right backlight switch: OFF writes official `全灭` (`offset 1 = 0, offset 2 = 0`);
    /// ON restores the remembered active mode (`offset 1 = 0`).
    public func setOnboardBacklightSwitch(_ isOn: Bool) {
        let current = effectiveOnboardSettingsForPreview
        if isOn {
            let restoreMode = lastActiveBacklightMode == 0 ? 6 : lastActiveBacklightMode
            commitOnboardSettingsPatch(OnboardSettingsPatch(
                backlightEnabled: true,
                backlightMode: restoreMode
            ))
        } else {
            if current.backlightMode != 0 {
                lastActiveBacklightMode = current.backlightMode
            }
            commitOnboardSettingsPatch(OnboardSettingsPatch(
                backlightEnabled: true,
                backlightMode: 0
            ))
        }
    }

    /// Scheme A top-right dot-matrix switch: OFF writes official `全灭` (`offset 29 = 0, offset 30 = 0xFF`);
    /// ON restores the remembered active mode (`offset 29 = 0`).
    public func setOnboardDotMatrixSwitch(_ isOn: Bool) {
        let current = effectiveOnboardSettingsForPreview
        if isOn {
            let restoreMode = lastActiveDotMatrixMode == 0xFF ? 5 : lastActiveDotMatrixMode
            commitOnboardSettingsPatch(OnboardSettingsPatch(
                dotMatrixEnabled: true,
                dotMatrixMode: restoreMode
            ))
        } else {
            if current.dotMatrixMode != 0xFF {
                lastActiveDotMatrixMode = current.dotMatrixMode
            }
            commitOnboardSettingsPatch(OnboardSettingsPatch(
                dotMatrixEnabled: true,
                dotMatrixMode: 0xFF
            ))
        }
    }

    public var effectiveOnboardSettingsForPreview: YogoOnboardSettings {
        onboardSettingsDraft ?? deviceSnapshot?.onboardSettings ?? Self.defaultOnboardSettingsPreview()
    }

    public var selectedOnboardDotSlot: OnboardStaticDotSlot {
        onboardDotSlots.first { $0.index == selectedDotSlotIndex } ?? onboardDotSlots[0]
    }

    public var selectedOnboardBacklightSlot: OnboardStaticBacklightSlot {
        onboardBacklightSlots.first { $0.index == selectedBacklightSlotIndex } ?? onboardBacklightSlots[0]
    }

    /// Clean uncalibrated logical color corresponding to the current hardware onboard backlight color.
    public var logicalOnboardBacklightColor: YogoCore.RGBColor {
        backlightColorCalibration.invert(effectiveOnboardSettingsForPreview.backlightColor)
    }

    public func previewOnboardBacklightLogicalColor(_ color: YogoCore.RGBColor) {
        let calibrated = backlightColorCalibration.apply(to: color)
        previewOnboardSettingsPatch(OnboardSettingsPatch(backlightColor: calibrated))
    }

    public func commitOnboardBacklightLogicalColor(_ color: YogoCore.RGBColor, colorIndex: UInt8? = nil) {
        let calibrated = backlightColorCalibration.apply(to: color)
        commitOnboardSettingsPatch(OnboardSettingsPatch(
            backlightColorIndex: colorIndex,
            backlightColor: calibrated
        ))
    }

    public func setWirelessSmoothnessTier(_ tier: WirelessSmoothnessTier) async {
        wirelessSmoothnessTier = tier
        configuration.preferences.wirelessSmoothnessTier = tier
        persistConfiguration(context: "保存 2.4G 流畅度档位")
        await lightingEngine.setWirelessSmoothnessTier(tier)
        statusMessage = "已切换 2.4G 流畅度档位：\(tier.label)"
        await diagnosticsLog.log("切换 2.4G 流畅度档位为 \(tier.rawValue)", category: .config, level: .info)
        await refreshLogs()
    }

    public func setLightingStreamingPaused(_ paused: Bool) async {
        guard isLightingStreamingPaused != paused else { return }
        isLightingStreamingPaused = paused
        await lightingEngine.setStreamingPaused(paused)
        if paused {
            if isAIStyleHardwarePreviewActive {
                await stopAIStyleHardwarePreview()
            }
            let msg = "已暂停软件灯效推流并恢复原厂灯效，可随时点击继续恢复。"
            onboardActionMessage = msg
            statusMessage = msg
            await diagnosticsLog.log("手动暂停软件灯效推流并恢复原厂灯效", category: .lighting, level: .info)
        } else {
            await syncActiveSceneAmbientLayer(force: true)
            let msg = "已恢复软件实时灯效与 AI 联动推流。"
            onboardActionMessage = msg
            statusMessage = msg
            await diagnosticsLog.log("恢复软件实时灯效推流", category: .lighting, level: .info)
        }
        await refreshLogs()
    }

    public func toggleLightingStreamingPaused() async {
        await setLightingStreamingPaused(!isLightingStreamingPaused)
    }

    public func togglePauseStreamingForOnboardPreview() async {
        await toggleLightingStreamingPaused()
    }

    public func refreshOnboardSettings64() async {
        let target = selectedTransport
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        isWritingOnboard = true
        defer { isWritingOnboard = false }
        do {
            let settings = try await lightingEngine.performOnboardWriteTransaction(
                transport: target,
                pauseResumeAfter: isPausedForOnboardPreview
            ) {
                try YogoDeviceReader.readOnboardSettings64(transport: target)
            }
            lastConfirmedHardwareOnboardSettings = settings
            onboardSettingsDraft = settings
            await syncAppDotMatrixBrightnessFromOnboard(settings)
            if let existing = deviceSnapshot {
                deviceSnapshot = YogoDeviceSnapshot(
                    transport: target,
                    info: existing.info,
                    configuration: settings.rawBytes,
                    battery: batteryStatus,
                    onboardSettings: settings
                )
            }
            onboardActionMessage = "已读取完整 64B 板载设置（\(target.label)）。"
            statusMessage = onboardActionMessage
        } catch {
            onboardActionMessage = "读取 64B 板载设置失败：\(error.localizedDescription)"
            statusMessage = onboardActionMessage
            await diagnosticsLog.log(onboardActionMessage ?? "读取板载设置失败", category: .hid, level: .error)
        }
        await refreshLogs()
    }

    /// Updates only the local in-memory preview draft while dragging sliders / picking colors (zero HID writes).
    public func previewOnboardSettingsPatch(_ patch: OnboardSettingsPatch) {
        let base = effectiveOnboardSettingsForPreview
        guard base.rawBytes.count == YogoOnboardSettings.fullByteCount,
              let next = try? base.applying(patch) else {
            return
        }
        onboardSettingsDraft = next
    }

    /// Enqueues a debounced (400ms) coalesced `0x15` write so dragging never spams Flash.
    public func commitOnboardSettingsPatch(_ patch: OnboardSettingsPatch, debounceMilliseconds: UInt64 = 400) {
        previewOnboardSettingsPatch(patch)
        let uptime = ProcessInfo.processInfo.systemUptime
        onboardDebouncer.enqueue(patch, now: uptime)
        hasPendingOnboardSave = onboardDebouncer.pending != nil

        onboardDebounceTask?.cancel()
        onboardDebounceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .milliseconds(debounceMilliseconds))
            guard !Task.isCancelled else { return }
            await self.flushPendingOnboardPatch()
        }
    }

    public func flushPendingOnboardPatch() async {
        guard let patch = onboardDebouncer.drain(), !patch.isEmpty else {
            hasPendingOnboardSave = false
            return
        }
        hasPendingOnboardSave = false
        let target = selectedTransport
        guard availableTransports.contains(target) else {
            onboardActionMessage = "设备离线，更改仅保留在界面预览中（未写入键盘）。"
            return
        }
        guard !isWritingOnboard else {
            // Re-enqueue so nothing is dropped while another write is finishing.
            onboardDebouncer.enqueue(patch, now: ProcessInfo.processInfo.systemUptime)
            hasPendingOnboardSave = true
            return
        }
        isWritingOnboard = true
        defer { isWritingOnboard = false }

        let backupDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        let wasAIMonitoring = enableAIMonitoring && !isPausedForOnboardPreview
        if wasAIMonitoring {
            await aiMonitorService?.stop()
        }
        defer {
            if wasAIMonitoring && !isPausedForOnboardPreview && !isPreparedForTermination {
                Task { await self.aiMonitorService?.start() }
            }
        }

        do {
            let result = try await lightingEngine.performOnboardWriteTransaction(
                transport: target,
                pauseResumeAfter: isPausedForOnboardPreview
            ) {
                try YogoDeviceReader.writeOnboardSettings64(
                    transport: target,
                    patch: patch,
                    backupDirectory: backupDir,
                    reason: "yogopulse-ui-settings"
                )
            }
            lastConfirmedHardwareOnboardSettings = result.settings
            onboardSettingsDraft = result.settings
            if let existing = deviceSnapshot {
                deviceSnapshot = YogoDeviceSnapshot(
                    transport: target,
                    info: existing.info,
                    configuration: result.appliedBytes,
                    battery: batteryStatus,
                    onboardSettings: result.settings
                )
            }
            await syncAppDotMatrixBrightnessFromOnboard(result.settings)
            refreshOnboardBackupPresence()
            onboardActionMessage = "已安全写入并回读校验 64B 板载设置（\(target.label)）。"
            statusMessage = onboardActionMessage
            await diagnosticsLog.log(onboardActionMessage ?? "板载设置已写入", category: .hid, level: .info)
        } catch {
            if let last = deviceSnapshot?.onboardSettings {
                onboardSettingsDraft = last
            }
            onboardActionMessage = "写入板载设置失败：\(error.localizedDescription)"
            statusMessage = onboardActionMessage
            await diagnosticsLog.log(onboardActionMessage ?? "写入板载设置失败", category: .hid, level: .error)
        }
        await refreshLogs()
    }

    public func restoreOnboardSettingsBackup() async {
        let target = selectedTransport
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        let backupDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        isWritingOnboard = true
        defer { isWritingOnboard = false }
        let wasAIMonitoring = enableAIMonitoring && !isPausedForOnboardPreview
        if wasAIMonitoring { await aiMonitorService?.stop() }
        defer {
            if wasAIMonitoring && !isPausedForOnboardPreview && !isPreparedForTermination {
                Task { await self.aiMonitorService?.start() }
            }
        }
        do {
            let loaded = try OnboardSettingsCodec.loadLatestBackup(
                latestFileName: OnboardSettingsCodec.settingsLatestFileName,
                expectedLength: YogoOnboardSettings.fullByteCount,
                from: backupDir
            )
            let restored = try await lightingEngine.performOnboardWriteTransaction(
                transport: target,
                pauseResumeAfter: isPausedForOnboardPreview
            ) {
                try YogoDeviceReader.restoreOnboardSettings64(
                    transport: target,
                    originalBytes: loaded.backup.originalBytes
                )
            }
            lastConfirmedHardwareOnboardSettings = restored
            onboardSettingsDraft = restored
            await syncAppDotMatrixBrightnessFromOnboard(restored)
            if let existing = deviceSnapshot {
                deviceSnapshot = YogoDeviceSnapshot(
                    transport: target,
                    info: existing.info,
                    configuration: restored.rawBytes,
                    battery: batteryStatus,
                    onboardSettings: restored
                )
            }
            onboardActionMessage = "已从备份恢复 64B 板载设置并通过回读校验。"
            statusMessage = onboardActionMessage
            await diagnosticsLog.log(onboardActionMessage ?? "已恢复板载设置", category: .hid, level: .info)
        } catch {
            onboardActionMessage = "还原板载设置失败：\(error.localizedDescription)"
            statusMessage = onboardActionMessage
            await diagnosticsLog.log(onboardActionMessage ?? "还原板载设置失败", category: .hid, level: .error)
        }
        await refreshLogs()
    }

    public func updateCustomBacklightKey(index: Int, color: YogoCore.RGBColor) {
        guard (0..<YogoKeyLayout.keyCount).contains(index) else { return }
        if onboardCustomBacklightKeys.count != YogoKeyLayout.keyCount {
            onboardCustomBacklightKeys = Array(repeating: YogoCore.RGBColor(red: 0, green: 0, blue: 0), count: YogoKeyLayout.keyCount)
        }
        onboardCustomBacklightKeys[index] = color
        persistCurrentBacklightSlot(importedFromHardware: false)
        if liveSyncCustomBacklight && availableTransports.contains(selectedTransport) && effectiveOnboardSettingsForPreview.backlightMode == 253 {
            scheduleCustomBacklightLiveSync()
        }
    }

    public func fillCustomBacklightKeys(color: YogoCore.RGBColor) {
        onboardCustomBacklightKeys = Array(repeating: color, count: YogoKeyLayout.keyCount)
        persistCurrentBacklightSlot(importedFromHardware: false)
        if liveSyncCustomBacklight && availableTransports.contains(selectedTransport) && effectiveOnboardSettingsForPreview.backlightMode == 253 {
            scheduleCustomBacklightLiveSync()
        }
    }

    public func selectOnboardBacklightSlot(index: Int) {
        let clamped = min(5, max(1, index))
        selectedBacklightSlotIndex = clamped
        onboardCustomBacklightKeys = selectedOnboardBacklightSlot.keys
        if liveSyncCustomBacklight && availableTransports.contains(selectedTransport) && effectiveOnboardSettingsForPreview.backlightMode == 253 {
            scheduleCustomBacklightLiveSync()
        }
    }

    private func persistCurrentBacklightSlot(importedFromHardware: Bool?) {
        guard let pos = onboardBacklightSlots.firstIndex(where: { $0.index == selectedBacklightSlotIndex }) else { return }
        onboardBacklightSlots[pos].keys = onboardCustomBacklightKeys
        onboardBacklightSlots[pos].updatedAt = Date()
        if let importedFromHardware {
            onboardBacklightSlots[pos].importedFromHardware = importedFromHardware
        }
        do {
            try onboardBacklightSlotStore.save(onboardBacklightSlots)
        } catch {
            onboardActionMessage = "保存本地背光槽位失败：\(error.localizedDescription)"
        }
    }

    private func scheduleCustomBacklightLiveSync(debounceMilliseconds: UInt64 = 200) {
        customBacklightSyncTask?.cancel()
        customBacklightSyncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .milliseconds(debounceMilliseconds))
            guard !Task.isCancelled else { return }
            await self.flushCustomBacklightLiveSync()
        }
    }

    private func flushCustomBacklightLiveSync() async {
        guard liveSyncCustomBacklight,
              availableTransports.contains(selectedTransport),
              effectiveOnboardSettingsForPreview.backlightMode == 253 else {
            return
        }
        guard !isWritingOnboard else {
            hasPendingCustomBacklightResync = true
            return
        }
        await writeOnboardCustomBacklight(
            saveBackup: !hasSessionCustomBacklightBackup,
            silent: true
        )
    }

    private func flushPendingOnboardDebounceBeforeDirectIO() async {
        onboardDebounceTask?.cancel()
        onboardDebounceTask = nil
        if onboardDebouncer.pending != nil {
            await flushPendingOnboardPatch()
        }
    }

    public func readOnboardCustomBacklight() async {
        let target = selectedTransport
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        await flushPendingOnboardDebounceBeforeDirectIO()
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        isWritingOnboard = true
        defer { isWritingOnboard = false }
        let wasAIMonitoring = enableAIMonitoring && !isPausedForOnboardPreview
        if wasAIMonitoring { await aiMonitorService?.stop() }
        defer {
            if wasAIMonitoring && !isPausedForOnboardPreview && !isPreparedForTermination {
                Task { await self.aiMonitorService?.start() }
            }
        }
        do {
            let bytes = try await lightingEngine.performOnboardWriteTransaction(
                transport: target,
                pauseResumeAfter: isPausedForOnboardPreview
            ) {
                try YogoDeviceReader.readOnboardCustomBacklight(transport: target)
            }
            onboardCustomBacklightBase384 = bytes
            let hardwareKeys = try OnboardCustomBacklightCodec.decodeKeys(from: bytes)
            let logicalKeys = hardwareKeys.map { backlightColorCalibration.invert($0) }
            onboardCustomBacklightKeys = logicalKeys
            persistCurrentBacklightSlot(importedFromHardware: true)
            hasSessionCustomBacklightBackup = false
            onboardActionMessage = backlightColorCalibration.isIdentity
                ? "已从键盘读取板载自定义背光（0x22 · 384B）并存入当前槽位 #\(selectedBacklightSlotIndex)。"
                : "已从键盘读取自定义背光（0x22），已按当前校准还原为逻辑原色显示。"
            statusMessage = onboardActionMessage
        } catch {
            onboardActionMessage = "读取自定义背光失败：\(error.localizedDescription)"
            statusMessage = onboardActionMessage
        }
        await refreshLogs()
    }

    public func writeOnboardCustomBacklight(saveBackup: Bool = true, silent: Bool = false) async {
        let target = selectedTransport
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        await flushPendingOnboardDebounceBeforeDirectIO()
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        let backupDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        let calibratedKeys = onboardCustomBacklightKeys.map { backlightColorCalibration.apply(to: $0) }
        isWritingOnboard = true
        defer {
            isWritingOnboard = false
            if hasPendingCustomBacklightResync {
                hasPendingCustomBacklightResync = false
                scheduleCustomBacklightLiveSync(debounceMilliseconds: 60)
            }
        }
        let wasAIMonitoring = enableAIMonitoring && !isPausedForOnboardPreview
        if wasAIMonitoring { await aiMonitorService?.stop() }
        defer {
            if wasAIMonitoring && !isPausedForOnboardPreview && !isPreparedForTermination {
                Task { await self.aiMonitorService?.start() }
            }
        }
        do {
            let result = try await lightingEngine.performOnboardWriteTransaction(
                transport: target,
                pauseResumeAfter: isPausedForOnboardPreview
            ) {
                try YogoDeviceReader.writeOnboardCustomBacklight(
                    transport: target,
                    keys: calibratedKeys,
                    backupDirectory: backupDir,
                    saveBackup: saveBackup
                )
            }
            onboardCustomBacklightBase384 = result.applied384
            hasSessionCustomBacklightBackup = true
            refreshOnboardBackupPresence()
            if silent {
                onboardActionMessage = backlightColorCalibration.isIdentity
                    ? "已实时同步自定义背光至键盘（0x23）。"
                    : "已应用色彩校准并实时同步至键盘（0x23）。"
            } else {
                onboardActionMessage = backlightColorCalibration.isIdentity
                    ? "已备份并烧录自定义背光（0x23 · 384B），校验通过。"
                    : "已应用色彩校准、备份并烧录自定义背光（0x23 · 384B），校验通过。"
                statusMessage = onboardActionMessage
                await diagnosticsLog.log(onboardActionMessage ?? "烧录自定义背光成功", category: .hid, level: .info)
            }
        } catch {
            onboardActionMessage = "写入自定义背光失败：\(error.localizedDescription)"
            statusMessage = onboardActionMessage
            await diagnosticsLog.log(onboardActionMessage ?? "烧录自定义背光失败", category: .hid, level: .error)
        }
        if !silent {
            await refreshLogs()
        }
    }

    public func restoreOnboardCustomBacklightBackup() async {
        let target = selectedTransport
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        customBacklightSyncTask?.cancel()
        customBacklightSyncTask = nil
        await flushPendingOnboardDebounceBeforeDirectIO()
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        let backupDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        isWritingOnboard = true
        defer { isWritingOnboard = false }
        let wasAIMonitoring = enableAIMonitoring && !isPausedForOnboardPreview
        if wasAIMonitoring { await aiMonitorService?.stop() }
        defer {
            if wasAIMonitoring && !isPausedForOnboardPreview && !isPreparedForTermination {
                Task { await self.aiMonitorService?.start() }
            }
        }
        do {
            let loaded = try OnboardSettingsCodec.loadLatestBackup(
                latestFileName: OnboardSettingsCodec.customBacklightLatestFileName,
                expectedLength: OnboardCustomBacklightCodec.blockByteCount,
                from: backupDir
            )
            try await lightingEngine.performOnboardWriteTransaction(
                transport: target,
                pauseResumeAfter: isPausedForOnboardPreview
            ) {
                try YogoDeviceReader.restoreOnboardCustomBacklight(
                    transport: target,
                    original384: loaded.backup.originalBytes
                )
            }
            onboardCustomBacklightBase384 = loaded.backup.originalBytes
            let hardwareKeys = try OnboardCustomBacklightCodec.decodeKeys(from: loaded.backup.originalBytes)
            onboardCustomBacklightKeys = hardwareKeys.map { backlightColorCalibration.invert($0) }
            persistCurrentBacklightSlot(importedFromHardware: true)
            hasSessionCustomBacklightBackup = false
            onboardActionMessage = "已从备份还原板载自定义背光（0x23）并通过回读校验。"
            statusMessage = onboardActionMessage
        } catch {
            onboardActionMessage = "还原自定义背光失败：\(error.localizedDescription)"
            statusMessage = onboardActionMessage
        }
        await refreshLogs()
    }

    public func updateOnboardDotSlotPixels(index: Int, pixels: [YogoCore.RGBColor]) {
        guard let pos = onboardDotSlots.firstIndex(where: { $0.index == index }) else { return }
        onboardDotSlots[pos].pixels = pixels
        onboardDotSlots[pos].updatedAt = Date()
        do {
            try onboardDotSlotStore.save(onboardDotSlots)
        } catch {
            onboardActionMessage = "保存本地点阵槽位失败：\(error.localizedDescription)"
        }
    }

    public func importHardwareDotMatrixToSlot1IfNeeded() async {
        guard !hasImportedHardwareDotToSlot1,
              availableTransports.contains(selectedTransport),
              !isWritingOnboard else {
            return
        }
        await readOnboardDotMatrixIntoSlot(index: 1, markAutoImported: true)
    }

    public func readOnboardDotMatrixIntoSlot(index: Int, markAutoImported: Bool = false) async {
        let target = selectedTransport
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        await flushPendingOnboardDebounceBeforeDirectIO()
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        isWritingOnboard = true
        defer { isWritingOnboard = false }
        let wasAIMonitoring = enableAIMonitoring && !isPausedForOnboardPreview
        if wasAIMonitoring { await aiMonitorService?.stop() }
        defer {
            if wasAIMonitoring && !isPausedForOnboardPreview && !isPreparedForTermination {
                Task { await self.aiMonitorService?.start() }
            }
        }
        do {
            let bytes = try await lightingEngine.performOnboardWriteTransaction(
                transport: target,
                pauseResumeAfter: isPausedForOnboardPreview
            ) {
                try YogoDeviceReader.readOnboardDotMatrix(transport: target)
            }
            let pixels = try OnboardStaticDotSlot.decode108Bytes(bytes)
            if let pos = onboardDotSlots.firstIndex(where: { $0.index == index }) {
                onboardDotSlots[pos].pixels = pixels
                onboardDotSlots[pos].updatedAt = Date()
                onboardDotSlots[pos].importedFromHardware = true
                try onboardDotSlotStore.save(onboardDotSlots)
            }
            if markAutoImported { hasImportedHardwareDotToSlot1 = true }
            onboardActionMessage = "已从键盘读取静态点阵原图（0x3A · 108B）至本地槽位 #\(index)。"
            statusMessage = onboardActionMessage
        } catch {
            onboardActionMessage = "读取硬件点阵图失败：\(error.localizedDescription)"
            statusMessage = onboardActionMessage
        }
        await refreshLogs()
    }

    public func writeOnboardDotSlotToHardware(index: Int) async {
        let target = selectedTransport
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        await flushPendingOnboardDebounceBeforeDirectIO()
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        guard let slot = onboardDotSlots.first(where: { $0.index == index }) else { return }
        let backupDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        isWritingOnboard = true
        defer { isWritingOnboard = false }
        let wasAIMonitoring = enableAIMonitoring && !isPausedForOnboardPreview
        if wasAIMonitoring { await aiMonitorService?.stop() }
        defer {
            if wasAIMonitoring && !isPausedForOnboardPreview && !isPreparedForTermination {
                Task { await self.aiMonitorService?.start() }
            }
        }
        do {
            _ = try await lightingEngine.performOnboardWriteTransaction(
                transport: target,
                pauseResumeAfter: isPausedForOnboardPreview
            ) {
                try YogoDeviceReader.writeOnboardDotMatrix(
                    transport: target,
                    pixels: slot.pixels,
                    backupDirectory: backupDir
                )
            }
            refreshOnboardBackupPresence()
            onboardActionMessage = "已备份并将本地槽位 #\(index) 写入键盘静态图（0x3B · 108B），校验通过。"
            statusMessage = onboardActionMessage
            await diagnosticsLog.log(onboardActionMessage ?? "写入静态点阵图成功", category: .hid, level: .info)
        } catch {
            onboardActionMessage = "写入静态点阵图失败：\(error.localizedDescription)"
            statusMessage = onboardActionMessage
            await diagnosticsLog.log(onboardActionMessage ?? "写入静态点阵图失败", category: .hid, level: .error)
        }
        await refreshLogs()
    }

    public func restoreOnboardDotMatrixBackup() async {
        let target = selectedTransport
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        await flushPendingOnboardDebounceBeforeDirectIO()
        guard availableTransports.contains(target), !isWritingOnboard else { return }
        let backupDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        isWritingOnboard = true
        defer { isWritingOnboard = false }
        let wasAIMonitoring = enableAIMonitoring && !isPausedForOnboardPreview
        if wasAIMonitoring { await aiMonitorService?.stop() }
        defer {
            if wasAIMonitoring && !isPausedForOnboardPreview && !isPreparedForTermination {
                Task { await self.aiMonitorService?.start() }
            }
        }
        do {
            let loaded = try OnboardSettingsCodec.loadLatestBackup(
                latestFileName: OnboardSettingsCodec.dotMatrixLatestFileName,
                expectedLength: OnboardStaticDotSlot.byteCount,
                from: backupDir
            )
            try await lightingEngine.performOnboardWriteTransaction(
                transport: target,
                pauseResumeAfter: isPausedForOnboardPreview
            ) {
                try YogoDeviceReader.restoreOnboardDotMatrix(
                    transport: target,
                    original108: loaded.backup.originalBytes
                )
            }
            let pixels = try OnboardStaticDotSlot.decode108Bytes(loaded.backup.originalBytes)
            if let pos = onboardDotSlots.firstIndex(where: { $0.index == selectedDotSlotIndex }) {
                onboardDotSlots[pos].pixels = pixels
                onboardDotSlots[pos].updatedAt = Date()
                try? onboardDotSlotStore.save(onboardDotSlots)
            }
            onboardActionMessage = "已从备份还原硬件点阵静态图（0x3B）并通过回读校验。"
            statusMessage = onboardActionMessage
        } catch {
            onboardActionMessage = "还原硬件点阵静态图失败：\(error.localizedDescription)"
            statusMessage = onboardActionMessage
        }
        await refreshLogs()
    }

    public func sendAnimationFrameToOnboardDotSlot(pixels: [YogoCore.RGBColor], slotIndex: Int) {
        let clamped = min(5, max(1, slotIndex))
        selectedDotSlotIndex = clamped
        if clamped == 1 {
            hasImportedHardwareDotToSlot1 = true
        }
        updateOnboardDotSlotPixels(index: clamped, pixels: pixels)
        previewOnboardSettingsPatch(OnboardSettingsPatch(dotMatrixEnabled: true, dotMatrixMode: 6))
        onboardActionMessage = "已将当前帧 6×6 点阵存入原厂静态槽位 #\(clamped)，可点击「写入模式 6 (0x3B)」上键。"
        statusMessage = onboardActionMessage
    }

    public func sendAnimationFrameToOnboardBacklightSlot(keys: [YogoCore.RGBColor], slotIndex: Int) {
        guard keys.count == YogoKeyLayout.keyCount else { return }
        let clamped = min(5, max(1, slotIndex))
        selectedBacklightSlotIndex = clamped
        onboardCustomBacklightKeys = keys
        persistCurrentBacklightSlot(importedFromHardware: false)
        previewOnboardSettingsPatch(OnboardSettingsPatch(backlightEnabled: true, backlightMode: 253))
        onboardActionMessage = "已将当前帧 84 键配色存入本地背光槽位 #\(clamped)。"
        statusMessage = onboardActionMessage
    }

    public func sendAnimationFrameToOnboardBacklightDraft(keys: [YogoCore.RGBColor]) {
        sendAnimationFrameToOnboardBacklightSlot(keys: keys, slotIndex: selectedBacklightSlotIndex)
    }

    public func recoverOrRestore() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        if engineStatus.hasPendingRecovery {
            do {
                let record = try await lightingEngine.recoverPending()
                statusMessage = record != nil ? "已恢复原始灯效配置。" : "没有待恢复的灯效记录。"
            } catch {
                statusMessage = error.localizedDescription
            }
        } else {
            await lightingEngine.clearLayersAndRestore()
            statusMessage = "已清除活动图层并恢复原始灯效。"
            await diagnosticsLog.log("手动恢复原始灯效", category: .lighting, level: .info)
        }
        await refreshLogs()
    }

    public func triggerVerificationLayer(_ preset: VerificationLayerPreset) async {
        let now = Date()
        do {
            let spec = try makeVerificationLayerSpec(for: preset, now: now)
            await lightingEngine.upsertLayer(spec)
            statusMessage = "已触发验证图层：\(preset.label)"
            await diagnosticsLog.log("触发开发验证图层：\(preset.label)", category: .lighting, level: .info)
        } catch {
            statusMessage = "创建验证图层失败：\(error.localizedDescription)"
            await diagnosticsLog.log(
                "创建开发验证图层失败（\(preset.rawValue)）：\(error.localizedDescription)",
                category: .lighting,
                level: .error
            )
        }
        await refreshLogs()
    }

    public func clearAllLayers() async {
        activeSceneAmbientAnimationID = nil
        activeSceneAmbientTransport = nil
        activeScannerSummary = nil
        await lightingEngine.clearLayersAndRestore()
        statusMessage = "已清除所有验证图层并恢复硬件配置。"
        await diagnosticsLog.log("清除所有验证图层并恢复硬件配置", category: .lighting, level: .info)
        await refreshLogs()
    }

    public func refreshLogs() async {
        recentLogs = await diagnosticsLog.recentEntries()
    }

    public func exportDiagnostics(to url: URL? = nil) async {
        let now = Date()
        let destination: URL
        if let url {
            destination = url
        } else {
            let stamp = Int64(now.timeIntervalSince1970)
            destination = supportDirectoryURL.appendingPathComponent("diagnostics-\(stamp).json")
        }

        do {
            let configFiles = (try? FileManager.default.contentsOfDirectory(atPath: supportDirectoryURL.path)) ?? []
            let data = try await diagnosticsLog.exportJSON(
                availableTransports: availableTransports,
                hasPendingRecovery: engineStatus.hasPendingRecovery,
                configFiles: configFiles,
                now: now
            )
            let parentDir = destination.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
            lastExportPath = destination.path
            statusMessage = "诊断报告已导出至：\(destination.path)"
            await diagnosticsLog.log("导出诊断报告：\(destination.path)", category: .app, level: .info)
        } catch {
            statusMessage = "导出诊断报告失败：\(error.localizedDescription)"
            await diagnosticsLog.log(
                "导出诊断报告失败：\(error.localizedDescription)",
                category: .app,
                level: .error
            )
        }
        await refreshLogs()
    }

    // MARK: - M2 Input, Gestures, Scenes & Permissions

    public func refreshPermissions() {
        isInputMonitoringAuthorized = SystemPermissions.isInputMonitoringAuthorized
        isAccessibilityAuthorized = SystemPermissions.isAccessibilityAuthorized
        syncTriggerKeySuppression()
    }

    public func openInputMonitoringSettings() {
        if SystemPermissions.openInputMonitoringSettings() {
            statusMessage = "已打开系统设置 → 输入监控。授权 YogoPulse 后请点击刷新权限或重启应用。"
        } else {
            statusMessage = "请手动打开系统设置 → 隐私与安全性 → 输入监控并添加 YogoPulse。"
        }
        refreshPermissions()
    }

    public func openAccessibilitySettings() {
        if SystemPermissions.openAccessibilitySettings() {
            statusMessage = "已打开系统设置 → 辅助功能。授权 YogoPulse 后即可执行快捷键动作。"
        } else {
            statusMessage = "请手动打开系统设置 → 隐私与安全性 → 辅助功能并添加 YogoPulse。"
        }
        refreshPermissions()
    }

    public func setEnableInputActions(_ enabled: Bool) async {
        configuration.preferences.enableInputActions = enabled
        enableInputActions = enabled
        persistConfiguration(context: "保存输入动作开关")
        await setInputListenerRunning(enabled)
        await refreshLogs()
    }

    public func setEnableKnobFeedback(_ enabled: Bool) async {
        configuration.preferences.enableKnobFeedback = enabled
        enableKnobFeedback = enabled
        persistConfiguration(context: "保存旋钮反馈开关")
        await inputPipeline?.setKnobFeedbackEnabled(enabled)
        await diagnosticsLog.log("旋钮 6×6 反馈：\(enabled ? "已开启" : "已关闭")", category: .config, level: .info)
        await refreshLogs()
    }

    public func setInputListenerRunning(_ running: Bool) async {
        guard let pipeline = inputPipeline else { return }
        if !running {
            await pipeline.stop()
            isInputListenerRunning = false
            learningControl = nil
            syncTriggerKeySuppression()
            statusMessage = "后台输入监听已停止。"
            return
        }
        refreshPermissions()
        guard isInputMonitoringAuthorized else {
            statusMessage = "尚未获得输入监控权限，无法启动后台监听。"
            isInputListenerRunning = false
            syncTriggerKeySuppression()
            return
        }
        do {
            try await pipeline.start(transports: YogoTransport.allCases)
            isInputListenerRunning = true
            syncTriggerKeySuppression()
            statusMessage = "后台特殊键与旋钮监听已启动。"
            await diagnosticsLog.log("后台输入动作监听已启动", category: .actions, level: .info)
        } catch {
            isInputListenerRunning = false
            syncTriggerKeySuppression()
            statusMessage = error.localizedDescription
            await diagnosticsLog.log("启动后台输入监听失败：\(error.localizedDescription)", category: .actions, level: .error)
        }
    }

    public func beginLearningTrigger(for control: KeyboardControl) async {
        guard isInputListenerRunning else {
            statusMessage = "请先启动后台输入监听，再按下已映射为 F16–F20 / F13–F24（或兼容旧版小键盘 / PrtSc / Insert / Menu）的目标控件。"
            return
        }
        learningControl = control
        await inputPipeline?.beginLearning(for: control)
        statusMessage = "正在学习 \(Self.controlLabel(control))，请按下键盘上已映射的 F16–F20 / F13–F24（或兼容旧版小键盘）控件…"
    }

    public func cancelLearningTrigger() async {
        learningControl = nil
        await inputPipeline?.cancelLearning()
        statusMessage = "已取消触发键学习。"
    }

    public func saveGestureRule(
        control: KeyboardControl,
        gesture: KeyGesture,
        action: KeyboardAction,
        scope: ActionScope = .global,
        sceneID: String? = nil
    ) async {
        let targetSceneID = sceneID ?? configuration.defaultSceneID
        guard let idx = configuration.scenes.firstIndex(where: { $0.id == targetSceneID }) else {
            statusMessage = "目标场景不存在：\(targetSceneID)"
            return
        }
        var updated = configuration
        var rules = updated.scenes[idx].actionRules.filter {
            !($0.control == control && $0.gesture == gesture && $0.scope == scope && $0.priority == 0)
        }
        rules.append(GestureActionRule(control: control, gesture: gesture, scope: scope, action: action))
        updated.scenes[idx].actionRules = rules
        do {
            let validated = try YogoConfiguration(
                preferences: updated.preferences,
                triggers: updated.triggers,
                animations: updated.animations,
                scenes: updated.scenes,
                defaultSceneID: updated.defaultSceneID
            )
            configuration = validated
            persistConfiguration(context: "保存动作规则")
            await inputPipeline?.updateConfiguration(validated)
            statusMessage = "已保存 \(Self.controlLabel(control)) · \(gesture.label) 规则。"
            await diagnosticsLog.log("保存动作规则：\(Self.controlLabel(control)) \(gesture.label)", category: .actions, level: .info)
        } catch {
            statusMessage = error.localizedDescription
        }
        await refreshLogs()
    }

    public func removeGestureRule(id: UUID, fromSceneID sceneID: String? = nil) async {
        let targetSceneID = sceneID ?? configuration.defaultSceneID
        guard let idx = configuration.scenes.firstIndex(where: { $0.id == targetSceneID }) else { return }
        var updated = configuration
        updated.scenes[idx].actionRules.removeAll { $0.id == id }
        do {
            let validated = try YogoConfiguration(
                preferences: updated.preferences,
                triggers: updated.triggers,
                animations: updated.animations,
                scenes: updated.scenes,
                defaultSceneID: updated.defaultSceneID
            )
            configuration = validated
            persistConfiguration(context: "删除动作规则")
            await inputPipeline?.updateConfiguration(validated)
            statusMessage = "已移除动作规则。"
        } catch {
            statusMessage = error.localizedDescription
        }
        await refreshLogs()
    }

    public func removeTrigger(for control: KeyboardControl) async {
        var updated = configuration
        updated.triggers.removeAll { $0.control == control }
        do {
            let validated = try YogoConfiguration(
                preferences: updated.preferences,
                triggers: updated.triggers,
                animations: updated.animations,
                scenes: updated.scenes,
                defaultSceneID: updated.defaultSceneID
            )
            configuration = validated
            persistConfiguration(context: "移除触发键绑定")
            await inputPipeline?.updateConfiguration(validated)
            syncTriggerKeySuppression()
            statusMessage = "已移除 \(Self.controlLabel(control)) 的触发键绑定。"
        } catch {
            statusMessage = error.localizedDescription
        }
        await refreshLogs()
    }

    public func activateManualScene(identifier: String?) async {
        manualSceneID = identifier
        updateActiveSceneName()
        await syncActiveSceneAmbientLayer(force: true)
        statusMessage = identifier == nil ? "已恢复按前台应用自动切换场景。" : "已切换场景：\(activeSceneName)"
        await diagnosticsLog.log("切换活动场景：\(activeSceneName)", category: .actions, level: .info)
        await refreshLogs()
    }

    public func ensureSampleCodingScene() async {
        let codingID = "coding"
        guard !configuration.scenes.contains(where: { $0.id == codingID }) else {
            statusMessage = "“编码场景”已存在。"
            return
        }
        var updated = configuration
        let codingScene = SceneProfile(
            id: codingID,
            name: "编码场景",
            appBundleIdentifiers: [
                "com.openai.codex",
                "com.google.antigravity",
                "com.google.antigravity-ide"
            ]
        )
        updated.scenes.append(codingScene)
        do {
            let validated = try YogoConfiguration(
                preferences: updated.preferences,
                triggers: updated.triggers,
                animations: updated.animations,
                scenes: updated.scenes,
                defaultSceneID: updated.defaultSceneID
            )
            configuration = validated
            persistConfiguration(context: "创建编码场景")
            await inputPipeline?.updateConfiguration(validated)
            updateActiveSceneName()
            statusMessage = "已添加“编码场景”（自动匹配 Codex / Antigravity / IDE）。"
            await diagnosticsLog.log("已创建示例编码场景", category: .config, level: .info)
        } catch {
            statusMessage = error.localizedDescription
        }
        await refreshLogs()
    }

    public func simulateGesture(control: KeyboardControl, gesture: KeyGesture) async {
        await inputPipeline?.triggerSimulatedGesture(control: control, gesture: gesture)
        await refreshLogs()
    }

    public func simulateKnobFeedback(_ kind: KnobFeedbackKind) async {
        await inputPipeline?.emitKnobFeedback(kind)
        statusMessage = "已触发旋钮 6×6 点阵反馈模拟（0.5s 自动恢复）。"
        await refreshLogs()
    }

    public func pickApplicationBundleID() -> (name: String, bundleID: String)? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = "选择要启动的应用"
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url),
              let bundleID = bundle.bundleIdentifier else { return nil }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return (name, bundleID)
    }

    public func pickPathForAction() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        panel.title = "选择要快速打开的文件夹或文件"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return SystemPathFormatter.abbreviateHome(url.path)
    }

    public var currentAnimationFPSDescription: String {
        switch selectedTransport {
        case .wired:
            return "有线 USB：最高 30 FPS 流畅动画"
        case .wireless:
            if wirelessSmoothnessTier == .adaptive {
                if let adaptive = engineStatus.wirelessAdaptive {
                    return "2.4G 自适应（6–20 FPS）：当前 \(Int(adaptive.effectiveFPS.rounded())) FPS · \(adaptive.loadState.label)"
                } else {
                    return "2.4G 自适应：轻载最高 20 FPS，打字或高负载自动降至 6 FPS 保同步防卡键"
                }
            } else {
                let pixelCap = Int(wirelessSmoothnessTier.maxFPS(includesBacklight: false))
                let blCap = Int(wirelessSmoothnessTier.maxFPS(includesBacklight: true))
                return "2.4G \(wirelessSmoothnessTier.shortLabel)档：纯点阵最高 \(pixelCap) FPS，含背光最高 \(blCap) FPS"
            }
        }
    }

    public static func controlLabel(_ control: KeyboardControl) -> String {
        switch control {
        case .sideUpper: "上侧键"
        case .sideLower: "下侧键"
        case .rotaryPress: "旋钮按压"
        case .rotaryClockwise: "旋钮顺时针"
        case .rotaryCounterclockwise: "旋钮逆时针"
        case .key(let usage): String(format: "按键 0x%02X", usage)
        }
    }

    public static func actionLabel(_ action: KeyboardAction) -> String {
        switch action {
        case .openApplication(let bundleID):
            switch bundleID {
            case "com.openai.codex": return "打开 Codex"
            case "com.google.antigravity": return "打开 Antigravity"
            case "com.google.antigravity-ide": return "打开 Antigravity IDE"
            default: return "打开 \(bundleID)"
            }
        case .shortcut(let keyCode, let modifiers):
            return "快捷键 \(MacKeyCodeCatalog.formatShortcut(keyCode: keyCode, modifiers: modifiers))"
        case .switchScene(let id):
            return "切换场景：\(id)"
        case .adjustDotMatrixBrightness(let delta):
            let percent = Int((delta * 100.0).rounded())
            return percent >= 0 ? "点阵亮度 +\(percent)%" : "点阵亮度 \(percent)%"
        case .systemCommand(let command):
            return command.label
        case .openPath(let path):
            return "打开路径：\(SystemPathFormatter.abbreviateHome(path))"
        }
    }

    // MARK: - M3 AI Event Center, Dual Hooks & Knob Routing

    public func setEnableAIMonitoring(_ enabled: Bool) async {
        configuration.preferences.enableAIMonitoring = enabled
        enableAIMonitoring = enabled
        persistConfiguration(context: "保存 AI 状态监测开关")
        if let aiMonitorService {
            let snapshot = await aiMonitorService.updatePreferences(enableAIMonitoring: enabled)
            await applyAISnapshot(snapshot)
        }
        statusMessage = enabled ? "已开启 AI 状态监测。" : "已关闭 AI 状态监测，灯效将交回场景/原厂。"
        await diagnosticsLog.log("AI 状态监测：\(enabled ? "已开启" : "已关闭")", category: .config, level: .info)
        await refreshLogs()
    }

    public func setEnableMultiTaskDashboard(_ enabled: Bool) async {
        configuration.preferences.enableMultiTaskDashboard = enabled
        enableMultiTaskDashboard = enabled
        persistConfiguration(context: "保存 6×6 多任务看板开关")
        if let aiMonitorService {
            let snapshot = await aiMonitorService.updatePreferences(enableMultiTaskDashboard: enabled)
            await applyAISnapshot(snapshot)
        }
        statusMessage = enabled ? "已启用 6×6 多任务看板模式。" : "已切换为单任务主提醒模式。"
        await diagnosticsLog.log("6×6 多任务看板：\(enabled ? "已启用" : "单任务模式")", category: .config, level: .info)
        await refreshLogs()
    }

    public func completeOnboarding() {
        guard !hasCompletedOnboarding || !configuration.preferences.hasCompletedOnboarding else { return }
        configuration.preferences.hasCompletedOnboarding = true
        hasCompletedOnboarding = true
        persistConfiguration(context: "保存首次引导完成状态")
    }

    public func setKeyboardVisualStyle(_ style: KeyboardVisualStyle) {
        guard keyboardVisualStyle != style || configuration.preferences.keyboardVisualStyle != style else { return }
        configuration.preferences.keyboardVisualStyle = style
        keyboardVisualStyle = style
        persistConfiguration(context: "保存全局实景键盘设置")
    }

    public func setEnable3DDotMatrixCloseUp(_ enabled: Bool) {
        guard enable3DDotMatrixCloseUp != enabled || configuration.preferences.enable3DDotMatrixCloseUp != enabled else { return }
        configuration.preferences.enable3DDotMatrixCloseUp = enabled
        enable3DDotMatrixCloseUp = enabled
        persistConfiguration(context: "保存长虹玻璃特写开关")
    }

    public func setAllowKnobLongPressConfirmation(_ enabled: Bool) async {
        configuration.preferences.allowKnobLongPressConfirmation = enabled
        allowKnobLongPressConfirmation = enabled
        syncKnobAIConfigLock()
        persistConfiguration(context: "保存旋钮长按确认开关")
        statusMessage = enabled
            ? "已开启旋钮长按确认（仅前台已是 Codex / Antigravity 窗口时生效）。"
            : "已关闭旋钮长按确认。"
        await diagnosticsLog.log("旋钮长按确认：\(enabled ? "已开启" : "已关闭")", category: .config, level: .info)
        await refreshLogs()
    }

    public func setAILightingStyle(_ style: AILightingStyleConfig) async {
        configuration.preferences.aiLightingStyle = style
        aiLightingStyle = style
        persistConfiguration(context: "保存 AI 动效与样式自定义")
        if let aiMonitorService {
            let snapshot = await aiMonitorService.updatePreferences(
                aiLightingStyle: style,
                customAnimations: customAnimationLookup()
            )
            await applyAISnapshot(snapshot)
        }
        if isAIStyleHardwarePreviewActive, let params = activeAIStylePreviewParams {
            await startOrUpdateAIStyleHardwarePreview(
                source: params.source,
                state: params.state,
                focusIndex: params.focusIndex
            )
        }
        statusMessage = "已更新 AI 动效样式（布局：\(style.matrixLayout.label)）。"
        await diagnosticsLog.log(
            "更新 AI 动效样式：layout=\(style.matrixLayout.rawValue), work=\(style.workingAnimation.rawValue), alert=\(style.alertAnimation.rawValue), complete=\(style.completionEffect.rawValue)",
            category: .config,
            level: .info
        )
        await refreshLogs()
    }

    public func resetAILightingStyle() async {
        await setAILightingStyle(.default)
        statusMessage = "已恢复默认 AI 动效与配色方案。"
    }

    private func customAnimationLookup() -> [UUID: LightingAnimation] {
        Dictionary(uniqueKeysWithValues: configuration.animations.map { ($0.id, $0.animation) })
    }

    private func syncAILightingCustomAnimations() async {
        aiLightingStyle = configuration.preferences.aiLightingStyle
        if let aiMonitorService {
            let snapshot = await aiMonitorService.updatePreferences(
                aiLightingStyle: aiLightingStyle,
                customAnimations: customAnimationLookup()
            )
            await applyAISnapshot(snapshot)
        }
    }

    public func refreshHookStatus() {
        hookStatus = hookConfigManager.status()
    }

    public func enableAGYHook() async {
        do {
            try hookConfigManager.enableAGY()
            refreshHookStatus()
            statusMessage = "已启用并升级 Antigravity Hook（已完整保留 orca-status）。"
            await diagnosticsLog.log("已启用 AGY yogo-control Hook", category: .app, level: .info)
        } catch {
            refreshHookStatus()
            statusMessage = "启用 AGY Hook 失败：\(error.localizedDescription)"
            await diagnosticsLog.log("启用 AGY Hook 失败：\(error.localizedDescription)", category: .app, level: .error)
        }
        await refreshLogs()
    }

    public func disableAGYHook() async {
        do {
            try hookConfigManager.disableAGY()
            refreshHookStatus()
            statusMessage = "已停用 Antigravity yogo-control Hook（orca-status 保持不变）。"
            await diagnosticsLog.log("已停用 AGY yogo-control Hook", category: .app, level: .info)
        } catch {
            refreshHookStatus()
            statusMessage = "停用 AGY Hook 失败：\(error.localizedDescription)"
            await diagnosticsLog.log("停用 AGY Hook 失败：\(error.localizedDescription)", category: .app, level: .error)
        }
        await refreshLogs()
    }

    public func uninstallAGYHook() async {
        do {
            try hookConfigManager.uninstallAGY()
            refreshHookStatus()
            statusMessage = "已安全卸载 Antigravity yogo-control Hook（orca-status 保持不变）。"
            await diagnosticsLog.log("已安全卸载 AGY yogo-control Hook", category: .app, level: .info)
        } catch {
            refreshHookStatus()
            statusMessage = "卸载 AGY Hook 失败：\(error.localizedDescription)"
            await diagnosticsLog.log("卸载 AGY Hook 失败：\(error.localizedDescription)", category: .app, level: .error)
        }
        await refreshLogs()
    }

    public func enableCodexHook() async {
        do {
            try hookConfigManager.enableCodex()
            refreshHookStatus()
            statusMessage = "已启用 Codex Hook（已备份并完整保留 Orca / Memmy 条目）。"
            await diagnosticsLog.log("已启用 Codex yogopulse-cli event Hook", category: .app, level: .info)
        } catch {
            refreshHookStatus()
            statusMessage = "启用 Codex Hook 失败：\(error.localizedDescription)"
            await diagnosticsLog.log("启用 Codex Hook 失败：\(error.localizedDescription)", category: .app, level: .error)
        }
        await refreshLogs()
    }

    public func uninstallCodexHook() async {
        do {
            try hookConfigManager.uninstallCodex()
            refreshHookStatus()
            statusMessage = "已安全卸载 Codex yogopulse-cli event Hook（Orca / Memmy 条目保持不变）。"
            await diagnosticsLog.log("已安全卸载 Codex yogopulse-cli event Hook", category: .app, level: .info)
        } catch {
            refreshHookStatus()
            statusMessage = "卸载 Codex Hook 失败：\(error.localizedDescription)"
            await diagnosticsLog.log("卸载 Codex Hook 失败：\(error.localizedDescription)", category: .app, level: .error)
        }
        await refreshLogs()
    }

    public func focusAITask(_ taskID: AITaskID) async {
        guard let aiMonitorService else { return }
        let snapshot = await aiMonitorService.focusTask(taskID)
        await applyAISnapshot(snapshot)
        statusMessage = "已将 AI 看板焦点切换至：\(taskID.identifier)"
    }

    public func cycleAIFocus(clockwise: Bool) async {
        guard let aiMonitorService else { return }
        let snapshot = await aiMonitorService.cycleFocus(clockwise: clockwise)
        await applyAISnapshot(snapshot)
        if let focused = snapshot.focusedTask {
            statusMessage = "当前 AI 焦点：\(Self.aiTaskSummary(focused))"
        }
    }

    public func activateFocusedAIWindow() async {
        guard let target = aiSnapshot.focusedTask ?? aiSnapshot.prominentTask else { return }
        await acknowledgeAITask(target.task)
        guard target.task.source != .custom else {
            statusMessage = "自定义任务无绑定应用窗口，已完成消警。"
            return
        }
        let executor = MacOSSystemActionExecutor(
            sceneSwitchHandler: { [weak self] sceneID in
                await self?.activateManualScene(identifier: sceneID)
            },
            brightnessAdjustHandler: { [weak self] delta in
                await self?.adjustDotMatrixBrightness(delta: delta, showFeedback: true)
            }
        )
        do {
            try await executor.activateAIApplication(for: target.task.source)
            statusMessage = "已消警并切换至 \(Self.aiSourceLabel(target.task.source))。"
        } catch {
            statusMessage = "跳转 AI 窗口失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func acknowledgeAITask(_ taskID: AITaskID) async {
        guard let aiMonitorService else { return }
        if let acked = await aiMonitorService.acknowledge(taskID: taskID) {
            let snapshot = await aiMonitorService.snapshot()
            await applyAISnapshot(snapshot)
            statusMessage = "已消警：\(Self.aiTaskSummary(acked))"
            await diagnosticsLog.log("手动消警 AI 任务：\(acked.task.identifier)", category: .app, level: .info)
            await refreshLogs()
        }
    }

    public func silenceCurrentAIAlert() async {
        guard let aiMonitorService else { return }
        let dismissed = await aiMonitorService.acknowledgeAlertForDoublePress()
        let snapshot = await aiMonitorService.snapshot()
        await applyAISnapshot(snapshot)
        if let dismissed {
            statusMessage = "已静默消警：\(Self.aiTaskSummary(dismissed))"
            await diagnosticsLog.log("静默消警 AI 任务：\(dismissed.task.identifier)", category: .app, level: .info)
        } else {
            statusMessage = "当前无活动 AI 提醒。"
        }
        await refreshLogs()
    }

    public func startOrUpdateAIStyleHardwarePreview(
        source: AIEventSource,
        state: AITaskState,
        focusIndex: Int
    ) async {
        guard availableTransports.contains(selectedTransport) else {
            isAIStyleHardwarePreviewActive = false
            activeAIStylePreviewParams = nil
            statusMessage = "当前未检测到在线的 ATK YOGO 75 PRO，无法同步预览到实机。"
            return
        }
        if isLightingStreamingPaused {
            await setLightingStreamingPaused(false)
        }
        let now = Date()
        let sample = AIStylePreviewSample.build(
            source: source,
            state: state,
            focusIndex: focusIndex,
            layout: aiLightingStyle.matrixLayout,
            now: now
        )
        guard let animation = try? AIMultiTaskMatrixRenderer.animation(
            tasks: sample.tasks,
            focusedTaskID: sample.focusedTaskID,
            acknowledgedEventIDs: [:],
            style: aiLightingStyle
        ) else {
            await stopAIStyleHardwarePreview()
            return
        }
        let content: LightingContent = animation.keyframes.count == 1
            ? .staticFrame(animation.keyframes[0].frame)
            : .animation(animation, framesPerSecond: AIMultiTaskMatrixRenderer.recommendedAnimationFPS(for: aiLightingStyle))
        let wasActive = isAIStyleHardwarePreviewActive
        activeAIStylePreviewParams = (source, state, sample.focusedIndex)
        isAIStyleHardwarePreviewActive = true
        await lightingEngine.upsertLayer(
            EngineLayerSpec(
                id: Self.aiStylePreviewLayerID,
                priority: .manualPreview,
                content: content,
                startedAt: now
            ),
            forceRefresh: true
        )
        if !wasActive {
            statusMessage = "已开启 AI 样式实机预览（与左侧画板 1:1 同步）。"
            await diagnosticsLog.log(
                "开启 AI 样式实机预览：layout=\(aiLightingStyle.matrixLayout.rawValue), source=\(source.rawValue), state=\(state.rawValue)",
                category: .app,
                level: .info,
                timestamp: now
            )
            await refreshLogs()
        }
    }

    public func stopAIStyleHardwarePreview() async {
        let wasActive = isAIStyleHardwarePreviewActive
        isAIStyleHardwarePreviewActive = false
        activeAIStylePreviewParams = nil
        await lightingEngine.removeLayer(id: Self.aiStylePreviewLayerID)
        if wasActive {
            statusMessage = "已关闭 AI 样式实机预览。"
            await diagnosticsLog.log("关闭 AI 样式实机预览", category: .app, level: .info)
            await refreshLogs()
        }
    }

    public func injectSimulatedAITask(source: AIEventSource, state: AITaskState) async {
        guard let aiMonitorService else { return }
        let now = Date()
        let event = AIEvent(
            id: "sim-\(source.rawValue)-\(state.rawValue)-\(UUID().uuidString)",
            task: AITaskID(source: source, identifier: "sim-\(source.rawValue)-\(state.rawValue)"),
            state: state,
            occurredAt: now,
            title: "离线模拟 \(Self.aiSourceLabel(source))"
        )
        let snapshot = await aiMonitorService.injectSyntheticEvent(event)
        await applyAISnapshot(snapshot)
        statusMessage = "已注入离线模拟 AI 状态：\(Self.aiSourceLabel(source)) · \(Self.aiStateLabel(state))"
        await diagnosticsLog.log(
            "注入离线模拟 AI 任务：\(source.rawValue) (\(state.rawValue))",
            category: .app,
            level: .info,
            timestamp: now
        )
        await refreshLogs()
    }

    public func injectDualSourceLinkageDemo() async {
        guard let aiMonitorService else { return }
        let now = Date()
        let codexEvent = AIEvent(
            id: "sim-codex-awaitingUser-\(UUID().uuidString)",
            task: AITaskID(source: .codex, identifier: "sim-codex-awaitingUser"),
            state: .awaitingUser,
            occurredAt: now,
            title: "模拟联测 Codex 等待确认"
        )
        let agyEvent = AIEvent(
            id: "sim-antigravity-working-\(UUID().uuidString)",
            task: AITaskID(source: .antigravity, identifier: "sim-antigravity-working"),
            state: .working,
            occurredAt: now,
            title: "模拟联测 Antigravity 进行中"
        )
        _ = await aiMonitorService.injectSyntheticEvent(codexEvent)
        let snapshot = await aiMonitorService.injectSyntheticEvent(agyEvent)
        await applyAISnapshot(snapshot)
        statusMessage = "已注入双源联测任务：第1行 Codex（紫·等待确认），第2行 AGY（蓝·进行中）"
        await diagnosticsLog.log(
            "注入双源联测离线模拟任务：codex (awaitingUser) + antigravity (working)",
            category: .app,
            level: .info,
            timestamp: now
        )
        await refreshLogs()
    }

    public func clearSimulatedAITasks() async {
        if isAIStyleHardwarePreviewActive {
            await stopAIStyleHardwarePreview()
        }
        guard let aiMonitorService else { return }
        let snapshot = await aiMonitorService.clearSyntheticTasks()
        await applyAISnapshot(snapshot)
        statusMessage = "已清除全部离线模拟任务"
        await diagnosticsLog.log(
            "清除全部离线模拟 AI 任务",
            category: .app,
            level: .info
        )
        await refreshLogs()
    }

    public func previewCompletionBacklight(style: AIMultiTaskMatrixRenderer.AICompletionBacklightStyle) async {
        switch style {
        case .rightToLeftRipple:
            await injectSimulatedAITask(source: .antigravity, state: .completed)
            statusMessage = "已触发完成灯效：右→左青绿色波纹（点阵屏位置扫过）"
        case .doublePulse:
            guard let anim = try? AIMultiTaskMatrixRenderer.completionBacklightAnimation(style: .doublePulse) else {
                statusMessage = "生成备选青绿双呼吸灯效失败"
                return
            }
            let now = Date()
            await lightingEngine.upsertLayer(
                EngineLayerSpec(
                    id: "verify.completionDoublePulse",
                    priority: .aiCompletion,
                    content: .animation(anim, framesPerSecond: 30.0),
                    expiresAt: now.addingTimeInterval(anim.duration + 0.05),
                    startedAt: now
                ),
                forceRefresh: true
            )
            statusMessage = "已触发备选完成灯效：全键盘快速呼吸两次青绿色"
            await diagnosticsLog.log(
                "预览备选完成灯效：doublePulse",
                category: .app,
                level: .info,
                timestamp: now
            )
            await refreshLogs()
        }
    }

    public static func aiSourceLabel(_ source: AIEventSource) -> String {
        switch source {
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .custom: "自定义"
        }
    }

    public static func aiStateLabel(_ state: AITaskState) -> String {
        switch state {
        case .working: "进行中"
        case .awaitingUser: "等待确认"
        case .failed: "失败/异常"
        case .completed: "已完成"
        case .cancelled: "已取消"
        }
    }

    public static func aiTaskSummary(_ event: AIEvent) -> String {
        "\(aiSourceLabel(event.task.source)) · \(aiStateLabel(event.state))（\(event.task.identifier)）"
    }

    public static func agyHookStateLabel(_ state: HookInstallState) -> String {
        switch state {
        case .notInstalled: "未安装"
        case .probeInstalled: "探针版（待升级）"
        case .enabled: "已启用"
        case .disabled: "已停用"
        case .missingConfigFile: "配置文件缺失"
        }
    }

    public static func codexHookStateLabel(_ state: CodexHookInstallState) -> String {
        switch state {
        case .notInstalled: "未安装"
        case .enabled: "已启用（10/10）"
        case .pendingTrust(let trusted, let installed): "待 Codex 信任（\(trusted)/\(installed)）"
        case .partial(let installedCount, let expectedCount): "部分安装（\(installedCount)/\(expectedCount)）"
        case .missingConfigFile: "配置文件缺失"
        }
    }

    public var hookSummaryText: String {
        "AGY \(Self.agyHookStateLabel(hookStatus.agy.state)) · Codex \(Self.codexHookStateLabel(hookStatus.codex.state))"
    }

    public func prepareForTermination() async {
        guard !isPreparedForTermination else { return }
        isPreparedForTermination = true

        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }

        triggerHighlightClearTask?.cancel()
        triggerHighlightClearTask = nil
        onboardDebounceTask?.cancel()
        onboardDebounceTask = nil
        cancelBatteryPolling(clearCache: false)
        batteryCooldownTask?.cancel()
        batteryCooldownTask = nil
        statusObservationTask?.cancel()
        autoFallbackTask?.cancel()
        autoFallbackTask = nil
        autoSwitchTarget = nil
        manualTransportOverride = nil
        wiredMarkedUnhealthy = false
        statusObservationTask = nil
        aiSnapshotObservationTask?.cancel()
        aiSnapshotObservationTask = nil
        inputMethodObservationTask?.cancel()
        inputMethodObservationTask = nil

        await inputPipeline?.stop()
        isInputListenerRunning = false
        triggerKeySuppressor.stop()
        isTriggerKeySuppressionActive = false
        isBrightnessShortcutActive = false

        await inputMethodService?.stop()
        await aiMonitorService?.stop()
        await lightingEngine.stop()
        await diagnosticsLog.log("YogoPulse 准备退出，已完成 HID 清理", category: .app, level: .info)
        await refreshLogs()
    }

    // MARK: - M4 Multi-Animation Library, 84-Key Scanner & Input Method Indicator

    public func bindSceneAmbientAnimation(sceneID: String, animationID: UUID?) async {
        guard let idx = configuration.scenes.firstIndex(where: { $0.id == sceneID }) else {
            statusMessage = "目标场景不存在：\(sceneID)"
            return
        }
        var updated = configuration
        updated.scenes[idx].ambientAnimationID = animationID
        do {
            let validated = try YogoConfiguration(
                preferences: updated.preferences,
                triggers: updated.triggers,
                animations: updated.animations,
                scenes: updated.scenes,
                defaultSceneID: updated.defaultSceneID
            )
            configuration = validated
            persistConfiguration(context: "绑定场景常驻动画")
            await inputPipeline?.updateConfiguration(validated)
            await syncActiveSceneAmbientLayer(force: true)
            if let animationID, let saved = configuration.animations.first(where: { $0.id == animationID }) {
                statusMessage = "已将「\(saved.animation.name)」设为场景「\(updated.scenes[idx].name)」的常驻动画。"
            } else {
                statusMessage = "已清除场景「\(updated.scenes[idx].name)」的常驻动画。"
            }
            await diagnosticsLog.log(statusMessage ?? "更新场景常驻动画", category: .config, level: .info)
        } catch {
            statusMessage = "绑定场景常驻动画失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func saveBuiltInPresetToLibrary(_ preset: LightingBuiltInPresets.BuiltInPreset) async {
        do {
            var library = try LightingLibrary(configuration: configuration)
            let targetName = uniqueLibraryName(basedOn: preset.animation.name, in: library)
            let prepared = try LightingAnimation(
                name: targetName,
                duration: preset.animation.duration,
                loops: preset.animation.loops,
                interpolation: preset.animation.interpolation,
                keyframes: preset.animation.keyframes.map { LightingKeyframe(id: UUID(), time: $0.time, frame: $0.frame) }
            )
            let saved = try library.create(animation: prepared)
            let validated = try library.applying(to: configuration)
            configuration = validated
            persistConfiguration(context: "保存内置动画到素材库")
            await inputPipeline?.updateConfiguration(validated)
            await syncAILightingCustomAnimations()
            statusMessage = "已将内置作品「\(saved.animation.name)」存入素材库。"
            await diagnosticsLog.log("存入内置预设：\(saved.animation.name)", category: .lighting, level: .info)
        } catch {
            statusMessage = "存入素材库失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func bindLibraryAnimation(_ animationID: UUID?, to slot: AIAnimationSlot) async {
        var updated = aiLightingStyle
        updated.setCustomAnimationID(animationID, for: slot)
        await setAILightingStyle(updated)
        if let animationID,
           let saved = configuration.animations.first(where: { $0.id == animationID }) {
            statusMessage = "已将「\(saved.animation.name)」绑定为 AI「\(slot.label)」动效。"
        } else {
            statusMessage = "已恢复 AI「\(slot.label)」为内置默认渲染。"
        }
    }

    private func uniqueLibraryName(basedOn rawName: String, in library: LightingLibrary) -> String {
        let base = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = Set(library.items.map { $0.animation.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        if !existing.contains(base.lowercased()) {
            return base
        }
        var number = 2
        while true {
            let candidate = "\(base) \(number)"
            if !existing.contains(candidate.lowercased()) {
                return candidate
            }
            number += 1
        }
    }

    public func createCustomAnimation(name: String, includeBacklight: Bool) async {
        do {
            let template = try LightingBuiltInPresets.makeStarterTemplate(
                name: name,
                includeBacklight: includeBacklight
            )
            var library = try LightingLibrary(configuration: configuration)
            let saved = try library.create(animation: template)
            let validated = try library.applying(to: configuration)
            configuration = validated
            persistConfiguration(context: "新建自定义动画")
            await inputPipeline?.updateConfiguration(validated)
            await syncAILightingCustomAnimations()
            statusMessage = "已新建动画作品「\(saved.animation.name)」。"
            await diagnosticsLog.log("新建动画作品：\(saved.animation.name)", category: .lighting, level: .info)
        } catch {
            statusMessage = "新建作品失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func duplicateLibraryAnimation(id: UUID) async {
        do {
            var library = try LightingLibrary(configuration: configuration)
            let copy = try library.duplicate(id: id)
            let validated = try library.applying(to: configuration)
            configuration = validated
            persistConfiguration(context: "复制动画作品")
            await inputPipeline?.updateConfiguration(validated)
            await syncAILightingCustomAnimations()
            statusMessage = "已复制生成独立作品「\(copy.animation.name)」（新 ID）。"
            await diagnosticsLog.log("复制动画作品：\(copy.animation.name)", category: .lighting, level: .info)
        } catch {
            statusMessage = "复制作品失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func renameLibraryAnimation(id: UUID, to newName: String) async {
        do {
            var library = try LightingLibrary(configuration: configuration)
            let updatedItem = try library.rename(id: id, to: newName)
            let validated = try library.applying(to: configuration)
            configuration = validated
            persistConfiguration(context: "重命名动画作品")
            await inputPipeline?.updateConfiguration(validated)
            await syncAILightingCustomAnimations()
            statusMessage = "已重命名为「\(updatedItem.animation.name)」。"
            await diagnosticsLog.log("重命名动画作品：\(updatedItem.animation.name)", category: .lighting, level: .info)
        } catch {
            statusMessage = "重命名失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func updateLibraryAnimation(id: UUID, animation: LightingAnimation) async {
        do {
            var library = try LightingLibrary(configuration: configuration)
            let updatedItem = try library.update(id: id, animation: animation)
            let validated = try library.applying(to: configuration)
            configuration = validated
            persistConfiguration(context: "保存动画编辑")
            await inputPipeline?.updateConfiguration(validated)
            await syncAILightingCustomAnimations()
            if activeSceneAmbientAnimationID == id {
                await syncActiveSceneAmbientLayer(force: true)
            }
            statusMessage = "已保存「\(updatedItem.animation.name)」的时间轴与画布改动。"
            await diagnosticsLog.log("保存动画作品编辑：\(updatedItem.animation.name)", category: .lighting, level: .info)
        } catch {
            statusMessage = "保存动画改动失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func createScene(name: String, appBundleIdentifiers: [String]) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            statusMessage = "场景名称不能为空。"
            return
        }
        let slug = "scene-\(Int(Date().timeIntervalSince1970))"
        var updated = configuration
        updated.scenes.append(SceneProfile(id: slug, name: trimmed, appBundleIdentifiers: appBundleIdentifiers))
        do {
            let validated = try YogoConfiguration(
                preferences: updated.preferences,
                triggers: updated.triggers,
                animations: updated.animations,
                scenes: updated.scenes,
                defaultSceneID: updated.defaultSceneID
            )
            configuration = validated
            persistConfiguration(context: "创建场景")
            await inputPipeline?.updateConfiguration(validated)
            updateActiveSceneName()
            statusMessage = "已创建场景「\(trimmed)」。"
        } catch {
            statusMessage = "创建场景失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func updateSceneAppBundles(sceneID: String, bundleIdentifiers: [String]) async {
        guard let idx = configuration.scenes.firstIndex(where: { $0.id == sceneID }) else { return }
        let cleaned = bundleIdentifiers
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var updated = configuration
        updated.scenes[idx].appBundleIdentifiers = cleaned
        do {
            let validated = try YogoConfiguration(
                preferences: updated.preferences,
                triggers: updated.triggers,
                animations: updated.animations,
                scenes: updated.scenes,
                defaultSceneID: updated.defaultSceneID
            )
            configuration = validated
            persistConfiguration(context: "更新场景匹配应用")
            await inputPipeline?.updateConfiguration(validated)
            updateActiveSceneName()
            statusMessage = "已更新场景「\(updated.scenes[idx].name)」的前台应用规则。"
        } catch {
            statusMessage = "更新场景匹配失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func deleteScene(id: String) async {
        guard id != configuration.defaultSceneID else {
            statusMessage = "默认场景不能删除。"
            return
        }
        guard let removed = configuration.scenes.first(where: { $0.id == id }) else { return }
        var updated = configuration
        updated.scenes.removeAll { $0.id == id }
        do {
            let validated = try YogoConfiguration(
                preferences: updated.preferences,
                triggers: updated.triggers,
                animations: updated.animations,
                scenes: updated.scenes,
                defaultSceneID: updated.defaultSceneID
            )
            configuration = validated
            if manualSceneID == id {
                manualSceneID = nil
            }
            persistConfiguration(context: "删除场景")
            await inputPipeline?.updateConfiguration(validated)
            updateActiveSceneName()
            await syncActiveSceneAmbientLayer(force: true)
            statusMessage = "已删除场景「\(removed.name)」。"
        } catch {
            statusMessage = "删除场景失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func deleteLibraryAnimation(id: UUID) async {
        let removedName = configuration.animations.first(where: { $0.id == id })?.animation.name ?? id.uuidString
        do {
            let outcome = try LightingLibrary.deleteAnimation(id: id, from: configuration)
            configuration = outcome.configuration
            persistConfiguration(context: "删除动画作品")
            await inputPipeline?.updateConfiguration(outcome.configuration)
            await syncAILightingCustomAnimations()
            await syncActiveSceneAmbientLayer(force: true)
            if outcome.clearedSceneIDs.isEmpty {
                statusMessage = "已删除动画作品「\(removedName)」。"
            } else {
                statusMessage = "已删除「\(removedName)」，并安全解除场景引用：\(outcome.clearedSceneIDs.joined(separator: "、"))。"
            }
            await diagnosticsLog.log(statusMessage ?? "删除动画作品", category: .lighting, level: .info)
        } catch {
            statusMessage = "删除作品失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func previewLibraryAnimation(
        _ animation: LightingAnimation,
        label: String? = nil,
        boundedDuration: TimeInterval = 8.0
    ) async {
        let now = Date()
        let includesBacklight = animation.keyframes.first?.frame.keys != nil
        let maxFPS = selectedTransport.maxAnimationFPS(
            includesBacklight: includesBacklight,
            wirelessTier: wirelessSmoothnessTier
        )
        let content: LightingContent
        if animation.keyframes.count == 1, let onlyFrame = animation.keyframes.first?.frame {
            content = .staticFrame(onlyFrame)
        } else {
            let fps = min(20.0, maxFPS)
            content = .animation(animation, framesPerSecond: fps)
        }
        let expiresAt: Date
        if animation.loops {
            // Snap looping previews to an exact integer number of full cycles so backlight
            // animations always finish cleanly at their all-black closing frame instead of cutting mid-wave.
            let cycleDuration = max(0.2, animation.duration)
            let fullCycles = max(1, Int((boundedDuration / cycleDuration).rounded()))
            expiresAt = now.addingTimeInterval(Double(fullCycles) * cycleDuration + 0.05)
        } else {
            expiresAt = now.addingTimeInterval(animation.duration + 0.1)
        }
        await lightingEngine.upsertLayer(
            EngineLayerSpec(
                id: Self.libraryPreviewLayerID,
                priority: .manualPreview,
                content: content,
                expiresAt: expiresAt,
                startedAt: now
            ),
            forceRefresh: true
        )
        var notes: [String] = []
        if selectedTransport == .wireless && includesBacklight {
            if wirelessSmoothnessTier == .adaptive {
                notes.append("2.4G 含背光自适应 3–6 FPS，打字或高负载自动让位防卡键")
            } else {
                notes.append("2.4G 含背光限幅 \(Int(maxFPS)) FPS，动画可能掉帧")
            }
        }
        if disturbancePolicy == .pixelsOnly && includesBacklight {
            notes.append("当前为「仅点阵」策略，背光通道未接管")
        }
        let suffix = notes.isEmpty ? "" : "（\(notes.joined(separator: "；"))）"
        let displayName = label ?? animation.name
        statusMessage = "正在预览「\(displayName)」\(suffix)"
        await diagnosticsLog.log("预览动画：\(displayName)\(suffix)", category: .lighting, level: .info, timestamp: now)
        await refreshLogs()
    }

    public func stopLibraryPreview() async {
        await lightingEngine.removeLayer(id: Self.libraryPreviewLayerID)
        statusMessage = "已停止素材库预览。"
        await refreshLogs()
    }

    public func exportLibraryItemJSON(id: UUID, to url: URL) async {
        do {
            let library = try LightingLibrary(configuration: configuration)
            let data = try library.exportItemJSON(id: id)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            statusMessage = "已导出单作品 JSON 至：\(url.path)"
            await diagnosticsLog.log("导出单作品 JSON：\(url.path)", category: .config, level: .info)
        } catch {
            statusMessage = "导出单作品失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func exportWholeLibraryJSON(to url: URL) async {
        do {
            let library = try LightingLibrary(configuration: configuration)
            let data = try library.exportLibraryJSON()
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            statusMessage = "已导出整库 JSON（\(library.items.count) 项）至：\(url.path)"
            await diagnosticsLog.log("导出整库 JSON：\(url.path)", category: .config, level: .info)
        } catch {
            statusMessage = "导出整库失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func importLibraryJSON(
        from url: URL,
        conflictPolicy: LightingImportConflictPolicy
    ) async {
        do {
            let data = try Data(contentsOf: url)
            var library = try LightingLibrary(configuration: configuration)
            let result = try library.importJSON(data, conflictPolicy: conflictPolicy)
            let validated = try library.applying(to: configuration)
            configuration = validated
            persistConfiguration(context: "导入动画 JSON")
            await inputPipeline?.updateConfiguration(validated)
            await syncAILightingCustomAnimations()
            await syncActiveSceneAmbientLayer(force: true)
            statusMessage = "导入成功：共 \(result.importedItems.count) 项（新 ID \(result.reassignedIDCount)、重命名 \(result.renamedCount)、覆盖 \(result.overwrittenCount)）。"
            await diagnosticsLog.log(statusMessage ?? "导入动画 JSON 成功", category: .config, level: .info)
        } catch {
            statusMessage = "导入失败（原库未改动）：\(error.localizedDescription)"
            await diagnosticsLog.log("导入动画 JSON 失败并已回滚：\(error.localizedDescription)", category: .config, level: .error)
        }
        await refreshLogs()
    }

    public func startKeyLayoutScan(mode: KeyLayoutScanMode) async {
        do {
            let anim = try KeyLayoutScanner.scanAnimation(mode: mode, transport: selectedTransport)
            let fps = KeyLayoutScanner.recommendedPlaybackFPS(for: selectedTransport)
            let now = Date()
            await lightingEngine.upsertLayer(
                EngineLayerSpec(
                    id: Self.keyScannerLayerID,
                    priority: .manualPreview,
                    content: anim.keyframes.count == 1 ? .staticFrame(anim.keyframes[0].frame) : .animation(anim, framesPerSecond: fps),
                    expiresAt: now.addingTimeInterval(anim.duration + 0.1),
                    startedAt: now
                ),
                forceRefresh: true
            )
            var warnings: [String] = []
            if disturbancePolicy == .pixelsOnly {
                warnings.append("当前为「仅点阵」策略，请切换 Plan A 或双通道后观察背光")
            }
            if selectedTransport == .wireless {
                warnings.append("2.4G 下限幅 3 FPS，已自动放宽单步驻留时长")
            }
            let summary = "正在执行：\(mode.label)（\(String(format: "%.1f", anim.duration))s，播完自动恢复）"
            activeScannerSummary = summary
            statusMessage = warnings.isEmpty ? summary : "\(summary) · \(warnings.joined(separator: "；"))"
            await diagnosticsLog.log("启动 84 键坐标核验：\(mode.rawValue)（\(selectedTransport.rawValue)）", category: .lighting, level: .info, timestamp: now)
        } catch {
            statusMessage = "启动扫灯失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func highlightSingleRow(_ row: Int) async {
        do {
            let frame = try KeyLayoutScanner.singleRowFrame(row: row)
            let now = Date()
            await lightingEngine.upsertLayer(
                EngineLayerSpec(
                    id: Self.keyScannerLayerID,
                    priority: .manualPreview,
                    content: .staticFrame(frame),
                    expiresAt: now.addingTimeInterval(10.0),
                    startedAt: now
                ),
                forceRefresh: true
            )
            let count = YogoKeyLayout.positions(inRow: row).count
            let summary = "单行高亮：Row \(row)（\(count) 键，10s 自动恢复）"
            activeScannerSummary = summary
            statusMessage = disturbancePolicy == .pixelsOnly
                ? "\(summary) · 当前为「仅点阵」策略，背光未接管"
                : summary
        } catch {
            statusMessage = "单行高亮失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func highlightSingleKey(_ index: Int) async {
        do {
            let frame = try KeyLayoutScanner.singleKeyFrame(index: index)
            let now = Date()
            await lightingEngine.upsertLayer(
                EngineLayerSpec(
                    id: Self.keyScannerLayerID,
                    priority: .manualPreview,
                    content: .staticFrame(frame),
                    expiresAt: now.addingTimeInterval(10.0),
                    startedAt: now
                ),
                forceRefresh: true
            )
            let desc: String
            if let pos = YogoKeyLayout.position(for: index) {
                desc = "#\(pos.index) · \(pos.label)（R\(pos.row), C\(pos.column)）"
            } else {
                desc = "#\(index)"
            }
            let summary = "单键高亮：\(desc)（10s 自动恢复）"
            activeScannerSummary = summary
            statusMessage = disturbancePolicy == .pixelsOnly
                ? "\(summary) · 当前为「仅点阵」策略，背光未接管"
                : summary
        } catch {
            statusMessage = "单键高亮失败：\(error.localizedDescription)"
        }
        await refreshLogs()
    }

    public func stopKeyLayoutScan() async {
        await lightingEngine.removeLayer(id: Self.keyScannerLayerID)
        activeScannerSummary = nil
        statusMessage = "已停止 84 键坐标核验并恢复灯效。"
        await refreshLogs()
    }

    public func setEnableInputMethodIndicator(_ enabled: Bool) async {
        configuration.preferences.enableInputMethodIndicator = enabled
        enableInputMethodIndicator = enabled
        persistConfiguration(context: "保存输入法指示开关")
        if let inputMethodService {
            let snap = await inputMethodService.updatePreferences(enabled: enabled)
            inputMethodSnapshot = snap
        }
        statusMessage = enabled ? "已开启 6×6 输入法「中/英」状态指示。" : "已关闭 6×6 输入法状态指示。"
        await diagnosticsLog.log("输入法指示开关：\(enabled ? "已开启" : "已关闭")", category: .config, level: .info)
        await refreshLogs()
    }

    public func setInputMethodIndicatorMode(_ mode: InputMethodIndicatorMode) async {
        configuration.preferences.inputMethodIndicatorMode = mode
        inputMethodIndicatorMode = mode
        persistConfiguration(context: "保存输入法显示模式")
        if let inputMethodService {
            let snap = await inputMethodService.updatePreferences(mode: mode)
            inputMethodSnapshot = snap
        }
        statusMessage = "已切换输入法指示模式：\(mode.label)"
        await diagnosticsLog.log("输入法显示模式：\(mode.rawValue)", category: .config, level: .info)
        await refreshLogs()
    }

    public func previewInputMethodIndicator(_ state: InputMethodState) async {
        await inputMethodService?.preview(state: state)
        statusMessage = "已预览输入法角标：「\(state.label)」（1.5s 自动恢复）。"
        await refreshLogs()
    }

    public func refreshInputMethodIndicator() async {
        if let snap = await inputMethodService?.refreshNow() {
            inputMethodSnapshot = snap
            statusMessage = "当前输入法：\(snap.state?.label ?? "未识别")（\(snap.descriptor?.sourceID ?? "未知")）"
        }
        await refreshLogs()
    }

    public var inputMethodSummaryText: String {
        guard enableInputMethodIndicator else { return "已关闭" }
        let stateText = inputMethodSnapshot.state?.label ?? "检测中"
        let modeText = inputMethodIndicatorMode == .transientOnSwitch ? "瞬时 1.5s" : "常驻"
        return "\(stateText)（\(modeText)）"
    }

    public func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    public var phaseDisplayText: String {
        Self.displayText(for: engineStatus.phase)
    }

    public static func displayText(for phase: LightingEnginePhase) -> String {
        switch phase {
        case .idle: "空闲（硬件原厂灯效）"
        case .active: "运行中（软件接管灯效）"
        case .recoveryPending: "待恢复（存在未还原快照）"
        case .suspendedForSleep: "已挂起（系统休眠）"
        case .error: "异常"
        }
    }

    public func setConsoleWindowVisible(_ visible: Bool) {
        guard isConsoleWindowVisible != visible else { return }
        isConsoleWindowVisible = visible
        let mirrorEnabled = isConsoleWindowVisible || isMenuBarPopoverVisible
        Task { [lightingEngine] in
            await lightingEngine.setLiveFrameMirrorEnabled(mirrorEnabled)
        }
    }

    public func setMenuBarPopoverVisible(_ visible: Bool) {
        guard isMenuBarPopoverVisible != visible else { return }
        isMenuBarPopoverVisible = visible
        let mirrorEnabled = isConsoleWindowVisible || isMenuBarPopoverVisible
        Task { [lightingEngine] in
            await lightingEngine.setLiveFrameMirrorEnabled(mirrorEnabled)
        }
        if visible && (!availableTransports.contains(selectedTransport) || engineStatus.phase == .error) {
            reconcileAutoTransport(forceRestart: true)
        }
    }

    // MARK: - Private Helpers

    private func applyEngineStatus(_ status: LightingEngineStatus) {
        let previousError = engineStatus.lastErrorMessage
        let previousPending = engineStatus.hasPendingRecovery
        let previousPhase = engineStatus.phase
        let previousSelected = selectedTransport
        let previousTransports = availableTransports
        let hadTransports = !previousTransports.isEmpty
        let transportSetChanged = Set(status.availableTransports) != Set(previousTransports)

        let wasSelectedOnline = previousTransports.contains(selectedTransport)
        engineStatus = status
        if enginePhase != status.phase {
            enginePhase = status.phase
        }
        if engineHasPendingRecovery != status.hasPendingRecovery {
            engineHasPendingRecovery = status.hasPendingRecovery
        }
        if availableTransports != status.availableTransports {
            availableTransports = status.availableTransports
        }
        if status.availableTransports.isEmpty {
            unsupportedATKDevices = DeviceTransportMonitor.detectedUnsupportedATKDevices()
        } else if !unsupportedATKDevices.isEmpty {
            unsupportedATKDevices = []
        }
        if selectedTransport != status.selectedTransport {
            selectedTransport = status.selectedTransport
        }
        if disturbancePolicy != status.policy {
            disturbancePolicy = status.policy
        }

        if transportSetChanged {
            manualTransportOverride = nil
            if !previousTransports.contains(.wired) && status.availableTransports.contains(.wired) {
                wiredMarkedUnhealthy = false
            }
        }
        if status.selectedTransport == .wired && status.phase == .error && status.availableTransports.contains(.wireless) {
            wiredMarkedUnhealthy = true
        }

        let isSelectedOnline = status.availableTransports.contains(status.selectedTransport)
        if !isSelectedOnline {
            cancelBatteryPolling(clearCache: true)
            if isAIStyleHardwarePreviewActive {
                isAIStyleHardwarePreviewActive = false
                activeAIStylePreviewParams = nil
                Task { [weak self] in
                    await self?.lightingEngine.removeLayer(id: Self.aiStylePreviewLayerID)
                }
            }
        } else if !wasSelectedOnline || batteryPollTask == nil {
            scheduleBatteryPolling(initialDelay: Self.batteryAttachDelay)
        }

        if hadTransports != !availableTransports.isEmpty {
            syncTriggerKeySuppression()
        }

        if transportSetChanged || status.selectedTransport != previousSelected || status.phase != previousPhase {
            reconcileAutoTransport(forceRestart: false)
        }

        if let snapshot = deviceSnapshot,
           snapshot.transport != status.selectedTransport || !status.availableTransports.contains(snapshot.transport) {
            deviceSnapshot = nil
        }

        if let errorMessage = status.lastErrorMessage {
            statusMessage = errorMessage
        } else if status.hasPendingRecovery && !previousPending {
            let transportLabel = status.pendingRecoveryTransport?.label ?? status.selectedTransport.label
            statusMessage = "检测到未完成的灯效恢复记录（\(transportLabel)）。"
        } else if previousError != nil || (previousPending && !status.hasPendingRecovery) {
            statusMessage = nil
        }

        let logSignature = EngineLogSignature(
            phase: status.phase,
            selectedTransport: status.selectedTransport,
            availableTransports: status.availableTransports,
            hasPendingRecovery: status.hasPendingRecovery,
            isStreamingPaused: status.isStreamingPaused,
            lastErrorMessage: status.lastErrorMessage,
            activePixelLayerID: status.activePixelLayerID,
            activeKeyLayerID: status.activeKeyLayerID
        )
        if logSignature != lastLoggedEngineSignature {
            lastLoggedEngineSignature = logSignature
            Task { [weak self] in
                await self?.refreshLogs()
            }
        }
    }

    private func reconcileAutoTransport(forceRestart: Bool = false) {
        guard !isPreparedForTermination else { return }
        let decision = WiredPreferredTransportPolicy.decide(
            selected: selectedTransport,
            available: availableTransports,
            manualOverride: manualTransportOverride,
            isWiredHealthy: !wiredMarkedUnhealthy
        )
        switch decision {
        case .keepCurrent:
            autoFallbackTask?.cancel()
            autoFallbackTask = nil
            autoSwitchTarget = nil

        case .probeAndSwitch(let target, let retryDelays):
            if !forceRestart && autoFallbackTask != nil && autoSwitchTarget == target {
                return
            }
            autoFallbackTask?.cancel()
            autoSwitchTarget = target
            autoFallbackTask = Task { @MainActor [weak self] in
                defer {
                    if let self, self.autoSwitchTarget == target {
                        self.autoFallbackTask = nil
                        self.autoSwitchTarget = nil
                    }
                }
                for delay in retryDelays {
                    try? await Task.sleep(for: .milliseconds(Int((delay * 1000.0).rounded())))
                    guard let self, !Task.isCancelled, !self.isPreparedForTermination else { return }
                    let currentDecision = WiredPreferredTransportPolicy.decide(
                        selected: self.selectedTransport,
                        available: self.availableTransports,
                        manualOverride: self.manualTransportOverride,
                        isWiredHealthy: !self.wiredMarkedUnhealthy
                    )
                    guard case .probeAndSwitch(let stillTarget, _) = currentDecision,
                          stillTarget == target else {
                        return
                    }
                    var reachable = false
                    if self.engineStatus.hasPendingRecovery {
                        do {
                            if (try await self.lightingEngine.recoverPending()) != nil {
                                reachable = true
                            } else {
                                _ = try await self.lightingEngine.readReadOnlySnapshot(transport: target)
                                reachable = true
                            }
                        } catch {
                            reachable = false
                        }
                    } else {
                        do {
                            _ = try await self.lightingEngine.readReadOnlySnapshot(transport: target)
                            reachable = true
                        } catch {
                            reachable = false
                        }
                    }
                    guard reachable, !Task.isCancelled, !self.isPreparedForTermination else {
                        continue
                    }
                    guard self.availableTransports.contains(target) else {
                        return
                    }
                    if target == .wired {
                        self.wiredMarkedUnhealthy = false
                    }
                    await self.lightingEngine.setSelectedTransport(target)
                    await self.syncActiveSceneAmbientLayer(force: true)
                    await self.diagnosticsLog.log("已自动切至\(target.label)接口", category: .hid, level: .info)
                    await self.refreshLogs()
                    return
                }
            }
        }
    }

    private func persistConfiguration(context: String) {
        do {
            try configurationStore.save(configuration)
        } catch {
            let message = "\(context)失败：\(error.localizedDescription)"
            statusMessage = message
            Task { [diagnosticsLog] in
                await diagnosticsLog.log(message, category: .config, level: .error)
            }
        }
    }

    private func makeVerificationLayerSpec(for preset: VerificationLayerPreset, now: Date) throws -> EngineLayerSpec {
        let requestedFPS: Double = selectedTransport == .wired ? 12.0 : 6.0
        switch preset {
        case .aiWorking:
            guard let animation = try AILightingPresetLibrary.animation(for: .working, source: .codex, channels: .both) else {
                throw LightingFrameError.emptyFrame
            }
            return EngineLayerSpec(
                id: "verify.aiWorking",
                priority: .aiWorking,
                content: .animation(animation, framesPerSecond: requestedFPS),
                expiresAt: now.addingTimeInterval(5.0),
                startedAt: now
            )

        case .urgentAlert:
            guard let animation = try AILightingPresetLibrary.animation(for: .awaitingUser, source: nil, channels: .both) else {
                throw LightingFrameError.emptyFrame
            }
            return EngineLayerSpec(
                id: "verify.urgentAlert",
                priority: .urgentAlert,
                content: .animation(animation, framesPerSecond: requestedFPS),
                expiresAt: now.addingTimeInterval(4.0),
                startedAt: now
            )

        case .transientFeedback:
            let cyan = YogoCore.RGBColor(red: 0, green: 210, blue: 235)
            let black = YogoCore.RGBColor(red: 0, green: 0, blue: 0)
            let glyph: Set<Int> = [7, 8, 9, 10, 13, 16, 19, 22, 25, 26, 27, 28]
            let pixels = (0..<36).map { glyph.contains($0) ? cyan : black }
            let keys = Array(repeating: YogoCore.RGBColor(red: 0, green: 85, blue: 115), count: 84)
            let frame = try LightingFrame(pixels: pixels, keys: keys)
            return EngineLayerSpec(
                id: "verify.transientFeedback",
                priority: .transientFeedback,
                content: .staticFrame(frame),
                expiresAt: now.addingTimeInterval(1.5),
                startedAt: now
            )

        case .staticDiagnostic:
            let frame = try LightingFrame.diagnosticPattern()
            return EngineLayerSpec(
                id: "verify.staticDiagnostic",
                priority: .manualPreview,
                content: .staticFrame(frame),
                expiresAt: nil,
                startedAt: now
            )
        }
    }

    private func observeWorkspaceActivation() {
        guard workspaceObserver == nil else { return }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateActiveSceneName()
            }
        }
    }

    private func updateActiveSceneName() {
        let previousSceneID = activeSceneID
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let pipeline = inputPipeline {
            Task {
                await pipeline.updateForegroundBundleID(bundleID)
            }
        }
        if let manualSceneID,
           let matched = configuration.scenes.first(where: { $0.id == manualSceneID }) {
            activeSceneID = matched.id
            activeSceneName = matched.name
        } else {
            let resolved = configuration.resolveScene(foregroundBundleID: bundleID)
            activeSceneID = resolved.id
            activeSceneName = resolved.name
        }
        if activeSceneID != previousSceneID && isStarted {
            Task { [weak self] in
                await self?.syncActiveSceneAmbientLayer(force: false)
            }
        }
    }

    private func syncActiveSceneAmbientLayer(force: Bool = false) async {
        guard let scene = configuration.scenes.first(where: { $0.id == activeSceneID }) else {
            activeSceneAmbientAnimationID = nil
            activeSceneAmbientTransport = nil
            await lightingEngine.removeLayer(id: Self.sceneAmbientLayerID)
            return
        }

        let effectivePolicy = scene.disturbanceOverride ?? configuration.preferences.disturbancePolicy
        await lightingEngine.setPolicy(effectivePolicy)

        guard let animationID = scene.ambientAnimationID,
              let saved = configuration.animations.first(where: { $0.id == animationID }) else {
            if activeSceneAmbientAnimationID != nil || force {
                activeSceneAmbientAnimationID = nil
                activeSceneAmbientTransport = nil
                await lightingEngine.removeLayer(id: Self.sceneAmbientLayerID)
            }
            return
        }

        if !force,
           activeSceneAmbientAnimationID == animationID,
           activeSceneAmbientTransport == selectedTransport {
            return
        }

        let anim = saved.animation
        let includesBacklight = anim.keyframes.first?.frame.keys != nil
        let content: LightingContent
        if anim.keyframes.count == 1, let onlyFrame = anim.keyframes.first?.frame {
            content = .staticFrame(onlyFrame)
        } else {
            let maxFPS = selectedTransport.maxAnimationFPS(
                includesBacklight: includesBacklight,
                wirelessTier: wirelessSmoothnessTier
            )
            content = .animation(anim, framesPerSecond: min(20.0, maxFPS))
        }
        activeSceneAmbientAnimationID = animationID
        activeSceneAmbientTransport = selectedTransport
        await lightingEngine.upsertLayer(
            EngineLayerSpec(
                id: Self.sceneAmbientLayerID,
                priority: .sceneAmbient,
                content: content,
                expiresAt: nil,
                startedAt: Date()
            ),
            forceRefresh: false
        )
    }

    private func setupInputPipeline(aiMonitorService: AIMonitorService) {
        let executor = MacOSSystemActionExecutor(
            sceneSwitchHandler: { [weak self] sceneID in
                await self?.activateManualScene(identifier: sceneID)
            },
            brightnessAdjustHandler: { [weak self] delta in
                await self?.adjustDotMatrixBrightness(delta: delta, showFeedback: true)
            }
        )
        let configLock = self.knobAIConfigLock
        let router = KnobAIRouter(
            aiMonitor: aiMonitorService,
            windowActivator: executor,
            confirmationSender: executor,
            allowLongPressConfirmationProvider: {
                configLock.withLock { $0.allowLongPressConfirmation }
            },
            confirmationShortcutProvider: {
                configLock.withLock {
                    KnobConfirmationShortcut(
                        keyCode: $0.confirmationKeyCode,
                        modifiers: $0.confirmationModifiers
                    )
                }
            },
            onOutcome: { [weak self] outcome in
                await self?.handleKnobAIRoutingOutcome(outcome)
            }
        )
        let callbacks = InputPipelineCallbacks(
            onLearnedTrigger: { [weak self] control, trigger in
                await self?.applyLearnedTrigger(control: control, trigger: trigger)
            },
            onRecognizedGesture: { [weak self] recognized in
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.recognizedGestureCount += 1
                    self.latestRecognizedGestureSummary = "\(AppCoordinator.controlLabel(recognized.control)) · \(recognized.gesture.label)（第 \(self.recognizedGestureCount) 次）"
                    self.recentTriggeredControl = recognized.control
                    if recognized.control == .rotaryClockwise {
                        self.rotaryAngleDegrees += 22.5
                    } else if recognized.control == .rotaryCounterclockwise {
                        self.rotaryAngleDegrees -= 22.5
                    }
                    self.triggerHighlightClearTask?.cancel()
                    self.triggerHighlightClearTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(1.2))
                        guard !Task.isCancelled else { return }
                        self?.recentTriggeredControl = nil
                    }
                }
            },
            onExecutedRule: { [weak self] rule in
                await MainActor.run { [weak self] in
                    self?.statusMessage = "已触发动作：\(AppCoordinator.controlLabel(rule.control)) · \(rule.gesture.label) → \(AppCoordinator.actionLabel(rule.action))"
                }
            },
            onRawEvent: { [weak self] event in
                let label: String
                if event.usagePage == 0x07,
                   let usage16 = UInt16(exactly: event.usage),
                   let trigger = try? ActionTrigger(usage: usage16) {
                    label = trigger.label
                } else if event.usagePage == 0x0C {
                    switch event.usage {
                    case 0xE9: label = "音量+"
                    case 0xEA: label = "音量-"
                    case 0xE2: label = "静音"
                    case 0x6F: label = "亮度+"
                    case 0x70: label = "亮度-"
                    default: label = "消费键"
                    }
                } else {
                    label = "特殊键"
                }
                await MainActor.run { [weak self] in
                    self?.latestInputEventSummary = String(
                        format: "%@ %@ (0x%02X/0x%02X) %@",
                        event.transport == .wired ? "USB" : "2.4G",
                        label,
                        event.usagePage,
                        event.usage,
                        event.pressed ? "按下" : "抬起"
                    )
                }
            },
            onError: { [weak self] message in
                await MainActor.run { [weak self] in
                    self?.statusMessage = message
                }
            }
        )
        let pipeline = InputActionPipeline(
            configuration: configuration,
            inputMonitor: inputMonitor,
            executor: executor,
            levelReader: CoreAudioVolumeReader(),
            feedbackSink: lightingEngine,
            diagnosticsLog: diagnosticsLog,
            initialForegroundBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            callbacks: callbacks,
            gestureInterceptor: { recognized in
                await router.handle(recognized)
            }
        )
        self.inputPipeline = pipeline
    }

    private func applyAISnapshot(_ snapshot: AIMonitorSnapshot) async {
        aiSnapshot = snapshot
        let controls: Set<KeyboardControl> = snapshot.hasInteractableTasks ? [.rotaryPress] : []
        await inputPipeline?.setDynamicMultiGestureControls(controls)
    }

    private func syncKnobAIConfigLock() {
        let prefs = configuration.preferences
        knobAIConfigLock.withLock { state in
            state.allowLongPressConfirmation = prefs.allowKnobLongPressConfirmation
            state.confirmationKeyCode = prefs.knobConfirmationKeyCode
            state.confirmationModifiers = prefs.knobConfirmationModifiers
        }
    }

    private func handleKnobAIRoutingOutcome(_ outcome: KnobAIRoutingOutcome) async {
        switch outcome {
        case .ignored:
            return
        case .focusCycled(let clockwise, let focusedTask):
            if let focusedTask {
                statusMessage = "旋钮\(clockwise ? "顺时针" : "逆时针")切换焦点：\(Self.aiTaskSummary(focusedTask))"
            }
        case .singlePressActivated(let task, let switchedWindow):
            if switchedWindow {
                statusMessage = "旋钮单击：已消警并切换至 \(Self.aiSourceLabel(task.task.source))（\(task.task.identifier)）"
            } else {
                statusMessage = "旋钮单击：已消警自定义任务（\(task.task.identifier)）"
            }
            await diagnosticsLog.log(statusMessage ?? "旋钮单击消警", category: .actions, level: .info)
        case .doublePressSilenced(let task):
            if let task {
                statusMessage = "旋钮双击：已静默消警 \(Self.aiTaskSummary(task))"
            } else {
                statusMessage = "旋钮双击：当前无活动 AI 提醒"
            }
            await diagnosticsLog.log(statusMessage ?? "旋钮双击消警", category: .actions, level: .info)
        case .longPressBlockedDisabled:
            statusMessage = "旋钮长按确认默认关闭，请在验证窗口开启后使用。"
            await diagnosticsLog.log("旋钮长按确认被拦截（默认开关关闭）", category: .actions, level: .notice)
        case .longPressBlockedCustomTask(let task):
            statusMessage = "自定义来源任务（\(task.task.identifier)）无对应 AI 窗口，已阻止长按确认。"
            await diagnosticsLog.log("旋钮长按确认被拦截（custom 任务无绑定窗口）", category: .actions, level: .notice)
        case .longPressBlockedNotFrontmost(let task, let frontmostBundleID):
            statusMessage = "仅当前台为 \(Self.aiSourceLabel(task.task.source)) 窗口时允许长按确认（当前：\(frontmostBundleID ?? "无")）。"
            await diagnosticsLog.log(
                "旋钮长按确认被拦截（前台应用不匹配：\(frontmostBundleID ?? "nil")）",
                category: .actions,
                level: .notice
            )
        case .longPressConfirmed(let task):
            statusMessage = "旋钮长按：已向前台 \(Self.aiSourceLabel(task.task.source)) 发送确认回车并消警。"
            await diagnosticsLog.log("旋钮长按确认已发送（\(task.task.identifier)）", category: .actions, level: .info)
        case .failed(let message):
            statusMessage = message
            await diagnosticsLog.log(message, category: .actions, level: .error)
        }
        await refreshLogs()
    }

    private func applyLearnedTrigger(control: KeyboardControl, trigger: ActionTrigger) async {
        learningControl = nil
        var updated = configuration
        updated.triggers.removeAll { $0.control == control || $0.trigger == trigger }
        updated.triggers.append(ControlTrigger(control: control, trigger: trigger))
        do {
            let validated = try YogoConfiguration(
                preferences: updated.preferences,
                triggers: updated.triggers,
                animations: updated.animations,
                scenes: updated.scenes,
                defaultSceneID: updated.defaultSceneID
            )
            configuration = validated
            persistConfiguration(context: "保存触发键绑定")
            await inputPipeline?.updateConfiguration(validated)
            syncTriggerKeySuppression()
            statusMessage = "已绑定 \(Self.controlLabel(control)) ← \(trigger.label)。"
            await diagnosticsLog.log("学习触发键：\(Self.controlLabel(control)) ← \(trigger.label)", category: .actions, level: .info)
        } catch {
            statusMessage = error.localizedDescription
        }
        await refreshLogs()
    }

    private func syncTriggerKeySuppression() {
        let keyCodes: Set<UInt16>
        if isInputListenerRunning && !availableTransports.isEmpty && isAccessibilityAuthorized {
            keyCodes = Set(configuration.triggers.compactMap { $0.trigger.macOSVirtualKeyCodeToSuppress })
        } else {
            keyCodes = []
        }
        let shortcutConfig = isAccessibilityAuthorized ? dotMatrixBrightnessShortcut : .default
        let tapActive = triggerKeySuppressor.update(
            suppressedKeyCodes: keyCodes,
            brightnessShortcut: shortcutConfig,
            onBrightnessDelta: { [weak self] delta in
                Task { @MainActor [weak self] in
                    await self?.adjustDotMatrixBrightness(delta: delta, showFeedback: true)
                }
            }
        )
        isTriggerKeySuppressionActive = tapActive && !keyCodes.isEmpty
        isBrightnessShortcutActive = tapActive && shortcutConfig.mode != .disabled
    }

    // MARK: - v1.4.1 Onboard Macro Recording, Editing & 0x2D Transaction Management

    public var onboardMacroDraftByteCount: Int {
        OnboardMacroCodec.encodedByteCount(for: onboardMacroDraftEntries)
    }

    public var hasUnsavedOnboardMacroChanges: Bool {
        OnboardMacroSyncPolicy.hasUnsavedChanges(
            baselineActions: onboardMacroLibrary?.macros.map(\.actions),
            draftActions: onboardMacroDraftEntries.map(\.actions)
        )
    }

    public func syncOnboardMacroSessionEntryIfClean() {
        guard !hasUnsavedOnboardMacroChanges, let raw = onboardMacroLibrary?.rawBytes else { return }
        onboardSessionEntryMacroBytes = raw
    }

    public var canRestoreOnboardMacrosToSessionEntry: Bool {
        guard let entry = onboardSessionEntryMacroBytes else { return false }
        guard let currentEncoded = try? OnboardMacroCodec.encode(onboardMacroDraftEntries) else {
            return true
        }
        return currentEncoded != entry
    }

    public func onboardMacroDisplayName(for index: Int) -> String {
        if let custom = onboardMacroNames[index], !custom.isEmpty {
            return custom
        }
        return "宏 #\(index + 1)"
    }

    public func setOnboardMacroName(_ name: String, forIndex index: Int) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            onboardMacroNames.removeValue(forKey: index)
        } else {
            onboardMacroNames[index] = trimmed
        }
        try? onboardMacroNameStore.save(onboardMacroNames)
    }

    public func updateOnboardMacroDraft(_ entries: [OnboardMacroEntry]) {
        onboardMacroDraftEntries = entries.enumerated().map { idx, item in
            OnboardMacroEntry(index: idx, offset: item.offset, actions: item.actions)
        }
    }

    public func deleteOnboardMacroDraft(at index: Int) {
        guard onboardMacroDraftEntries.indices.contains(index) else { return }
        var copy = onboardMacroDraftEntries
        copy.remove(at: index)
        updateOnboardMacroDraft(copy)
        onboardMacroNames = OnboardMacroNameStore.reindexedNames(onboardMacroNames, afterRemoving: index)
        try? onboardMacroNameStore.save(onboardMacroNames)
    }

    public func boundSlots(forMacroIndex index: Int) -> [String] {
        var results: [String] = []
        let layers: [(label: String, bytes: [UInt8]?)] = [
            ("Base", onboardBaseDraftBytes ?? onboardBaseLayerBytes),
            ("Fn", onboardFnDraftBytes ?? onboardFnLayerBytes)
        ]
        for layer in layers {
            guard let bytes = layer.bytes else { continue }
            for info in OnboardKeySlotCatalog.physicalSlots {
                guard let code = OnboardKeySlotCatalog.keyCode(at: info.slot, in: bytes) else { continue }
                switch code {
                case .macro(let idx, _), .macroRepeat(let idx, _):
                    if Int(idx) == index {
                        results.append("\(layer.label) · \(info.displayName)")
                    }
                default:
                    break
                }
            }
        }
        return results
    }

    public func refreshOnboardMacros() async {
        guard availableTransports.contains(selectedTransport) else {
            onboardMacroActionMessage = "当前未检测到在线的 ATK YOGO 75 PRO，无法读取板载宏。"
            return
        }
        guard !isReadingOnboardMacros, !isWritingOnboardMacro else { return }
        isReadingOnboardMacros = true
        onboardMacroActionMessage = "正在读取板载宏（0x2C）与槽位引用…"
        let transport = selectedTransport
        let needBase = (onboardBaseLayerBytes == nil)
        let needFn = (onboardFnLayerBytes == nil)
        defer { isReadingOnboardMacros = false }

        do {
            let result = try await lightingEngine.performOnboardKeymapTransaction(transport: transport) {
                let raw = try YogoDeviceReader.readOnboardMacroBlock(transport: transport)
                let base = needBase ? (try? YogoDeviceReader.readOnboardKeyLayer(transport: transport, layer: .base)) : nil
                let fn = needFn ? (try? YogoDeviceReader.readOnboardKeyLayer(transport: transport, layer: .fn)) : nil
                return (raw, base, fn)
            }
            if let base = result.1 {
                onboardBaseLayerBytes = base
                if onboardBaseDraftBytes == nil { onboardBaseDraftBytes = base }
            }
            if let fn = result.2 {
                onboardFnLayerBytes = fn
                if onboardFnDraftBytes == nil { onboardFnDraftBytes = fn }
            }
            if OnboardMacroCodec.isAllZeroOrEmpty(result.0) {
                let emptyBytes = try OnboardMacroCodec.encode(macros: [])
                let emptyLib = try OnboardMacroCodec.decode(emptyBytes)
                onboardMacroLibrary = emptyLib
                if onboardSessionEntryMacroBytes == nil {
                    onboardSessionEntryMacroBytes = emptyBytes
                }
                onboardMacroDraftEntries = []
                onboardMacroParseError = nil
                onboardMacroActionMessage = "板载宏区为空（8 / 1024 B），可直接新建或录制宏。"
            } else {
                do {
                    let lib = try OnboardMacroCodec.decode(result.0)
                    onboardMacroLibrary = lib
                    if onboardSessionEntryMacroBytes == nil {
                        onboardSessionEntryMacroBytes = lib.rawBytes
                    }
                    onboardMacroDraftEntries = lib.macros
                    onboardMacroParseError = nil
                    onboardMacroActionMessage = "已读取板载宏 \(lib.macroCount) 条（\(lib.totalBytes) / \(OnboardMacroLibrary.maxCapacityBytes) B）。"
                } catch {
                    onboardMacroLibrary = nil
                    onboardMacroParseError = error.localizedDescription
                    onboardMacroActionMessage = "宏解析异常（已拒绝当作空宏库）：\(error.localizedDescription)"
                }
            }
            refreshOnboardBackupPresence()
            await diagnosticsLog.log(onboardMacroActionMessage ?? "读取板载宏完成", category: .lighting, level: .info)
        } catch {
            onboardMacroActionMessage = "读取板载宏失败：\(error.localizedDescription)"
            await diagnosticsLog.log("读取板载宏失败：\(error.localizedDescription)", category: .lighting, level: .error)
        }
        await refreshLogs()
    }

    public func commitOnboardMacroDraft(allowOverwriteUnrecognized: Bool = false) async {
        guard availableTransports.contains(selectedTransport) else {
            onboardMacroActionMessage = "设备离线，无法写入板载宏。"
            return
        }
        guard !isWritingOnboardMacro, !isReadingOnboardMacros else { return }

        let encoded: [UInt8]
        do {
            encoded = try OnboardMacroCodec.encode(onboardMacroDraftEntries)
        } catch {
            onboardMacroActionMessage = "宏编码失败：\(error.localizedDescription)"
            return
        }

        let transport = selectedTransport
        let backupDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        isWritingOnboardMacro = true
        onboardMacroActionMessage = "正在备份并写入板载宏（0x2D · \(encoded.count) B）…"
        defer { isWritingOnboardMacro = false }

        do {
            let result = try await lightingEngine.performOnboardKeymapTransaction(transport: transport) {
                try YogoDeviceReader.writeOnboardMacroBlock(
                    transport: transport,
                    updatedBytes: encoded,
                    backupDirectory: backupDir,
                    reason: "yogopulse-macro-manager",
                    allowOverwriteUnrecognized: allowOverwriteUnrecognized
                )
            }
            onboardMacroLibrary = result.library
            onboardMacroDraftEntries = result.library.macros
            onboardMacroParseError = nil
            refreshOnboardBackupPresence()
            let msg = "已安全写入并回读校验板载宏 \(result.library.macroCount) 条（\(result.library.totalBytes) / \(OnboardMacroLibrary.maxCapacityBytes) B）。"
            onboardMacroActionMessage = msg
            statusMessage = msg
            await diagnosticsLog.log(msg, category: .lighting, level: .info)
        } catch {
            let msg = "写入板载宏失败：\(error.localizedDescription)"
            onboardMacroActionMessage = msg
            statusMessage = msg
            await diagnosticsLog.log(msg, category: .lighting, level: .error)
        }
        await refreshLogs()
    }

    public func restoreOnboardMacrosToSessionEntry() async {
        guard let original = onboardSessionEntryMacroBytes else { return }
        guard availableTransports.contains(selectedTransport) else {
            if let lib = try? OnboardMacroCodec.decode(original) {
                onboardMacroDraftEntries = lib.macros
                onboardMacroActionMessage = "设备离线，已仅将草稿还原为进入页面时的内容。"
            }
            return
        }
        await performMacroRestore(bytes: original, label: "进入页面时快照")
    }

    public func restoreOnboardMacrosFromBackup() async {
        let backupDir = supportDirectoryURL.appendingPathComponent("backups", isDirectory: true)
        guard let loaded = try? OnboardMacroBackupStore.loadLatestBackup(in: backupDir) else {
            onboardMacroActionMessage = "未找到可用的板载宏备份文件。"
            return
        }
        await performMacroRestore(bytes: loaded.backup.originalBytes, label: "最近备份")
    }

    private func performMacroRestore(bytes: [UInt8], label: String) async {
        guard !isWritingOnboardMacro, !isReadingOnboardMacros else { return }
        let transport = selectedTransport
        isWritingOnboardMacro = true
        onboardMacroActionMessage = "正在从\(label)还原板载宏…"
        defer { isWritingOnboardMacro = false }

        do {
            let library = try await lightingEngine.performOnboardKeymapTransaction(transport: transport) {
                try YogoDeviceReader.restoreOnboardMacroBlock(transport: transport, originalBytes: bytes)
            }
            onboardMacroLibrary = library
            onboardMacroDraftEntries = library.macros
            onboardMacroParseError = nil
            refreshOnboardBackupPresence()
            let msg = "已从\(label)还原并校验板载宏 \(library.macroCount) 条（\(library.totalBytes) / \(OnboardMacroLibrary.maxCapacityBytes) B）。"
            onboardMacroActionMessage = msg
            statusMessage = msg
            await diagnosticsLog.log(msg, category: .lighting, level: .info)
        } catch {
            let msg = "从\(label)还原板载宏失败：\(error.localizedDescription)"
            onboardMacroActionMessage = msg
            await diagnosticsLog.log(msg, category: .lighting, level: .error)
        }
        await refreshLogs()
    }
}
