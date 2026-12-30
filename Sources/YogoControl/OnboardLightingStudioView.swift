import SwiftUI
import YogoCore
import YogoHID

/// Full-featured native studio for ATK YOGO 75 PRO (`1.26`) onboard lighting:
/// - Main backlight (84 keys · 22+1 entries, `0x14/0x15`, `0x22/0x23` custom per-key editor)
/// - Dot matrix (6×6 · 14 presets, `0x3A/0x3B`, 5 persistent local static slots)
///
/// Zero-jump layout shares the exact `2000/760` hero keyboard frame and `square.grid.3x3`
/// milky fluted-glass Metal dot-matrix view.
struct OnboardLightingStudioView: View {
    private enum Tool: String, CaseIterable, Identifiable {
        case brush
        case eyedropper
        case erase

        var id: String { rawValue }
        var label: String {
            switch self {
            case .brush: "画笔"
            case .eyedropper: "吸管"
            case .erase: "擦除"
            }
        }
        var systemImage: String {
            switch self {
            case .brush: "paintbrush.fill"
            case .eyedropper: "eyedropper"
            case .erase: "eraser.fill"
            }
        }
    }

    let coordinator: AppCoordinator
    let allowLiveHardwareImport: Bool

    @State private var showBoardRealistic = false
    @State private var showPixelRealistic = false

    // Backlight custom 253 painting state
    @State private var keyTool: Tool = .brush
    @State private var keyBrushColor = YogoCore.RGBColor(red: 0, green: 215, blue: 235)
    @State private var keyCustomColor = Color(red: 0, green: 215 / 255, blue: 235 / 255)

    // Dot-matrix custom 6 painting state
    @State private var dotTool: Tool = .brush
    @State private var dotBrushColor = YogoCore.RGBColor(red: 255, green: 196, blue: 28)
    @State private var dotCustomColor = Color(red: 1.0, green: 196 / 255, blue: 28 / 255)

    // Local slider preview states so dragging updates canvas smoothly with zero Flash writes
    @State private var isDraggingKeyBrightness = false
    @State private var dragKeyBrightnessPercent: Double = 100
    @State private var isDraggingDotBrightness = false
    @State private var dragDotBrightnessPercent: Double = 100

    init(coordinator: AppCoordinator, allowLiveHardwareImport: Bool = true) {
        self.coordinator = coordinator
        self.allowLiveHardwareImport = allowLiveHardwareImport
    }

    private var effectiveSettings: YogoOnboardSettings {
        coordinator.effectiveOnboardSettingsForPreview
    }

    private var activeBacklightInfo: OnboardBacklightModeInfo {
        OnboardBacklightModeInfo.info(for: effectiveSettings.backlightMode)
    }

    private var activeDotInfo: OnboardDotMatrixModeInfo {
        OnboardDotMatrixModeInfo.info(for: effectiveSettings.dotMatrixMode)
    }

    private var isOnline: Bool {
        coordinator.availableTransports.contains(coordinator.selectedTransport)
    }

    var body: some View {
        ConsolePage(spacing: 14) {
            statusBanner
            heroKeyboardStage

            AdaptiveColumnsLayout(minColumnWidth: 360, maxColumns: 2, spacing: 14) {
                mainBacklightCard
                dotMatrixCard
            }
        }
        .onChange(of: effectiveSettings.dotMatrixMode) { _, newMode in
            if allowLiveHardwareImport && newMode == 6 && isOnline && !coordinator.hasImportedHardwareDotToSlot1 {
                Task { await coordinator.importHardwareDotMatrixToSlot1IfNeeded() }
            }
        }
    }

    // MARK: - Non-blocking Status & Pause Banner

