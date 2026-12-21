import AppKit
import SwiftUI
import UniformTypeIdentifiers
import YogoCore
import YogoHID

struct VerificationWindowView: View {
    private enum ActionKind: String, CaseIterable, Identifiable {
        case openApplication
        case shortcut
        case switchScene

        var id: String { rawValue }
        var label: String {
            switch self {
            case .openApplication: "打开应用"
            case .shortcut: "快捷键"
            case .switchScene: "切换场景"
            }
        }
    }

    private let editableControls: [KeyboardControl] = [
        .sideUpper, .sideLower, .rotaryPress, .rotaryClockwise, .rotaryCounterclockwise
    ]
    private let presetApps: [(name: String, bundleID: String)] = [
        ("Codex", "com.openai.codex"),
        ("Antigravity", "com.google.antigravity"),
        ("Antigravity IDE", "com.google.antigravity-ide")
    ]
    private let commonKeys: [(label: String, keyCode: UInt16)] = [
        ("4（截图等）", 21),
        ("Space", 49),
        ("K", 40),
        ("P", 35),
        ("C", 8),
        ("V", 9),
        ("Escape", 53)
    ]

    let coordinator: AppCoordinator

    @State private var learnControl: KeyboardControl = .sideUpper
    @State private var ruleControl: KeyboardControl = .sideUpper
    @State private var ruleGesture: KeyGesture = .singlePress
    @State private var actionKind: ActionKind = .openApplication
    @State private var targetBundleID = "com.openai.codex"
    @State private var targetAppDisplayName = "Codex"
    @State private var shortcutKeyCode: UInt16 = 21
    @State private var useCommand = true
    @State private var useControl = false
    @State private var useOption = false
    @State private var useShift = true
    @State private var targetSceneID = YogoConfiguration.defaultSceneID

    var body: some View {
        NavigationStack {
            Form {
                deviceAndRecoverySection
                scenePolicyAndLayerSection
                actionsGesturesAndPermissionsSection
                diagnosticsSection
            }
            .formStyle(.grouped)
            .navigationTitle("YOGO 75 PRO 开发验证")
            .task {
                coordinator.refreshPermissions()
                await coordinator.refreshLogs()
            }
        }
    }

    // MARK: - 1. 设备连接与恢复

