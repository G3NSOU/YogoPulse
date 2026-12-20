import AppKit
import Foundation
import Observation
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

    private let supportDirectoryURL: URL
    private var isStarted = false
    private var isPreparedForTermination = false
    private var statusObservationTask: Task<Void, Never>?
    private var workspaceObserver: (any NSObjectProtocol)?

    public init(
        supportDirectoryURL: URL? = nil,
        transportMonitor: (any DeviceTransportMonitoring)? = nil,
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
        self.diagnosticsLog = diagnosticsLog
        self.lightingEngine = LightingEngine(
            initialTransport: defaultConfig.preferences.preferredTransport,
            initialPolicy: defaultConfig.preferences.disturbancePolicy,
            transportMonitor: monitor,
            diagnosticsLog: diagnosticsLog
        )

        self.selectedTransport = defaultConfig.preferences.preferredTransport
        self.disturbancePolicy = defaultConfig.preferences.disturbancePolicy
        self.engineStatus = LightingEngineStatus(
            phase: .idle,
            selectedTransport: defaultConfig.preferences.preferredTransport,
            availableTransports: [],
            policy: defaultConfig.preferences.disturbancePolicy
        )
        let frontmostID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        self.activeSceneName = defaultConfig.resolveScene(foregroundBundleID: frontmostID).name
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

        await lightingEngine.setSelectedTransport(configuration.preferences.preferredTransport)
        await lightingEngine.setPolicy(configuration.preferences.disturbancePolicy)
        await lightingEngine.start()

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

    public func prepareForTermination() async {
        guard !isPreparedForTermination else { return }
        isPreparedForTermination = true

        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }

        statusObservationTask?.cancel()
        statusObservationTask = nil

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

        engineStatus = status
        availableTransports = status.availableTransports
        selectedTransport = status.selectedTransport
        disturbancePolicy = status.policy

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
        switch preset {
        case .aiWorking:
            guard let animation = try AILightingPresetLibrary.animation(for: .working, source: .codex, channels: .both) else {
                throw LightingFrameError.emptyFrame
            }
            return EngineLayerSpec(
                id: "verify.aiWorking",
                priority: .aiWorking,
                content: .animation(animation, framesPerSecond: 3.0),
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
                content: .animation(animation, framesPerSecond: 3.0),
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
        activeSceneName = configuration.resolveScene(foregroundBundleID: bundleID).name
    }
}
