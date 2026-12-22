import SwiftUI
import YogoCore
import YogoHID

struct AIAndWidgetsView: View {
    let coordinator: AppCoordinator
    @State private var showSimulationDrawer = false

    var body: some View {
        ConsolePage {
            AdaptiveColumnsLayout(minColumnWidth: 340, maxColumns: 2, spacing: 16) {
                aiEventCenterCard
                inputMethodWidgetCard
            }

            knobAIRoutingCard
            dualHooksCard
            offlineDemoDrawer
        }
    }

    // MARK: - Top Left: AI Live Dashboard & Queue

    private var aiEventCenterCard: some View {
        SectionCard("AI 事件中心", systemImage: "sparkles") {
            HStack(spacing: 10) {
                Toggle("AI 监控", isOn: aiMonitoringBinding)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                Toggle("6×6 看板", isOn: multiTaskDashboardBinding)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 6) {
                        DotMatrixPreview(pixels: dashboardPixels, cellSize: 14, spacing: 3.5)
                        legendRow
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("可见任务（\(coordinator.aiSnapshot.visibleTasks.count)）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            if coordinator.aiSnapshot.hasUnacknowledgedAlert {
                                Button("静默消警") {
                                    Task { await coordinator.silenceCurrentAIAlert() }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }

                        if coordinator.aiSnapshot.visibleTasks.isEmpty {
                            Text("当前空闲，点阵与旋钮自动回落场景与原厂规则。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 6)
                        } else {
                            VStack(spacing: 6) {
                                ForEach(coordinator.aiSnapshot.visibleTasks, id: \.task) { event in
                                    aiTaskRow(event)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var legendRow: some View {
        HStack(spacing: 6) {
            legendDot(color: Color(red: 190 / 255, green: 30 / 255, blue: 1), label: "Codex")
            legendDot(color: Color(red: 0, green: 110 / 255, blue: 1), label: "AGY")
            legendDot(color: .orange, label: "等待")
            legendDot(color: .red, label: "失败")
        }
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 5.5, height: 5.5)
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func aiTaskRow(_ event: AIEvent) -> some View {
        let isFocused = (event.task == coordinator.aiSnapshot.focusedTaskID)
        let isAcked = (coordinator.aiSnapshot.acknowledgedEventIDs[event.task] == event.id)
        let srcColor = AIMultiTaskMatrixRenderer.sourceColor(for: event.task.source).swiftUIColor

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(srcColor).frame(width: 7, height: 7)
                Text(AppCoordinator.aiSourceLabel(event.task.source))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(srcColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 6)
                StatusChip(text: AppCoordinator.aiStateLabel(event.state), color: stateColor(event.state), filled: true)
                    .fixedSize(horizontal: true, vertical: false)
                if (event.state == .awaitingUser || event.state == .failed) && !isAcked {
                    Button("消警") { Task { await coordinator.acknowledgeAITask(event.task) } }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        .fixedSize()
                }
            }

            Text(event.task.identifier)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, 13)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassTile(isActive: isFocused, cornerRadius: 9)
        .contentShape(Rectangle())
        .onTapGesture {
            Task { await coordinator.focusAITask(event.task) }
        }
    }

    // MARK: - Top Right: 6×6 Input Method Indicator Widget

    private var inputMethodWidgetCard: some View {
        SectionCard("输入法角标小组件", systemImage: "character.textbox") {
            Toggle("", isOn: inputMethodBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                Picker("显示模式", selection: inputMethodModeBinding) {
                    Text("切换时瞬时 1.5s").tag(InputMethodIndicatorMode.transientOnSwitch)
                    Text("空闲时常驻显示").tag(InputMethodIndicatorMode.persistent)
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                HStack(alignment: .center, spacing: 14) {
                    DotMatrixPreview(pixels: inputMethodPixels, cellSize: 14, spacing: 3.5)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(coordinator.inputMethodSnapshot.state?.label ?? "检测中")
                            .font(.title2.weight(.bold))
                        Text(coordinator.inputMethodSnapshot.descriptor?.sourceID ?? "Carbon TIS")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                        StatusChip(text: "纯系统 API · 无需输入监控", color: .secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer(minLength: 0)

                FlowLayout(spacing: 8, lineSpacing: 6) {
                    Button("预览「中」") { Task { await coordinator.previewInputMethodIndicator(.chinese) } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("预览「英」") { Task { await coordinator.previewInputMethodIndicator(.english) } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("刷新状态") { Task { await coordinator.refreshInputMethodIndicator() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Middle: Knob AI Linkage

    private var knobAIRoutingCard: some View {
        SectionCard("旋钮 AI 联动规则", systemImage: "dial.low") {
            VStack(alignment: .leading, spacing: 10) {
                AdaptiveColumnsLayout(minColumnWidth: 180, maxColumns: 3, spacing: 10) {
                    knobRulePill(symbol: "arrow.left.and.right", title: "旋转", detail: "在多个可见 AI 任务行间切换焦点")
                    knobRulePill(symbol: "hand.tap", title: "单击", detail: "消警并跳转至焦点任务所在 AI 窗口")
                    knobRulePill(symbol: "hand.tap.fill", title: "双击", detail: "静默消警，不切换当前前台窗口")
                }

                Divider().opacity(0.35)

                Toggle("允许旋钮长按确认（默认关闭；仅前台已是目标 AI 窗口时生效）", isOn: knobLongPressBinding)
                    .controlSize(.small)
            }
        }
    }

    private func knobRulePill(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .liquidGlassTile(isActive: false, cornerRadius: 10)
    }

    // MARK: - Dual-Source Hook Management

    private var dualHooksCard: some View {
        SectionCard("双源 Hook 安全管理", systemImage: "checkmark.shield") {
            Button("刷新状态") { coordinator.refreshHookStatus() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        } content: {
            AdaptiveColumnsLayout(minColumnWidth: 320, maxColumns: 2, spacing: 12) {
                hookTile(
                    title: "Antigravity",
                    path: "~/.gemini/config/hooks.json",
                    status: AppCoordinator.agyHookStateLabel(coordinator.hookStatus.agy.state),
                    healthy: coordinator.hookStatus.agy.orcaUntouched,
                    shieldText: coordinator.hookStatus.agy.orcaUntouched ? "orca-status 原样保留" : "orca-status 异常",
                    primaryActionTitle: "启用 / 升级",
                    primaryAction: { Task { await coordinator.enableAGYHook() } },
                    disableAction: { Task { await coordinator.disableAGYHook() } },
                    uninstallAction: { Task { await coordinator.uninstallAGYHook() } }
                )

                hookTile(
                    title: "Codex",
                    path: "~/.codex/hooks.json",
                    status: AppCoordinator.codexHookStateLabel(coordinator.hookStatus.codex.state),
                    healthy: true,
                    shieldText: "已保护 \(coordinator.hookStatus.codex.existingEntryCount) 个非 Yogo 条目",
                    primaryActionTitle: "启用",
                    primaryAction: { Task { await coordinator.enableCodexHook() } },
                    disableAction: nil,
                    uninstallAction: { Task { await coordinator.uninstallCodexHook() } }
                )
            }
        }
    }

    private func hookTile(
        title: String,
        path: String,
        status: String,
        healthy: Bool,
        shieldText: String,
        primaryActionTitle: String,
        primaryAction: @escaping () -> Void,
        disableAction: (() -> Void)?,
        uninstallAction: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 6)
                StatusChip(
                    text: status,
                    color: status.contains("已启用") ? .green : .secondary,
                    filled: status.contains("已启用")
                )
            }

            Text(path)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Label(shieldText, systemImage: healthy ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(healthy ? Color.green : Color.red)

            Spacer(minLength: 4)

            FlowLayout(spacing: 6, lineSpacing: 6) {
                Button(primaryActionTitle, action: primaryAction)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                if let disableAction {
                    Button("停用", action: disableAction)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Button("卸载", role: .destructive, action: uninstallAction)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .liquidGlassTile(isActive: false, cornerRadius: 11)
    }

    // MARK: - Collapsible Offline Simulation Drawer

    private var offlineDemoDrawer: some View {
        DisclosureGroup(isExpanded: $showSimulationDrawer) {
            VStack(alignment: .leading, spacing: 10) {
                Text("仅写入内存状态聚合器测试点阵与背光联动，不会改动任何 Hook 配置或 config.json。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    Button("双源联测") { Task { await coordinator.injectDualSourceLinkageDemo() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("预览完成波纹") { Task { await coordinator.previewCompletionBacklight(style: .rightToLeftRipple) } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("清除模拟任务", role: .destructive) { Task { await coordinator.clearSimulatedAITasks() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .padding(.top, 8)
        } label: {
            Label("离线状态联测抽屉", systemImage: "flask")
                .font(.subheadline.weight(.medium))
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 12)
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
