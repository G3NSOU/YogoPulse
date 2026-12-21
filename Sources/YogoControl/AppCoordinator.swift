import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import YogoCore
import YogoHID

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
    public let configurationStore: YogoConfigurationStore
    public private(set) var configuration: YogoConfiguration
    public let transportMonitor: any DeviceTransportMonitoring
    public let lightingEngine: LightingEngine
    public let diagnosticsLog: YogoDiagnosticsLog

    public private(set) var availableTransports: [YogoTransport] = []
    public private(set) var selectedTransport: YogoTransport
    public private(set) var disturbancePolicy: LightingDisturbancePolicy
    public private(set) var engineStatus: LightingEngineStatus
    public private(set) var deviceSnapshot: YogoDeviceSnapshot?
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
    public private(set) var learningControl: KeyboardControl?
    public private(set) var latestInputEventSummary: String?
    public private(set) var latestRecognizedGestureSummary: String?
    public private(set) var enableInputActions: Bool
    public private(set) var enableKnobFeedback: Bool

    private let supportDirectoryURL: URL
    private let triggerKeySuppressor = BoundTriggerKeySuppressor()
    private var recognizedGestureCount = 0
    private var inputPipeline: InputActionPipeline?
    private var isStarted = false
    private var isPreparedForTermination = false
    private var statusObservationTask: Task<Void, Never>?
    private var workspaceObserver: (any NSObjectProtocol)?

    public init(
        supportDirectoryURL: URL? = nil,
        transportMonitor: (any DeviceTransportMonitoring)? = nil,
        inputMonitor: (any DeviceInputMonitoring)? = nil,
        diagnosticsLog: YogoDiagnosticsLog = .shared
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
            resolvedSupportDir = appSupport.appendingPathComponent("YogoControl", isDirectory: true)
        } else {
            resolvedSupportDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/YogoControl", isDirectory: true)
        }

        self.supportDirectoryURL = resolvedSupportDir
        self.configurationStore = YogoConfigurationStore(
            fileURL: resolvedSupportDir.appendingPathComponent("config.json")
        )
        let defaultConfig = YogoConfiguration.defaultConfiguration()
        self.configuration = defaultConfig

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
        self.enableInputActions = defaultConfig.preferences.enableInputActions
        self.enableKnobFeedback = defaultConfig.preferences.enableKnobFeedback
        self.engineStatus = LightingEngineStatus(
            phase: .idle,
            selectedTransport: defaultConfig.preferences.preferredTransport,
            availableTransports: [],
            policy: defaultConfig.preferences.disturbancePolicy
        )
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

        selectedTransport = configuration.preferences.preferredTransport
        disturbancePolicy = configuration.preferences.disturbancePolicy
        enableInputActions = configuration.preferences.enableInputActions
        enableKnobFeedback = configuration.preferences.enableKnobFeedback

        await lightingEngine.setSelectedTransport(configuration.preferences.preferredTransport)
        await lightingEngine.setPolicy(configuration.preferences.disturbancePolicy)
        await lightingEngine.start()

        setupInputPipeline()
        let initialBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        await inputPipeline?.updateForegroundBundleID(initialBundleID)
        refreshPermissions()
        if enableInputActions && isInputMonitoringAuthorized {
            await setInputListenerRunning(true)
        }
        syncTriggerKeySuppression()

        let stream = await lightingEngine.statusStream()
        statusObservationTask?.cancel()
        statusObservationTask = Task { [weak self] in
            for await status in stream {
                guard let self, !Task.isCancelled else { break }
                self.applyEngineStatus(status)
            }
        }

        await diagnosticsLog.log(
            "YogoControl 已启动（接口：\(configuration.preferences.preferredTransport.label)，策略：\(configuration.preferences.disturbancePolicy.label)）",
            category: .app,
            level: .info
        )
        await refreshLogs()
    }

    public func selectTransport(_ transport: YogoTransport) async {
        configuration.preferences.preferredTransport = transport
        selectedTransport = transport
        persistConfiguration(context: "保存目标接口偏好")
        await lightingEngine.setSelectedTransport(transport)
        await diagnosticsLog.log("切换目标接口为：\(transport.label)", category: .config, level: .info)
        await refreshLogs()
    }

    public func setDisturbancePolicy(_ policy: LightingDisturbancePolicy) async {
        configuration.preferences.disturbancePolicy = policy
        disturbancePolicy = policy
        persistConfiguration(context: "保存打扰策略偏好")
        await lightingEngine.setPolicy(policy)
        await diagnosticsLog.log("切换打扰策略为：\(policy.label)", category: .config, level: .info)
        await refreshLogs()
    }

    public func readDeviceSnapshot() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        let target = selectedTransport
        do {
            let snapshot = try await lightingEngine.readReadOnlySnapshot(transport: target)
            deviceSnapshot = snapshot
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
            statusMessage = "已打开系统设置 → 输入监控。授权 YogoControl 后请点击刷新权限或重启应用。"
        } else {
            statusMessage = "请手动打开系统设置 → 隐私与安全性 → 输入监控并添加 YogoControl。"
        }
        refreshPermissions()
    }

    public func openAccessibilitySettings() {
        if SystemPermissions.openAccessibilitySettings() {
            statusMessage = "已打开系统设置 → 辅助功能。授权 YogoControl 后即可执行快捷键动作。"
        } else {
            statusMessage = "请手动打开系统设置 → 隐私与安全性 → 辅助功能并添加 YogoControl。"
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
            statusMessage = "请先启动后台输入监听，再按下已映射为小键盘（如 Num 1–9）或 F13–F24 / PrtSc / Insert / Menu 的目标控件。"
            return
        }
        learningControl = control
        await inputPipeline?.beginLearning(for: control)
        statusMessage = "正在学习 \(Self.controlLabel(control))，请按下键盘上已映射的小键盘（如 Num 1–9）或 F13–F24 / PrtSc / Insert / Menu 控件…"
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
        if let identifier, let scene = configuration.scenes.first(where: { $0.id == identifier }),
           let override = scene.disturbanceOverride {
            await lightingEngine.setPolicy(override)
        }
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
        statusMessage = "已触发旋钮 6×6 点阵反馈模拟（1.2s 自动恢复）。"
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

    public var currentAnimationFPSDescription: String {
        switch selectedTransport {
        case .wired:
            "有线 USB：最高 15 FPS 流畅动画"
        case .wireless:
            if disturbancePolicy == .bothChannels {
                "2.4G 双通道背光同步：限幅 3 FPS（动画可能掉帧）"
            } else {
                "2.4G 纯点阵默认：最高 6 FPS（紧急提醒联动背光时限幅 3 FPS）"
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
            let mods = ["command": "⌘", "control": "⌃", "option": "⌥", "shift": "⇧"]
            let prefix = modifiers.map(\.rawValue).sorted().compactMap { mods[$0] }.joined()
            return "快捷键 \(prefix)keyCode:\(keyCode)"
        case .switchScene(let id):
            return "切换场景：\(id)"
        }
    }

    public func prepareForTermination() async {
        guard !isPreparedForTermination else { return }
        isPreparedForTermination = true

        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }

        statusObservationTask?.cancel()
        statusObservationTask = nil

        await inputPipeline?.stop()
        isInputListenerRunning = false
        triggerKeySuppressor.stop()
        isTriggerKeySuppressionActive = false

        await lightingEngine.stop()
        await diagnosticsLog.log("YogoControl 准备退出，已完成 HID 清理", category: .app, level: .info)
        await refreshLogs()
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

    // MARK: - Private Helpers

    private func applyEngineStatus(_ status: LightingEngineStatus) {
        let previousError = engineStatus.lastErrorMessage
        let previousPending = engineStatus.hasPendingRecovery
        let hadTransports = !availableTransports.isEmpty

        engineStatus = status
        availableTransports = status.availableTransports
        selectedTransport = status.selectedTransport
        disturbancePolicy = status.policy

        if hadTransports != !availableTransports.isEmpty {
            syncTriggerKeySuppression()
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

        Task { [weak self] in
            await self?.refreshLogs()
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
            return
        }
        let resolved = configuration.resolveScene(foregroundBundleID: bundleID)
        activeSceneID = resolved.id
        activeSceneName = resolved.name
    }

    private func setupInputPipeline() {
        let executor = MacOSSystemActionExecutor { [weak self] sceneID in
            await self?.activateManualScene(identifier: sceneID)
        }
        let callbacks = InputPipelineCallbacks(
            onLearnedTrigger: { [weak self] control, trigger in
                await self?.applyLearnedTrigger(control: control, trigger: trigger)
            },
            onRecognizedGesture: { [weak self] recognized in
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.recognizedGestureCount += 1
                    self.latestRecognizedGestureSummary = "\(AppCoordinator.controlLabel(recognized.control)) · \(recognized.gesture.label)（第 \(self.recognizedGestureCount) 次）"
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
            callbacks: callbacks
        )
        self.inputPipeline = pipeline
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
        isTriggerKeySuppressionActive = triggerKeySuppressor.updateSuppressedKeyCodes(keyCodes)
    }
}
