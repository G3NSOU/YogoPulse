import AppKit
import SwiftUI
import UniformTypeIdentifiers
import YogoCore
import YogoHID

struct SettingsAndDiagnosticsView: View {
    let coordinator: AppCoordinator

    @State private var logCategoryFilter: YogoLogCategory?
    @State private var logLevelFilter: YogoLogLevel?

    // Local slider draft so dragging stays 60fps and persists only on drag end.
    @State private var draftCalibration: BacklightColorCalibration = .neutral
    @State private var isDraggingSlider = false
    @State private var draftDotMatrixBrightness: Double = 1.0
    @State private var isDraggingBrightnessSlider = false

    private let brightnessShortcutKeys: [(label: String, keyCode: UInt16)] = [
        ("F1", 122), ("F2", 120), ("F3", 99), ("F4", 118),
        ("F5", 96), ("F6", 97), ("F7", 98), ("F8", 100),
        ("F9", 101), ("F10", 109), ("F11", 103), ("F12", 111),
        ("[", 33), ("]", 30), ("-", 27), ("=", 24)
    ]

    var body: some View {
        ConsolePage {
            disturbancePolicyCard
            dotMatrixBrightnessCard
            backlightCalibrationCard
            generalSystemCard
            onboardHardwareCard
            diagnosticsCard
            aboutCard
        }
        .onAppear {
            draftCalibration = coordinator.backlightColorCalibration
            draftDotMatrixBrightness = coordinator.dotMatrixBrightness
        }
        .onChange(of: coordinator.backlightColorCalibration) { _, latest in
            if !isDraggingSlider {
                draftCalibration = latest
            }
        }
        .onChange(of: coordinator.dotMatrixBrightness) { _, latest in
            if !isDraggingBrightnessSlider {
                draftDotMatrixBrightness = latest
            }
        }
    }

    // MARK: - 1. Disturbance Policy Cards

