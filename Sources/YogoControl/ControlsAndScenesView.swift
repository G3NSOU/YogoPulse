import SwiftUI
import YogoCore
import YogoHID

struct ControlsAndScenesView: View {
    enum ControlsMode: String, CaseIterable, Identifiable {
        case hostActions
        case onboardRemap
        case macroManager

        var id: String { rawValue }
        var label: String {
            switch self {
            case .hostActions: "主机动作与场景"
            case .onboardRemap: "板载改键"
            case .macroManager: "宏管理"
            }
        }
        var systemImage: String {
            switch self {
            case .hostActions: "command.square"
            case .onboardRemap: "keyboard.badge.ellipsis"
            case .macroManager: "record.circle"
            }
        }
    }

    private enum ActionKind: String, CaseIterable, Identifiable {
        case openApplication
        case systemCommand
        case shortcut
        case switchScene
        case dotMatrixBrightness

        var id: String { rawValue }
        var label: String {
            switch self {
            case .openApplication: "打开应用"
            case .systemCommand: "系统指令"
            case .shortcut: "快捷键"
            case .switchScene: "切换场景"
            case .dotMatrixBrightness: "点阵亮度"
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

    let coordinator: AppCoordinator

    @State private var controlsMode: ControlsMode = .hostActions
    @State private var selectedControl: KeyboardControl = .sideUpper
    @State private var selectedGesture: KeyGesture = .singlePress
    @State private var actionKind: ActionKind = .openApplication
    @State private var targetBundleID = "com.openai.codex"
    @State private var targetAppDisplayName = "Codex"
    @State private var shortcutKeyCode: UInt16 = 21
    @State private var useCommand = true
    @State private var useControl = false
    @State private var useOption = false
    @State private var useShift = true
    private enum SystemCommandSelection: Hashable {
        case command(SystemCommand)
        case customPath
    }

    @State private var targetSceneID = YogoConfiguration.defaultSceneID
    @State private var brightnessDeltaStep: Double = 0.10
    @State private var selectedSystemCommandSelection: SystemCommandSelection = .command(.missionControl)
    @State private var targetOpenPath = "~/Downloads"
    @State private var selectedSceneID = YogoConfiguration.defaultSceneID
    @State private var newSceneName = ""
    @State private var newBundleIDDraft = ""

    var body: some View {
        VStack(spacing: 0) {
            controlsModeBar
            Divider().opacity(0.22)

            switch controlsMode {
            case .hostActions:
                hostActionsBody
            case .onboardRemap:
                OnboardKeyRemapView(coordinator: coordinator)
            case .macroManager:
                OnboardMacroManagerView(coordinator: coordinator)
            }
        }
        .onChange(of: coordinator.pendingMacroJumpIndex) { _, idx in
            guard idx != nil else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                controlsMode = .macroManager
            }
        }
        .onChange(of: coordinator.pendingRemapJumpMacroIndex) { _, idx in
            guard idx != nil else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                controlsMode = .onboardRemap
            }
        }
    }

