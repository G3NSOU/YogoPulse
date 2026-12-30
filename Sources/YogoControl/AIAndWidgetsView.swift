import AppKit
import SwiftUI
import YogoCore
import YogoHID

struct AIAndWidgetsView: View {
    let coordinator: AppCoordinator

    private enum PreviewChannel: String, CaseIterable, Identifiable {
        case live
        case aiStyle
        case inputMethod

        var id: String { rawValue }

        var label: String {
            switch self {
            case .live: "实时"
            case .aiStyle: "AI 样式"
            case .inputMethod: "输入法"
            }
        }

        var systemImage: String {
            switch self {
            case .live: "dot.radiowaves.left.and.right"
            case .aiStyle: "sparkles"
            case .inputMethod: "character.textbox"
            }
        }
    }

    @State private var previewChannel: PreviewChannel = .live
    @State private var showRealisticDotMatrix = false
    @State private var previewInputMethodState: InputMethodState? = nil

    @State private var previewSource: AIEventSource = .antigravity
    @State private var previewState: AITaskState = .working
    @State private var previewFocusIndex = 0

    @State private var showCustomAnimationBindings = false
    @State private var showSimulationDrawer = false
    @State private var showCodexTrustGuide = false

    private static let matrixStageSize: CGFloat = 176

    var body: some View {
        ConsolePage {
            unifiedMatrixWorkbenchCard
            aiColorsAndBindingsCard

            AdaptiveColumnsLayout(minColumnWidth: 340, maxColumns: 2, spacing: 16) {
                knobAIRoutingCard
                hooksManagementCard
            }

            offlineDemoDrawer
        }
        .onAppear {
            if case .pendingTrust = coordinator.hookStatus.codex.state {
                showCodexTrustGuide = true
            }
        }
        .onChange(of: coordinator.hookStatus.codex.state) { _, newState in
            if case .pendingTrust = newState {
                showCodexTrustGuide = true
            } else if newState == .enabled {
                showCodexTrustGuide = false
            }
        }
        .onChange(of: coordinator.inputMethodSnapshot.state) { _, _ in
            previewInputMethodState = nil
        }
        .onChange(of: previewSource) { _, newSource in
            guard coordinator.isAIStyleHardwarePreviewActive else { return }
            Task {
                await coordinator.startOrUpdateAIStyleHardwarePreview(
                    source: newSource,
                    state: previewState,
                    focusIndex: previewFocusIndex
                )
            }
        }
        .onChange(of: previewState) { _, newState in
            guard coordinator.isAIStyleHardwarePreviewActive else { return }
            Task {
                await coordinator.startOrUpdateAIStyleHardwarePreview(
                    source: previewSource,
                    state: newState,
                    focusIndex: previewFocusIndex
                )
            }
        }
        .onChange(of: previewFocusIndex) { _, newIndex in
            guard coordinator.isAIStyleHardwarePreviewActive else { return }
            Task {
                await coordinator.startOrUpdateAIStyleHardwarePreview(
                    source: previewSource,
                    state: previewState,
                    focusIndex: newIndex
                )
            }
        }
        .onChange(of: previewChannel) { _, newChannel in
            if newChannel != .aiStyle && coordinator.isAIStyleHardwarePreviewActive {
                Task { await coordinator.stopAIStyleHardwarePreview() }
            }
        }
        .onDisappear {
            if coordinator.isAIStyleHardwarePreviewActive {
                Task { await coordinator.stopAIStyleHardwarePreview() }
            }
        }
    }

    // MARK: - Section 1: Unified Single Dot-Matrix Preview & Contextual Workbench

