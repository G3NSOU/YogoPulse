import SwiftUI
import YogoCore
import YogoHID

struct AIAndWidgetsView: View {
    let coordinator: AppCoordinator
    @State private var showSimulationDrawer = false

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 16) {
                aiEventCenterColumn
                    .frame(maxWidth: .infinity)

                widgetsColumn
                    .frame(width: 310)
            }
            .padding(22)
        }
    }

    // MARK: - Left: AI Event Center

    private var aiEventCenterColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Live dashboard + task queue card
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("AI 事件中心", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Toggle("AI 监控", isOn: aiMonitoringBinding)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Toggle("6×6 看板", isOn: multiTaskDashboardBinding)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 6) {
                        DotMatrix6x6View(pixels: dashboardPixels, cellSize: 16, spacing: 4)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.86)))
                        Text("紫 Codex · 蓝 AGY · 琥珀等待 · 红失败/取消")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("可见任务（\(coordinator.aiSnapshot.visibleTasks.count)）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("静默消警") {
                                Task { await coordinator.silenceCurrentAIAlert() }
                            }
                            .controlSize(.mini)
                            .disabled(!coordinator.aiSnapshot.hasUnacknowledgedAlert)
                        }

                        if coordinator.aiSnapshot.visibleTasks.isEmpty {
                            Text("当前空闲，旋钮自动回落场景规则。")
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
            }
            .padding(16)
            .liquidGlassCard(cornerRadius: 14)

            // Knob AI routing & safety card
            VStack(alignment: .leading, spacing: 10) {
                Label("旋钮 AI 联动规则", systemImage: "dial.low")
                    .font(.subheadline.weight(.semibold))
                Text("旋转：切换焦点任务行 · 单击：消警并跳转对应 AI 窗口 · 双击：静默消警不切窗")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("允许旋钮长按确认（默认关闭；仅前台已是目标 AI 窗口时生效）", isOn: knobLongPressBinding)
                    .controlSize(.small)
            }
            .padding(16)
            .liquidGlassCard(cornerRadius: 14)

            // Dual-source Hook management card
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("双源 Hook 安全管理", systemImage: "checkmark.shield")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("刷新") { coordinator.refreshHookStatus() }
                        .controlSize(.mini)
                }

                hookRow(
                    title: "Antigravity (~/.gemini/config/hooks.json)",
                    status: AppCoordinator.agyHookStateLabel(coordinator.hookStatus.agy.state),
                    healthy: coordinator.hookStatus.agy.orcaUntouched,
                    shieldText: coordinator.hookStatus.agy.orcaUntouched ? "orca-status 原样保留" : "orca-status 异常",
                    primaryActionTitle: "启用/升级",
                    primaryAction: { Task { await coordinator.enableAGYHook() } },
                    disableAction: { Task { await coordinator.disableAGYHook() } },
                    uninstallAction: { Task { await coordinator.uninstallAGYHook() } }
                )

                Divider().opacity(0.4)

                hookRow(
                    title: "Codex (~/.codex/hooks.json)",
                    status: AppCoordinator.codexHookStateLabel(coordinator.hookStatus.codex.state),
                    healthy: true,
                    shieldText: "已保护 \(coordinator.hookStatus.codex.existingEntryCount) 个非 Yogo 条目",
                    primaryActionTitle: "启用",
                    primaryAction: { Task { await coordinator.enableCodexHook() } },
                    disableAction: nil,
                    uninstallAction: { Task { await coordinator.uninstallCodexHook() } }
                )
            }
            .padding(16)
            .liquidGlassCard(cornerRadius: 14)

            // Collapsible offline demo drawer
            DisclosureGroup(isExpanded: $showSimulationDrawer) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("仅写入内存聚合器测试灯效，不改动 Hook 或 config.json")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button("双源联测") { Task { await coordinator.injectDualSourceLinkageDemo() } }
                        Button("完成波纹") { Task { await coordinator.previewCompletionBacklight(style: .rightToLeftRipple) } }
                        Button("清除模拟", role: .destructive) { Task { await coordinator.clearSimulatedAITasks() } }
                    }
                    .controlSize(.small)
                }
                .padding(.top, 8)
            } label: {
                Label("离线状态联测抽屉", systemImage: "flask")
                    .font(.caption.weight(.semibold))
            }
            .padding(12)
            .liquidGlassCard(cornerRadius: 12)
        }
    }

    private func aiTaskRow(_ event: AIEvent) -> some View {
        let isFocused = (event.task == coordinator.aiSnapshot.focusedTaskID)
        let isAcked = (coordinator.aiSnapshot.acknowledgedEventIDs[event.task] == event.id)
        let srcColor = AIMultiTaskMatrixRenderer.sourceColor(for: event.task.source).swiftUIColor

        return HStack(spacing: 6) {
            Circle().fill(srcColor).frame(width: 7, height: 7)
            Text(AppCoordinator.aiSourceLabel(event.task.source))
                .font(.caption2.bold())
                .foregroundStyle(srcColor)
            Text(event.task.identifier)
                .font(.caption2.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text(AppCoordinator.aiStateLabel(event.state))
                .font(.caption2)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(stateColor(event.state).opacity(0.18)))
                .foregroundStyle(stateColor(event.state))
            if (event.state == .awaitingUser || event.state == .failed) && !isAcked {
                Button("消警") { Task { await coordinator.acknowledgeAITask(event.task) } }
                    .buttonStyle(.borderless)
                    .font(.caption2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .liquidGlassTile(isActive: isFocused, cornerRadius: 8)
        .onTapGesture {
            Task { await coordinator.focusAITask(event.task) }
        }
    }

    private func hookRow(
        title: String,
        status: String,
        healthy: Bool,
        shieldText: String,
        primaryActionTitle: String,
        primaryAction: @escaping () -> Void,
        disableAction: (() -> Void)?,
        uninstallAction: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Label(shieldText, systemImage: healthy ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(healthy ? Color.green : Color.red)
                Spacer()
                Button(primaryActionTitle, action: primaryAction).controlSize(.mini)
                if let disableAction {
                    Button("停用", action: disableAction).controlSize(.mini)
                }
                Button("卸载", role: .destructive, action: uninstallAction).controlSize(.mini)
            }
        }
    }

    // MARK: - Right: Extensible Widgets Column

    private var widgetsColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Installed widget: 6×6 Input Method Indicator
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("输入法角标", systemImage: "character.textbox")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Toggle("", isOn: inputMethodBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                Picker("模式", selection: inputMethodModeBinding) {
                    Text("瞬时 1.5s").tag(InputMethodIndicatorMode.transientOnSwitch)
                    Text("常驻显示").tag(InputMethodIndicatorMode.persistent)
                }
                .pickerStyle(.segmented)

                HStack(spacing: 14) {
                    DotMatrix6x6View(pixels: inputMethodPixels, cellSize: 12, spacing: 3)
                        .padding(7)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.86)))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(coordinator.inputMethodSnapshot.state?.label ?? "检测中")
                            .font(.title3.weight(.semibold))
                        Text(coordinator.inputMethodSnapshot.descriptor?.sourceID ?? "Carbon TIS")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Text("零输入监控 · .widget (20)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 6) {
                    Button("预览「中」") { Task { await coordinator.previewInputMethodIndicator(.chinese) } }
                    Button("预览「英」") { Task { await coordinator.previewInputMethodIndicator(.english) } }
                    Button("刷新") { Task { await coordinator.refreshInputMethodIndicator() } }
                }
                .controlSize(.mini)
            }
            .padding(16)
            .liquidGlassCard(cornerRadius: 14)

            // Future widget expansion placeholder slots
            VStack(alignment: .leading, spacing: 8) {
                Label("小组件扩展位", systemImage: "plus.square.dashed")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("已预留模块化卡槽，后续可按需接入专注番茄钟、麦克风静音提醒、App 像素图标或系统状态小组件。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .foregroundStyle(Color.secondary.opacity(0.32))
            )
        }
    }

    // MARK: - Helpers

    private var dashboardPixels: [YogoCore.RGBColor]? {
        coordinator.aiSnapshot.matrixPreviewFrame?.pixels
            ?? AIMultiTaskMatrixRenderer.frame(
                tasks: coordinator.aiSnapshot.visibleTasks,
                focusedTaskID: coordinator.aiSnapshot.focusedTaskID,
                acknowledgedEventIDs: coordinator.aiSnapshot.acknowledgedEventIDs,
                phase: 0
            )?.pixels
    }

    private var inputMethodPixels: [YogoCore.RGBColor]? {
        coordinator.inputMethodSnapshot.previewFrame?.pixels
            ?? (try? InputMethodIndicatorRenderer.frame(for: coordinator.inputMethodSnapshot.state ?? .english))?.pixels
    }

    private func stateColor(_ state: AITaskState) -> Color {
        switch state {
        case .working: .cyan
        case .awaitingUser: .orange
        case .failed, .cancelled: .red
        case .completed: .green
        }
    }

    private var aiMonitoringBinding: Binding<Bool> {
        Binding(get: { coordinator.enableAIMonitoring }, set: { v in Task { await coordinator.setEnableAIMonitoring(v) } })
    }

    private var multiTaskDashboardBinding: Binding<Bool> {
        Binding(get: { coordinator.enableMultiTaskDashboard }, set: { v in Task { await coordinator.setEnableMultiTaskDashboard(v) } })
    }

    private var knobLongPressBinding: Binding<Bool> {
        Binding(get: { coordinator.allowKnobLongPressConfirmation }, set: { v in Task { await coordinator.setAllowKnobLongPressConfirmation(v) } })
    }

    private var inputMethodBinding: Binding<Bool> {
        Binding(get: { coordinator.enableInputMethodIndicator }, set: { v in Task { await coordinator.setEnableInputMethodIndicator(v) } })
    }

    private var inputMethodModeBinding: Binding<InputMethodIndicatorMode> {
        Binding(get: { coordinator.inputMethodIndicatorMode }, set: { v in Task { await coordinator.setInputMethodIndicatorMode(v) } })
    }
}
