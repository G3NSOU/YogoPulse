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

    private let testSwatches: [(label: String, color: YogoCore.RGBColor)] = [
        ("暖琥珀", YogoCore.RGBColor(red: 255, green: 168, blue: 0)),
        ("纯白", YogoCore.RGBColor(red: 255, green: 255, blue: 255)),
        ("青绿", YogoCore.RGBColor(red: 0, green: 235, blue: 175)),
        ("正黄", YogoCore.RGBColor(red: 255, green: 235, blue: 0))
    ]

    var body: some View {
        ConsolePage {
            disturbancePolicyCard
            backlightCalibrationCard
            generalSystemCard
            diagnosticsCard
        }
        .onAppear {
            draftCalibration = coordinator.backlightColorCalibration
        }
        .onChange(of: coordinator.backlightColorCalibration) { _, latest in
            if !isDraggingSlider {
                draftCalibration = latest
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
                        detail: "全通道跟随活动图层（2.4G 下限幅 3 FPS）",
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
                        Text("当前处于 2.4G 接收器模式，开启背光同步时限幅 3 FPS，动画可能掉帧；有线 USB 支持最高 30 FPS。")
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

    // MARK: - 2. Backlight RGB White-Balance Calibration

    private var backlightCalibrationCard: some View {
        SectionCard("背光 RGB 白平衡校准", systemImage: "paintpalette") {
            StatusChip(text: "仅作用于全键背光 0x2E", color: .secondary)
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                Picker("校准预设", selection: Binding(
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
                )) {
                    ForEach(BacklightCalibrationPreset.allCases, id: \.self) { preset in
                        Text(preset.label).tag(preset)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)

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

                AdaptiveColumnsLayout(minColumnWidth: 145, maxColumns: 4, spacing: 10) {
                    ForEach(testSwatches, id: \.label) { swatch in
                        let output = draftCalibration.apply(to: swatch.color)
                        VStack(spacing: 6) {
                            HStack(spacing: 0) {
                                Rectangle().fill(swatch.color.swiftUIColor)
                                Rectangle().fill(output.swiftUIColor)
                            }
                            .frame(height: 24)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.7)
                            )

                            HStack {
                                Text(swatch.label)
                                    .font(.caption.weight(.medium))
                                Spacer(minLength: 4)
                                Button("测色") {
                                    Task { await coordinator.previewBacklightCalibrationSwatch(swatch.color, label: swatch.label) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        .padding(8)
                        .liquidGlassTile(isActive: false, cornerRadius: 10)
                    }
                }

                Text("标准直出 (1.00 / 1.00 / 1.00) 为默认，避免对已调优的紧急琥珀色双重衰减；若自定义素材库动画使用标准逻辑色，可切到「蓝色半透轴」预设 (1.00 / 0.45 / 0.85)。")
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
        SectionCard("系统与配置文件", systemImage: "gearshape") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("开机自动启动 YogoControl（SMAppService）", isOn: Binding(
                    get: { coordinator.launchAtLogin },
                    set: { newValue in Task { await coordinator.setLaunchAtLogin(newValue) } }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)

                Divider().opacity(0.35)

                InfoRow(label: "首选连接通道", value: coordinator.selectedTransport.label)

                HStack(alignment: .center, spacing: 10) {
                    Text("配置目录")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text("~/Library/Application Support/YogoControl")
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

    private func exportDiagnosticsWithPanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "yogocontrol-diagnostics.json"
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