    private var unifiedMatrixWorkbenchCard: some View {
        SectionCard(
            "点阵屏预览",
            systemImage: "square.grid.3x3"
        ) {
            CapsuleSegmentedControl(
                selection: Binding<PreviewChannel>(
                    get: { previewChannel },
                    set: { newChannel in
                        withAnimation(.easeInOut(duration: 0.16)) {
                            previewChannel = newChannel
                        }
                    }
                ),
                options: PreviewChannel.allCases.map {
                    CapsuleSegmentOption(value: $0, label: $0.label, systemImage: $0.systemImage)
                },
                style: .primaryNav
            )
        } content: {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 18) {
                    unifiedMatrixStageColumn
                        .frame(width: 224)

                    Divider()
                        .opacity(0.28)

                    contextualWorkbenchPane
                        .frame(minWidth: 468, idealWidth: 468, maxWidth: .infinity, alignment: .topLeading)
                }

                VStack(alignment: .leading, spacing: 16) {
                    unifiedMatrixStageColumn
                        .frame(maxWidth: .infinity)

                    Divider()
                        .opacity(0.28)

                    contextualWorkbenchPane
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    private var unifiedMatrixStageColumn: some View {
        VStack(spacing: 10) {
            Group {
                if previewChannel == .aiStyle {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                        let phase = timeline.date.timeIntervalSinceReferenceDate
                        singleDotMatrixView(pixels: samplePreviewPixels(phase: phase, style: coordinator.aiLightingStyle))
                    }
                } else if previewChannel == .inputMethod {
                    singleDotMatrixView(pixels: inputMethodPreviewPixels)
                } else {
                    singleDotMatrixView(pixels: livePixels)
                }
            }
            .frame(width: Self.matrixStageSize, height: Self.matrixStageSize)

            HStack(spacing: 6) {
                StatusChip(
                    text: stageStatusChipText,
                    color: stageStatusChipColor,
                    filled: true
                )
                Spacer(minLength: 4)
                CapsuleSegmentedControl(
                    selection: Binding<Bool>(
                        get: { showRealisticDotMatrix },
                        set: { newValue in
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showRealisticDotMatrix = newValue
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
            .frame(width: 210)

            if previewChannel == .inputMethod {
                StatusChip(text: "纯系统 API · 无需输入监控", color: .secondary)
            } else {
                legendRow
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func singleDotMatrixView(pixels: [YogoCore.RGBColor]?) -> some View {
        if showRealisticDotMatrix {
            FlutedGlassDotMatrixView(
                pixels: pixels,
                size: Self.matrixStageSize,
                showsHint: false
            )
        } else {
            DotMatrixPreview(
                pixels: pixels,
                cellSize: 21.4,
                spacing: 4.7
            )
            .frame(width: Self.matrixStageSize, height: Self.matrixStageSize)
        }
    }

    @ViewBuilder
    private var contextualWorkbenchPane: some View {
        switch previewChannel {
        case .live:
            liveWorkbenchPane
        case .aiStyle:
            aiStyleWorkbenchPane
        case .inputMethod:
            inputMethodWorkbenchPane
        }
    }

    // MARK: Workbench · Live

    private var liveWorkbenchPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Toggle("AI 监控", isOn: aiMonitoringBinding)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                Toggle("6×6 看板", isOn: multiTaskDashboardBinding)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                Spacer(minLength: 6)
                if coordinator.aiSnapshot.hasUnacknowledgedAlert {
                    Button("静默消警") {
                        Task { await coordinator.silenceCurrentAIAlert() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            Divider().opacity(0.25)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("可见任务（\(coordinator.aiSnapshot.visibleTasks.count)）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 6)
                    Button("自定义样式") {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            previewChannel = .aiStyle
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2.weight(.medium))
                }

                if coordinator.aiSnapshot.visibleTasks.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("当前空闲，点阵与旋钮自动回落场景与原厂规则。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassTile(isActive: false, cornerRadius: 10)
                } else {
                    VStack(spacing: 6) {
                        ForEach(coordinator.aiSnapshot.visibleTasks, id: \.task) { event in
                            aiTaskRow(event)
                        }
                    }
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                Image(systemName: "character.textbox")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("输入法角标")
                        .font(.caption.weight(.semibold))
                    Text(coordinator.inputMethodSummaryText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Toggle("", isOn: inputMethodBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                Button("中") {
                    triggerInputMethodPreview(.chinese)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                Button("英") {
                    triggerInputMethodPreview(.english)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassTile(isActive: false, cornerRadius: 10)
        }
        .frame(maxWidth: .infinity, minHeight: 224, alignment: .topLeading)
    }

    // MARK: Workbench · AI Style Simulator

    private var aiStyleWorkbenchPane: some View {
        let style = coordinator.aiLightingStyle
        let previewCount = style.matrixLayout == .cornerBadge ? 5 : 3

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(style.matrixLayout.label)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                Spacer(minLength: 6)

                HStack(spacing: 3) {
                    Button {
                        previewFocusIndex = (previewFocusIndex - 1 + previewCount) % previewCount
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9.5, weight: .semibold))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Text("焦点 \((previewFocusIndex % previewCount) + 1)/\(previewCount)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Button {
                        previewFocusIndex = (previewFocusIndex + 1) % previewCount
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .help("模拟旋转旋钮切换多任务焦点")
            }

            Text(style.matrixLayout.summary)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                CapsuleSegmentedControl(
                    selection: $previewSource,
                    options: [
                        CapsuleSegmentOption(value: AIEventSource.antigravity, label: "AGY"),
                        CapsuleSegmentOption(value: AIEventSource.codex, label: "Codex"),
                        CapsuleSegmentOption(value: AIEventSource.custom, label: "自定义")
                    ],
                    style: .compact
                )

                Spacer(minLength: 8)

                Toggle("实机预览", isOn: hardwareStylePreviewBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(!coordinator.availableTransports.contains(coordinator.selectedTransport))
                    .help("开启后将左侧 6×6 画板效果 1:1 实时同步到键盘点阵屏预览")
            }

            FlowLayout(spacing: 5, lineSpacing: 5) {
                ForEach([AITaskState.working, .awaitingUser, .failed, .completed, .cancelled], id: \.self) { state in
                    let active = (previewState == state)
                    Button(AppCoordinator.aiStateLabel(state)) {
                        previewState = state
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(active ? .semibold : .regular))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule().fill(active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                    )
                    .foregroundStyle(active ? Color.accentColor : .secondary)
                }
            }

            Divider().opacity(0.25)

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    stylePickerRow(title: "6×6 点阵布局") {
                        Picker("6×6 点阵布局", selection: styleBinding(\.matrixLayout)) {
                            ForEach(AIMatrixLayoutStyle.allCases, id: \.self) { layout in
                                Text(layout.label).tag(layout)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    stylePickerRow(title: "进行中动效") {
                        Picker("进行中动效", selection: styleBinding(\.workingAnimation)) {
                            ForEach(AIWorkingAnimationStyle.allCases, id: \.self) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                    }
                }

                GridRow {
                    stylePickerRow(title: "等待 / 失败动效") {
                        Picker("等待 / 失败动效", selection: styleBinding(\.alertAnimation)) {
                            ForEach(AIAlertAnimationStyle.allCases, id: \.self) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    stylePickerRow(title: "完成背光特效") {
                        Picker("完成背光特效", selection: styleBinding(\.completionEffect)) {
                            ForEach(AICompletionEffectStyle.allCases, id: \.self) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                    }
                }
            }

            if style.matrixLayout == .centeredIcon {
                HStack(spacing: 10) {
                    Text("波纹配色")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    CapsuleSegmentedControl(
                        selection: Binding<Bool>(
                            get: { style.centeredRippleCustomColor != nil },
                            set: { useCustom in
                                var updated = coordinator.aiLightingStyle
                                updated.centeredRippleCustomColor = useCustom
                                    ? (updated.centeredRippleCustomColor ?? YogoCore.RGBColor(red: 0, green: 190, blue: 255))
                                    : nil
                                Task { await coordinator.setAILightingStyle(updated) }
                            }
                        ),
                        options: [
                            CapsuleSegmentOption(value: false, label: "跟随 Agent"),
                            CapsuleSegmentOption(value: true, label: "自定义+白")
                        ],
                        style: .compact
                    )

                    if let customRGB = style.centeredRippleCustomColor {
                        ColorPicker("", selection: Binding<Color>(
                            get: { customRGB.swiftUIColor },
                            set: { newColor in
                                guard let rgb = rgbColor(from: newColor) else { return }
                                var updated = coordinator.aiLightingStyle
                                updated.centeredRippleCustomColor = rgb
                                Task { await coordinator.setAILightingStyle(updated) }
                            }
                        ), supportsOpacity: false)
                        .labelsHidden()
                        .fixedSize()
                        Text("自动混合纯白高光")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .liquidGlassTile(isActive: false, cornerRadius: 9)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 224, alignment: .topLeading)
    }

    // MARK: Workbench · Input Method Indicator

    private var inputMethodWorkbenchPane: some View {
        let shownState = displayedInputMethodState
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(shownState.label)
                            .font(.title2.weight(.bold))
                        if previewInputMethodState != nil {
                            StatusChip(text: "预览中", color: .accentColor, filled: true)
                        }
                    }
                    Text(coordinator.inputMethodSnapshot.descriptor?.sourceID ?? "Carbon TIS")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Toggle("启用角标", isOn: inputMethodBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            CapsuleSegmentedControl(
                selection: inputMethodModeBinding,
                options: [
                    CapsuleSegmentOption(value: InputMethodIndicatorMode.transientOnSwitch, label: "切换时瞬时 1.5s"),
                    CapsuleSegmentOption(value: InputMethodIndicatorMode.persistent, label: "空闲时常驻显示")
                ],
                style: .regular,
                expandsToFill: true
            )

            Text("使用纯 Apple Carbon HIToolbox 实时感知中/英文输入法（零击键监控）。通过 `.widget` 图层渲染，遇 AI 看板、旋钮反馈或紧急提醒时自动让位。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            FlowLayout(spacing: 8, lineSpacing: 6) {
                previewIMEButton(title: "预览「中」", target: .chinese, active: shownState == .chinese)
                previewIMEButton(title: "预览「英」", target: .english, active: shownState == .english)
                Button("刷新状态") {
                    previewInputMethodState = nil
                    Task { await coordinator.refreshInputMethodIndicator() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 224, alignment: .topLeading)
    }

    @ViewBuilder
    private func previewIMEButton(title: String, target: InputMethodState, active: Bool) -> some View {
        if active {
            Button(title) {
                triggerInputMethodPreview(target)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        } else {
            Button(title) {
                triggerInputMethodPreview(target)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private func triggerInputMethodPreview(_ state: InputMethodState) {
        withAnimation(.easeInOut(duration: 0.16)) {
            previewInputMethodState = state
            previewChannel = .inputMethod
        }
        Task { await coordinator.previewInputMethodIndicator(state) }
    }

    private var legendRow: some View {
        let style = coordinator.aiLightingStyle
        return HStack(spacing: 6) {
            legendDot(color: style.codexColor.swiftUIColor, label: "Codex")
            legendDot(color: style.antigravityColor.swiftUIColor, label: "AGY")
            legendDot(color: style.awaitingMatrixColor.swiftUIColor, label: "等待")
            legendDot(color: style.failedColor.swiftUIColor, label: "失败")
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
        let srcColor = AIMultiTaskMatrixRenderer.sourceColor(
            for: event.task.source,
            style: coordinator.aiLightingStyle
        ).swiftUIColor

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

    // MARK: - Section 2: Source Colors & Optional Library Bindings

    private var aiColorsAndBindingsCard: some View {
        let style = coordinator.aiLightingStyle
        return SectionCard("来源配色与自定义动画", systemImage: "paintpalette") {
            HStack(spacing: 8) {
                if previewChannel != .aiStyle {
                    Button("切到样式预览") {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            previewChannel = .aiStyle
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button("恢复默认") {
                    Task { await coordinator.resetAILightingStyle() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(style == .default)
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                AdaptiveColumnsLayout(minColumnWidth: 160, maxColumns: 3, spacing: 8) {
                    colorSwatchChip("Codex 来源", keyPath: \.codexColor)
                    colorSwatchChip("Antigravity 来源", keyPath: \.antigravityColor)
                    colorSwatchChip("自定义来源", keyPath: \.customColor)
                    colorSwatchChip("等待·点阵", keyPath: \.awaitingMatrixColor)
                    colorSwatchChip("等待·背光", keyPath: \.awaitingBacklightColor)
                    colorSwatchChip("失败 / 异常", keyPath: \.failedColor)
                    colorSwatchChip("完成·点阵", keyPath: \.completedMatrixColor)
                    colorSwatchChip("完成·背光", keyPath: \.completedBacklightColor)
                    colorSwatchChip("已取消", keyPath: \.cancelledColor)
                }

                Divider().opacity(0.25)

                DisclosureGroup(isExpanded: $showCustomAnimationBindings) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(
                                coordinator.configuration.animations.isEmpty
                                    ? "素材库暂无自定义作品。可前往「灯效工作室 · 自制 AI 动效样本」基于内置模板编辑并绑定。"
                                    : "选择素材库作品后将覆盖对应状态的默认动画；设为「内置默认」即恢复实时多任务看板渲染。"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Button("去工作室制作…") {
                                coordinator.selectedSection = .lightingStudio
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        AdaptiveColumnsLayout(minColumnWidth: 260, maxColumns: 2, spacing: 10) {
                            customAnimationPicker("进行中（Working）", keyPath: \.customWorkingAnimationID)
                            customAnimationPicker("等待确认（Awaiting）", keyPath: \.customAwaitingAnimationID)
                            customAnimationPicker("失败 / 异常（Failed）", keyPath: \.customFailedAnimationID)
                            customAnimationPicker("任务完成（Completed）", keyPath: \.customCompletionAnimationID)
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    HStack(spacing: 8) {
                        Label("绑定素材库自定义动画（可选）", systemImage: "film.stack")
                            .font(.caption.weight(.semibold))
                        let boundCount = [
                            style.customWorkingAnimationID,
                            style.customAwaitingAnimationID,
                            style.customFailedAnimationID,
                            style.customCompletionAnimationID
                        ].compactMap { $0 }.count
                        if boundCount > 0 {
                            StatusChip(text: "已绑定 \(boundCount) 项", color: .accentColor, filled: true)
                        }
                    }
                }
            }
        }
    }

    private func stylePickerRow<Control: View>(
        title: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            control()
                .frame(minWidth: 112, maxWidth: 136)
        }
    }

    private func colorSwatchChip(
        _ label: String,
        keyPath: WritableKeyPath<AILightingStyleConfig, YogoCore.RGBColor>
    ) -> some View {
        let binding = Binding<Color>(
            get: { coordinator.aiLightingStyle[keyPath: keyPath].swiftUIColor },
            set: { newColor in
                guard let rgb = rgbColor(from: newColor) else { return }
                var updated = coordinator.aiLightingStyle
                updated[keyPath: keyPath] = rgb
                if previewChannel == .inputMethod || (previewChannel == .live && coordinator.aiSnapshot.visibleTasks.isEmpty) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        previewChannel = .aiStyle
                    }
                }
                Task { await coordinator.setAILightingStyle(updated) }
            }
        )
        return HStack(spacing: 7) {
            ColorPicker("", selection: binding, supportsOpacity: false)
                .labelsHidden()
                .fixedSize()
            Text(label)
                .font(.caption)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .liquidGlassTile(isActive: false, cornerRadius: 9)
    }

    private func customAnimationPicker(
        _ label: String,
        keyPath: WritableKeyPath<AILightingStyleConfig, UUID?>
    ) -> some View {
        let binding = Binding<UUID?>(
            get: { coordinator.aiLightingStyle[keyPath: keyPath] },
            set: { newID in
                var updated = coordinator.aiLightingStyle
                updated[keyPath: keyPath] = newID
                Task { await coordinator.setAILightingStyle(updated) }
            }
        )
        return HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Picker(label, selection: binding) {
                Text("内置默认").tag(UUID?.none)
                ForEach(coordinator.configuration.animations) { saved in
                    Text(saved.animation.name).tag(Optional(saved.id))
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 150)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .liquidGlassTile(isActive: coordinator.aiLightingStyle[keyPath: keyPath] != nil, cornerRadius: 9)
    }

    // MARK: - Section 3: Knob AI Routing & Dual-Source Hook Management

    private var knobAIRoutingCard: some View {
        SectionCard("旋钮 AI 联动规则", systemImage: "dial.low") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(spacing: 8) {
                    knobRulePill(symbol: "arrow.left.and.right", title: "旋转", detail: "在多个可见 AI 任务行间切换焦点")
                    knobRulePill(symbol: "hand.tap", title: "单击", detail: "消警并跳转至焦点任务所在 AI 窗口")
                    knobRulePill(symbol: "hand.tap.fill", title: "双击", detail: "静默消警，不切换当前前台窗口")
                }

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "bell.badge")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("Antigravity 触发沙箱外命令审批超过 1.5s 自动升级为「等待确认」提醒，可旋钮单击跳窗确认。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Divider().opacity(0.35)

                Toggle("允许旋钮长按确认（默认关闭；仅前台已是目标 AI 窗口时生效）", isOn: knobLongPressBinding)
                    .controlSize(.small)
            }
        }
    }

    private func knobRulePill(symbol: String, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.accentColor.opacity(0.14)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassTile(isActive: false, cornerRadius: 10)
    }

    private struct HookTileExtraAction {
        let title: String
        let systemImage: String
        let isExpanded: Bool
        let action: () -> Void
    }

    private var hooksManagementCard: some View {
        SectionCard("Hooks管理", systemImage: "checkmark.shield") {
            Button("刷新状态") { coordinator.refreshHookStatus() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        } content: {
            VStack(spacing: 10) {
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
                    chipColor: {
                        if case .pendingTrust = coordinator.hookStatus.codex.state {
                            return .orange
                        }
                        return coordinator.hookStatus.codex.state == .enabled ? .green : .secondary
                    }(),
                    chipFilled: {
                        if case .pendingTrust = coordinator.hookStatus.codex.state {
                            return true
                        }
                        return coordinator.hookStatus.codex.state == .enabled
                    }(),
                    healthy: true,
                    shieldText: "已保护 \(coordinator.hookStatus.codex.existingEntryCount) 个非 Yogo 条目",
                    noticeText: {
                        if case .pendingTrust = coordinator.hookStatus.codex.state, !showCodexTrustGuide {
                            return "需在终端运行 codex 输入 /hooks 放行"
                        }
                        return nil
                    }(),
                    primaryActionTitle: "启用",
                    primaryAction: { Task { await coordinator.enableCodexHook() } },
                    disableAction: nil,
                    uninstallAction: { Task { await coordinator.uninstallCodexHook() } },
                    extraAction: HookTileExtraAction(
                        title: "信任指引",
                        systemImage: "terminal",
                        isExpanded: showCodexTrustGuide,
                        action: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showCodexTrustGuide.toggle()
                            }
                        }
                    )
                ) {
                    if showCodexTrustGuide {
                        Divider().opacity(0.32)
                            .padding(.vertical, 2)
                        CodexHookTrustGuideView(state: coordinator.hookStatus.codex.state)
                    }
                }
            }
        }
    }

    private func hookTile(
        title: String,
        path: String,
        status: String,
        chipColor: Color? = nil,
        chipFilled: Bool? = nil,
        healthy: Bool,
        shieldText: String,
        noticeText: String? = nil,
        primaryActionTitle: String,
        primaryAction: @escaping () -> Void,
        disableAction: (() -> Void)?,
        uninstallAction: @escaping () -> Void,
        extraAction: HookTileExtraAction? = nil
    ) -> some View {
        hookTile(
            title: title,
            path: path,
            status: status,
            chipColor: chipColor,
            chipFilled: chipFilled,
            healthy: healthy,
            shieldText: shieldText,
            noticeText: noticeText,
            primaryActionTitle: primaryActionTitle,
            primaryAction: primaryAction,
            disableAction: disableAction,
            uninstallAction: uninstallAction,
            extraAction: extraAction
        ) {
            EmptyView()
        }
    }

    private func hookTile<Footer: View>(
        title: String,
        path: String,
        status: String,
        chipColor: Color? = nil,
        chipFilled: Bool? = nil,
        healthy: Bool,
        shieldText: String,
        noticeText: String? = nil,
        primaryActionTitle: String,
        primaryAction: @escaping () -> Void,
        disableAction: (() -> Void)?,
        uninstallAction: @escaping () -> Void,
        extraAction: HookTileExtraAction? = nil,
        @ViewBuilder footer: () -> Footer
    ) -> some View {
        let resolvedColor = chipColor ?? (status.contains("已启用") ? .green : .secondary)
        let resolvedFilled = chipFilled ?? status.contains("已启用")
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 6)
                StatusChip(
                    text: status,
                    color: resolvedColor,
                    filled: resolvedFilled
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

            if let noticeText {
                Label(noticeText, systemImage: "info.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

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
                if let extraAction {
                    Button(action: extraAction.action) {
                        HStack(spacing: 4) {
                            Image(systemName: extraAction.systemImage)
                            Text(extraAction.title)
                            Image(systemName: extraAction.isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            footer()
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .liquidGlassTile(isActive: false, cornerRadius: 11)
    }

    // MARK: - Section 4: Collapsible Offline Simulation Drawer

    private var offlineDemoDrawer: some View {
        DisclosureGroup(isExpanded: $showSimulationDrawer) {
            VStack(alignment: .leading, spacing: 10) {
                Text("仅写入内存状态聚合器测试点阵与背光联动，不会改动任何 Hook 配置或 config.json。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    Button("双源联测") {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            previewChannel = .live
                        }
                        Task { await coordinator.injectDualSourceLinkageDemo() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button("预览完成波纹") {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            previewChannel = .live
                        }
                        Task { await coordinator.previewCompletionBacklight(style: .rightToLeftRipple) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button("清除模拟任务", role: .destructive) {
                        Task { await coordinator.clearSimulatedAITasks() }
                    }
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

    private var stageStatusChipText: String {
        switch previewChannel {
        case .live:
            coordinator.aiSnapshot.visibleTasks.isEmpty ? "实时镜像" : "实时 · \(coordinator.aiSnapshot.visibleTasks.count) 任务"
        case .aiStyle:
            coordinator.isAIStyleHardwarePreviewActive ? "实机预览中" : "30 FPS 模拟"
        case .inputMethod:
            "「\(displayedInputMethodState.label)」"
        }
    }

    private var stageStatusChipColor: Color {
        switch previewChannel {
        case .live:
            coordinator.aiSnapshot.hasUnacknowledgedAlert ? .orange : (coordinator.aiSnapshot.visibleTasks.isEmpty ? .secondary : .accentColor)
        case .aiStyle:
            coordinator.isAIStyleHardwarePreviewActive ? .green : .accentColor
        case .inputMethod:
            .accentColor
        }
    }

    private var displayedInputMethodState: InputMethodState {
        previewInputMethodState ?? coordinator.inputMethodSnapshot.state ?? .english
    }

    private var livePixels: [YogoCore.RGBColor]? {
        coordinator.engineStatus.activeCompositeFrame?.pixels
            ?? coordinator.aiSnapshot.matrixPreviewFrame?.pixels
            ?? AIMultiTaskMatrixRenderer.frame(
                tasks: coordinator.aiSnapshot.visibleTasks,
                focusedTaskID: coordinator.aiSnapshot.focusedTaskID,
                acknowledgedEventIDs: coordinator.aiSnapshot.acknowledgedEventIDs,
                phase: 0,
                style: coordinator.aiLightingStyle
            )?.pixels
    }

    private var inputMethodPreviewPixels: [YogoCore.RGBColor]? {
        if let previewInputMethodState {
            return (try? InputMethodIndicatorRenderer.frame(for: previewInputMethodState))?.pixels
        }
        return coordinator.inputMethodSnapshot.previewFrame?.pixels
            ?? (try? InputMethodIndicatorRenderer.frame(for: coordinator.inputMethodSnapshot.state ?? .english))?.pixels
    }

    private func samplePreviewPixels(phase: TimeInterval, style: AILightingStyleConfig) -> [YogoCore.RGBColor]? {
        let sample = AIStylePreviewSample.build(
            source: previewSource,
            state: previewState,
            focusIndex: previewFocusIndex,
            layout: style.matrixLayout
        )
        return AIMultiTaskMatrixRenderer.frame(
            tasks: sample.tasks,
            focusedTaskID: sample.focusedTaskID,
            acknowledgedEventIDs: [:],
            phase: phase,
            style: style
        )?.pixels
    }

    private func styleBinding<T: Equatable>(
        _ keyPath: WritableKeyPath<AILightingStyleConfig, T>
    ) -> Binding<T> {
        Binding(
            get: { coordinator.aiLightingStyle[keyPath: keyPath] },
            set: { newValue in
                guard coordinator.aiLightingStyle[keyPath: keyPath] != newValue else { return }
                var updated = coordinator.aiLightingStyle
                updated[keyPath: keyPath] = newValue
                Task { await coordinator.setAILightingStyle(updated) }
            }
        )
    }

    private func rgbColor(from color: Color) -> YogoCore.RGBColor? {
        guard let cg = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let r = UInt8(min(255, max(0, Int((cg.redComponent * 255).rounded()))))
        let g = UInt8(min(255, max(0, Int((cg.greenComponent * 255).rounded()))))
        let b = UInt8(min(255, max(0, Int((cg.blueComponent * 255).rounded()))))
        return YogoCore.RGBColor(red: r, green: g, blue: b)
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

    private var hardwareStylePreviewBinding: Binding<Bool> {
        Binding(
            get: { coordinator.isAIStyleHardwarePreviewActive },
            set: { enabled in
                Task {
                    if enabled {
                        await coordinator.startOrUpdateAIStyleHardwarePreview(
                            source: previewSource,
                            state: previewState,
                            focusIndex: previewFocusIndex
                        )
                    } else {
                        await coordinator.stopAIStyleHardwarePreview()
                    }
                }
            }
        )
    }

    private var inputMethodModeBinding: Binding<InputMethodIndicatorMode> {
        Binding(get: { coordinator.inputMethodIndicatorMode }, set: { v in Task { await coordinator.setInputMethodIndicatorMode(v) } })
    }
}
