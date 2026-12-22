import SwiftUI
import YogoCore
import YogoHID

struct OverviewView: View {
    let coordinator: AppCoordinator
    @State private var draftBrightness: Double = 1.0
    @State private var isDraggingBrightness = false
    @State private var show3DCloseUpPopover = false

    var body: some View {
        ConsolePage {
            liveLayerStrip

            if coordinator.availableTransports.isEmpty {
                unsupportedDeviceBanner
            }

            if coordinator.keyboardVisualStyle == .realistic {
                RealisticKeyboardCanvasView(
                    mode: .liveMirror,
                    frame: coordinator.engineStatus.activeCompositeFrame,
                    highlightedControl: coordinator.recentTriggeredControl,
                    rotaryAngleDegrees: coordinator.rotaryAngleDegrees,
                    triggers: coordinator.configuration.triggers,
                    onTapDotMatrix: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            coordinator.setEnable3DDotMatrixCloseUp(!coordinator.enable3DDotMatrixCloseUp)
                        }
                    }
                )
            } else {
                YogoKeyboardCanvasView(
                    mode: .liveMirror,
                    frame: coordinator.engineStatus.activeCompositeFrame,
                    highlightedControl: coordinator.recentTriggeredControl,
                    rotaryAngleDegrees: coordinator.rotaryAngleDegrees,
                    triggers: coordinator.configuration.triggers
                )
            }

            if coordinator.keyboardVisualStyle == .realistic && coordinator.enable3DDotMatrixCloseUp {
                dotMatrix3DCloseUpCard
            }

            dotMatrixBrightnessStrip

            AdaptiveColumnsLayout(minColumnWidth: 210, maxColumns: 3, spacing: 14) {
                channelsCard
                hardwareCard
                quickStatusCard
            }