    @ViewBuilder
    private var statusBanner: some View {
        let streaming = coordinator.enginePhase == .active
        let hasRead = coordinator.onboardSettingsDraft != nil || coordinator.deviceSnapshot?.onboardSettings != nil
        if streaming || coordinator.isPausedForOnboardPreview || !hasRead || coordinator.hasPendingOnboardSave || coordinator.onboardActionMessage != nil {
            HStack(spacing: 10) {
                Image(systemName: coordinator.isPausedForOnboardPreview ? "pause.circle.fill" : (streaming ? "dot.radiowaves.left.and.right" : "info.circle.fill"))
                    .foregroundStyle(coordinator.isPausedForOnboardPreview ? Color.orange : (streaming ? Color.accentColor : Color.secondary))

                Text(bannerText(streaming: streaming, hasRead: hasRead))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                Spacer(minLength: 8)

                if coordinator.hasPendingOnboardSave || coordinator.isWritingOnboard {
                    ProgressView()
                        .controlSize(.mini)
                }

                if isOnline && !hasRead {
                    Button("读取当前板载设置") {
                        Task { await coordinator.refreshOnboardSettings64() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(coordinator.isWritingOnboard)
                }

                if streaming || coordinator.isPausedForOnboardPreview {
                    Button(coordinator.isPausedForOnboardPreview ? "恢复 App 联动推流" : "暂停推流以实机查看原厂效果") {
                        Task { await coordinator.togglePauseStreamingForOnboardPreview() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(coordinator.isPausedForOnboardPreview ? .orange : .accentColor)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .liquidGlassTile(isActive: coordinator.isPausedForOnboardPreview, accent: .orange, cornerRadius: 11)
        }
    }

    private func bannerText(streaming: Bool, hasRead: Bool) -> String {
        if let msg = coordinator.onboardActionMessage, !msg.isEmpty {
            return msg
        }
        if coordinator.isPausedForOnboardPreview {
            return "已暂停 App 联动推流：当前调节将直接写回板载设置并可肉眼确认原厂效果。"
        }
        if streaming {
            return "App 实时动画 / AI 看板正在推流；下方调节默认预览并会在写入 0x15 前自动停流、备份与校验。"
        }
        if !hasRead {
            return isOnline
                ? "当前展示默认模拟参数，点击右侧按钮只读获取键盘真实 64B 板载设置（滑块拖动实时预览、松手 400ms 合并写 0x15）。"
                : "设备离线：当前为纯本地效果预览，不会发送任何 HID 报文。"
        }
        return "拖动实时预览，松手 400ms 防抖合并写回 0x15（写前自动备份并回读校验）。"
    }

    // MARK: - Shared Hero Keyboard Stage (Zero-Jump 2000/760)

    private var heroKeyboardStage: some View {
        let canPaintKeys = activeBacklightInfo.isCustom && !showBoardRealistic
        let hint: String = {
            if canPaintKeys {
                return coordinator.liveSyncCustomBacklight
                    ? "自定义背光模式（253）· 点击或拖动按键涂色（开启实时同步将立即同步至键盘）"
                    : "自定义背光模式（253）· 点击或拖动按键涂色，完成编辑后在左卡「烧录到键盘 (0x23)」"
            }
            if activeBacklightInfo.isCustom {
                return "实景预览自定义背光 · 切回右下角「画板」可逐键涂色"
            }
            return "原厂背光「\(activeBacklightInfo.name)」由键盘硬件渲染（仅 253 自定义支持画板编辑）；点阵实时预览「\(activeDotInfo.name)」"
        }()

        return OnboardLightingHeroStage(
            showBoardRealistic: $showBoardRealistic,
            canPaintKeys: canPaintKeys,
            hint: hint,
            settings: effectiveSettings,
            customBacklightKeys: coordinator.onboardCustomBacklightKeys,
            customDotPixels: coordinator.selectedOnboardDotSlot.pixels,
            rotaryAngleDegrees: coordinator.rotaryAngleDegrees,
            triggers: coordinator.configuration.triggers,
            onTogglePixelRealistic: {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showPixelRealistic.toggle()
                }
            },
            onTapKey: { keyIndex in
                guard canPaintKeys else { return }
                applyKeyTool(to: keyIndex)
            },
            onTapPixel: { pixelIndex in
                guard activeDotInfo.isCustom else { return }
                applyDotTool(to: pixelIndex)
            }
        )
    }

    // MARK: - Left Card: Main Backlight (84 keys · 22+1 modes)

    private var mainBacklightCard: some View {
        let s = effectiveSettings
        let modeInfo = activeBacklightInfo
        let shownBrightness = isDraggingKeyBrightness ? dragKeyBrightnessPercent : Double(s.backlightBrightnessPercent)
        let displayedMode = s.backlightEnabled ? s.backlightMode : coordinator.lastActiveBacklightMode
        let displayedModeInfo = OnboardBacklightModeInfo.info(for: displayedMode)

        return SectionCard("主背光（84 键）", systemImage: "keyboard") {
            Toggle("", isOn: Binding(
                get: { s.backlightEnabled },
                set: { enabled in
                    coordinator.setOnboardBacklightSwitch(enabled)
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        } content: {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Text("灯效模式")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .leading)

                    Picker("背光模式", selection: Binding<UInt8>(
                        get: { displayedMode },
                        set: { newMode in
                            withAnimation(.easeInOut(duration: 0.18)) {
                                coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(
                                    backlightEnabled: true,
                                    backlightMode: newMode
                                ))
                            }
                        }
                    )) {
                        ForEach(OnboardBacklightModeInfo.selectableCategories, id: \.self) { category in
                            Section(category) {
                                ForEach(OnboardBacklightModeInfo.selectableModes.filter { $0.category == category }) { item in
                                    Text(item.name)
                                        .tag(item.id)
                                }
                            }
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                }

                if displayedModeInfo.supportsBrightness {
                    HStack(spacing: 8) {
                        Text("亮度")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .leading)

                        Slider(
                            value: Binding<Double>(
                                get: { shownBrightness },
                                set: { val in
                                    dragKeyBrightnessPercent = val.rounded()
                                    let raw = YogoOnboardSettings.rawBrightness(fromPercent: Int(val.rounded()))
                                    coordinator.previewOnboardSettingsPatch(OnboardSettingsPatch(backlightBrightness: raw))
                                }
                            ),
                            in: 0...100,
                            onEditingChanged: { editing in
                                isDraggingKeyBrightness = editing
                                if !editing {
                                    let raw = YogoOnboardSettings.rawBrightness(fromPercent: Int(dragKeyBrightnessPercent.rounded()))
                                    coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(backlightBrightness: raw))
                                }
                            }
                        )
                        Text("\(Int(shownBrightness.rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                    }
                }

                if displayedModeInfo.supportsSpeed {
                    HStack(spacing: 8) {
                        Text("速度")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .leading)

                        CapsuleSegmentedControl(
                            selection: Binding<Int>(
                                get: { s.backlightSpeedDisplay },
                                set: { uiSpeed in
                                    coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(backlightSpeedUI: uiSpeed))
                                }
                            ),
                            options: (1...7).map { CapsuleSegmentOption(value: $0, label: "\($0)") },
                            style: .compact,
                            expandsToFill: true
                        )
                    }
                }

                if displayedModeInfo.supportsColorful {
                    HStack(spacing: 8) {
                        Text("全彩模式")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .leading)

                        Toggle("", isOn: Binding(
                            get: { s.backlightColorful },
                            set: { colorful in
                                coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(backlightColorful: colorful))
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)

                        Spacer(minLength: 0)
                    }
                }

                if displayedModeInfo.supportsColorPicker {
                    VStack(alignment: .leading, spacing: 4) {
                        colorSwatchPickerRow(
                            label: "颜色",
                            selectedColor: coordinator.logicalOnboardBacklightColor,
                            isDisabled: displayedModeInfo.supportsColorful && s.backlightColorful,
                            onSelectSwatch: { index, color in
                                coordinator.commitOnboardBacklightLogicalColor(color, colorIndex: index)
                            },
                            onCustomColorChange: { color in
                                coordinator.previewOnboardBacklightLogicalColor(color)
                            },
                            onCommitCustomColor: { color in
                                coordinator.commitOnboardBacklightLogicalColor(color)
                            }
                        )
                        if !coordinator.backlightColorCalibration.isIdentity {
                            Text("下发至键盘时已应用背光色彩校准（界面保持原色展示）。")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 64)
                        }
                    }
                }

                if displayedModeInfo.isMusicRhythm {
                    Label(displayedModeInfo.note ?? "主机音乐律动同步说明", systemImage: "waveform")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .liquidGlassTile(isActive: false, accent: .purple, cornerRadius: 9)
                }

                if displayedModeInfo.isCustom {
                    Divider().opacity(0.32)
                    customBacklightEditorSection
                } else if let note = (s.backlightEnabled ? modeInfo.note : displayedModeInfo.note) {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }
            .disabled(!s.backlightEnabled)
            .opacity(s.backlightEnabled ? 1.0 : 0.48)
        }
    }

    private var customBacklightEditorSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("本地 5 槽静态背光（#1–#5）", systemImage: "square.grid.3x2")
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 6)
                Toggle("实时同步", isOn: Binding(
                    get: { coordinator.liveSyncCustomBacklight },
                    set: { coordinator.liveSyncCustomBacklight = $0 }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
            }

            HStack(spacing: 6) {
                ForEach(coordinator.onboardBacklightSlots) { slot in
                    let isSelected = coordinator.selectedBacklightSlotIndex == slot.index
                    Button {
                        coordinator.selectOnboardBacklightSlot(index: slot.index)
                    } label: {
                        VStack(spacing: 3) {
                            customBacklightSlotThumbnail(keys: slot.keys)
                                .frame(height: 18)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
                                )
                            Text("#\(slot.index)")
                                .font(.caption2.weight(isSelected ? .bold : .medium).monospacedDigit())
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        }
                        .padding(4)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.03))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.3 : 0.7)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .help(slot.name)
                }
            }

            HStack(spacing: 6) {
                CapsuleSegmentedControl(
                    selection: $keyTool,
                    options: Tool.allCases.map {
                        CapsuleSegmentOption(value: $0, label: $0.label, systemImage: $0.systemImage)
                    },
                    style: .compact
                )
                Spacer(minLength: 4)
                Button("全填") {
                    coordinator.fillCustomBacklightKeys(color: keyBrushColor)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                Button("清空") {
                    coordinator.fillCustomBacklightKeys(color: YogoCore.RGBColor(red: 0, green: 0, blue: 0))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            HStack(spacing: 6) {
                ForEach(OnboardColorPalette.swatches, id: \.index) { item in
                    let isSelected = keyBrushColor == item.color
                    Circle()
                        .fill(item.color.swiftUIColor)
                        .frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(isSelected ? Color.primary : Color.primary.opacity(0.18), lineWidth: isSelected ? 2 : 0.7))
                        .onTapGesture {
                            keyBrushColor = item.color
                            keyCustomColor = item.color.swiftUIColor
                            keyTool = .brush
                        }
                }
                ColorPicker("", selection: $keyCustomColor, supportsOpacity: false)
                    .labelsHidden()
                    .onChange(of: keyCustomColor) { _, newValue in
                        if let rgb = YogoCore.RGBColor.fromSwiftUI(newValue) {
                            keyBrushColor = rgb
                            keyTool = .brush
                        }
                    }
            }

            FlowLayout(spacing: 6, lineSpacing: 6) {
                Button("从键盘读取 (0x22)") {
                    Task { await coordinator.readOnboardCustomBacklight() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!isOnline || coordinator.isWritingOnboard)

                Button("立即写入 (0x23)") {
                    Task { await coordinator.writeOnboardCustomBacklight() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!isOnline || coordinator.isWritingOnboard)

                Button("还原备份") {
                    Task { await coordinator.restoreOnboardCustomBacklightBackup() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!isOnline || !coordinator.hasCustomBacklightBackup || coordinator.isWritingOnboard)
            }

            Text("多槽位保存在本机软件中；开启「实时同步」时，涂色停顿 200ms 即自动写入键盘（首次修改自动备份）。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .liquidGlassTile(isActive: false, accent: .accentColor, cornerRadius: 10)
    }

    private func customBacklightSlotThumbnail(keys: [YogoCore.RGBColor]) -> some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(YogoBoardPalette.screenBezel))
            let rows = Double(YogoKeyLayout.rowCount)
            let cols = Double(YogoKeyLayout.mainBlockWidthUnits)
            for frame in YogoKeyLayout.physicalFrames.enumerated() {
                let idx = frame.offset
                guard idx < keys.count else { continue }
                let color = keys[idx]
                let f = frame.element
                let rect = CGRect(
                    x: (f.x / cols) * size.width + 0.3,
                    y: (f.y / rows) * size.height + 0.3,
                    width: max(1, (f.width / cols) * size.width - 0.6),
                    height: max(1, (f.height / rows) * size.height - 0.6)
                )
                context.fill(Path(rect), with: .color(color.swiftUIColor))
            }
        }
    }

    // MARK: - Right Card: Dot Matrix (6×6 · 14 presets + 5 Local Static Slots)

    private var dotMatrixCard: some View {
        let s = effectiveSettings
        let modeInfo = activeDotInfo
        let shownBrightness = isDraggingDotBrightness ? dragDotBrightnessPercent : Double(s.dotMatrixBrightnessPercent)
        let displayedMode = s.dotMatrixEnabled ? s.dotMatrixMode : coordinator.lastActiveDotMatrixMode
        let displayedModeInfo = OnboardDotMatrixModeInfo.info(for: displayedMode)

        return SectionCard("点阵屏（6×6）", systemImage: "square.grid.3x3") {
            HStack(spacing: 8) {
                CapsuleSegmentedControl(
                    selection: Binding<Bool>(
                        get: { showPixelRealistic },
                        set: { newValue in
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showPixelRealistic = newValue
                            }
                        }
                    ),
                    options: [
                        CapsuleSegmentOption(value: false, label: "画板"),
                        CapsuleSegmentOption(value: true, label: "实景")
                    ],
                    style: .compact
                )

                Toggle("", isOn: Binding(
                    get: { s.dotMatrixEnabled },
                    set: { enabled in
                        coordinator.setOnboardDotMatrixSwitch(enabled)
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        } content: {
            VStack(alignment: .leading, spacing: 11) {
                // Embedded 176×176 dot-matrix preview (fixed square.grid.3x3 header icon above; 0 FPS when static)
                Group {
                    if OnboardEffectPreviewRenderer.requiresAnimation(settings: s) {
                        TimelineView(.animation(minimumInterval: 1.0 / 16.0)) { timeline in
                            dotMatrixPreviewBox(
                                pixels: OnboardEffectPreviewRenderer.renderDotMatrixPixels(
                                    settings: s,
                                    customPixels: coordinator.selectedOnboardDotSlot.pixels,
                                    phase: timeline.date.timeIntervalSinceReferenceDate
                                ),
                                interactive: modeInfo.isCustom
                            )
                        }
                    } else {
                        dotMatrixPreviewBox(
                            pixels: OnboardEffectPreviewRenderer.renderDotMatrixPixels(
                                settings: s,
                                customPixels: coordinator.selectedOnboardDotSlot.pixels,
                                phase: 0
                            ),
                            interactive: modeInfo.isCustom
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Text("点阵预设")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .leading)

                    Picker("点阵模式", selection: Binding<UInt8>(
                        get: { displayedMode },
                        set: { newMode in
                            withAnimation(.easeInOut(duration: 0.18)) {
                                coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(
                                    dotMatrixEnabled: true,
                                    dotMatrixMode: newMode
                                ))
                            }
                        }
                    )) {
                        ForEach(OnboardDotMatrixModeInfo.selectableModes) { item in
                            Text(item.name)
                                .tag(item.id)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                }

                if displayedModeInfo.supportsBrightness {
                    HStack(spacing: 8) {
                        Text("亮度")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .leading)

                        Slider(
                            value: Binding<Double>(
                                get: { shownBrightness },
                                set: { val in
                                    let snappedPercent = val.rounded()
                                    if isDraggingDotBrightness && snappedPercent == dragDotBrightnessPercent {
                                        return
                                    }
                                    dragDotBrightnessPercent = snappedPercent
                                    let raw = YogoOnboardSettings.rawDotMatrixBrightness(fromPercent: Int(snappedPercent))
                                    if isDraggingDotBrightness {
                                        coordinator.previewOnboardSettingsPatch(OnboardSettingsPatch(dotMatrixBrightness: raw))
                                        Task {
                                            await coordinator.applyDotMatrixBrightnessLive(
                                                Double(Int(snappedPercent)) / 100.0,
                                                syncOnboardPreview: false
                                            )
                                        }
                                    } else {
                                        coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(dotMatrixBrightness: raw))
                                        Task {
                                            await coordinator.setDotMatrixBrightness(
                                                Double(Int(snappedPercent)) / 100.0,
                                                showFeedback: false,
                                                syncToOnboard: false
                                            )
                                        }
                                    }
                                }
                            ),
                            in: 0...100,
                            onEditingChanged: { editing in
                                isDraggingDotBrightness = editing
                                if !editing {
                                    let committedPercent = Int(dragDotBrightnessPercent.rounded())
                                    let raw = YogoOnboardSettings.rawDotMatrixBrightness(fromPercent: committedPercent)
                                    coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(dotMatrixBrightness: raw))
                                    Task {
                                        await coordinator.setDotMatrixBrightness(
                                            Double(committedPercent) / 100.0,
                                            showFeedback: false,
                                            syncToOnboard: false
                                        )
                                    }
                                }
                            }
                        )
                        Text("\(Int(shownBrightness.rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                    }
                }

                if displayedModeInfo.supportsSpeed {
                    HStack(spacing: 8) {
                        Text("速度")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .leading)

                        CapsuleSegmentedControl(
                            selection: Binding<Int>(
                                get: { s.dotMatrixSpeedDisplay },
                                set: { uiSpeed in
                                    coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(dotMatrixSpeedUI: uiSpeed))
                                }
                            ),
                            options: (1...7).map { CapsuleSegmentOption(value: $0, label: "\($0)") },
                            style: .compact,
                            expandsToFill: true
                        )
                    }
                }

                if displayedModeInfo.supportsColorPicker {
                    colorSwatchPickerRow(
                        label: "颜色",
                        selectedColor: s.dotMatrixColor,
                        isDisabled: false,
                        onSelectSwatch: { index, color in
                            coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(
                                dotMatrixColorIndex: index,
                                dotMatrixColor: color
                            ))
                        },
                        onCustomColorChange: { color in
                            coordinator.previewOnboardSettingsPatch(OnboardSettingsPatch(dotMatrixColor: color))
                        },
                        onCommitCustomColor: { color in
                            coordinator.commitOnboardSettingsPatch(OnboardSettingsPatch(dotMatrixColor: color))
                        }
                    )
                }

                if displayedModeInfo.isCustom {
                    Divider().opacity(0.32)
                    customDotSlotsSection
                } else if let note = (s.dotMatrixEnabled ? modeInfo.note : displayedModeInfo.note) {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                }
                .disabled(!s.dotMatrixEnabled)
                .opacity(s.dotMatrixEnabled ? 1.0 : 0.48)

                Spacer(minLength: 0)
            }
        }
    }

    private var customDotSlotsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("本地 5 槽静态点阵（#1–#5）", systemImage: "square.grid.3x2")
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 6)
                CapsuleSegmentedControl(
                    selection: $dotTool,
                    options: Tool.allCases.map {
                        CapsuleSegmentOption(value: $0, label: $0.label, systemImage: $0.systemImage)
                    },
                    style: .compact
                )
            }

            HStack(spacing: 8) {
                ForEach(coordinator.onboardDotSlots) { slot in
                    let isSelected = coordinator.selectedDotSlotIndex == slot.index
                    Button {
                        coordinator.selectedDotSlotIndex = slot.index
                    } label: {
                        VStack(spacing: 3) {
                            DotMatrix6x6View(pixels: slot.pixels, cellSize: 5.5, spacing: 1.5, interactive: false)
                                .padding(4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(YogoBoardPalette.screenBezel)
                                )
                            Text("#\(slot.index)")
                                .font(.caption2.weight(isSelected ? .bold : .medium).monospacedDigit())
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        }
                        .padding(4)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.03))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.3 : 0.7)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .help(slot.name)
                }
            }

