import AppKit
import SwiftUI
import YogoCore
import YogoHID

/// 312pt Control Center-inspired Liquid Glass menu bar popover.
struct MenuBarControlCenterView: View {
    let coordinator: AppCoordinator
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            headerRow
            controlTileGrid

            if showsWirelessBacklightWarning {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                    Text("2.4G 背光限幅 3 FPS，动画可能掉帧")
                        .font(.caption2.weight(.medium))
                    Spacer()
                }
                .foregroundStyle(.orange)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.orange.opacity(0.14))
                )
            }

            dynamicContextStrip

            if coordinator.engineStatus.hasPendingRecovery && coordinator.engineStatus.phase == .recoveryPending {
                pendingRecoveryBanner
            }

            Divider()
                .opacity(0.45)

            footerRow
        }
        .padding(14)
        .frame(width: 312)
    }

    // MARK: - Layer 1: Compact Header (44pt)

    private var headerRow: some View {
        HStack(spacing: 10) {
            Button {
                openConsole(section: .overview)
            } label: {
                DotMatrix6x6View(
                    pixels: mirrorPixels,
                    cellSize: 3.3,
                    spacing: 1.0
                )
                .padding(3.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color(red: 0.08, green: 0.09, blue: 0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(Color.white.opacity(0.14), lineWidth: 0.6)
                        )
                )
            }
            .buttonStyle(.plain)
            .help("打开控制台概览")

            VStack(alignment: .leading, spacing: 2) {
                Text("YOGO 75 PRO")
                    .font(.system(size: 13, weight: .semibold))
                Menu {
                    ForEach(YogoTransport.allCases, id: \.self) { transport in
                        let online = coordinator.availableTransports.contains(transport)
                        Button {
                            Task { await coordinator.selectTransport(transport) }
                        } label: {
                            HStack {
                                Text("\(transport.label)\(online ? "（已连接）" : "")")
                                if coordinator.selectedTransport == transport {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(isSelectedTransportOnline ? Color.green : Color.secondary.opacity(0.6))
                            .frame(width: 6, height: 6)
                        Text(isSelectedTransportOnline ? coordinator.selectedTransport.label : "未连接")
                            .font(.system(size: 11, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .opacity(0.6)
                    }
                    .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Spacer()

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
        .frame(height: 36)
    }

    // MARK: - Layer 2: 2×2 Control Center Icon Tiles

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
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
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
                ZStack(alignment: .bottomTrailing) {
                    controlTile(
                        icon: "character.textbox",
                        title: "输入法角标",
                        subtitle: coordinator.enableInputMethodIndicator
                            ? "\(coordinator.inputMethodSnapshot.state?.label ?? "检测") · \(coordinator.inputMethodIndicatorMode == .transientOnSwitch ? "1.5s" : "常驻")"
                            : "已关闭",
                        isActive: coordinator.enableInputMethodIndicator,
                        accent: coordinator.inputMethodSnapshot.state == .chinese
                            ? Color(red: 1.0, green: 0.28, blue: 0.20)
                            : Color(red: 0.0, green: 0.72, blue: 0.96),
                        badge: {
                            EmptyView()
                        },
                        action: {
                            Task { await coordinator.setEnableInputMethodIndicator(!coordinator.enableInputMethodIndicator) }
                        }
                    )

                    if coordinator.enableInputMethodIndicator {
                        Button {
                            let next: InputMethodIndicatorMode = coordinator.inputMethodIndicatorMode == .transientOnSwitch ? .persistent : .transientOnSwitch
                            Task { await coordinator.setInputMethodIndicatorMode(next) }
                        } label: {
                            Image(systemName: coordinator.inputMethodIndicatorMode == .transientOnSwitch ? "timer" : "pin.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .padding(4)
                                .background(Circle().fill(Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .padding(6)
                        .help("切换瞬时 1.5s / 常驻模式")
                    }
                }

                controlTile(
                    icon: policySymbol,
                    title: "打扰策略",
                    subtitle: policyShortLabel,
                    isActive: coordinator.disturbancePolicy != .pixelsOnly,
                    accent: coordinator.disturbancePolicy == .bothChannels ? .purple : .accentColor,
                    badge: {
                        Image(systemName: "arrow.2.squarepath")
                            .font(.system(size: 9, weight: .medium))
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
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isActive ? accent : .secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(isActive ? accent.opacity(0.18) : Color.primary.opacity(0.07))
                        )
                    Spacer()
                    badge()
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassTile(isActive: isActive, accent: accent, cornerRadius: 12)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Layer 3: Dynamic Context Strip

    @ViewBuilder
    private var dynamicContextStrip: some View {
        if let task = coordinator.aiSnapshot.focusedTask ?? coordinator.aiSnapshot.prominentTask,
           coordinator.enableAIMonitoring {
            let srcColor = AIMultiTaskMatrixRenderer.sourceColor(for: task.task.source).swiftUIColor
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(srcColor)
                        .frame(width: 7, height: 7)
                    Text("\(AppCoordinator.aiSourceLabel(task.task.source)) · \(AppCoordinator.aiStateLabel(task.state))")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    if coordinator.aiSnapshot.visibleTasks.count > 1 {
                        HStack(spacing: 2) {
                            Button {
                                Task { await coordinator.cycleAIFocus(clockwise: false) }
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(width: 18, height: 18)
                            }
                            .buttonStyle(.plain)
                            Button {
                                Task { await coordinator.cycleAIFocus(clockwise: true) }
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(width: 18, height: 18)
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 8) {
                    Text(task.task.identifier)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if task.task.source != .custom {
                        Button("跳窗") {
                            Task { await coordinator.activateFocusedAIWindow() }
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                    Button("消警") {
                        Task { await coordinator.acknowledgeAITask(task.task) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(!coordinator.aiSnapshot.hasUnacknowledgedAlert)
                }
            }
            .padding(10)
            .liquidGlassTile(isActive: false, cornerRadius: 11)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    sceneCapsule(id: nil, title: "自动", isSelected: coordinator.manualSceneID == nil)
                    ForEach(coordinator.configuration.scenes) { scene in
                        sceneCapsule(id: scene.id, title: scene.name, isSelected: coordinator.manualSceneID == scene.id)
                    }
                }
            }
        }
    }

    private func sceneCapsule(id: String?, title: String, isSelected: Bool) -> some View {
        Button {
            Task { await coordinator.activateManualScene(identifier: id) }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                )
                .overlay(
                    Capsule()
                        .stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 0.75)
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
            Spacer()
            Button("一键恢复") {
                Task { await coordinator.recoverOrRestore() }
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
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
                    Text("打开控制台…")
                    Text("⌘,")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                coordinator.quitApp()
            } label: {
                HStack(spacing: 5) {
                    Text("退出")
                    Text("⌘Q")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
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
