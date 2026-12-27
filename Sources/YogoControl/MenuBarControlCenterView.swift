import AppKit
import SwiftUI
import YogoCore
import YogoHID

/// 332pt macOS 26/27 Control Center-inspired menu bar popover with concentric continuous corner radii.
struct MenuBarControlCenterView: View {
    let coordinator: AppCoordinator
    let onOpenConsole: (ConsoleSection) -> Void
    let onDismiss: () -> Void

    private static let outerCornerRadius: CGFloat = 26
    private static let outerPadding: CGFloat = 10
    private static let innerCornerRadius: CGFloat = 16

    @State private var draftBrightness: Double = 1.0
    @State private var isDraggingBrightness = false

    var body: some View {
        VStack(spacing: 8) {
            headerRow
            if coordinator.availableTransports.isEmpty {
                unsupportedKeyboardStrip
            }

            controlTileGrid
            brightnessModule

            if showsWirelessBacklightWarning {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                    Text(wirelessBacklightWarningText)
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
                .opacity(0.24)
                .padding(.horizontal, 6)
                .padding(.top, 2)

            footerRow
                .padding(.horizontal, 6)
                .padding(.bottom, 2)
        }
        .padding(Self.outerPadding)
        .frame(width: 332)
        .onAppear {
            draftBrightness = coordinator.dotMatrixBrightness
        }
        .onChange(of: coordinator.dotMatrixBrightness) { _, latest in
            if !isDraggingBrightness {
                draftBrightness = latest
            }
        }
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
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(YogoBoardPalette.screenBezel)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
                        )
                )
            }
            .buttonStyle(.plain)
            .help("打开控制台概览")

            VStack(alignment: .leading, spacing: 2) {
                Text("YogoPulse")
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

                    if isSelectedTransportOnline {
                        batteryBadgeAndRefresh
                    }
                }
            }

            Spacer(minLength: 0)

            if coordinator.engineStatus.hasPendingRecovery {
                Button {
                    Task { await coordinator.recoverOrRestore() }
                } label: {
                    Image(systemName: "arrow.counterclockwise.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.orange)
                }
                .buttonStyle(.plain)
                .disabled(coordinator.isBusy)
                .help("恢复上次异常中断前的原厂板载灯效")
            } else if coordinator.isLightingStreamingPaused {
                Button {
                    Task { await coordinator.setLightingStreamingPaused(false) }
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.orange)
                }
                .buttonStyle(.plain)
                .disabled(coordinator.isBusy)
                .help("开始 / 继续软件灯效推流")
            } else if coordinator.engineStatus.phase == .active || isSelectedTransportOnline {
                Button {
                    Task { await coordinator.setLightingStreamingPaused(true) }
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(coordinator.engineStatus.phase == .active ? Color.primary.opacity(0.82) : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(coordinator.isBusy)
                .help("停止软件灯效推流并恢复原厂灯效")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .liquidGlassTile(isActive: false, cornerRadius: Self.innerCornerRadius)
    }

    // MARK: - Layer 2: 2×2 Balanced Control Center Pill Modules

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
                                .padding(.horizontal, 5.5)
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
                    title: "输入法",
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
                                    .font(.system(size: 9.5, weight: .semibold))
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
                            .font(.system(size: 9.5, weight: .medium))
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
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isActive ? Color.white : .secondary)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(isActive ? accent : Color.primary.opacity(0.09))
                    )

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .layoutPriority(1)

                Spacer(minLength: 2)
                badge()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .liquidGlassTile(isActive: isActive, accent: accent, cornerRadius: Self.innerCornerRadius)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Layer 2.5: Dot-Matrix Brightness Slider Module

    private var brightnessModule: some View {
        let percent = Int((draftBrightness * 100.0).rounded())
        let shortcut = coordinator.dotMatrixBrightnessShortcut
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("点阵屏亮度")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                if shortcut.mode != .disabled {
                    Text(shortcut.summaryLabel)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(coordinator.isBrightnessShortcutActive ? Color.accentColor : Color.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule().fill(
                                (coordinator.isBrightnessShortcutActive ? Color.accentColor : Color.orange).opacity(0.14)
                            )
                        )
                }
                Spacer(minLength: 4)
                Text("\(percent)%")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button {
                    Task { await coordinator.toggleDotMatrixBrightnessMute() }
                } label: {
                    Image(systemName: draftBrightness <= 0.01 ? "sun.min" : "sun.max.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(draftBrightness <= 0.01 ? Color.secondary : Color.accentColor)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help(draftBrightness <= 0.01 ? "恢复点阵屏亮度" : "一键关闭点阵屏亮度")

                Slider(
                    value: Binding(
                        get: { draftBrightness },
                        set: { value in
                            let snapped = (value * 100.0).rounded() / 100.0
                            draftBrightness = snapped
                            if isDraggingBrightness {
                                Task { await coordinator.applyDotMatrixBrightnessLive(snapped) }
                            } else {
                                Task { await coordinator.setDotMatrixBrightness(snapped, showFeedback: false) }
                            }
                        }
                    ),
                    in: 0.0...1.0,
                    onEditingChanged: { editing in
                        isDraggingBrightness = editing
                        if !editing {
                            let committed = draftBrightness
                            Task { await coordinator.setDotMatrixBrightness(committed, showFeedback: false) }
                        }
                    }
                )
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .liquidGlassTile(isActive: false, cornerRadius: Self.innerCornerRadius)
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
                            onDismiss()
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

    private var unsupportedKeyboardStrip: some View {
        let hasUnsupported = !coordinator.unsupportedATKDevices.isEmpty
        return HStack(spacing: 6) {
            Image(systemName: "keyboard.badge.ellipsis")
                .font(.caption2)
            Text(hasUnsupported ? "检测到不兼容 ATK 型号，仅支持 YOGO 75 PRO" : "未检测到 YOGO 75 PRO（仅支持有线 / 2.4G）")
                .font(.caption2.weight(.medium))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .foregroundStyle(hasUnsupported ? Color.orange : Color.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(hasUnsupported ? Color.orange.opacity(0.14) : Color.primary.opacity(0.06))
        )
    }

    private var pendingRecoveryBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("发现灯效待恢复快照")
                .font(.system(size: 11, weight: .semibold))
            Spacer(minLength: 4)
            Button("一键恢复") {
                Task { await coordinator.recoverOrRestore() }
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.mini)
        }
        .help("切换接口或异常退出时保留的原厂灯效备份，点击一键恢复即可还原原厂模式并继续联动")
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

    private var wirelessBacklightWarningText: String {
        let tier = coordinator.wirelessSmoothnessTier
        if tier == .adaptive {
            return "2.4G 含背光自适应 3–6 FPS，打字或高负载自动让位"
        }
        return "2.4G 背光限幅 \(Int(tier.maxFPS(includesBacklight: true))) FPS，动画可能掉帧"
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

    private var batteryBadgeAndRefresh: some View {
        let battery = coordinator.batteryStatus
        let tint = BatteryPresentation.tintColor(for: battery)
        let isLow = battery?.isLowBattery ?? false
        let isCharging = battery?.isCharging ?? false
        return HStack(spacing: 4) {
            HStack(spacing: 3) {
                Image(systemName: BatteryPresentation.symbolName(for: battery))
                    .font(.system(size: 10.5, weight: .medium))
                Text(battery?.displayText ?? "--%")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(isLow ? Color.white : tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(
                        isLow
                            ? Color.red.opacity(0.9)
                            : (isCharging ? Color.green.opacity(0.16) : Color.primary.opacity(0.07))
                    )
            )
            .help(battery.map { "键盘电量：\($0.detailText)" } ?? "等待读取键盘电量")

            Button {
                Task { await coordinator.refreshBatteryManually() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(
                        (coordinator.isRefreshingBattery || coordinator.isBatteryRefreshCoolingDown)
                            ? Color.secondary.opacity(0.45)
                            : Color.secondary
                    )
                    .offset(y: -1.0)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(coordinator.isRefreshingBattery || coordinator.isBatteryRefreshCoolingDown || !isSelectedTransportOnline)
            .help("手动刷新电量与原厂板载状态")
        }
    }

    private func openConsole(section: ConsoleSection) {
        onDismiss()
        onOpenConsole(section)
    }
}

/// Borderless floating status panel that supports keyboard focus (`Esc`, `⌘,`, `⌘Q`)
/// and renders inside native macOS 26 Liquid Glass (`NSGlassEffectView`, 26pt continuous radius).
@MainActor
final class MenuBarStatusPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}

/// Manages the menu bar `NSStatusItem` and floating Liquid Glass Control Center panel.
@MainActor
final class MenuBarPopoverController: NSObject, NSWindowDelegate {
    private let coordinator: AppCoordinator
    private let onOpenConsole: (ConsoleSection) -> Void
    private let statusItem: NSStatusItem
    private var panel: MenuBarStatusPanel?
    private var hostingView: NSHostingView<MenuBarControlCenterView>?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var iconPollTask: Task<Void, Never>?
    private var lastIconKey: MenuBarIconCacheKey?

    static let outerCornerRadius: CGFloat = 26

    init(coordinator: AppCoordinator, onOpenConsole: @escaping (ConsoleSection) -> Void) {
        self.coordinator = coordinator
        self.onOpenConsole = onOpenConsole
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        configureStatusButton()
        startIconObservation()
    }

    func tearDown() {
        iconPollTask?.cancel()
        iconPollTask = nil
        closePanel()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    var isPanelVisible: Bool {
        panel?.isVisible ?? false
    }

    var activePanelWindow: NSWindow? {
        panel
    }

    func openPanel() {
        let panel = ensurePanel()
        resizeAndPositionPanel(panel)
        panel.makeKeyAndOrderFront(nil)
        coordinator.setMenuBarPopoverVisible(true)
        NSApp.activate(ignoringOtherApps: true)
        installDismissMonitors()
        Task { @MainActor [weak self] in
            await self?.coordinator.backfillBatteryIfNeeded()
        }
        // Re-measure once after SwiftUI layout settles in case dynamic strips changed height.
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, let panel, panel.isVisible else { return }
            self.resizeAndPositionPanel(panel)
        }
    }

    func closePanel() {
        removeDismissMonitors()
        panel?.orderOut(nil)
        coordinator.setMenuBarPopoverVisible(false)
    }

    @objc private func togglePanel(_ sender: Any?) {
        if isPanelVisible {
            closePanel()
        } else {
            openPanel()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        // Keep open if a SwiftUI Menu dropdown inside the panel is actively tracking; otherwise dismiss.
        if NSApp.keyWindow == nil {
            closePanel()
        }
    }

    // MARK: - Status Item Icon

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(togglePanel(_:))
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        button.toolTip = "YOGO 75 PRO"
        button.setAccessibilityLabel("YOGO 75 PRO")
        refreshStatusIcon(force: true)
    }

    private func startIconObservation() {
        iconPollTask?.cancel()
        iconPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                self.refreshStatusIcon(force: false)
                if let panel = self.panel, panel.isVisible {
                    self.resizePanelHeightIfNeeded(panel)
                }
                let intervalMs = (self.panel?.isVisible == true) ? 250 : 500
                try? await Task.sleep(for: .milliseconds(intervalMs))
            }
        }
    }

    private var currentIconState: MenuBarIconState {
        if coordinator.engineStatus.phase == .error || coordinator.engineStatus.phase == .recoveryPending {
            return .error
        }
        if coordinator.aiSnapshot.hasUnacknowledgedAlert {
            return .awaitingUser
        }
        if coordinator.engineStatus.phase == .active || !coordinator.aiSnapshot.visibleTasks.isEmpty {
            return .active
        }
        return .idle
    }

    private func refreshStatusIcon(force: Bool) {
        guard let button = statusItem.button else { return }
        let state = currentIconState
        let isLowBattery = coordinator.batteryStatus?.isLowBattery ?? false
        let key = MenuBarIconCacheKey(state: state, isLowBattery: isLowBattery && state != .error)
        guard force || key != lastIconKey else { return }
        lastIconKey = key
        button.image = MenuBarTemplateIconRenderer.image(for: state, isLowBattery: isLowBattery)
    }

    // MARK: - Native macOS 26 Liquid Glass Panel

    private func ensurePanel() -> MenuBarStatusPanel {
        if let existing = panel {
            return existing
        }

        let rootView = MenuBarControlCenterView(
            coordinator: coordinator,
            onOpenConsole: { [weak self] section in
                self?.closePanel()
                self?.onOpenConsole(section)
            },
            onDismiss: { [weak self] in
                self?.closePanel()
            }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        self.hostingView = hosting

        let container: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = Self.outerCornerRadius
            glass.contentView = hosting
            container = glass
        } else {
            let visual = NSVisualEffectView()
            visual.material = .popover
            visual.blendingMode = .behindWindow
            visual.state = .active
            visual.wantsLayer = true
            visual.layer?.cornerRadius = Self.outerCornerRadius
            visual.layer?.cornerCurve = .continuous
            visual.layer?.masksToBounds = true
            visual.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: visual.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: visual.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: visual.bottomAnchor)
            ])
            container = visual
        }

        let panel = MenuBarStatusPanel(
            contentRect: NSRect(x: 0, y: 0, width: 332, height: 340),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.delegate = self
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.contentView = container
        if let frameView = container.superview {
            frameView.wantsLayer = true
            frameView.layer?.backgroundColor = NSColor.clear.cgColor
            frameView.layer?.cornerRadius = Self.outerCornerRadius
            frameView.layer?.cornerCurve = .continuous
            frameView.layer?.masksToBounds = true
        }
        panel.invalidateShadow()
        self.panel = panel
        return panel
    }

    private func resizeAndPositionPanel(_ panel: MenuBarStatusPanel) {
        guard let hostingView else { return }
        hostingView.layoutSubtreeIfNeeded()
        let fitted = hostingView.fittingSize
        let width: CGFloat = max(332, ceil(fitted.width))
        let height: CGFloat = max(200, ceil(fitted.height))

        let buttonScreenRect: NSRect
        if let button = statusItem.button, let buttonWindow = button.window {
            let rectInWin = button.convert(button.bounds, to: nil)
            buttonScreenRect = buttonWindow.convertToScreen(rectInWin)
        } else {
            let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            buttonScreenRect = NSRect(x: screenFrame.maxX - 80, y: screenFrame.maxY, width: 30, height: 24)
        }

        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: buttonScreenRect.midX, y: buttonScreenRect.midY)) })
            ?? NSScreen.main
        let visibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var originX = round(buttonScreenRect.midX - width / 2)
        originX = min(visibleFrame.maxX - width - 8, max(visibleFrame.minX + 8, originX))
        let originY = round(buttonScreenRect.minY - 6 - height)

        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
    }

    private func resizePanelHeightIfNeeded(_ panel: MenuBarStatusPanel) {
        guard let hostingView else { return }
        let fitted = hostingView.fittingSize
        let newHeight = max(200, ceil(fitted.height))
        guard abs(newHeight - panel.frame.height) > 1 else { return }
        let topY = panel.frame.maxY
        let newFrame = NSRect(x: panel.frame.origin.x, y: topY - newHeight, width: panel.frame.width, height: newHeight)
        panel.setFrame(newFrame, display: true)
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePanel()
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible else { return event }
            if event.window == panel || event.window == self.statusItem.button?.window {
                return event
            }
            // Allow clicks inside menus spawned by SwiftUI Menu buttons.
            if let win = event.window, String(describing: type(of: win)).contains("Menu") {
                return event
            }
            self.closePanel()
            return event
        }
    }

    private func removeDismissMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }
}