            HStack(spacing: 6) {
                ForEach(OnboardColorPalette.swatches, id: \.index) { item in
                    let isSelected = dotBrushColor == item.color
                    Circle()
                        .fill(item.color.swiftUIColor)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(isSelected ? Color.primary : Color.primary.opacity(0.18), lineWidth: isSelected ? 2 : 0.7))
                        .onTapGesture {
                            dotBrushColor = item.color
                            dotCustomColor = item.color.swiftUIColor
                            dotTool = .brush
                        }
                }
                ColorPicker("", selection: $dotCustomColor, supportsOpacity: false)
                    .labelsHidden()
                    .onChange(of: dotCustomColor) { _, newValue in
                        if let rgb = YogoCore.RGBColor.fromSwiftUI(newValue) {
                            dotBrushColor = rgb
                            dotTool = .brush
                        }
                    }
            }

            FlowLayout(spacing: 6, lineSpacing: 6) {
                Button("读取原图 (0x3A)") {
                    Task { await coordinator.readOnboardDotMatrixIntoSlot(index: coordinator.selectedDotSlotIndex) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!isOnline || coordinator.isWritingOnboard)

                Button("写入模式 6 (0x3B)") {
                    Task { await coordinator.writeOnboardDotSlotToHardware(index: coordinator.selectedDotSlotIndex) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!isOnline || coordinator.isWritingOnboard)

                Button("还原原图") {
                    Task { await coordinator.restoreOnboardDotMatrixBackup() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!isOnline || !coordinator.hasDotMatrixBackup || coordinator.isWritingOnboard)
            }
        }
        .padding(10)
        .liquidGlassTile(isActive: false, accent: .accentColor, cornerRadius: 10)
    }

    // MARK: - Shared Helpers

    private func colorSwatchPickerRow(
        label: String,
        selectedColor: YogoCore.RGBColor,
        isDisabled: Bool = false,
        onSelectSwatch: @escaping (UInt8, YogoCore.RGBColor) -> Void,
        onCustomColorChange: @escaping (YogoCore.RGBColor) -> Void,
        onCommitCustomColor: @escaping (YogoCore.RGBColor) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)

            HStack(spacing: 5) {
                ForEach(OnboardColorPalette.swatches, id: \.index) { item in
                    let isSelected = selectedColor == item.color
                    Circle()
                        .fill(item.color.swiftUIColor)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(isSelected ? Color.primary : Color.primary.opacity(0.18), lineWidth: isSelected ? 2 : 0.7))
                        .onTapGesture {
                            guard !isDisabled else { return }
                            onSelectSwatch(item.index, item.color)
                        }
                        .help(item.name)
                }
                ColorPicker(
                    "",
                    selection: Binding<Color>(
                        get: { selectedColor.swiftUIColor },
                        set: { newValue in
                            guard !isDisabled else { return }
                            if let rgb = YogoCore.RGBColor.fromSwiftUI(newValue) {
                                onCustomColorChange(rgb)
                                onCommitCustomColor(rgb)
                            }
                        }
                    ),
                    supportsOpacity: false
                )
                .labelsHidden()
            }
            .disabled(isDisabled)
            .opacity(isDisabled ? 0.36 : 1.0)

            if isDisabled {
                Text("全彩模式接管")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }

    private func applyKeyTool(to index: Int) {
        guard (0..<YogoKeyLayout.keyCount).contains(index) else { return }
        switch keyTool {
        case .brush:
            coordinator.updateCustomBacklightKey(index: index, color: keyBrushColor)
        case .eyedropper:
            if index < coordinator.onboardCustomBacklightKeys.count {
                let sampled = coordinator.onboardCustomBacklightKeys[index]
                keyBrushColor = sampled
                keyCustomColor = sampled.swiftUIColor
            }
            keyTool = .brush
        case .erase:
            coordinator.updateCustomBacklightKey(index: index, color: YogoCore.RGBColor(red: 0, green: 0, blue: 0))
        }
    }

    private func dotMatrixPreviewBox(pixels: [YogoCore.RGBColor], interactive: Bool) -> some View {
        HStack {
            Spacer(minLength: 0)
            Group {
                if showPixelRealistic {
                    FlutedGlassDotMatrixView(pixels: pixels, size: 176, showsHint: false)
                } else {
                    DotMatrix6x6View(
                        pixels: pixels,
                        cellSize: 22,
                        spacing: 4.5,
                        interactive: interactive,
                        onTapPixel: { idx in
                            guard interactive else { return }
                            applyDotTool(to: idx)
                        }
                    )
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(YogoBoardPalette.screenBezel)
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                            )
                    )
                }
            }
            .frame(width: 176, height: 176)
            Spacer(minLength: 0)
        }
    }

    private func applyDotTool(to index: Int) {
        guard (0..<36).contains(index) else { return }
        var pixels = coordinator.selectedOnboardDotSlot.pixels
        if pixels.count != 36 {
            pixels = [YogoCore.RGBColor](repeating: YogoCore.RGBColor(red: 0, green: 0, blue: 0), count: 36)
        }
        switch dotTool {
        case .brush:
            pixels[index] = dotBrushColor
            coordinator.updateOnboardDotSlotPixels(index: coordinator.selectedDotSlotIndex, pixels: pixels)
        case .eyedropper:
            let sampled = pixels[index]
            dotBrushColor = sampled
            dotCustomColor = sampled.swiftUIColor
            dotTool = .brush
        case .erase:
            pixels[index] = YogoCore.RGBColor(red: 0, green: 0, blue: 0)
            coordinator.updateOnboardDotSlotPixels(index: coordinator.selectedDotSlotIndex, pixels: pixels)
        }
    }

}

