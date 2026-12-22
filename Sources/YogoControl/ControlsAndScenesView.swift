import SwiftUI
import YogoCore
import YogoHID

struct ControlsAndScenesView: View {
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
        ("4（截图等）", 21), ("Space", 49), ("K", 40), ("P", 35),
        ("C", 8), ("V", 9), ("Escape", 53), ("Return", 36)
    ]

    let coordinator: AppCoordinator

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
    @State private var targetSceneID = YogoConfiguration.defaultSceneID
    @State private var selectedSceneID = YogoConfiguration.defaultSceneID
    @State private var newSceneName = ""
    @State private var newBundleIDDraft = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                permissionsBanner

                YogoKeyboardCanvasView(
                    mode: .controlPicker,
                    frame: nil,
                    selectedControl: selectedControl,
                    highlightedControl: coordinator.recentTriggeredControl,
                    triggers: coordinator.configuration.triggers,
                    compact: true,
                    onSelectControl: { control in
                        selectedControl = control
                    }
                )

                HStack(alignment: .top, spacing: 14) {
                    controlEditorCard
                    sceneManagerCard
                }
            }
            .padding(22)
        }
        .onAppear {
            coordinator.refreshPermissions()
            if !coordinator.configuration.scenes.contains(where: { $0.id == selectedSceneID }) {
                selectedSceneID = coordinator.configuration.defaultSceneID
            }
        }
    }

    // MARK: - Collapsible Dual Permission Health Strip

    private var permissionsBanner: some View {
        let dualOK = coordinator.isInputMonitoringAuthorized && coordinator.isAccessibilityAuthorized
        return HStack(spacing: 10) {
            Image(systemName: dualOK ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .foregroundStyle(dualOK ? Color.green : Color.orange)

            if dualOK {
                Text("输入监控与辅助功能已就绪")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Toggle("后台监听", isOn: inputActionsBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Toggle("旋钮反馈", isOn: knobFeedbackBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("需要系统权限以启用按键动作与小键盘字符拦截")
                        .font(.subheadline.weight(.medium))
                    HStack(spacing: 12) {
                        Text("输入监控：\(coordinator.isInputMonitoringAuthorized ? "已授权" : "未授权")")
                            .font(.caption)
                            .foregroundStyle(coordinator.isInputMonitoringAuthorized ? .green : .orange)
                        Text("辅助功能：\(coordinator.isAccessibilityAuthorized ? "已授权" : "未授权")")
                            .font(.caption)
                            .foregroundStyle(coordinator.isAccessibilityAuthorized ? .green : .orange)
                    }
                }
                Spacer()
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
                    .buttonStyle(.borderless)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassCard(cornerRadius: 12, tint: dualOK ? .green : .orange)
    }

    // MARK: - Left: Selected Control & Gesture Rules

    private var controlEditorCard: some View {
        let boundTrigger = coordinator.configuration.triggers.first { $0.control == selectedControl }
        let targetScene = coordinator.configuration.scenes.first { $0.id == selectedSceneID }
            ?? coordinator.configuration.scenes.first { $0.id == coordinator.configuration.defaultSceneID }
        let matchingRules = (targetScene?.actionRules ?? []).filter { $0.control == selectedControl }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("控件", selection: $selectedControl) {
                    ForEach(editableControls, id: \.self) { control in
                        Text(AppCoordinator.controlLabel(control)).tag(control)
                    }
                }
                .labelsHidden()
                .frame(width: 130)

                Spacer()

                if coordinator.learningControl == selectedControl {
                    Button("取消学习", role: .cancel) {
                        Task { await coordinator.cancelLearningTrigger() }
                    }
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

            HStack(spacing: 8) {
                Text("当前绑定：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let boundTrigger {
                    Text(boundTrigger.trigger.label)
                        .font(.caption.monospaced())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                    if boundTrigger.trigger.macOSVirtualKeyCodeToSuppress != nil {
                        Text(coordinator.isTriggerKeySuppressionActive ? "已拦截字符" : "拦截待启用")
                            .font(.caption2)
                            .foregroundStyle(coordinator.isTriggerKeySuppressionActive ? .green : .orange)
                    }
                    Spacer()
                    Button("解绑") {
                        Task { await coordinator.removeTrigger(for: selectedControl) }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Text("未绑定触发键")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider().opacity(0.4)

            Picker("手势", selection: $selectedGesture) {
                ForEach(KeyGesture.allCases, id: \.self) { gesture in
                    Text(gesture.label).tag(gesture)
                }
            }
            .pickerStyle(.segmented)

            Picker("动作类型", selection: $actionKind) {
                ForEach(ActionKind.allCases) { kind in
                    Text(kind.label).tag(kind)
                }
            }
            .pickerStyle(.segmented)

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
                Text(targetBundleID)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)

            case .shortcut:
                HStack {
                    Picker("按键", selection: $shortcutKeyCode) {
                        ForEach(commonKeys, id: \.keyCode) { item in
                            Text(item.label).tag(item.keyCode)
                        }
                    }
                    Toggle("⌘", isOn: $useCommand).toggleStyle(.button).controlSize(.small)
                    Toggle("⌃", isOn: $useControl).toggleStyle(.button).controlSize(.small)
                    Toggle("⌥", isOn: $useOption).toggleStyle(.button).controlSize(.small)
                    Toggle("⇧", isOn: $useShift).toggleStyle(.button).controlSize(.small)
                }

            case .switchScene:
                Picker("目标场景", selection: $targetSceneID) {
                    ForEach(coordinator.configuration.scenes) { scene in
                        Text(scene.name).tag(scene.id)
                    }
                }
            }

            HStack {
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

                Button("离线模拟触发") {
                    Task { await coordinator.simulateGesture(control: selectedControl, gesture: selectedGesture) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if !matchingRules.isEmpty {
                Divider().opacity(0.4)
                ForEach(matchingRules) { rule in
                    HStack(spacing: 8) {
                        Text(rule.gesture.label)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                        Text(AppCoordinator.actionLabel(rule.action))
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Button("删除", role: .destructive) {
                            Task { await coordinator.removeGestureRule(id: rule.id, fromSceneID: targetScene?.id) }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }
            }

            if let latest = coordinator.latestInputEventSummary {
                Divider().opacity(0.4)
                Text("最近捕获：\(latest)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    // MARK: - Right: Scene Profiles & Auto-Matching

    private var sceneManagerCard: some View {
        let selectedScene = coordinator.configuration.scenes.first { $0.id == selectedSceneID }
            ?? coordinator.configuration.scenes.first

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("场景与自动匹配", systemImage: "rectangle.stack")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !coordinator.configuration.scenes.contains(where: { $0.id == "coding" }) {
                    Button("添加编码场景") {
                        Task { await coordinator.ensureSampleCodingScene() }
                    }
                    .controlSize(.small)
                }
            }

            HStack(spacing: 6) {
                ForEach(coordinator.configuration.scenes) { scene in
                    Button {
                        selectedSceneID = scene.id
                    } label: {
                        HStack(spacing: 4) {
                            if coordinator.activeSceneID == scene.id {
                                Circle().fill(Color.green).frame(width: 6, height: 6)
                            }
                            Text(scene.name)
                                .font(.caption.weight(selectedSceneID == scene.id ? .semibold : .regular))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule().fill(selectedSceneID == scene.id ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.06))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 6) {
                TextField("新场景名称", text: $newSceneName)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                Button("新建") {
                    let draft = newSceneName
                    newSceneName = ""
                    Task { await coordinator.createScene(name: draft, appBundleIdentifiers: []) }
                }
                .controlSize(.small)
                .disabled(newSceneName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let scene = selectedScene {
                Divider().opacity(0.4)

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
                .controlSize(.small)

                VStack(alignment: .leading, spacing: 6) {
                    Text("自动匹配前台 App Bundle ID")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if scene.appBundleIdentifiers.isEmpty {
                        Text(scene.id == coordinator.configuration.defaultSceneID ? "默认兜底场景（未命中其他场景时生效）" : "暂未绑定应用")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(scene.appBundleIdentifiers, id: \.self) { bundleID in
                            HStack {
                                Text(bundleID)
                                    .font(.caption.monospaced())
                                Spacer()
                                Button {
                                    let remaining = scene.appBundleIdentifiers.filter { $0 != bundleID }
                                    Task { await coordinator.updateSceneAppBundles(sceneID: scene.id, bundleIdentifiers: remaining) }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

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
                        .controlSize(.small)
                        Button("选择 App…") {
                            if let picked = coordinator.pickApplicationBundleID() {
                                var next = scene.appBundleIdentifiers
                                if !next.contains(picked.bundleID) { next.append(picked.bundleID) }
                                Task { await coordinator.updateSceneAppBundles(sceneID: scene.id, bundleIdentifiers: next) }
                            }
                        }
                        .controlSize(.small)
                    }
                }

                Divider().opacity(0.4)
                HStack {
                    Button(coordinator.manualSceneID == scene.id ? "取消手动锁定" : "设为当前场景") {
                        Task {
                            await coordinator.activateManualScene(identifier: coordinator.manualSceneID == scene.id ? nil : scene.id)
                        }
                    }
                    .controlSize(.small)
                    Spacer()
                    if scene.id != coordinator.configuration.defaultSceneID {
                        Button("删除场景", role: .destructive) {
                            let toDelete = scene.id
                            selectedSceneID = coordinator.configuration.defaultSceneID
                            Task { await coordinator.deleteScene(id: toDelete) }
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    // MARK: - Helpers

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
        }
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
