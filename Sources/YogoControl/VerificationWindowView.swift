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
    @State private var newAnimationName = ""
    @State private var newAnimationIncludesBacklight = false
    @State private var renamingItemID: UUID?
    @State private var renameDraft = ""
    @State private var importConflictPolicy: LightingImportConflictPolicy = .renameAndReassignID
    @State private var scannerSelectedKeyIndex = 0

    var body: some View {
        NavigationStack {
            Form {
                deviceAndRecoverySection
                scenePolicyAndLayerSection
                actionsGesturesAndPermissionsSection
                aiEventCenterSection
                libraryAndScannerSection
                inputMethodIndicatorSection
                diagnosticsSection
            }
            .formStyle(.grouped)
            .navigationTitle("YOGO 75 PRO 开发验证")
            .task {
                coordinator.refreshPermissions()
                coordinator.refreshHookStatus()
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
            Picker("当前场景常驻动画", selection: activeSceneAmbientBinding) {
                Text("无（交回原厂）").tag(Optional<UUID>.none)
                ForEach(coordinator.configuration.animations) { saved in
                    Text(saved.animation.name).tag(Optional(saved.id))
                }
            }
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

    // MARK: - 4. AI 事件中心与多任务看板（M3）

    private var aiEventCenterSection: some View {
        Section("AI 事件中心与多任务看板（M3）") {
            Toggle("启用 AI 状态监测（Codex JSONL + AGY/Codex Hook）", isOn: aiMonitoringBinding)
            Toggle("6×6 多任务看板模式（关闭则显示单任务主提醒）", isOn: multiTaskDashboardBinding)

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("6×6 点阵实时软件预览")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    matrixPreviewGrid
                    VStack(alignment: .leading, spacing: 2) {
                        Text("第1列（来源）：Codex 紫 · Antigravity 蓝 · 自定义 青绿")
                        Text("第2–5列（状态）：来源色跑马灯=进行中 · 琥珀呼吸=等待确认 · 红呼吸=失败 · 红常亮=取消 · 绿常亮=完成")
                        Text("第6列（焦点）：亮白=当前旋钮焦点 · 非焦点未消警=黄/红闪烁点")
                        Text("全键背光（Plan A）：等待/失败时琥珀/红呼吸；任务完成时右→左青绿波纹（仅点阵模式永不接管背光）")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("活动任务（\(coordinator.aiSnapshot.visibleTasks.count)）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("静默消警") {
                            Task { await coordinator.silenceCurrentAIAlert() }
                        }
                        .disabled(!coordinator.aiSnapshot.hasUnacknowledgedAlert)
                    }

                    if coordinator.aiSnapshot.visibleTasks.isEmpty {
                        Text("当前无活动 AI 任务（空闲状态，旋钮回落当前场景规则）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(coordinator.aiSnapshot.visibleTasks, id: \.task) { event in
                            aiTaskRow(event)
                        }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("双源 Hook 安全配置与卸载")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("刷新状态") {
                        coordinator.refreshHookStatus()
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Antigravity (~/.gemini/config/hooks.json)")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(AppCoordinator.agyHookStateLabel(coordinator.hookStatus.agy.state))
                            .font(.caption)
                            .foregroundStyle(coordinator.hookStatus.agy.state == .enabled ? .green : .secondary)
                    }
                    HStack(spacing: 12) {
                        Label(
                            coordinator.hookStatus.agy.orcaUntouched ? "orca-status 完整保留" : "orca-status 异常",
                            systemImage: coordinator.hookStatus.agy.orcaUntouched ? "checkmark.shield.fill" : "exclamationmark.triangle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(coordinator.hookStatus.agy.orcaUntouched ? .green : .red)

                        Text("备份：\(coordinator.hookStatus.agy.hasBackup ? "已就绪" : "首次写入时自动创建")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Button("启用/升级 AGY Hook") {
                            Task { await coordinator.enableAGYHook() }
                        }
                        Button("停用") {
                            Task { await coordinator.disableAGYHook() }
                        }
                        Button("安全卸载", role: .destructive) {
                            Task { await coordinator.uninstallAGYHook() }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Codex (~/.codex/hooks.json)")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(AppCoordinator.codexHookStateLabel(coordinator.hookStatus.codex.state))
                            .font(.caption)
                            .foregroundStyle(coordinator.hookStatus.codex.state == .enabled ? .green : .secondary)
                    }
                    HStack(spacing: 12) {
                        Label(
                            "已保护 \(coordinator.hookStatus.codex.existingEntryCount) 个原有条目（Orca / Memmy）",
                            systemImage: "checkmark.shield.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.green)

                        Text("备份：\(coordinator.hookConfigManager.codexBackupURL.lastPathComponent)\(coordinator.hookStatus.codex.hasBackup ? "（已存在）" : "（首次写入自动创建）")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Button("启用 Codex Hook") {
                            Task { await coordinator.enableCodexHook() }
                        }
                        Button("安全卸载", role: .destructive) {
                            Task { await coordinator.uninstallCodexHook() }
                        }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("旋钮 AI 联动与安全护栏")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("旋转：切换 6×6 焦点行 · 单击：消警并切至对应 AI 窗口（不发回车） · 双击：静默消警不切窗 · 长按：默认关闭")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("允许旋钮长按确认（默认关闭；仅前台已是目标 Codex / Antigravity 窗口时发送回车，custom 任务始终阻止）", isOn: knobLongPressBinding)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("离线任务状态模拟（仅写入内存聚合器，不改写 Hook 或 config.json）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("双源联测（Codex等待 + AGY运行）") {
                        Task { await coordinator.injectDualSourceLinkageDemo() }
                    }
                    Button("测试完成波纹") {
                        Task { await coordinator.previewCompletionBacklight(style: .rightToLeftRipple) }
                    }
                    Button("对比备选（青绿双呼吸）") {
                        Task { await coordinator.previewCompletionBacklight(style: .doublePulse) }
                    }
                    Button("清除模拟任务", role: .destructive) {
                        Task { await coordinator.clearSimulatedAITasks() }
                    }
                }
                HStack(spacing: 8) {
                    Button("Codex 进行中") {
                        Task { await coordinator.injectSimulatedAITask(source: .codex, state: .working) }
                    }
                    Button("AGY 进行中") {
                        Task { await coordinator.injectSimulatedAITask(source: .antigravity, state: .working) }
                    }
                    Button("Codex 等待确认") {
                        Task { await coordinator.injectSimulatedAITask(source: .codex, state: .awaitingUser) }
                    }
                    Button("AGY 等待确认") {
                        Task { await coordinator.injectSimulatedAITask(source: .antigravity, state: .awaitingUser) }
                    }
                    Button("Codex 失败") {
                        Task { await coordinator.injectSimulatedAITask(source: .codex, state: .failed) }
                    }
                    Button("自定义 已取消") {
                        Task { await coordinator.injectSimulatedAITask(source: .custom, state: .cancelled) }
                    }
                }
            }
        }
    }

    private var matrixPreviewGrid: some View {
        let frame = coordinator.aiSnapshot.matrixPreviewFrame
            ?? AIMultiTaskMatrixRenderer.frame(
                tasks: coordinator.aiSnapshot.visibleTasks,
                focusedTaskID: coordinator.aiSnapshot.focusedTaskID,
                acknowledgedEventIDs: coordinator.aiSnapshot.acknowledgedEventIDs,
                phase: 0
            )
        let pixels = frame?.pixels ?? Array(repeating: RGBColor(red: 0, green: 0, blue: 0), count: 36)

        return VStack(spacing: 4) {
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(0..<6, id: \.self) { col in
                        let idx = row * 6 + col
                        let rgb = idx < pixels.count ? pixels[idx] : RGBColor(red: 0, green: 0, blue: 0)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color(
                                red: Double(rgb.red) / 255.0,
                                green: Double(rgb.green) / 255.0,
                                blue: Double(rgb.blue) / 255.0
                            ))
                            .frame(width: 16, height: 16)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3)
                                    .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                            )
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.black.opacity(0.88))
        )
    }

    private func aiTaskRow(_ event: AIEvent) -> some View {
        let isFocused = (event.task == coordinator.aiSnapshot.focusedTaskID)
        let isAcknowledged = (coordinator.aiSnapshot.acknowledgedEventIDs[event.task] == event.id)
        let srcRGB = AIMultiTaskMatrixRenderer.sourceColor(for: event.task.source)
        let srcColor = Color(
            red: Double(srcRGB.red) / 255.0,
            green: Double(srcRGB.green) / 255.0,
            blue: Double(srcRGB.blue) / 255.0
        )

        return HStack(spacing: 8) {
            Text(isFocused ? "★" : "·")
                .font(.caption.bold())
                .foregroundStyle(isFocused ? .yellow : .secondary)

            Text(AppCoordinator.aiSourceLabel(event.task.source))
                .font(.caption2.bold())
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(srcColor.opacity(0.22), in: Capsule())
                .foregroundStyle(srcColor)

            Text(event.task.identifier)
                .font(.caption.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            Text(AppCoordinator.aiStateLabel(event.state))
                .font(.caption2)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(aiStateBadgeColor(event.state).opacity(0.18), in: Capsule())
                .foregroundStyle(aiStateBadgeColor(event.state))

            if event.state == .awaitingUser || event.state == .failed {
                Text(isAcknowledged ? "已消警" : "未消警")
                    .font(.caption2)
                    .foregroundStyle(isAcknowledged ? Color.secondary : Color.orange)
            }

            Button("聚焦") {
                Task { await coordinator.focusAITask(event.task) }
            }
            .buttonStyle(.borderless)
            .font(.caption)

            if (event.state == .awaitingUser || event.state == .failed) && !isAcknowledged {
                Button("消警") {
                    Task { await coordinator.acknowledgeAITask(event.task) }
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isFocused ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            Task { await coordinator.focusAITask(event.task) }
        }
    }

    private func aiStateBadgeColor(_ state: AITaskState) -> Color {
        switch state {
        case .working: .cyan
        case .awaitingUser: .orange
        case .failed: .red
        case .completed: .green
        case .cancelled: .red
        }
    }

    // MARK: - 5. 多动画素材库与 84 键坐标核验（M4）

    private var libraryAndScannerSection: some View {
        Section("多动画素材库与 84 键坐标核验（M4）") {
            if coordinator.selectedTransport == .wireless {
                Label(
                    "2.4G 下含背光动画与扫灯限幅 3 FPS（动画可能掉帧）；纯点阵作品最高 6 FPS。流畅体验建议使用有线 USB（最高 30 FPS）。",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("内置示例作品（可直接预览或存入素材库）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(LightingBuiltInPresets.all) { preset in
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.title)
                                .font(.subheadline.weight(.medium))
                            Text(preset.summary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("预览") {
                            Task {
                                await coordinator.previewLibraryAnimation(preset.animation, label: preset.title)
                            }
                        }
                        Button("存入素材库") {
                            Task {
                                await coordinator.saveBuiltInPresetToLibrary(preset)
                            }
                        }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("我的动画素材库（\(coordinator.configuration.animations.count) / \(LightingLibrary.defaultMaxItems)）")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TextField("新作品名称（例如：深夜护眼）", text: $newAnimationName)
                        .textFieldStyle(.roundedBorder)
                    Toggle("含背光", isOn: $newAnimationIncludesBacklight)
                        .toggleStyle(.checkbox)
                    Button("新建作品") {
                        let draft = newAnimationName
                        let withBacklight = newAnimationIncludesBacklight
                        Task {
                            await coordinator.createCustomAnimation(name: draft, includeBacklight: withBacklight)
                            if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                newAnimationName = ""
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }

                if coordinator.configuration.animations.isEmpty {
                    Text("素材库暂无自定义作品，可从上方内置示例存入或新建作品。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    let activeScene = coordinator.configuration.scenes.first { $0.id == coordinator.activeSceneID }
                    ForEach(coordinator.configuration.animations) { saved in
                        libraryItemRow(saved, activeSceneAmbientID: activeScene?.ambientAnimationID)
                    }
                }

                HStack(spacing: 8) {
                    Picker("导入冲突策略", selection: $importConflictPolicy) {
                        ForEach(LightingImportConflictPolicy.allCases, id: \.self) { policy in
                            Text(policy.label).tag(policy)
                        }
                    }
                    .labelsHidden()
                    Button("导入 JSON…") {
                        importLibraryWithPanel()
                    }
                    Button("导出整库 JSON…") {
                        exportWholeLibraryWithPanel()
                    }
                    .disabled(coordinator.configuration.animations.isEmpty)
                    Button("停止预览") {
                        Task { await coordinator.stopLibraryPreview() }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("84 键物理坐标核验（M4-CP1）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(YogoKeyLayout.unmappedHardwareControlsNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("行色图例：R0 红 · R1 橙琥珀 · R2 绿 · R3 青 · R4 蓝 · R5 紫")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if let summary = coordinator.activeScannerSummary {
                    Label(summary, systemImage: "lightbulb.max.fill")
                        .font(.caption)
                        .foregroundStyle(.cyan)
                }

                HStack(spacing: 8) {
                    ForEach(KeyLayoutScanMode.allCases) { mode in
                        Button(mode.label) {
                            Task { await coordinator.startKeyLayoutScan(mode: mode) }
                        }
                    }
                    Button("停止扫灯并恢复", role: .destructive) {
                        Task { await coordinator.stopKeyLayoutScan() }
                    }
                }
                .disabled(coordinator.isBusy)

                HStack(spacing: 6) {
                    Text("单行快选：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(0..<YogoKeyLayout.rowCount, id: \.self) { row in
                        Button("R\(row)") {
                            Task { await coordinator.highlightSingleRow(row) }
                        }
                    }
                }
                .disabled(coordinator.isBusy)

                HStack(spacing: 8) {
                    Text("单键步进：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("上一个") {
                        scannerSelectedKeyIndex = (scannerSelectedKeyIndex + YogoKeyLayout.keyCount - 1) % YogoKeyLayout.keyCount
                        Task { await coordinator.highlightSingleKey(scannerSelectedKeyIndex) }
                    }
                    if let pos = YogoKeyLayout.position(for: scannerSelectedKeyIndex) {
                        Text("#\(pos.index) · \(pos.label) (R\(pos.row), C\(pos.column))")
                            .font(.caption.monospaced())
                            .frame(minWidth: 165, alignment: .center)
                    }
                    Button("下一个") {
                        scannerSelectedKeyIndex = (scannerSelectedKeyIndex + 1) % YogoKeyLayout.keyCount
                        Task { await coordinator.highlightSingleKey(scannerSelectedKeyIndex) }
                    }
                    Button("亮起该键") {
                        Task { await coordinator.highlightSingleKey(scannerSelectedKeyIndex) }
                    }
                }
                .disabled(coordinator.isBusy)
            }
        }
    }

    private func libraryItemRow(_ saved: SavedLightingAnimation, activeSceneAmbientID: UUID?) -> some View {
        let isAmbientBound = (activeSceneAmbientID == saved.id)
        let hasPixels = saved.animation.keyframes.first?.frame.pixels != nil
        let hasKeys = saved.animation.keyframes.first?.frame.keys != nil
        let channelTag: String = switch (hasPixels, hasKeys) {
        case (true, true): "双通道"
        case (true, false): "纯点阵"
        case (false, true): "纯背光"
        case (false, false): "空"
        }

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(saved.animation.name)
                    .font(.subheadline.weight(.medium))
                Text(channelTag)
                    .font(.caption2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.16), in: Capsule())
                Text("\(String(format: "%.1f", saved.animation.duration))s\(saved.animation.loops ? " 循环" : " 单次")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                if isAmbientBound {
                    Text("当前场景常驻")
                        .font(.caption2.bold())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
                Spacer()
                Button("预览") {
                    Task { await coordinator.previewLibraryAnimation(saved.animation) }
                }
                .buttonStyle(.borderless)
                Button(isAmbientBound ? "取消常驻" : "设为常驻") {
                    Task {
                        await coordinator.bindSceneAmbientAnimation(
                            sceneID: coordinator.activeSceneID,
                            animationID: isAmbientBound ? nil : saved.id
                        )
                    }
                }
                .buttonStyle(.borderless)
                Button("复制") {
                    Task { await coordinator.duplicateLibraryAnimation(id: saved.id) }
                }
                .buttonStyle(.borderless)
                Button("重命名") {
                    renamingItemID = saved.id
                    renameDraft = saved.animation.name
                }
                .buttonStyle(.borderless)
                Button("导出") {
                    exportLibraryItemWithPanel(item: saved)
                }
                .buttonStyle(.borderless)
                Button("删除", role: .destructive) {
                    Task { await coordinator.deleteLibraryAnimation(id: saved.id) }
                }
                .buttonStyle(.borderless)
            }

            if renamingItemID == saved.id {
                HStack(spacing: 6) {
                    TextField("新名称", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                    Button("确定") {
                        let targetID = saved.id
                        let targetName = renameDraft
                        renamingItemID = nil
                        Task { await coordinator.renameLibraryAnimation(id: targetID, to: targetName) }
                    }
                    Button("取消", role: .cancel) {
                        renamingItemID = nil
                    }
                }
            }
        }
        .padding(.vertical, 3)
    }

    // MARK: - 6. 6×6 输入法「中/英」状态指示（M4-CP2）

    private var inputMethodIndicatorSection: some View {
        Section("6×6 输入法「中/英」状态指示（M4-CP2）") {
            Toggle("启用 6×6 输入法状态指示（纯 Carbon HIToolbox，零输入监控/零击键记录）", isOn: inputMethodIndicatorBinding)

            Picker("显示模式", selection: inputMethodModeBinding) {
                ForEach(InputMethodIndicatorMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("6×6 角标实时预览")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    inputMethodPreviewGrid
                    VStack(alignment: .leading, spacing: 2) {
                        Text("暖红珊瑚：中文「中」 · 天青蓝：英文「A」 · 浅灰白：其他「?」")
                        Text("图层优先级：.widget (20)，自动让位给 AI 看板 (30)、旋钮 (50) 与紧急提醒 (60)")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("当前识别", value: coordinator.inputMethodSnapshot.state?.label ?? "未识别")
                    LabeledContent("输入源 ID", value: coordinator.inputMethodSnapshot.descriptor?.sourceID ?? "无")
                    if let modeID = coordinator.inputMethodSnapshot.descriptor?.inputModeID, !modeID.isEmpty {
                        LabeledContent("子模式 ID", value: modeID)
                    }
                    if let langs = coordinator.inputMethodSnapshot.descriptor?.languages, !langs.isEmpty {
                        LabeledContent("语言标签", value: langs.joined(separator: ", "))
                    }

                    HStack(spacing: 8) {
                        Button("预览「中」") {
                            Task { await coordinator.previewInputMethodIndicator(.chinese) }
                        }
                        Button("预览「英」") {
                            Task { await coordinator.previewInputMethodIndicator(.english) }
                        }
                        Button("刷新当前输入法") {
                            Task { await coordinator.refreshInputMethodIndicator() }
                        }
                    }
                }
            }
        }
    }

    private var inputMethodPreviewGrid: some View {
        let frame = coordinator.inputMethodSnapshot.previewFrame
            ?? (try? InputMethodIndicatorRenderer.frame(for: coordinator.inputMethodSnapshot.state ?? .english))
        let pixels = frame?.pixels ?? Array(repeating: RGBColor(red: 0, green: 0, blue: 0), count: 36)

        return VStack(spacing: 4) {
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(0..<6, id: \.self) { col in
                        let idx = row * 6 + col
                        let rgb = idx < pixels.count ? pixels[idx] : RGBColor(red: 0, green: 0, blue: 0)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color(
                                red: Double(rgb.red) / 255.0,
                                green: Double(rgb.green) / 255.0,
                                blue: Double(rgb.blue) / 255.0
                            ))
                            .frame(width: 16, height: 16)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3)
                                    .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                            )
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.black.opacity(0.88))
        )
    }

    // MARK: - 7. 诊断日志与导出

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

    private var aiMonitoringBinding: Binding<Bool> {
        Binding(
            get: { coordinator.enableAIMonitoring },
            set: { newValue in
                Task {
                    await coordinator.setEnableAIMonitoring(newValue)
                }
            }
        )
    }

    private var multiTaskDashboardBinding: Binding<Bool> {
        Binding(
            get: { coordinator.enableMultiTaskDashboard },
            set: { newValue in
                Task {
                    await coordinator.setEnableMultiTaskDashboard(newValue)
                }
            }
        )
    }

    private var knobLongPressBinding: Binding<Bool> {
        Binding(
            get: { coordinator.allowKnobLongPressConfirmation },
            set: { newValue in
                Task {
                    await coordinator.setAllowKnobLongPressConfirmation(newValue)
                }
            }
        )
    }

    private var activeSceneAmbientBinding: Binding<UUID?> {
        Binding(
            get: {
                coordinator.configuration.scenes.first { $0.id == coordinator.activeSceneID }?.ambientAnimationID
            },
            set: { newValue in
                let sceneID = coordinator.activeSceneID
                Task {
                    await coordinator.bindSceneAmbientAnimation(sceneID: sceneID, animationID: newValue)
                }
            }
        )
    }

    private var inputMethodIndicatorBinding: Binding<Bool> {
        Binding(
            get: { coordinator.enableInputMethodIndicator },
            set: { newValue in
                Task {
                    await coordinator.setEnableInputMethodIndicator(newValue)
                }
            }
        )
    }

    private var inputMethodModeBinding: Binding<InputMethodIndicatorMode> {
        Binding(
            get: { coordinator.inputMethodIndicatorMode },
            set: { newValue in
                Task {
                    await coordinator.setInputMethodIndicatorMode(newValue)
                }
            }
        )
    }

    private func exportLibraryItemWithPanel(item: SavedLightingAnimation) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        let safeName = item.animation.name.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(safeName).json"
        panel.title = "导出单作品 JSON"
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await coordinator.exportLibraryItemJSON(id: item.id, to: url)
            }
        }
    }

    private func exportWholeLibraryWithPanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "yogo-lighting-library.json"
        panel.title = "导出整库 JSON"
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await coordinator.exportWholeLibraryJSON(to: url)
            }
        }
    }

    private func importLibraryWithPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = "导入动画 JSON（支持单作品 / 整库 / 旧单文件）"
        if panel.runModal() == .OK, let url = panel.url {
            let policy = importConflictPolicy
            Task {
                await coordinator.importLibraryJSON(from: url, conflictPolicy: policy)
            }
        }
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