    private var disturbancePolicyCard: some View {
        SectionCard("默认打扰策略", systemImage: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 12) {
                AdaptiveColumnsLayout(minColumnWidth: 210, maxColumns: 3, spacing: 12) {
                    policyOptionCard(
                        policy: .dotMatrixWithUrgentBacklight,
                        title: "Plan A（推荐）",
                        detail: "点阵展示 AI 与小组件，仅等待、失败与完成联动背光",
                        symbol: "circle.lefthalf.filled"
                    )
                    policyOptionCard(
                        policy: .bothChannels,
                        title: "点阵与背光均联动",
                        detail: "全通道跟随活动图层（2.4G 下自适应 3–6 FPS 或按档位限幅）",
                        symbol: "sun.max.fill"
                    )
                    policyOptionCard(
                        policy: .pixelsOnly,
                        title: "仅点阵",
                        detail: "永不接管全键背光，始终保留原厂板载背光",
                        symbol: "square.grid.3x3.fill"
                    )
                }

                if coordinator.selectedTransport == .wireless && coordinator.disturbancePolicy != .pixelsOnly {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(
                            coordinator.wirelessSmoothnessTier == .adaptive
                                ? "当前处于 2.4G 接收器模式，含背光动画自适应 3–6 FPS，打字或高负载自动让位防卡键；有线 USB 支持最高 30 FPS。"
                                : "当前处于 2.4G 接收器模式，开启背光同步时限幅 \(Int(coordinator.wirelessSmoothnessTier.maxFPS(includesBacklight: true))) FPS，动画可能掉帧；有线 USB 支持最高 30 FPS。"
                        )
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.orange.opacity(0.12))
                    )
                }
            }
        }
    }

    private func policyOptionCard(policy: LightingDisturbancePolicy, title: String, detail: String, symbol: String) -> some View {
        let selected = (coordinator.disturbancePolicy == policy)
        return Button {
            Task { await coordinator.setDisturbancePolicy(policy) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .liquidGlassTile(isActive: selected, cornerRadius: 11)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 1.5 Dot-Matrix Brightness & Global Shortcut Mapping

    private var dotMatrixBrightnessCard: some View {
        let percent = Int((draftDotMatrixBrightness * 100.0).rounded())
        let shortcut = coordinator.dotMatrixBrightnessShortcut
        return SectionCard("点阵屏亮度与快捷键", systemImage: "sun.max") {
            StatusChip(text: "同步 6×6 实时点阵与原厂板载", color: .secondary)
        } content: {
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 12) {
                    Text("当前亮度")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 60, alignment: .leading)

                    Slider(
                        value: Binding(
                            get: { draftDotMatrixBrightness },
                            set: { value in
                                let snapped = (value * 100.0).rounded() / 100.0
                                draftDotMatrixBrightness = snapped
                                if isDraggingBrightnessSlider {
                                    Task { await coordinator.applyDotMatrixBrightnessLive(snapped) }
                                } else {
                                    Task { await coordinator.setDotMatrixBrightness(snapped, showFeedback: false) }
                                }
                            }
                        ),
                        in: 0.0...1.0,
                        onEditingChanged: { editing in
                            isDraggingBrightnessSlider = editing
                            if !editing {
                                let committed = draftDotMatrixBrightness
                                Task { await coordinator.setDotMatrixBrightness(committed, showFeedback: false) }
                            }
                        }
                    )

                    Text("\(percent)%")
                        .font(.callout.monospacedDigit().weight(.medium))
                        .frame(width: 44, alignment: .trailing)
                }

                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach([(label: "关闭 0%", value: 0.0), (label: "柔和 30%", value: 0.3), (label: "均衡 60%", value: 0.6), (label: "全亮 100%", value: 1.0)], id: \.label) { preset in
                        let isActive = abs(draftDotMatrixBrightness - preset.value) < 0.015
                        Button(preset.label) {
                            draftDotMatrixBrightness = preset.value
                            Task { await coordinator.setDotMatrixBrightness(preset.value, showFeedback: true) }
                        }
                        .buttonStyle(.bordered)
                        .tint(isActive ? .accentColor : .primary)
                        .controlSize(.small)
                    }
                }

                Divider().opacity(0.35)

                HStack(spacing: 10) {
                    Text("全局调节快捷键")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Picker("快捷键模式", selection: Binding(
                        get: { shortcut.mode },
                        set: { newMode in
                            var updated = shortcut
                            updated.mode = newMode
                            Task { await coordinator.setDotMatrixBrightnessShortcut(updated) }
                        }
                    )) {
                        ForEach(DotMatrixBrightnessShortcutMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 220)
                }

                if shortcut.mode == .customShortcut {
                    VStack(alignment: .leading, spacing: 8) {
                        FlowLayout(spacing: 10, lineSpacing: 6) {
                            HStack(spacing: 6) {
                                Text("变暗")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Picker("变暗按键", selection: Binding(
                                    get: { shortcut.decreaseKeyCode },
                                    set: { code in
                                        var updated = shortcut
                                        updated.decreaseKeyCode = code
                                        Task { await coordinator.setDotMatrixBrightnessShortcut(updated) }
                                    }
                                )) {
                                    ForEach(brightnessShortcutKeys, id: \.keyCode) { item in
                                        Text(item.label).tag(item.keyCode)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                                .frame(width: 78)
                            }

                            HStack(spacing: 6) {
                                Text("变亮")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Picker("变亮按键", selection: Binding(
                                    get: { shortcut.increaseKeyCode },
                                    set: { code in
                                        var updated = shortcut
                                        updated.increaseKeyCode = code
                                        Task { await coordinator.setDotMatrixBrightnessShortcut(updated) }
                                    }
                                )) {
                                    ForEach(brightnessShortcutKeys, id: \.keyCode) { item in
                                        Text(item.label).tag(item.keyCode)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                                .frame(width: 78)
                            }

                            HStack(spacing: 5) {
                                Text("修饰键")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                ForEach([
                                    (label: "⌘", mod: ActionModifier.command),
                                    (label: "⌃", mod: ActionModifier.control),
                                    (label: "⌥", mod: ActionModifier.option),
                                    (label: "⇧", mod: ActionModifier.shift)
                                ], id: \.label) { item in
                                    let on = shortcut.modifiers.contains(item.mod)
                                    Toggle(item.label, isOn: Binding(
                                        get: { on },
                                        set: { enabled in
                                            var updated = shortcut
                                            if enabled {
                                                updated.modifiers.insert(item.mod)
                                            } else {
                                                updated.modifiers.remove(item.mod)
                                            }
                                            Task { await coordinator.setDotMatrixBrightnessShortcut(updated) }
                                        }
                                    ))
                                    .toggleStyle(.button)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                    .padding(10)
                    .liquidGlassTile(isActive: false, cornerRadius: 10)
                }

                if shortcut.mode != .disabled {
                    HStack(spacing: 8) {
                        if coordinator.isBrightnessShortcutActive {
                            StatusChip(text: "快捷键已生效", systemImage: "checkmark.circle.fill", color: .green, filled: true)
                        } else if !coordinator.isAccessibilityAuthorized {
                            StatusChip(text: "需要辅助功能权限", systemImage: "exclamationmark.triangle.fill", color: .orange, filled: true)
                            Button("前往授权") {
                                coordinator.openAccessibilitySettings()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            Button("刷新") {
                                coordinator.refreshPermissions()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        } else {
                            StatusChip(text: "事件监听待就绪", color: .orange, filled: true)
                        }
                        Spacer(minLength: 0)
                    }
                }

                Text("支持将 Mac 系统键盘背光亮度键或 F1 / F2 屏幕亮度键映射为 6×6 点阵屏亮度（适合无内建屏幕的 Mac mini）；该亮度仅缩放所有软件驱动的 6×6 点阵帧，不影响全键背光通道。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 2. Backlight RGB White-Balance Calibration

    private var backlightCalibrationCard: some View {
        SectionCard("背光 RGB 白平衡校准", systemImage: "paintpalette") {
            StatusChip(text: "作用于实时背光与原厂下发", color: .secondary)
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                CapsuleSegmentedControl(
                    selection: Binding<BacklightCalibrationPreset>(
                        get: { draftCalibration.preset },
                        set: { preset in
                            let next = preset == .custom
                                ? BacklightColorCalibration(
                                    preset: .custom,
                                    redGain: draftCalibration.redGain,
                                    greenGain: draftCalibration.greenGain,
                                    blueGain: draftCalibration.blueGain
                                )
                                : BacklightColorCalibration(preset: preset)
                            draftCalibration = next
                            Task { await coordinator.setBacklightColorCalibration(next) }
                        }
                    ),
                    options: BacklightCalibrationPreset.allCases.map {
                        CapsuleSegmentOption(value: $0, label: $0.label)
                    },
                    style: .regular,
                    expandsToFill: true
                )

                VStack(spacing: 10) {
                    gainSlider(label: "红通道 R", value: draftCalibration.redGain, tint: .red) { v in
                        updateDraftGain(red: v, green: draftCalibration.greenGain, blue: draftCalibration.blueGain)
                    }
                    gainSlider(label: "绿通道 G", value: draftCalibration.greenGain, tint: .green) { v in
                        updateDraftGain(red: draftCalibration.redGain, green: v, blue: draftCalibration.blueGain)
                    }
                    gainSlider(label: "蓝通道 B", value: draftCalibration.blueGain, tint: .blue) { v in
                        updateDraftGain(red: draftCalibration.redGain, green: draftCalibration.greenGain, blue: v)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Button {
                            Task {
                                if coordinator.isBacklightCalibrationPreviewActive {
                                    await coordinator.stopBacklightCalibrationPreview()
                                } else {
                                    await coordinator.startBacklightCalibrationSevenColorPreview()
                                }
                            }
                        } label: {
                            Label(
                                coordinator.isBacklightCalibrationPreviewActive ? "停止七色测色" : "全键七色分色测色（15s）",
                                systemImage: coordinator.isBacklightCalibrationPreviewActive ? "stop.fill" : "swatchpalette.fill"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(coordinator.isBacklightCalibrationPreviewActive ? .orange : .accentColor)
                        .controlSize(.small)

                        Text("F 行白 · 数字红 · Q 黄 · A 绿 · Z 青 · Space 蓝 · 最右列紫")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 0)
                    }

                    AdaptiveColumnsLayout(minColumnWidth: 88, maxColumns: 7, spacing: 6) {
                        ForEach(BacklightCalibrationTestPattern.bands) { band in
                            let output = draftCalibration.apply(to: band.color)
                            Button {
                                Task { await coordinator.previewBacklightCalibrationSwatch(band.color, label: band.label) }
                            } label: {
                                VStack(spacing: 4) {
                                    VStack(spacing: 0) {
                                        Rectangle().fill(band.color.swiftUIColor)
                                        Rectangle().fill(output.swiftUIColor)
                                    }
                                    .frame(height: 30)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.7)
                                    )

                                    Text(band.label)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(band.regionHint)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .padding(6)
                                .frame(maxWidth: .infinity)
                                .liquidGlassTile(isActive: false, cornerRadius: 9)
                            }
                            .buttonStyle(.plain)
                            .help("点击单独在整把键盘预览「\(band.label)」（上：逻辑原色 / 下：校准下发色）")
                        }
                    }
                }

                Text("标准直出 (1.00 / 1.00 / 1.00) 为默认；「粉孤岛轴」预设 (1.00 / 0.40 / 0.45) 取自 ATK HUB 七色实测。此校准同时作用于实时背光与灯效工作室下发给原厂背光的颜色，灯效工作室界面始终展示干净原色（上：原色，下：校准色）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func gainSlider(label: String, value: Double, tint: Color, onChange: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .frame(width: 66, alignment: .leading)
            Slider(
                value: Binding(
                    get: { value },
                    set: { onChange(($0 * 100).rounded() / 100) }
                ),
                in: BacklightColorCalibration.minGain...BacklightColorCalibration.maxGain,
                onEditingChanged: { editing in
                    isDraggingSlider = editing
                    if !editing {
                        let committed = draftCalibration
                        Task { await coordinator.setBacklightColorCalibration(committed) }
                    }
                }
            )
            .tint(tint)
            Text(String(format: "%.2f×", value))
                .font(.caption.monospacedDigit())
                .frame(width: 46, alignment: .trailing)
        }
    }

    private func updateDraftGain(red: Double, green: Double, blue: Double) {
        let next = BacklightColorCalibration(preset: .custom, redGain: red, greenGain: green, blueGain: blue)
        draftCalibration = next
        Task { await coordinator.applyBacklightCalibrationLive(next) }
    }

    // MARK: - 3. General System

    private var generalSystemCard: some View {
        SectionCard("系统与视图偏好", systemImage: "gearshape") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("开机自动启动 YogoPulse（SMAppService）")
                        .font(.callout)
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { coordinator.launchAtLogin },
                        set: { newValue in Task { await coordinator.setLaunchAtLogin(newValue) } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                Divider().opacity(0.35)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("2.4G 动画流畅度档位")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        if coordinator.selectedTransport == .wireless,
                           coordinator.engineStatus.phase == .active,
                           let adaptive = coordinator.engineStatus.wirelessAdaptive {
                            let chipColor: Color = {
                                switch adaptive.loadState {
                                case .light: .green
                                case .moderate: .blue
                                case .heavy, .typingYield: .orange
                                }
                            }()
                            StatusChip(
                                text: "\(Int(adaptive.effectiveFPS.rounded())) FPS · \(adaptive.loadState.label)",
                                color: chipColor,
                                filled: false
                            )
                        } else {
                            StatusChip(text: "轻载流畅 · 打字优先", color: .green, filled: false)
                        }
                    }
                    CapsuleSegmentedControl(
                        selection: Binding<WirelessSmoothnessTier>(
                            get: { coordinator.wirelessSmoothnessTier },
                            set: { tier in Task { await coordinator.setWirelessSmoothnessTier(tier) } }
                        ),
                        options: WirelessSmoothnessTier.allCases.map {
                            CapsuleSegmentOption(value: $0, label: $0.shortLabel)
                        },
                        style: .regular,
                        expandsToFill: true
                    )
                    Text(coordinator.wirelessSmoothnessTier.summary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 6) {
                        wirelessExplainRow(
                            icon: "gauge.with.dots.needle.33percent",
                            tint: .blue,
                            title: "自适应范围：",
                            detail: "纯点阵在 6–20 FPS 间平滑变化（含背光联动为 3–6 FPS；有线 USB 最高支持 30 FPS）。"
                        )
                        wirelessExplainRow(
                            icon: "keyboard",
                            tint: .green,
                            title: "打字避让：",
                            detail: "2.4G 接收器同时负责传输按键与灯光。你一开始打字，动画就会立刻放慢，把无线通道优先让给按键输入；停打片刻后自动恢复流畅。"
                        )
                        wirelessExplainRow(
                            icon: "shield.lefthalf.filled",
                            tint: .mint,
                            title: "为什么要用低帧率：",
                            detail: "电脑跑重任务或连续打字时降回低帧率，可避免无线拥堵引发的卡键、吞键、画面卡顿或点阵屏失去同步。"
                        )
                        wirelessExplainRow(
                            icon: "exclamationmark.triangle",
                            tint: .orange,
                            title: "固定高帧率可能出现的问题：",
                            detail: "若强行固定高帧率，在后台重负载或快速打字时灯光画面会抢占按键通道，容易出现输入延迟、偶发卡键或动画掉帧。"
                        )
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassTile(isActive: false, cornerRadius: 10)
                }

                Divider().opacity(0.35)

                InfoRow(label: "首选连接通道", value: coordinator.selectedTransport.label)

                HStack(alignment: .center, spacing: 10) {
                    Text("配置目录")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text("~/Library/Application Support/YogoPulse")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("在 Finder 中显示") {
                        coordinator.revealConfigDirectoryInFinder()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private func wirelessExplainRow(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 14)
                .padding(.top, 1.5)
            (Text(title).fontWeight(.semibold).foregroundStyle(.primary)
                + Text(detail).foregroundStyle(.secondary))
                .font(.caption2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 3.5 Onboard Performance & Sleep Control (0x14 / 0x15 Read/Write with Backup)

    private var onboardHardwareCard: some View {
        let online = coordinator.availableTransports.contains(coordinator.selectedTransport)
        let snapshot = coordinator.deviceSnapshot
        let settings = coordinator.onboardSettingsDraft ?? snapshot?.onboardSettings
        let canWrite = online && settings?.rawBytes.count == YogoOnboardSettings.fullByteCount && !coordinator.isWritingOnboard

        return SectionCard("板载性能与休眠管理", systemImage: "cpu.fill") {
            HStack(spacing: 6) {
                Button {
                    Task { await coordinator.refreshBatteryManually() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!online || coordinator.isRefreshingBattery || coordinator.isBatteryRefreshCoolingDown)
                .help("手动刷新电量")

                Button("读取 64B") {
                    Task { await coordinator.refreshOnboardSettings64() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!online || coordinator.isWritingOnboard)

                Button("还原备份") {
                    Task { await coordinator.restoreOnboardSettingsBackup() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!online || !coordinator.hasOnboardSettingsBackup || coordinator.isWritingOnboard)
            }
        } content: {
            if !online {
                Text("当前未检测到在线的 ATK YOGO 75 PRO，连接有线 USB 或 2.4G 接收器后可管理板载性能与休眠设置。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let settings {
                VStack(alignment: .leading, spacing: 12) {
                    AdaptiveColumnsLayout(minColumnWidth: 260, maxColumns: 2, spacing: 14) {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                Text("防冲模式")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 6)
                                CapsuleSegmentedControl(
                                    selection: Binding<Bool>(
                                        get: { settings.isNKROEnabled },
                                        set: { nkro in
                                            coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(sixKeyRolloverEnabled: !nkro))
                                        }
                                    ),
                                    options: [
                                        CapsuleSegmentOption(value: true, label: "全键 NKRO"),
                                        CapsuleSegmentOption(value: false, label: "6 键无冲")
                                    ],
                                    style: .compact
                                )
                            }
                            .disabled(!canWrite)

                            HStack {
                                Text("系统档位")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 6)
                                CapsuleSegmentedControl(
                                    selection: Binding<Bool>(
                                        get: { settings.isMacMode },
                                        set: { mac in
                                            coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(isMacMode: mac))
                                        }
                                    ),
                                    options: [
                                        CapsuleSegmentOption(value: true, label: "Mac"),
                                        CapsuleSegmentOption(value: false, label: "Windows")
                                    ],
                                    style: .compact
                                )
                            }
                            .disabled(!canWrite)

                            HStack {
                                Text("锁 Win 键")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 6)
                                Toggle("", isOn: Binding(
                                    get: { settings.winKeyLocked },
                                    set: { lock in
                                        coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(winKeyLocked: lock))
                                    }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            }
                            .disabled(!canWrite)

                            HStack {
                                Text("WASD 与方向键互换")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 6)
                                Toggle("", isOn: Binding(
                                    get: { settings.wasdSwapped },
                                    set: { swap in
                                        coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(wasdSwapped: swap))
                                    }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            }
                            .disabled(!canWrite)
                        }

                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                Text("Smart SpeedX 低延迟扫描（0ms / 2ms）")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 6)
                                Toggle("", isOn: Binding(
                                    get: { settings.isLowLatencyEnabled },
                                    set: { low in
                                        coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(lowLatencyEnabled: low))
                                    }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            }
                            .disabled(!canWrite)

                            HStack(spacing: 8) {
                                Text("无线休眠")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 6)
                                Picker("无线休眠时长", selection: Binding<Int>(
                                    get: { settings.sleepTimeoutSeconds ?? 180 },
                                    set: { seconds in
                                        coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(sleepTimeoutSeconds: seconds))
                                    }
                                )) {
                                    ForEach(OnboardSleepPreset.allCases) { preset in
                                        Text(preset.label).tag(preset.rawValue)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                                .frame(width: 118)
                                .disabled(!canWrite)
                            }

                            InfoRow(
                                label: "键盘电量",
                                value: coordinator.batteryStatus.map { "\($0.detailText) · raw \($0.rawLevel)/\($0.rawChargeState)" } ?? "待读取",
                                valueColor: BatteryPresentation.tintColor(for: coordinator.batteryStatus)
                            )
                            InfoRow(
                                label: "当前灯光",
                                value: "背光 \(settings.backlightModeName) · 点阵 \(settings.dotMatrixModeName)"
                            )
                        }
                    }

                    if let msg = coordinator.onboardActionMessage, !msg.isEmpty {
                        Text(msg)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if let info = snapshot?.info {
                        Divider().opacity(0.3)
                        Text("固件 v\(info.firmwareVersion) · 协议 \(info.protocolVersion) · 档位 #\(settings.profile) · 背光模式数 \(info.backlightModeCount) · 点阵 \(info.dotMatrixRows)×\(info.dotMatrixColumns) · 编码器 \(info.hasRotaryEncoder ? "有" : "无") · LCD \(info.hasLCD ? "有" : "无") · 更改均经停流→备份→0x15 写入→校验")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    InfoRow(
                        label: "键盘电量",
                        value: coordinator.batteryStatus?.detailText ?? "待读取",
                        valueColor: BatteryPresentation.tintColor(for: coordinator.batteryStatus)
                    )
                    Text("尚未读取完整 64B 板载配置，点击右上角「读取 64B」后即可安全管理无冲、系统模式、锁 Win、WASD 互换、Smart SpeedX 低延迟与无线休眠时间。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - 4. Structured Logs & Diagnostics Export

    private var diagnosticsCard: some View {
        let filteredLogs = coordinator.recentLogs.reversed().filter { entry in
            (logCategoryFilter == nil || entry.category == logCategoryFilter) &&
            (logLevelFilter == nil || entry.level == logLevelFilter)
        }

        return SectionCard("结构化日志与诊断包", systemImage: "doc.text.magnifyingglass") {
            Button("导出诊断 JSON…") { exportDiagnosticsWithPanel() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    Picker("分类", selection: $logCategoryFilter) {
                        Text("全部分类").tag(Optional<YogoLogCategory>.none)
                        ForEach(YogoLogCategory.allCases, id: \.self) { category in
                            Text(category.rawValue).tag(Optional(category))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 112)

                    Picker("级别", selection: $logLevelFilter) {
                        Text("全部级别").tag(Optional<YogoLogLevel>.none)
                        ForEach([YogoLogLevel.debug, .info, .notice, .error], id: \.self) { level in
                            Text(level.rawValue).tag(Optional(level))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 104)

                    Button("刷新日志") { Task { await coordinator.refreshLogs() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

                if let exportPath = coordinator.lastExportPath {
                    Text("最近导出：\(exportPath)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if filteredLogs.isEmpty {
                    Text("暂无匹配的诊断日志")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(filteredLogs.prefix(50).enumerated()), id: \.offset) { _, entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(Self.timestampFormatter.string(from: entry.timestamp))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 54, alignment: .leading)
                                    Text("\(entry.category.rawValue)/\(entry.level.rawValue)")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(entry.level == .error ? .red : .secondary)
                                        .frame(width: 96, alignment: .leading)
                                    Text(entry.message)
                                        .font(.caption2)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(10)
                    }
                    .frame(maxHeight: 240)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.7)
                            )
                    )
                }
            }
        }
    }

    // MARK: - 5. About & Open Source Attribution

    private var aboutCard: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        let appIcon: NSImage? = {
            if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
               let image = NSImage(contentsOf: icnsURL) {
                return image
            }
            return Bundle.main.image(forResource: "AppIcon")
        }()

        return SectionCard("关于 YogoPulse", systemImage: "info.circle") {
            Button("重新打开使用引导") {
                YogoAppDelegate.shared?.openOnboardingWindow()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        } content: {
            HStack(alignment: .center, spacing: 14) {
                if let appIcon {
                    Image(nsImage: appIcon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 52, height: 52)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("YogoPulse")
                            .font(.headline)
                        StatusChip(text: "v\(version) (\(build))", color: .accentColor, filled: true)
                        StatusChip(text: "MIT 开源", color: .green, filled: true)
                    }
                    Text("作者 / 出品：G3NSOU · 杭州九宸幻映文化传媒有限公司")
                        .font(.callout)
                        .foregroundStyle(.primary)
                    Text("专为 ATK YOGO 75 PRO 打造的原生 macOS 驱动与桌面光效伙伴，欢迎 Fork 自由拓展、优化功能并共同维护。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func exportDiagnosticsWithPanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "yogopulse-diagnostics.json"
        if panel.runModal() == .OK, let url = panel.url {
            Task { await coordinator.exportDiagnostics(to: url) }
        }
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