    private var deviceAndRecoverySection: some View {
        Section("设备连接与恢复") {
            Picker("目标接口", selection: transportBinding) {
                ForEach(YogoTransport.allCases, id: \.self) { transport in
                    Text(transport.label).tag(transport)
                }
            }
            .disabled(coordinator.isBusy)

            LabeledContent("已发现接口") {
                Text(
                    coordinator.availableTransports.isEmpty
                        ? "未发现设备"
                        : coordinator.availableTransports.map(\.label).joined(separator: "、")
                )
                .foregroundStyle(coordinator.availableTransports.isEmpty ? .secondary : .primary)
            }

            LabeledContent("引擎状态", value: coordinator.phaseDisplayText)
            LabeledContent("HID 会话", value: coordinator.engineStatus.isSessionOpen ? "已打开" : "已关闭")

            HStack {
                Button("读取设备信息 (只读 0x12/0x14)") {
                    Task {
                        await coordinator.readDeviceSnapshot()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    coordinator.isBusy
                        || !coordinator.availableTransports.contains(coordinator.selectedTransport)
                        || coordinator.engineStatus.phase == .active
                )

                if coordinator.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if let snapshot = coordinator.deviceSnapshot {
                LabeledContent("读取接口", value: snapshot.transport.label)
                LabeledContent("固件版本", value: snapshot.info.firmwareVersion)
                LabeledContent("协议版本", value: String(snapshot.info.protocolVersion))
                LabeledContent("全键背光模式", value: snapshot.keyLightMode.map(String.init) ?? "未读取")
                LabeledContent("点阵模式", value: snapshot.dotDisplayMode.map(String.init) ?? "未读取")
            }

            LabeledContent("待恢复记录 (pending-lighting-recovery.json)") {
                if coordinator.engineStatus.hasPendingRecovery {
                    let transportName = coordinator.engineStatus.pendingRecoveryTransport?.label ?? "未知接口"
                    Text("存在（\(transportName)）")
                        .foregroundStyle(.orange)
                } else {
                    Text("无")
                        .foregroundStyle(.secondary)
                }
            }

            Button("恢复原始配置") {
                Task {
                    await coordinator.recoverOrRestore()
                }
            }
            .disabled(
                coordinator.isBusy
                    || (!coordinator.engineStatus.hasPendingRecovery && coordinator.engineStatus.phase != .active)
            )
        }
    }

    // MARK: - 2. 场景 / 策略 / 图层合成验证

    private var scenePolicyAndLayerSection: some View {
        Section("场景 / 策略 / 图层合成验证") {
            Picker("打扰策略", selection: policyBinding) {
                ForEach(LightingDisturbancePolicy.allCases, id: \.self) { policy in
                    Text(policy.label).tag(policy)
                }
            }
            .disabled(coordinator.isBusy)

            LabeledContent("帧率上限说明", value: coordinator.currentAnimationFPSDescription)

            if coordinator.selectedTransport == .wireless && coordinator.disturbancePolicy != .pixelsOnly {
                Label(
                    "2.4G 模式下保留背光同步能力，但背光帧包量较大且与按键共享射频，背光联动期间限幅 3 FPS，动画可能掉帧；高帧率流畅动效请切换到有线 USB。",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }

            HStack {
                Picker("活动场景模式", selection: sceneBinding) {
                    Text("自动（按前台应用）").tag(Optional<String>.none)
                    ForEach(coordinator.configuration.scenes) { scene in
                        Text(scene.name).tag(Optional(scene.id))
                    }
                }
                if !coordinator.configuration.scenes.contains(where: { $0.id == "coding" }) {
                    Button("添加示例编码场景") {
                        Task {
                            await coordinator.ensureSampleCodingScene()
                        }
                    }
                }
            }

            LabeledContent("当前活动场景", value: coordinator.activeSceneName)
            LabeledContent("点阵层 (Pixel)", value: coordinator.engineStatus.activePixelLayerID ?? "空闲")
            LabeledContent("背光层 (Key)", value: coordinator.engineStatus.activeKeyLayerID ?? "空闲")
            LabeledContent(
                "活动图层栈 (\(coordinator.engineStatus.layerCount))",
                value: coordinator.engineStatus.activeLayerIDs.isEmpty
                    ? "无"
                    : coordinator.engineStatus.activeLayerIDs.joined(separator: "、")
            )

            VStack(alignment: .leading, spacing: 8) {
                Text("显式触发验证图层（仅点击触发）")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button("AI 进行中") {
                        Task { await coordinator.triggerVerificationLayer(.aiWorking) }
                    }
                    Button("紧急提醒") {
                        Task { await coordinator.triggerVerificationLayer(.urgentAlert) }
                    }
                    Button("旋钮反馈") {
                        Task { await coordinator.triggerVerificationLayer(.transientFeedback) }
                    }
                    Button("静态诊断帧") {
                        Task { await coordinator.triggerVerificationLayer(.staticDiagnostic) }
                    }
                    Button("清除并恢复", role: .destructive) {
                        Task { await coordinator.clearAllLayers() }
                    }
                    .disabled(coordinator.engineStatus.layerCount == 0 && coordinator.engineStatus.phase != .active)
                }
                .disabled(coordinator.isBusy)
            }
        }
    }

    // MARK: - 3. 动作、手势与权限（M2）

    private var actionsGesturesAndPermissionsSection: some View {
        Section("动作、手势与权限（M2）") {
            HStack {
                LabeledContent("输入监控（监听小键盘 / 特殊触发键 / 旋钮）") {
                    Text(coordinator.isInputMonitoringAuthorized ? "已授权" : "未授权")
                        .foregroundStyle(coordinator.isInputMonitoringAuthorized ? .green : .orange)
                }
                Button("打开设置") {
                    coordinator.openInputMonitoringSettings()
                }
            }

            HStack {
                LabeledContent("辅助功能（执行快捷键 + 拦截已绑定小键盘字符输入）") {
                    Text(coordinator.isAccessibilityAuthorized ? "已授权" : "未授权")
                        .foregroundStyle(coordinator.isAccessibilityAuthorized ? .green : .orange)
                }
                Button("打开设置") {
                    coordinator.openAccessibilitySettings()
                }
            }

            HStack {
                Button("刷新权限状态") {
                    coordinator.refreshPermissions()
                }
                Text("输入监听：\(coordinator.isInputListenerRunning ? "运行中" : "已停止")")
                    .font(.caption)
                    .foregroundStyle(coordinator.isInputListenerRunning ? .green : .secondary)
                if coordinator.configuration.triggers.contains(where: { $0.trigger.macOSVirtualKeyCodeToSuppress != nil }) {
                    Text("小键盘字符拦截：\(coordinator.isTriggerKeySuppressionActive ? "运行中" : "未启用")")
                        .font(.caption)
                        .foregroundStyle(coordinator.isTriggerKeySuppressionActive ? .green : .orange)
                }
            }

            Toggle("启用后台输入动作监听", isOn: inputActionsBinding)
            Toggle("旋钮 6×6 视觉反馈（仅点阵，不打扰背光）", isOn: knobFeedbackBinding)

            if let latest = coordinator.latestInputEventSummary {
                LabeledContent("最近捕获特殊键", value: latest)
            }
            if let recognized = coordinator.latestRecognizedGestureSummary {
                LabeledContent("最近识别控件", value: recognized)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("触发键学习（可在原厂 ATK HUB 中将目标键设为小键盘 Num 0–9 / 运算键 / NumLock，或 PrtSc / Insert / Menu / F13–F24；已绑定的小键盘键会自动拦截字符输出）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Picker("目标控件", selection: $learnControl) {
                        ForEach(editableControls, id: \.self) { control in
                            Text(AppCoordinator.controlLabel(control)).tag(control)
                        }
                    }
                    .labelsHidden()

                    if coordinator.learningControl != nil {
                        Button("取消学习", role: .cancel) {
                            Task { await coordinator.cancelLearningTrigger() }
                        }
                    } else {
                        Button("学习触发键（小键盘 / 特殊键）") {
                            Task { await coordinator.beginLearningTrigger(for: learnControl) }
                        }
                        .disabled(!coordinator.isInputListenerRunning)
                    }
                }

                if !coordinator.configuration.triggers.isEmpty {
                    ForEach(coordinator.configuration.triggers, id: \.control) { binding in
                        HStack {
                            Text(AppCoordinator.controlLabel(binding.control))
                            Spacer()
                            Text(binding.trigger.label)
                                .font(.body.monospaced())
                                .foregroundStyle(.secondary)
                            Button("移除") {
                                Task { await coordinator.removeTrigger(for: binding.control) }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("手势与动作规则（保存至默认场景）")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Picker("控件", selection: $ruleControl) {
                        ForEach(editableControls, id: \.self) { control in
                            Text(AppCoordinator.controlLabel(control)).tag(control)
                        }
                    }
                    Picker("手势", selection: $ruleGesture) {
                        ForEach(KeyGesture.allCases, id: \.self) { gesture in
                            Text(gesture.label).tag(gesture)
                        }
                    }
                    Picker("动作", selection: $actionKind) {
                        ForEach(ActionKind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                }

                switch actionKind {
                case .openApplication:
                    HStack {
                        Menu("预设：\(targetAppDisplayName)") {
                            ForEach(presetApps, id: \.bundleID) { app in
                                Button(app.name) {
                                    targetAppDisplayName = app.name
                                    targetBundleID = app.bundleID
                                }
                            }
                        }
                        Button("浏览 /Applications…") {
                            if let picked = coordinator.pickApplicationBundleID() {
                                targetAppDisplayName = picked.name
                                targetBundleID = picked.bundleID
                            }
                        }
                    }
                    Text("Bundle ID：\(targetBundleID)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)

                case .shortcut:
                    HStack {
                        Picker("按键", selection: $shortcutKeyCode) {
                            ForEach(commonKeys, id: \.keyCode) { item in
                                Text(item.label).tag(item.keyCode)
                            }
                        }
                        Toggle("⌘", isOn: $useCommand)
                        Toggle("⌃", isOn: $useControl)
                        Toggle("⌥", isOn: $useOption)
                        Toggle("⇧", isOn: $useShift)
                    }

                case .switchScene:
                    Picker("目标场景", selection: $targetSceneID) {
                        ForEach(coordinator.configuration.scenes) { scene in
                            Text(scene.name).tag(scene.id)
                        }
                    }
                }

                Button("保存动作规则") {
                    let action = buildSelectedAction()
                    Task {
                        await coordinator.saveGestureRule(
                            control: ruleControl,
                            gesture: ruleGesture,
                            action: action
                        )
                    }
                }
                .buttonStyle(.borderedProminent)

                if let defaultScene = coordinator.configuration.scenes.first(where: { $0.id == coordinator.configuration.defaultSceneID }),
                   !defaultScene.actionRules.isEmpty {
                    ForEach(defaultScene.actionRules) { rule in
                        HStack {
                            Text("\(AppCoordinator.controlLabel(rule.control)) · \(rule.gesture.label)")
                            Spacer()
                            Text(AppCoordinator.actionLabel(rule.action))
                                .foregroundStyle(.secondary)
                            Button("模拟触发") {
                                Task {
                                    await coordinator.simulateGesture(control: rule.control, gesture: rule.gesture)
                                }
                            }
                            .buttonStyle(.borderless)
                            Button("删除", role: .destructive) {
                                Task {
                                    await coordinator.removeGestureRule(id: rule.id)
                                }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("旋钮 6×6 点阵反馈离线模拟（仅显式点击时发送到当前连接设备）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("音量 60%") {
                        Task { await coordinator.simulateKnobFeedback(.volume(level: 0.6, muted: false)) }
                    }
                    Button("静音") {
                        Task { await coordinator.simulateKnobFeedback(.volume(level: 0.0, muted: true)) }
                    }
                    Button("亮度 75%") {
                        Task { await coordinator.simulateKnobFeedback(.brightness(level: 0.75)) }
                    }
                    Button("顺时针步进") {
                        Task { await coordinator.simulateKnobFeedback(.step(clockwise: true)) }
                    }
                }
                .disabled(coordinator.isBusy)
            }
        }
    }

    // MARK: - 4. 诊断日志与导出

    private var diagnosticsSection: some View {
        Section("诊断日志与导出") {
            if let errorMessage = coordinator.engineStatus.lastErrorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            } else if let statusMessage = coordinator.statusMessage {
                Label(statusMessage, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("刷新日志") {
                    Task {
                        await coordinator.refreshLogs()
                    }
                }

                Button("导出诊断 JSON") {
                    exportWithSavePanel()
                }
            }

            if let exportPath = coordinator.lastExportPath {
                LabeledContent("最近导出路径", value: exportPath)
            }

            if coordinator.recentLogs.isEmpty {
                Text("暂无诊断日志记录")
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(coordinator.recentLogs.suffix(30).reversed().enumerated()), id: \.offset) { _, entry in
                        HStack(alignment: .top, spacing: 8) {
                            Text(Self.timestampFormatter.string(from: entry.timestamp))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text("[\(entry.category.rawValue)/\(entry.level.rawValue)]")
                                .font(.caption.monospaced())
                                .foregroundStyle(entry.level == .error ? .red : .secondary)
                            Text(entry.message)
                                .font(.caption)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Bindings & Helpers

    private func buildSelectedAction() -> KeyboardAction {
        switch actionKind {
        case .openApplication:
            return .openApplication(bundleIdentifier: targetBundleID)
        case .shortcut:
            var modifiers: Set<ActionModifier> = []
            if useCommand { modifiers.insert(.command) }
            if useControl { modifiers.insert(.control) }
            if useOption { modifiers.insert(.option) }
            if useShift { modifiers.insert(.shift) }
            return .shortcut(keyCode: shortcutKeyCode, modifiers: modifiers)
        case .switchScene:
            let validID = coordinator.configuration.scenes.contains(where: { $0.id == targetSceneID })
                ? targetSceneID
                : coordinator.configuration.defaultSceneID
            return .switchScene(identifier: validID)
        }
    }

    private var transportBinding: Binding<YogoTransport> {
        Binding(
            get: { coordinator.selectedTransport },
            set: { newValue in
                Task {
                    await coordinator.selectTransport(newValue)
                }
            }
        )
    }

    private var policyBinding: Binding<LightingDisturbancePolicy> {
        Binding(
            get: { coordinator.disturbancePolicy },
            set: { newValue in
                Task {
                    await coordinator.setDisturbancePolicy(newValue)
                }
            }
        )
    }

    private var sceneBinding: Binding<String?> {
        Binding(
            get: { coordinator.manualSceneID },
            set: { newValue in
                Task {
                    await coordinator.activateManualScene(identifier: newValue)
                }
            }
        )
    }

    private var inputActionsBinding: Binding<Bool> {
        Binding(
            get: { coordinator.enableInputActions },
            set: { newValue in
                Task {
                    await coordinator.setEnableInputActions(newValue)
                }
            }
        )
    }

    private var knobFeedbackBinding: Binding<Bool> {
        Binding(
            get: { coordinator.enableKnobFeedback },
            set: { newValue in
                Task {
                    await coordinator.setEnableKnobFeedback(newValue)
                }
            }
        )
    }

    private func exportWithSavePanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "yogocontrol-diagnostics.json"
        panel.title = "导出诊断 JSON"
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await coordinator.exportDiagnostics(to: url)
            }
        }
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
