import AppKit
import SwiftUI
import YogoCore
import YogoHID

/// 318pt macOS 26/27 Control Center-inspired menu bar popover with concentric continuous corner radii.
struct MenuBarControlCenterView: View {
    let coordinator: AppCoordinator
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 10) {
            headerRow
            controlTileGrid

            if showsWirelessBacklightWarning {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                    Text("2.4G 背光限幅 3 FPS，动画可能掉帧")
                        .font(.caption2.weight(.medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.orange)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.orange.opacity(0.14))
                )
            }

            dynamicContextStrip

            if coordinator.engineStatus.hasPendingRecovery && coordinator.engineStatus.phase == .recoveryPending {
                pendingRecoveryBanner
            }

            Divider()
                .opacity(0.28)
                .padding(.horizontal, 4)

            footerRow
                .padding(.horizontal, 4)
        }
        .padding(12)
        .frame(width: 318)
    }

    // MARK: - Layer 1: Compact Header

    private var headerRow: some View {
        HStack(spacing: 10) {
            Button {
                openConsole(section: .overview)
            } label: {
                DotMatrix6x6View(
                    pixels: mirrorPixels,
                    cellSize: 3.4,
                    spacing: 1.0
                )
                .padding(5)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(YogoBoardPalette.screenBezel)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
                        )
                )
            }
            .buttonStyle(.plain)
            .help("打开控制台概览")

            VStack(alignment: .leading, spacing: 2) {
                Text("YOGO 75 PRO")
                    .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(isSelectedTransportOnline ? Color.green : Color.secondary.opacity(0.6))
                        .frame(width: 6.5, height: 6.5)
                    Menu {
                        ForEach(YogoTransport.allCases, id: \.self) { transport in
                            let online = coordinator.availableTransports.contains(transport)
                            Button {
                                Task { await coordinator.selectTransport(transport) }
                            } label: {
                                HStack {
                                    Text("\(transport.label)\(online ? "（已连接）" : "（未检测到）")")
                                    if coordinator.selectedTransport == transport {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Text(isSelectedTransportOnline ? coordinator.selectedTransport.label : "未连接")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }

            Spacer(minLength: 0)

            if coordinator.engineStatus.phase == .active || coordinator.engineStatus.hasPendingRecovery {
                Button {
                    Task { await coordinator.recoverOrRestore() }
                } label: {
                    Image(systemName: coordinator.engineStatus.hasPendingRecovery ? "arrow.counterclockwise.circle.fill" : "stop.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(coordinator.engineStatus.hasPendingRecovery ? Color.orange : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(coordinator.isBusy)
                .help("停止软件接管并恢复原厂灯效")
            }
        }
        .frame(height: 38)
    }

    // MARK: - Layer 2: 2×2 Equal Control Center Tiles

    private var controlTileGrid: some View {
        let taskCount = coordinator.aiSnapshot.visibleTasks.count
        let dualPermissionsOK = coordinator.isInputMonitoringAuthorized && coordinator.isAccessibilityAuthorized

        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                controlTile(
                    icon: "sparkles",
                    title: "AI 监控",
                    subtitle: coordinator.enableAIMonitoring
                        ? (taskCount > 0 ? "双源活跃" : "待命监听")
                        : "已关闭",
                    isActive: coordinator.enableAIMonitoring,
                    accent: coordinator.aiSnapshot.hasUnacknowledgedAlert ? .orange : .accentColor,
                    badge: {
                        if taskCount > 0 && coordinator.enableAIMonitoring {
                            Text("\(taskCount)")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(coordinator.aiSnapshot.hasUnacknowledgedAlert ? Color.orange : Color.accentColor))
                                .foregroundStyle(.white)
                        }
                    },
                    action: {
                        Task { await coordinator.setEnableAIMonitoring(!coordinator.enableAIMonitoring) }
                    }
                )

                controlTile(
                    icon: "command",
                    title: "按键动作",
                    subtitle: coordinator.isInputListenerRunning
                        ? (dualPermissionsOK ? "监听中" : "缺部分权限")
                        : (dualPermissionsOK ? "已暂停" : "需授权"),
                    isActive: coordinator.isInputListenerRunning,
                    accent: dualPermissionsOK ? .accentColor : .orange,
                    badge: {
                        Circle()
                            .fill(dualPermissionsOK ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                    },
                    action: {
                        if !dualPermissionsOK {
                            openConsole(section: .controlsAndScenes)
                        } else {
                            Task { await coordinator.setEnableInputActions(!coordinator.enableInputActions) }
                        }
                    }
                )
            }

            GridRow {
                controlTile(
                    icon: "character.textbox",
                    title: "输入法角标",
                    subtitle: coordinator.enableInputMethodIndicator
                        ? "\(coordinator.inputMethodSnapshot.state?.label ?? "检测中") · \(coordinator.inputMethodIndicatorMode == .transientOnSwitch ? "1.5s" : "常驻")"
                        : "已关闭",
                    isActive: coordinator.enableInputMethodIndicator,
                    accent: coordinator.inputMethodSnapshot.state == .chinese
                        ? Color(red: 1.0, green: 0.30, blue: 0.22)
                        : Color(red: 0.0, green: 0.68, blue: 0.94),
                    badge: {
                        if coordinator.enableInputMethodIndicator {
                            Button {
                                let next: InputMethodIndicatorMode = coordinator.inputMethodIndicatorMode == .transientOnSwitch ? .persistent : .transientOnSwitch
                                Task { await coordinator.setInputMethodIndicatorMode(next) }
                            } label: {
                                Image(systemName: coordinator.inputMethodIndicatorMode == .transientOnSwitch ? "timer" : "pin.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20, height: 20)
                                    .background(Circle().fill(Color.primary.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                            .help("切换瞬时 1.5s / 常驻显示")
                        }
                    },
                    action: {
                        Task { await coordinator.setEnableInputMethodIndicator(!coordinator.enableInputMethodIndicator) }
                    }
                )

                controlTile(
                    icon: policySymbol,
                    title: "打扰策略",
                    subtitle: policyShortLabel,
                    isActive: coordinator.disturbancePolicy != .pixelsOnly,
                    accent: coordinator.disturbancePolicy == .bothChannels ? .purple : .accentColor,
                    badge: {
                        Image(systemName: "arrow.2.squarepath")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    },
                    action: {
                        Task { await coordinator.cycleDisturbancePolicy() }
                    }
                )
            }
        }
    }

    private func controlTile<Badge: View>(
        icon: String,
        title: String,
        subtitle: String,
        isActive: Bool,
        accent: Color,
        @ViewBuilder badge: () -> Badge,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center) {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isActive ? Color.white : .secondary)
                        .frame(width: 26, height: 26)
                        .background(
                            Circle()
                                .fill(isActive ? accent : Color.primary.opacity(0.08))
                        )
                    Spacer(minLength: 4)
                    badge()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
            .liquidGlassTile(isActive: isActive, accent: accent, cornerRadius: 18)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Layer 3: Dynamic Context Strip

    @ViewBuilder
    private var dynamicContextStrip: some View {
        if let task = coordinator.aiSnapshot.focusedTask ?? coordinator.aiSnapshot.prominentTask,
           coordinator.enableAIMonitoring {
            let srcColor = AIMultiTaskMatrixRenderer.sourceColor(
                for: task.task.source,
                style: coordinator.aiLightingStyle
            ).swiftUIColor
            let taskIndex = coordinator.aiSnapshot.visibleTasks.firstIndex(where: { $0.task == task.task }).map { $0 + 1 } ?? 1
            let isTaskAlerting = (task.state == .awaitingUser || task.state == .failed)
                && coordinator.aiSnapshot.acknowledgedEventIDs[task.task] != task.id

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(srcColor)
                        .frame(width: 7, height: 7)
                    Text("\(AppCoordinator.aiSourceLabel(task.task.source)) · \(AppCoordinator.aiStateLabel(task.state))")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if coordinator.aiSnapshot.visibleTasks.count > 1 {
                        HStack(spacing: 3) {
                            Button {
                                Task { await coordinator.cycleAIFocus(clockwise: false) }
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .frame(width: 18, height: 18)
                            }
                            .buttonStyle(.plain)
                            Text("\(taskIndex)/\(coordinator.aiSnapshot.visibleTasks.count)")
                                .font(.system(size: 10, design: .monospaced))
                            Button {
                                Task { await coordinator.cycleAIFocus(clockwise: true) }
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .frame(width: 18, height: 18)
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 6) {
                    Text(task.task.identifier)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    if task.task.source != .custom {
                        Button("跳窗") {
                            Task { await coordinator.activateFocusedAIWindow() }
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                    if isTaskAlerting || coordinator.aiSnapshot.hasUnacknowledgedAlert {
                        Button("消警") {
                            Task { await coordinator.acknowledgeAITask(task.task) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }
            .padding(12)
            .liquidGlassTile(isActive: isTaskAlerting, accent: .orange, cornerRadius: 16)
        } else {
            VStack(alignment: .leading, spacing: 7) {
                Text("场景切换")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 2)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        sceneCapsule(id: nil, title: "自动匹配", isSelected: coordinator.manualSceneID == nil)
                        ForEach(coordinator.configuration.scenes) { scene in
                            sceneCapsule(id: scene.id, title: scene.name, isSelected: coordinator.manualSceneID == scene.id)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .liquidGlassTile(isActive: false, cornerRadius: 16)
        }
    }

    private func sceneCapsule(id: String?, title: String, isSelected: Bool) -> some View {
        Button {
            Task { await coordinator.activateManualScene(identifier: id) }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.accentColor : .primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(isSelected ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
    }

    private var pendingRecoveryBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("发现异常待恢复快照")
                .font(.system(size: 11, weight: .semibold))
            Spacer(minLength: 4)
            Button("一键恢复") {
                Task { await coordinator.recoverOrRestore() }
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.orange.opacity(0.16))
        )
    }

    // MARK: - Layer 4: Minimal Footer

    private var footerRow: some View {
        HStack {
            Button {
                openConsole(section: coordinator.selectedSection)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 11))
                    Text("打开控制台…")
                }
                .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)

            Spacer()

            Button {
                coordinator.quitApp()
            } label: {
                Text("退出")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    // MARK: - Helpers

    private var mirrorPixels: [YogoCore.RGBColor]? {
        coordinator.engineStatus.activeCompositeFrame?.pixels
            ?? coordinator.aiSnapshot.matrixPreviewFrame?.pixels
    }

    private var isSelectedTransportOnline: Bool {
        coordinator.availableTransports.contains(coordinator.selectedTransport)
    }

    private var showsWirelessBacklightWarning: Bool {
        coordinator.selectedTransport == .wireless && coordinator.disturbancePolicy != .pixelsOnly
    }

    private var policySymbol: String {
        switch coordinator.disturbancePolicy {
        case .dotMatrixWithUrgentBacklight: "circle.lefthalf.filled"
        case .bothChannels: "sun.max.fill"
        case .pixelsOnly: "square.grid.3x3.fill"
        }
    }

    private var policyShortLabel: String {
        switch coordinator.disturbancePolicy {
        case .dotMatrixWithUrgentBacklight: "Plan A 默认"
        case .bothChannels: "全通道联动"
        case .pixelsOnly: "仅点阵"
        }
    }

    private func openConsole(section: ConsoleSection) {
        coordinator.selectedSection = section
        dismiss()
        openWindow(id: "console")
        NSApp.activate()
    }
}