    private var controlsModeBar: some View {
        HStack {
            CapsuleSegmentedControl(
                selection: Binding<ControlsMode>(
                    get: { controlsMode },
                    set: { next in
                        withAnimation(.easeInOut(duration: 0.18)) {
                            controlsMode = next
                        }
                    }
                ),
                options: ControlsMode.allCases.map {
                    CapsuleSegmentOption(value: $0, label: $0.label, systemImage: $0.systemImage)
                },
                style: .primaryNav
            )
            Spacer(minLength: 8)
            Text(controlsModeSubtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
    }

    private var controlsModeSubtitle: String {
        switch controlsMode {
        case .hostActions:
            "侧键与旋钮手势 · 前台 App 自动场景 · 双权限监听"
        case .onboardRemap:
            "Base / Fn 双层 89 物理槽 · 组合键/多媒体/火力键 · 宏绑定"
        case .macroManager:
            "实时按键录制 · 步骤延迟编辑 · 备份校验写入 0x2D（1024 B 上限）"
        }
    }

    private var hostActionsBody: some View {
        ConsolePage {
            permissionsBanner

            RealisticKeyboardCanvasView(
                mode: .controlPicker,
                frame: nil,
                selectedControl: selectedControl,
                highlightedControl: coordinator.recentTriggeredControl,
                rotaryAngleDegrees: coordinator.rotaryAngleDegrees,
                triggers: coordinator.configuration.triggers,
                onSelectControl: { control in
                    selectedControl = control
                }
            )

            SideKeyKnobGuideCard(coordinator: coordinator, style: .controlsPanel)

            AdaptiveColumnsLayout(minColumnWidth: 340, maxColumns: 2, spacing: 16) {
                controlEditorCard
                sceneManagerCard
            }
        }
        .onAppear {
            coordinator.refreshPermissions()
            if !coordinator.configuration.scenes.contains(where: { $0.id == selectedSceneID }) {
                selectedSceneID = coordinator.configuration.defaultSceneID
            }
            syncEditorFromExistingRule()
        }
        .onChange(of: selectedControl) { _, _ in
            if isRotaryTurnControl(selectedControl) {
                selectedGesture = .singlePress
            }
            syncEditorFromExistingRule()
        }
        .onChange(of: selectedGesture) { _, _ in
            syncEditorFromExistingRule()
        }
        .onChange(of: selectedSceneID) { _, _ in
            syncEditorFromExistingRule()
        }
    }

    // MARK: - Dual Permission & Listener Health Strip (Aligned with OverviewView.liveLayerStrip)

    private var permissionsBanner: some View {
        let dualOK = coordinator.isInputMonitoringAuthorized && coordinator.isAccessibilityAuthorized
        return HStack(alignment: .center, spacing: 10) {
            FlowLayout(spacing: 8, lineSpacing: 6) {
                if dualOK {
                    StatusChip(
                        text: "双权限已就绪",
                        systemImage: "checkmark.shield.fill",
                        color: .green,
                        filled: true
                    )
                    StatusChip(
                        text: coordinator.isInputListenerRunning ? "后台监听运行中" : "后台监听已暂停",
                        systemImage: "waveform.path",
                        color: coordinator.isInputListenerRunning ? .accentColor : .secondary,
                        filled: coordinator.isInputListenerRunning
                    )
                } else {
                    StatusChip(
                        text: "输入监控：\(coordinator.isInputMonitoringAuthorized ? "已授权" : "未授权")",
                        systemImage: coordinator.isInputMonitoringAuthorized ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                        color: coordinator.isInputMonitoringAuthorized ? .green : .orange,
                        filled: true
                    )
                    StatusChip(
                        text: "辅助功能：\(coordinator.isAccessibilityAuthorized ? "已授权" : "未授权")",
                        systemImage: coordinator.isAccessibilityAuthorized ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                        color: coordinator.isAccessibilityAuthorized ? .green : .orange,
                        filled: true
                    )
                }
            }

            Spacer(minLength: 8)

            permissionTrailingControls(dualOK: dualOK)
        }
    }

    @ViewBuilder
    private func permissionTrailingControls(dualOK: Bool) -> some View {
        if dualOK {
            HStack(spacing: 12) {
                Toggle("后台监听", isOn: inputActionsBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Toggle("旋钮灯效反馈", isOn: knobFeedbackBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
        } else {
            HStack(spacing: 6) {
                if !coordinator.isInputMonitoringAuthorized {
                    Button("授权输入监控") { coordinator.openInputMonitoringSettings() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                if !coordinator.isAccessibilityAuthorized {
                    Button("授权辅助功能") { coordinator.openAccessibilitySettings() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Button("刷新") { coordinator.refreshPermissions() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    // MARK: - Left: Selected Control & Gesture Rules

    private var controlEditorCard: some View {
        let boundTrigger = coordinator.configuration.triggers.first { $0.control == selectedControl }
        let targetScene = currentEditingScene
        let matchingRules = (targetScene?.actionRules ?? []).filter { $0.control == selectedControl }
        let isLearningThis = (coordinator.learningControl == selectedControl)

        return SectionCard("按键动作编辑", systemImage: "command.square") {
            VStack(alignment: .leading, spacing: 12) {
                // Control selector & learning button
                HStack(spacing: 8) {
                    Picker("物理控件", selection: $selectedControl) {
                        ForEach(editableControls, id: \.self) { control in
                            Text(AppCoordinator.controlLabel(control)).tag(control)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 160)

                    Spacer(minLength: 8)

                    if isLearningThis {
                        Button("取消学习", role: .cancel) {
                            Task { await coordinator.cancelLearningTrigger() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Button("学习触发键") {
                            Task { await coordinator.beginLearningTrigger(for: selectedControl) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!coordinator.isInputListenerRunning)
                    }
                }

                if isLearningThis {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("请直接按下或旋转键盘上的「\(AppCoordinator.controlLabel(selectedControl))」以完成绑定…")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.accentColor.opacity(0.12))
                    )
                }

                // Trigger binding summary
                HStack(spacing: 8) {
                    Text("触发键")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let boundTrigger {
                        StatusChip(text: boundTrigger.trigger.label, color: .accentColor, filled: true)
                        if boundTrigger.trigger.macOSVirtualKeyCodeToSuppress != nil {
                            StatusChip(
                                text: coordinator.isTriggerKeySuppressionActive ? "已拦截字符" : "拦截待启用",
                                systemImage: coordinator.isTriggerKeySuppressionActive ? "checkmark.circle.fill" : "exclamationmark.circle",
                                color: coordinator.isTriggerKeySuppressionActive ? .green : .orange,
                                filled: true
                            )
                        }
                        Spacer(minLength: 4)
                        Button("解绑") {
                            Task { await coordinator.removeTrigger(for: selectedControl) }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    } else {
                        Text("未绑定（点击右上角「学习触发键」）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                }

                Divider().opacity(0.35)

                // Gesture & Action Kind form
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("触发手势")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        if isRotaryTurnControl(selectedControl) {
                            Text("旋转单步即刻触发")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            CapsuleSegmentedControl(
                                selection: $selectedGesture,
                                options: KeyGesture.allCases.map {
                                    CapsuleSegmentOption(value: $0, label: $0.label)
                                },
                                style: .regular,
                                expandsToFill: true
                            )
                        }
                    }

                    GridRow {
                        Text("动作类型")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        CapsuleSegmentedControl(
                            selection: $actionKind,
                            options: ActionKind.allCases.map {
                                CapsuleSegmentOption(value: $0, label: $0.label)
                            },
                            style: .regular,
                            expandsToFill: true
                        )
                    }
                }

                // Action payload controls
                actionDetailControls

                // Primary action bar
                HStack(spacing: 8) {
                    Button("保存到「\(targetScene?.name ?? "默认")」") {
                        let action = buildSelectedAction()
                        let sid = targetScene?.id
                        Task {
                            await coordinator.saveGestureRule(
                                control: selectedControl,
                                gesture: selectedGesture,
                                action: action,
                                sceneID: sid
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("模拟触发") {
                        Task { await coordinator.simulateGesture(control: selectedControl, gesture: selectedGesture) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer(minLength: 0)
                }

                // Saved rules for this control in the active editing scene
                Divider().opacity(0.35)
                VStack(alignment: .leading, spacing: 6) {
                    Text("「\(targetScene?.name ?? "默认")」中该控件的已存规则")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    if matchingRules.isEmpty {
                        Text("暂无已保存规则，配置上方动作后点击保存。")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(.vertical, 4)
                    } else {
                        ForEach(matchingRules) { rule in
                            let isSelectedRule = (rule.gesture == selectedGesture)
                            HStack(spacing: 8) {
                                StatusChip(text: rule.gesture.label, color: isSelectedRule ? .accentColor : .secondary, filled: isSelectedRule)
                                Text(AppCoordinator.actionLabel(rule.action))
                                    .font(.caption)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 4)
                                Button(role: .destructive) {
                                    Task { await coordinator.removeGestureRule(id: rule.id, fromSceneID: targetScene?.id) }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .help("删除规则")
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .liquidGlassTile(isActive: isSelectedRule, cornerRadius: 8)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selectedGesture = rule.gesture
                                applyRuleToEditor(rule.action)
                            }
                        }
                    }
                }

                if let latest = coordinator.latestInputEventSummary {
                    Divider().opacity(0.3)
                    HStack(spacing: 6) {
                        Image(systemName: "waveform.path")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("最近捕获：\(latest)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var actionDetailControls: some View {
        switch actionKind {
        case .openApplication:
            VStack(alignment: .leading, spacing: 6) {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(presetApps, id: \.bundleID) { app in
                        let selected = (targetBundleID == app.bundleID)
                        Button(app.name) {
                            targetAppDisplayName = app.name
                            targetBundleID = app.bundleID
                        }
                        .buttonStyle(.bordered)
                        .tint(selected ? .accentColor : nil)
                        .controlSize(.small)
                    }

                    Button("选择应用…") {
                        if let picked = coordinator.pickApplicationBundleID() {
                            targetAppDisplayName = picked.name
                            targetBundleID = picked.bundleID
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Text("Bundle ID：\(targetBundleID)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

        case .shortcut:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ShortcutRecorderField(
                        keyCode: $shortcutKeyCode,
                        modifiers: shortcutModifiersBinding,
                        includeModifiersInDisplay: false
                    )
                    .id("\(selectedControl)-\(selectedGesture.rawValue)")

                    Toggle("⌘", isOn: $useCommand).toggleStyle(.button).controlSize(.small)
                    Toggle("⌃", isOn: $useControl).toggleStyle(.button).controlSize(.small)
                    Toggle("⌥", isOn: $useOption).toggleStyle(.button).controlSize(.small)
                    Toggle("⇧", isOn: $useShift).toggleStyle(.button).controlSize(.small)
                }

                HStack(spacing: 8) {
                    Menu("常用快捷键预设…") {
                        ForEach(ShortcutPresetCategory.allCases) { category in
                            Menu(category.title) {
                                ForEach(ShortcutPresetCatalog.presets(in: category)) { preset in
                                    Button("\(preset.title)（\(preset.shortcutText)）") {
                                        shortcutKeyCode = preset.keyCode
                                        useCommand = preset.modifiers.contains(.command)
                                        useControl = preset.modifiers.contains(.control)
                                        useOption = preset.modifiers.contains(.option)
                                        useShift = preset.modifiers.contains(.shift)
                                    }
                                }
                            }
                        }
                    }
                    .controlSize(.small)
                    .fixedSize()

                    Spacer(minLength: 4)

                    Text("当前：\(MacKeyCodeCatalog.formatShortcut(keyCode: shortcutKeyCode, modifiers: currentShortcutModifiers))")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

        case .switchScene:
            Picker("目标场景", selection: $targetSceneID) {
                ForEach(coordinator.configuration.scenes) { scene in
                    Text(scene.name).tag(scene.id)
                }
            }
            .controlSize(.small)

        case .dotMatrixBrightness:
            Picker("亮度调节方向", selection: $brightnessDeltaStep) {
                Text("点阵亮度 +10%").tag(0.10)
                Text("点阵亮度 -10%").tag(-0.10)
                Text("点阵亮度 +20%").tag(0.20)
                Text("点阵亮度 -20%").tag(-0.20)
            }
            .controlSize(.small)

        case .systemCommand:
            VStack(alignment: .leading, spacing: 8) {
                Picker("系统指令", selection: $selectedSystemCommandSelection) {
                    ForEach(SystemCommandCategory.allCases) { category in
                        Section(category.title) {
                            ForEach(SystemCommand.commands(in: category), id: \.self) { command in
                                Text(command.label).tag(SystemCommandSelection.command(command))
                            }
                            if category == .folders {
                                Text("打开指定文件夹 / 文件…").tag(SystemCommandSelection.customPath)
                            }
                        }
                    }
                }
                .controlSize(.small)

                switch selectedSystemCommandSelection {
                case .command(let command):
                    Text(command.detailDescription)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                case .customPath:
                    VStack(alignment: .leading, spacing: 6) {
                        FlowLayout(spacing: 6, lineSpacing: 6) {
                            ForEach([
                                ("下载", "~/Downloads"),
                                ("桌面", "~/Desktop"),
                                ("文稿", "~/Documents"),
                                ("主目录", "~")
                            ], id: \.1) { item in
                                Button(item.0) {
                                    targetOpenPath = item.1
                                }
                                .buttonStyle(.bordered)
                                .tint(targetOpenPath == item.1 ? .accentColor : nil)
                                .controlSize(.small)
                            }

                            Button("选择文件夹 / 文件…") {
                                if let picked = coordinator.pickPathForAction() {
                                    targetOpenPath = picked
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Text("路径：\(targetOpenPath)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
    }

    // MARK: - Right: Scene Profiles & Auto-Matching

    private var sceneManagerCard: some View {
        let selectedScene = currentEditingScene

        return SectionCard("场景与自动匹配", systemImage: "rectangle.stack") {
            if !coordinator.configuration.scenes.contains(where: { $0.id == "coding" }) {
                Button("添加编码示例") {
                    Task { await coordinator.ensureSampleCodingScene() }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                // Wrapping scene selector chips
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(coordinator.configuration.scenes) { scene in
                        let isEditing = (selectedSceneID == scene.id)
                        let isActive = (coordinator.activeSceneID == scene.id)
                        let isManual = (coordinator.manualSceneID == scene.id)
                        Button {
                            selectedSceneID = scene.id
                        } label: {
                            HStack(spacing: 5) {
                                if isActive {
                                    Circle().fill(Color.green).frame(width: 6, height: 6)
                                }
                                Text(scene.name)
                                    .font(.caption.weight(isEditing ? .semibold : .medium))
                                if isManual {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 8.5))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule().fill(isEditing ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                            )
                            .overlay(
                                Capsule().strokeBorder(isEditing ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 0.8)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Create new scene
                HStack(spacing: 6) {
                    TextField("输入新场景名称…", text: $newSceneName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                    Button("新建场景") {
                        let draft = newSceneName
                        newSceneName = ""
                        Task { await coordinator.createScene(name: draft, appBundleIdentifiers: []) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(newSceneName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let scene = selectedScene {
                    Divider().opacity(0.35)

                    // Ambient animation binding
                    HStack(spacing: 8) {
                        Text("空闲常驻动画")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Picker("常驻动画", selection: Binding(
                            get: { scene.ambientAnimationID },
                            set: { newID in
                                Task { await coordinator.bindSceneAmbientAnimation(sceneID: scene.id, animationID: newID) }
                            }
                        )) {
                            Text("无（交回原厂）").tag(Optional<UUID>.none)
                            ForEach(coordinator.configuration.animations) { saved in
                                Text(saved.animation.name).tag(Optional(saved.id))
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: 200)
                    }

                    // Foreground App Bundle IDs
                    VStack(alignment: .leading, spacing: 8) {
                        Text("自动匹配前台应用（Bundle ID）")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)

                        if scene.appBundleIdentifiers.isEmpty {
                            Text(
                                scene.id == coordinator.configuration.defaultSceneID
                                    ? "默认兜底场景：未命中其他场景时自动生效。"
                                    : "暂未绑定前台应用，添加后切到对应应用将自动激活本场景。"
                            )
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        } else {
                            FlowLayout(spacing: 6, lineSpacing: 6) {
                                ForEach(scene.appBundleIdentifiers, id: \.self) { bundleID in
                                    HStack(spacing: 5) {
                                        Text(bundleID)
                                            .font(.caption2.monospaced())
                                            .lineLimit(1)
                                        Button {
                                            let remaining = scene.appBundleIdentifiers.filter { $0 != bundleID }
                                            Task { await coordinator.updateSceneAppBundles(sceneID: scene.id, bundleIdentifiers: remaining) }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .liquidGlassTile(isActive: false, cornerRadius: 7)
                                }
                            }
                        }

                        if scene.id != coordinator.configuration.defaultSceneID {
                            HStack(spacing: 6) {
                                TextField("如 com.apple.Xcode", text: $newBundleIDDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .controlSize(.small)
                                Button("添加") {
                                    let added = newBundleIDDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !added.isEmpty else { return }
                                    newBundleIDDraft = ""
                                    var next = scene.appBundleIdentifiers
                                    if !next.contains(added) { next.append(added) }
                                    Task { await coordinator.updateSceneAppBundles(sceneID: scene.id, bundleIdentifiers: next) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(newBundleIDDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                Button("选择 App…") {
                                    if let picked = coordinator.pickApplicationBundleID() {
                                        var next = scene.appBundleIdentifiers
                                        if !next.contains(picked.bundleID) { next.append(picked.bundleID) }
                                        Task { await coordinator.updateSceneAppBundles(sceneID: scene.id, bundleIdentifiers: next) }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }

                    Spacer(minLength: 4)
                    Divider().opacity(0.35)

                    HStack {
                        Button(coordinator.manualSceneID == scene.id ? "取消手动锁定" : "锁定为当前场景") {
                            Task {
                                await coordinator.activateManualScene(identifier: coordinator.manualSceneID == scene.id ? nil : scene.id)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer(minLength: 8)

                        if scene.id != coordinator.configuration.defaultSceneID {
                            Button("删除场景", role: .destructive) {
                                let toDelete = scene.id
                                selectedSceneID = coordinator.configuration.defaultSceneID
                                Task { await coordinator.deleteScene(id: toDelete) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private var currentEditingScene: SceneProfile? {
        coordinator.configuration.scenes.first { $0.id == selectedSceneID }
            ?? coordinator.configuration.scenes.first { $0.id == coordinator.configuration.defaultSceneID }
            ?? coordinator.configuration.scenes.first
    }

    private func isRotaryTurnControl(_ control: KeyboardControl) -> Bool {
        control == .rotaryClockwise || control == .rotaryCounterclockwise
    }

    private func syncEditorFromExistingRule() {
        guard let rule = currentEditingScene?.actionRules.first(where: {
            $0.control == selectedControl && $0.gesture == selectedGesture
        }) else {
            return
        }
        applyRuleToEditor(rule.action)
    }

    private func applyRuleToEditor(_ action: KeyboardAction) {
        switch action {
        case .openApplication(let bundleID):
            actionKind = .openApplication
            targetBundleID = bundleID
            targetAppDisplayName = presetApps.first(where: { $0.bundleID == bundleID })?.name ?? bundleID
        case .shortcut(let keyCode, let modifiers):
            actionKind = .shortcut
            shortcutKeyCode = keyCode
            useCommand = modifiers.contains(.command)
            useControl = modifiers.contains(.control)
            useOption = modifiers.contains(.option)
            useShift = modifiers.contains(.shift)
        case .switchScene(let sceneID):
            actionKind = .switchScene
            targetSceneID = sceneID
        case .adjustDotMatrixBrightness(let delta):
            actionKind = .dotMatrixBrightness
            brightnessDeltaStep = delta >= 0 ? (delta >= 0.15 ? 0.20 : 0.10) : (delta <= -0.15 ? -0.20 : -0.10)
        case .systemCommand(let command):
            actionKind = .systemCommand
            selectedSystemCommandSelection = .command(command)
        case .openPath(let path):
            actionKind = .systemCommand
            selectedSystemCommandSelection = .customPath
            targetOpenPath = SystemPathFormatter.abbreviateHome(path)
        }
    }

    private func buildSelectedAction() -> KeyboardAction {
        switch actionKind {
        case .openApplication:
            return .openApplication(bundleIdentifier: targetBundleID)
        case .shortcut:
            var mods: Set<ActionModifier> = []
            if useCommand { mods.insert(.command) }
            if useControl { mods.insert(.control) }
            if useOption { mods.insert(.option) }
            if useShift { mods.insert(.shift) }
            return .shortcut(keyCode: shortcutKeyCode, modifiers: mods)
        case .switchScene:
            let validID = coordinator.configuration.scenes.contains(where: { $0.id == targetSceneID })
                ? targetSceneID
                : coordinator.configuration.defaultSceneID
            return .switchScene(identifier: validID)
        case .dotMatrixBrightness:
            return .adjustDotMatrixBrightness(delta: brightnessDeltaStep)
        case .systemCommand:
            switch selectedSystemCommandSelection {
            case .command(let command):
                return .systemCommand(command)
            case .customPath:
                let cleaned = targetOpenPath.trimmingCharacters(in: .whitespacesAndNewlines)
                return .openPath(path: cleaned.isEmpty ? "~" : cleaned)
            }
        }
    }

    private var currentShortcutModifiers: Set<ActionModifier> {
        var mods: Set<ActionModifier> = []
        if useCommand { mods.insert(.command) }
        if useControl { mods.insert(.control) }
        if useOption { mods.insert(.option) }
        if useShift { mods.insert(.shift) }
        return mods
    }

    private var shortcutModifiersBinding: Binding<Set<ActionModifier>> {
        Binding(
            get: { currentShortcutModifiers },
            set: { mods in
                useCommand = mods.contains(.command)
                useControl = mods.contains(.control)
                useOption = mods.contains(.option)
                useShift = mods.contains(.shift)
            }
        )
    }

    private var inputActionsBinding: Binding<Bool> {
        Binding(
            get: { coordinator.enableInputActions },
            set: { newValue in Task { await coordinator.setEnableInputActions(newValue) } }
        )
    }

    private var knobFeedbackBinding: Binding<Bool> {
        Binding(
            get: { coordinator.enableKnobFeedback },
            set: { newValue in Task { await coordinator.setEnableKnobFeedback(newValue) } }
        )
    }
}