/// Isolated hero keyboard stage: keeps hover status local, runs TimelineView at 0 FPS
/// when dot matrix is static, and passes `keys: nil` outside custom mode 253 to skip full-board blur.
private struct OnboardLightingHeroStage: View {
    @Binding var showBoardRealistic: Bool
    let canPaintKeys: Bool
    let hint: String
    let settings: YogoOnboardSettings
    let customBacklightKeys: [YogoCore.RGBColor]
    let customDotPixels: [YogoCore.RGBColor]
    let rotaryAngleDegrees: Double
    let triggers: [ControlTrigger]
    let onTogglePixelRealistic: () -> Void
    let onTapKey: (Int) -> Void
    let onTapPixel: (Int) -> Void

    @State private var hoveredBoardStatus: String?

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if OnboardEffectPreviewRenderer.requiresAnimation(settings: settings) {
                    TimelineView(.animation(minimumInterval: 1.0 / 16.0)) { timeline in
                        boardCanvas(phase: timeline.date.timeIntervalSinceReferenceDate)
                    }
                } else {
                    boardCanvas(phase: 0)
                }
            }

            HStack(alignment: .center, spacing: 8) {
                Image(systemName: showBoardRealistic ? "camera.metering.matrix" : (canPaintKeys ? "hand.point.up.left" : "sparkles"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(hoveredBoardStatus ?? hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                CapsuleSegmentedControl(
                    selection: Binding<Bool>(
                        get: { showBoardRealistic },
                        set: { newValue in
                            hoveredBoardStatus = nil
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showBoardRealistic = newValue
                            }
                        }
                    ),
                    options: [
                        CapsuleSegmentOption(value: false, label: "画板"),
                        CapsuleSegmentOption(value: true, label: "实景")
                    ],
                    style: .compact
                )
            }
            .frame(height: 24)
            .padding(.horizontal, 4)
        }
    }

    private func boardCanvas(phase: TimeInterval) -> some View {
        let keys: [YogoCore.RGBColor]? = (settings.backlightEnabled && settings.backlightMode == 253)
            ? OnboardEffectPreviewRenderer.renderBacklightKeys(
                settings: settings,
                customKeys: customBacklightKeys,
                phase: phase
            )
            : nil
        let pixels = OnboardEffectPreviewRenderer.renderDotMatrixPixels(
            settings: settings,
            customPixels: customDotPixels,
            phase: phase
        )
        let previewFrame = try? LightingFrame(pixels: pixels, keys: keys)

        return Color.clear
            .aspectRatio(CGFloat(2000.0 / 760.0), contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                if showBoardRealistic {
                    RealisticKeyboardCanvasView(
                        mode: .liveMirror,
                        frame: previewFrame,
                        rotaryAngleDegrees: rotaryAngleDegrees,
                        triggers: triggers,
                        showsStatusLine: false,
                        statusOverride: hint,
                        onTapDotMatrix: onTogglePixelRealistic,
                        onHoverStatusChange: { next in
                            if hoveredBoardStatus != next { hoveredBoardStatus = next }
                        }
                    )
                } else {
                    YogoKeyboardCanvasView(
                        mode: canPaintKeys ? .keyPainter : .liveMirror,
                        frame: previewFrame,
                        rotaryAngleDegrees: rotaryAngleDegrees,
                        triggers: triggers,
                        showsStatusLine: false,
                        statusOverride: hint,
                        onTapKey: onTapKey,
                        onTapPixel: onTapPixel,
                        onHoverStatusChange: { next in
                            if hoveredBoardStatus != next { hoveredBoardStatus = next }
                        }
                    )
                }
            }
    }
}