            if let error = coordinator.engineStatus.lastErrorMessage {
                statusBanner(text: error, isError: true)
            } else if coordinator.engineStatus.hasPendingRecovery {
                statusBanner(text: "检测到待恢复的板载灯效状态，点击右上角或「清除图层并恢复原厂」即可复原。", isError: false)
            }
        }
        .onAppear {
            draftBrightness = coordinator.dotMatrixBrightness
        }
        .onChange(of: coordinator.dotMatrixBrightness) { _, latest in
            if !isDraggingBrightness {
                draftBrightness = latest
            }
        }
    }

    // MARK: - Top Live Telemetry Strip

    private var liveLayerStrip: some View {
        HStack(alignment: .center, spacing: 10) {
            FlowLayout(spacing: 8, lineSpacing: 6) {
                StatusChip(
                    text: "点阵：\(layerDisplayName(coordinator.engineStatus.activePixelLayerID))",
                    systemImage: "square.grid.3x3.fill",
                    color: coordinator.engineStatus.activePixelLayerID != nil ? .accentColor : .secondary,
                    filled: coordinator.engineStatus.activePixelLayerID != nil
                )

                StatusChip(
                    text: "背光：\(layerDisplayName(coordinator.engineStatus.activeKeyLayerID))",
                    systemImage: "keyboard.fill",
                    color: coordinator.engineStatus.activeKeyLayerID != nil ? .accentColor : .secondary,
                    filled: coordinator.engineStatus.activeKeyLayerID != nil
                )

                StatusChip(
                    text: coordinator.currentAnimationFPSDescription,
                    systemImage: coordinator.selectedTransport == .wired ? "cable.connector" : "antenna.radiowaves.left.and.right",
                    color: (coordinator.selectedTransport == .wireless && coordinator.disturbancePolicy != .pixelsOnly) ? .orange : .secondary,
                    filled: coordinator.selectedTransport == .wireless && coordinator.disturbancePolicy != .pixelsOnly
                )
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if coordinator.keyboardVisualStyle == .realistic {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            coordinator.setEnable3DDotMatrixCloseUp(!coordinator.enable3DDotMatrixCloseUp)
                        }
                    } label: {
                        Label("3D 玻璃特写", systemImage: "cube.transparent")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .tint(coordinator.enable3DDotMatrixCloseUp ? .accentColor : .secondary)
                    .controlSize(.small)
                    .help("展开或收起右上角 6×6 点阵屏与长虹玻璃局部 3D 特写（仅在展开时加载）")
                }

                Picker("视图", selection: Binding(
                    get: { coordinator.keyboardVisualStyle },
                    set: { coordinator.setKeyboardVisualStyle($0) }
                )) {
                    ForEach(KeyboardVisualStyle.allCases, id: \.self) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 152)
            }
        }
    }

    private var dotMatrix3DCloseUpCard: some View {
        SectionCard("6×6 长虹玻璃局部 3D 特写", systemImage: "cube.transparent") {
            Button("收起特写") {
                withAnimation(.easeInOut(duration: 0.2)) {
                    coordinator.setEnable3DDotMatrixCloseUp(false)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        } content: {
            HStack(alignment: .center, spacing: 16) {
                DotMatrix3DCloseUpView(
                    pixels: coordinator.engineStatus.activeCompositeFrame?.pixels,
                    height: 196,
                    showsHint: true
                )
                .frame(maxWidth: 360)

                VStack(alignment: .leading, spacing: 8) {
                    Text("仅加载右上角点阵与 24 棱长虹玻璃局部模型（约 8.4K 面），关闭窗口或收起时自动释放显存。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Divider().opacity(0.3)

                    InfoRow(
                        label: "点阵亮度",
                        value: "\(Int((coordinator.dotMatrixBrightness * 100.0).rounded()))%"
                    )
                    InfoRow(
                        label: "活跃点阵图层",
                        value: layerDisplayName(coordinator.engineStatus.activePixelLayerID)
                    )
                    InfoRow(
                        label: "折射材质",
                        value: "24 棱水平长虹磨砂玻璃"
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Dot-Matrix Brightness Quick Strip

    private var dotMatrixBrightnessStrip: some View {
        let percent = Int((draftBrightness * 100.0).rounded())
        let shortcut = coordinator.dotMatrixBrightnessShortcut
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                brightnessLabelAndToggle
                brightnessSliderControls(percent: percent)
                brightnessShortcutMenu(shortcut: shortcut)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    brightnessLabelAndToggle
                    Spacer(minLength: 8)
                    brightnessShortcutMenu(shortcut: shortcut)
                }
                brightnessSliderControls(percent: percent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .liquidGlassCard(cornerRadius: 13)
    }

    private var brightnessLabelAndToggle: some View {
        Button {
            Task { await coordinator.toggleDotMatrixBrightnessMute() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: draftBrightness <= 0.01 ? "sun.min" : "sun.max.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(draftBrightness <= 0.01 ? Color.secondary : Color.accentColor)
                Text("点阵屏亮度")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
        .help(draftBrightness <= 0.01 ? "点击恢复点阵屏亮度" : "点击关闭点阵屏亮度")
    }

    private func brightnessSliderControls(percent: Int) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await coordinator.adjustDotMatrixBrightness(delta: -0.10, showFeedback: true) }
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(draftBrightness <= 0.001)
            .help("降低 10%")

            Slider(
                value: Binding(
                    get: { draftBrightness },
                    set: { value in
                        let snapped = (value * 100.0).rounded() / 100.0
                        draftBrightness = snapped
                        Task { await coordinator.applyDotMatrixBrightnessLive(snapped) }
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
            .frame(minWidth: 120, maxWidth: .infinity)

            Button {
                Task { await coordinator.adjustDotMatrixBrightness(delta: 0.10, showFeedback: true) }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(draftBrightness >= 0.999)
            .help("提高 10%")

            Text("\(percent)%")
                .font(.callout.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
    }

    private func brightnessShortcutMenu(shortcut: DotMatrixBrightnessShortcutConfig) -> some View {
        Menu {
            ForEach(DotMatrixBrightnessShortcutMode.allCases, id: \.self) { mode in
                Button {
                    var updated = shortcut
                    updated.mode = mode
                    Task { await coordinator.setDotMatrixBrightnessShortcut(updated) }
                } label: {
                    HStack {
                        Text(mode.label)
                        if shortcut.mode == mode {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
            Divider()
            Button("前往详细快捷键设置…") {
                coordinator.selectedSection = .settings
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "keyboard")
                    .font(.caption2)
                Text(shortcut.summaryLabel)
                    .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .background(
            Capsule().fill(
                shortcut.mode == .disabled
                    ? Color.primary.opacity(0.06)
                    : (coordinator.isBrightnessShortcutActive ? Color.accentColor.opacity(0.14) : Color.orange.opacity(0.14))
            )
        )
        .foregroundStyle(
            shortcut.mode == .disabled
                ? Color.secondary
                : (coordinator.isBrightnessShortcutActive ? Color.accentColor : Color.orange)
        )
        .help("绑定 F1 / F2 或系统键盘亮度键快速调节 6×6 点阵屏亮度")
    }

    // MARK: - Three Equal-Height Summary Cards

    private var channelsCard: some View {
        SectionCard("通道与打扰策略", systemImage: "square.3.layers.3d") {
            VStack(alignment: .leading, spacing: 8) {
                InfoRow(label: "打扰策略", value: policyShortName)
                InfoRow(label: "点阵亮度", value: "\(Int((coordinator.dotMatrixBrightness * 100.0).rounded()))%")
                InfoRow(label: "活动图层", value: "\(coordinator.engineStatus.layerCount) 层")
                InfoRow(
                    label: "HID 会话",
                    value: coordinator.engineStatus.isSessionOpen ? "持锁推流中" : "已释放（空闲）",
                    valueColor: coordinator.engineStatus.isSessionOpen ? .accentColor : .secondary
                )
                InfoRow(
                    label: "背光白平衡",
                    value: coordinator.backlightColorCalibration.preset.label
                )
            }
        }
    }

    private var hardwareCard: some View {
        SectionCard("设备与固件", systemImage: "keyboard") {
            VStack(alignment: .leading, spacing: 8) {
                let online = coordinator.availableTransports.contains(coordinator.selectedTransport)
                InfoRow(
                    label: "连接状态",
                    value: online ? "\(coordinator.selectedTransport.label) · 在线" : "未连接",
                    valueColor: online ? .green : .secondary
                )
                if let snapshot = coordinator.deviceSnapshot {
                    InfoRow(label: "固件版本", value: "v\(snapshot.info.firmwareVersion)（协议 \(snapshot.info.protocolVersion)）", monospaced: true)
                    InfoRow(label: "原厂背光模式", value: snapshot.keyLightMode.map { "模式 #\($0)" } ?? "-")
                    InfoRow(label: "原厂点阵模式", value: snapshot.dotDisplayMode.map { "模式 #\($0)" } ?? "-")
                } else {
                    Text("尚未获取只读设备快照，空闲时可点击工具栏或下方按钮刷新。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("读取只读快照") {
                        Task { await coordinator.readDeviceSnapshot() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(
                        coordinator.isBusy
                            || !online
                            || coordinator.engineStatus.phase == .active
                    )
                }
            }
        }
    }

    private var quickStatusCard: some View {
        SectionCard("运行状态", systemImage: "bolt.circle") {
            VStack(alignment: .leading, spacing: 8) {
                InfoRow(label: "当前场景", value: coordinator.activeSceneName)
                InfoRow(
                    label: "AI 监控",
                    value: coordinator.enableAIMonitoring ? "\(coordinator.aiSnapshot.visibleTasks.count) 个可见任务" : "已关闭",
                    valueColor: coordinator.aiSnapshot.hasUnacknowledgedAlert ? .orange : .primary
                )
                InfoRow(label: "输入法角标", value: coordinator.inputMethodSummaryText)
                InfoRow(
                    label: "按键监听",
                    value: coordinator.isInputListenerRunning ? "运行中" : "未运行",
                    valueColor: coordinator.isInputListenerRunning ? .green : .secondary
                )

                if coordinator.engineStatus.phase == .active || coordinator.engineStatus.hasPendingRecovery {
                    Spacer(minLength: 4)
                    Button("清除图层并恢复原厂") {
                        Task { await coordinator.recoverOrRestore() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(coordinator.engineStatus.hasPendingRecovery ? .orange : .accentColor)
                    .disabled(coordinator.isBusy)
                }
            }
        }
    }

    private var unsupportedDeviceBanner: some View {
        let unsupported = coordinator.unsupportedATKDevices
        let title: String
        let detail: String
        if !unsupported.isEmpty {
            title = "检测到不兼容的 ATK 键盘（\(unsupported.joined(separator: "、"))）"
            detail = "YogoPulse 仅支持带 6×6 点阵屏与旋钮/侧键的 ATK YOGO 75 PRO（有线 USB / 2.4G 模式），减配版与其他型号暂不支持。"
        } else {
            title = "未检测到可用的 ATK YOGO 75 PRO 键盘"
            detail = "仅支持带 6×6 点阵屏与旋钮/侧键的 YOGO 75 PRO，请切至有线 USB 或 2.4G 模式（蓝牙、减配版与其他品牌键盘不兼容）。"
        }
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: unsupported.isEmpty ? "keyboard.badge.ellipsis" : "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(unsupported.isEmpty ? Color.secondary : Color.orange)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .liquidGlassCard(cornerRadius: 13, tint: unsupported.isEmpty ? nil : .orange)
    }

    private func statusBanner(text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(isError ? Color.red : Color.accentColor)
            Text(text)
                .font(.caption)
                .foregroundStyle(isError ? Color.red : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .liquidGlassCard(cornerRadius: 11, tint: isError ? .red : nil)
    }

    private func layerDisplayName(_ rawID: String?) -> String {
        guard let rawID else { return "原厂板载" }
        switch rawID {
        case AIMonitorService.dashboardLayerID: return "AI 多任务看板"
        case AIMonitorService.urgentAlertLayerID: return "AI 紧急提醒"
        case AIMonitorService.completionRippleLayerID: return "AI 完成波纹"
        case AIMonitorService.prominentLayerID: return "AI 焦点状态"
        case InputActionPipeline.knobLayerID: return "旋钮反馈"
        case InputMethodIndicatorService.layerID: return "输入法角标"
        case AppCoordinator.sceneAmbientLayerID: return "场景常驻动画"
        case AppCoordinator.libraryPreviewLayerID: return "素材预览"
        case AppCoordinator.keyScannerLayerID: return "84 键扫灯"
        case "verify.completionDoublePulse": return "完成动效验证"
        default: return rawID
        }
    }

    private var policyShortName: String {
        switch coordinator.disturbancePolicy {
        case .dotMatrixWithUrgentBacklight: "Plan A（推荐）"
        case .bothChannels: "全通道联动"
        case .pixelsOnly: "仅点阵"
        }
    }
}
