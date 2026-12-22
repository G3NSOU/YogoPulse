import AppKit
import SwiftUI
import YogoCore
import YogoHID

struct AIAndWidgetsView: View {
    let coordinator: AppCoordinator
    @State private var showSimulationDrawer = false
    @State private var previewSource: AIEventSource = .antigravity
    @State private var previewState: AITaskState = .working
    @State private var previewFocusIndex = 0
    @State private var showCustomAnimationBindings = false
    @State private var showAIDashboardGlass = false

    var body: some View {
        ConsolePage {
            AdaptiveColumnsLayout(minColumnWidth: 340, maxColumns: 2, spacing: 16) {
                aiEventCenterCard
                inputMethodWidgetCard
            }

            aiLightingCustomizerCard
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
                        if coordinator.keyboardVisualStyle == .realistic && showAIDashboardGlass {
                            FlutedGlassDotMatrixView(
                                pixels: dashboardPixels,
                                size: 118,
                                showsHint: false
                            )
                        } else {
                            DotMatrixPreview(pixels: dashboardPixels, cellSize: 14, spacing: 3.5)
                        }
                        HStack(spacing: 6) {
                            legendRow
                        }
                        if coordinator.keyboardVisualStyle == .realistic {
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    showAIDashboardGlass.toggle()
                                }
                            } label: {
                                Label(
                                    showAIDashboardGlass ? "切回 2D 点阵" : "长虹玻璃预览",
                                    systemImage: showAIDashboardGlass ? "square.grid.3x3" : "rectangle.split.3x1"
                                )
                                .font(.system(size: 10, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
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

    // MARK: - AI Event Animation & Style Customizer

    private var aiLightingCustomizerCard: some View {
        let style = coordinator.aiLightingStyle
        return SectionCard("AI 动效与样式自定义", systemImage: "paintpalette") {
            Button("恢复默认") {
                Task { await coordinator.resetAILightingStyle() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(style == .default)
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                // Live 6×6 style preview + layout & motion controls
                AdaptiveColumnsLayout(minColumnWidth: 280, maxColumns: 2, spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("多任务实时预览")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 6)
                            let previewCount = style.matrixLayout == .cornerBadge ? 5 : 3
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

                        HStack(alignment: .center, spacing: 14) {
                            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                                let phase = timeline.date.timeIntervalSinceReferenceDate
                                let pixels = samplePreviewPixels(phase: phase, style: style)
                                DotMatrixPreview(pixels: pixels, cellSize: 15, spacing: 3.5)
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    Text(style.matrixLayout.label)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Picker("来源", selection: $previewSource) {
                                        Text("AGY").tag(AIEventSource.antigravity)
                                        Text("Codex").tag(AIEventSource.codex)
                                        Text("自定义").tag(AIEventSource.custom)
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.segmented)
                                    .controlSize(.mini)
                                    .frame(width: 144)
                                }
                                Text(style.matrixLayout.summary)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                FlowLayout(spacing: 5, lineSpacing: 5) {
                                    ForEach([AITaskState.working, .awaitingUser, .failed, .completed, .cancelled], id: \.self) { state in
                                        let active = (previewState == state)
                                        Button(AppCoordinator.aiStateLabel(state)) {
                                            previewState = state
                                        }
                                        .buttonStyle(.plain)
                                        .font(.caption2.weight(active ? .semibold : .regular))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(
                                            Capsule().fill(active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                                        )
                                        .foregroundStyle(active ? Color.accentColor : .secondary)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .liquidGlassTile(isActive: false, cornerRadius: 11)

                    VStack(alignment: .leading, spacing: 10) {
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

                        if style.matrixLayout == .centeredIcon {
                            VStack(alignment: .leading, spacing: 6) {
                                stylePickerRow(title: "波纹配色") {
                                    Picker("居中赛博波纹配色", selection: Binding<Bool>(
                                        get: { style.centeredRippleCustomColor != nil },
                                        set: { useCustom in
                                            var updated = coordinator.aiLightingStyle
                                            updated.centeredRippleCustomColor = useCustom
                                                ? (updated.centeredRippleCustomColor ?? YogoCore.RGBColor(red: 0, green: 190, blue: 255))
                                                : nil
                                            Task { await coordinator.setAILightingStyle(updated) }
                                        }
                                    )) {
                                        Text("跟随 Agent").tag(false)
                                        Text("自定义+白").tag(true)
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.segmented)
                                    .controlSize(.mini)
                                }

                                if let customRGB = style.centeredRippleCustomColor {
                                    HStack(spacing: 8) {
                                        Text("波纹主色（自动混合纯白高光）")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Spacer(minLength: 4)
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
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .liquidGlassTile(isActive: false, cornerRadius: 8)
                                }
                            }
                        }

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
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .liquidGlassTile(isActive: false, cornerRadius: 11)
                }

                // Source & State Color Swatches
                VStack(alignment: .leading, spacing: 8) {
                    Text("来源与状态配色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    AdaptiveColumnsLayout(minColumnWidth: 132, maxColumns: 5, spacing: 8) {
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
                }

                // Optional custom LightingLibrary bindings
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
        HStack(spacing: 10) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            control()
                .frame(width: 146)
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

    private func samplePreviewPixels(phase: TimeInterval, style: AILightingStyleConfig) -> [YogoCore.RGBColor]? {
        let now = Date()
        let secondSource: AIEventSource = previewSource == .codex ? .antigravity : .codex
        var tasks: [AIEvent] = [
            AIEvent(
                id: "preview-1",
                task: AITaskID(source: previewSource, identifier: "preview-primary"),
                state: previewState,
                occurredAt: now
            ),
            AIEvent(
                id: "preview-2",
                task: AITaskID(source: secondSource, identifier: "preview-secondary"),
                state: .working,
                occurredAt: now.addingTimeInterval(-1)
            ),
            AIEvent(
                id: "preview-3",
                task: AITaskID(source: .codex, identifier: "preview-third"),
                state: .working,
                occurredAt: now.addingTimeInterval(-2)
            )
        ]
        if style.matrixLayout == .cornerBadge {
            tasks.append(contentsOf: [
                AIEvent(
                    id: "preview-4",
                    task: AITaskID(source: .antigravity, identifier: "preview-fourth"),
                    state: .awaitingUser,
                    occurredAt: now.addingTimeInterval(-3)
                ),
                AIEvent(
                    id: "preview-5",
                    task: AITaskID(source: .custom, identifier: "preview-fifth"),
                    state: .failed,
                    occurredAt: now.addingTimeInterval(-4)
                )
            ])
        }
        let safeFocusIndex = previewFocusIndex % tasks.count
        return AIMultiTaskMatrixRenderer.frame(
            tasks: tasks,
            focusedTaskID: tasks[safeFocusIndex].task,
            acknowledgedEventIDs: [:],
            phase: phase,
            style: style
        )?.pixels
    }

    private func rgbColor(from color: Color) -> YogoCore.RGBColor? {
        guard let cg = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let r = UInt8(min(255, max(0, Int((cg.redComponent * 255).rounded()))))
        let g = UInt8(min(255, max(0, Int((cg.greenComponent * 255).rounded()))))
        let b = UInt8(min(255, max(0, Int((cg.blueComponent * 255).rounded()))))
        return YogoCore.RGBColor(red: r, green: g, blue: b)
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

                HStack(spacing: 6) {
                    Image(systemName: "bell.badge")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("Antigravity 触发沙箱外命令审批超过 1.5s 自动升级为「等待确认」提醒，可旋钮单击跳窗确认。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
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
                phase: 0,
                style: coordinator.aiLightingStyle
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
