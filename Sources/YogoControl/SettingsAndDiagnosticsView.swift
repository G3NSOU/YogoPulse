import AppKit
import SwiftUI
import UniformTypeIdentifiers
import YogoCore
import YogoHID

struct SettingsAndDiagnosticsView: View {
    let coordinator: AppCoordinator

    @State private var logCategoryFilter: YogoLogCategory?
    @State private var logLevelFilter: YogoLogLevel?

    private let testSwatches: [(label: String, color: YogoCore.RGBColor)] = [
        ("暖琥珀", YogoCore.RGBColor(red: 255, green: 168, blue: 0)),
        ("纯白", YogoCore.RGBColor(red: 255, green: 255, blue: 255)),
        ("青绿", YogoCore.RGBColor(red: 0, green: 235, blue: 175)),
        ("正黄", YogoCore.RGBColor(red: 255, green: 235, blue: 0))
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                disturbancePolicyCard
                backlightCalibrationCard
                generalSystemCard
                diagnosticsCard
            }
            .padding(22)
        }
    }

    // MARK: - 1. Disturbance Policy Cards

    private var disturbancePolicyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("默认打扰策略与连接偏好", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 10) {
                policyOptionCard(
                    policy: .dotMatrixWithUrgentBacklight,
                    title: "Plan A（推荐）",
                    detail: "点阵展示 AI 与小组件，仅等待/失败/完成联动背光",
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
                    detail: "永不接管全键背光，完全保留板载灯效",
                    symbol: "square.grid.3x3.fill"
                )
            }

            if coordinator.selectedTransport == .wireless && coordinator.disturbancePolicy != .pixelsOnly {
                Label("当前处于 2.4G 接收器模式，开启背光同步时限幅 3 FPS，动画可能掉帧；有线 USB 支持最高 30 FPS。", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func policyOptionCard(policy: LightingDisturbancePolicy, title: String, detail: String, symbol: String) -> some View {
        let selected = (coordinator.disturbancePolicy == policy)
        return Button {
            Task { await coordinator.setDisturbancePolicy(policy) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: symbol)
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassTile(isActive: selected, cornerRadius: 11)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 2. Backlight RGB White-Balance Calibration

    private var backlightCalibrationCard: some View {
        let cal = coordinator.backlightColorCalibration
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("背光 RGB 白平衡校准（按轴体/键帽透色）", systemImage: "paintpalette")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("仅作用于全键背光 0x2E，不影响点阵 0x3C")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Picker("校准预设", selection: Binding(
                get: { cal.preset },
                set: { preset in
                    let next = preset == .custom
                        ? BacklightColorCalibration(preset: .custom, redGain: cal.redGain, greenGain: cal.greenGain, blueGain: cal.blueGain)
                        : BacklightColorCalibration(preset: preset)
                    Task { await coordinator.setBacklightColorCalibration(next) }
                }
            )) {
                ForEach(BacklightCalibrationPreset.allCases, id: \.self) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            .pickerStyle(.segmented)

            VStack(spacing: 8) {
                gainSlider(label: "红通道 R", value: cal.redGain, tint: .red) { v in
                    Task { await coordinator.setBacklightColorCalibration(BacklightColorCalibration(preset: .custom, redGain: v, greenGain: cal.greenGain, blueGain: cal.blueGain)) }
                }
                gainSlider(label: "绿通道 G", value: cal.greenGain, tint: .green) { v in
                    Task { await coordinator.setBacklightColorCalibration(BacklightColorCalibration(preset: .custom, redGain: cal.redGain, greenGain: v, blueGain: cal.blueGain)) }
                }
                gainSlider(label: "蓝通道 B", value: cal.blueGain, tint: .blue) { v in
                    Task { await coordinator.setBacklightColorCalibration(BacklightColorCalibration(preset: .custom, redGain: cal.redGain, greenGain: cal.greenGain, blueGain: v)) }
                }
            }

            HStack(spacing: 10) {
                ForEach(testSwatches, id: \.label) { swatch in
                    let output = cal.apply(to: swatch.color)
                    VStack(spacing: 4) {
                        HStack(spacing: 0) {
                            Rectangle().fill(swatch.color.swiftUIColor)
                            Rectangle().fill(output.swiftUIColor)
                        }
                        .frame(height: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.18), lineWidth: 0.6))

                        Button("测色 · \(swatch.label)") {
                            Task { await coordinator.previewBacklightCalibrationSwatch(swatch.color, label: swatch.label) }
                        }
                        .controlSize(.mini)
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            Text("注：标准直出 (1.00 / 1.00 / 1.00) 为默认，保持 M3 已校准的紧急琥珀色不被双重衰减；若将来自定义素材库动画使用标准逻辑色，可切到「蓝色半透轴」预设 (1.00 / 0.45 / 0.85)。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func gainSlider(label: String, value: Double, tint: Color, onChange: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.caption.monospaced())
                .frame(width: 72, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { onChange($0) }), in: BacklightColorCalibration.minGain...BacklightColorCalibration.maxGain, step: 0.01)
                .tint(tint)
            Text(String(format: "%.2f×", value))
                .font(.caption.monospacedDigit())
                .frame(width: 48, alignment: .trailing)
        }
    }

    // MARK: - 3. General System

    private var generalSystemCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("系统与启动", systemImage: "gearshape")
                .font(.subheadline.weight(.semibold))
            Toggle("开机自动启动 YogoControl（SMAppService）", isOn: Binding(
                get: { coordinator.launchAtLogin },
                set: { newValue in Task { await coordinator.setLaunchAtLogin(newValue) } }
            ))
            .controlSize(.small)
            HStack {
                Text("目标连接接口：\(coordinator.selectedTransport.label)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("主配置文件：~/Library/Application Support/YogoControl/config.json")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
    }

    // MARK: - 4. Structured Logs & Diagnostics Export

    private var diagnosticsCard: some View {
        let filteredLogs = coordinator.recentLogs.reversed().filter { entry in
            (logCategoryFilter == nil || entry.category == logCategoryFilter) &&
            (logLevelFilter == nil || entry.level == logLevelFilter)
        }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("结构化日志与诊断包", systemImage: "doc.text.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("分类", selection: $logCategoryFilter) {
                    Text("全部分类").tag(Optional<YogoLogCategory>.none)
                    ForEach(YogoLogCategory.allCases, id: \.self) { category in
                        Text(category.rawValue).tag(Optional(category))
                    }
                }
                .controlSize(.mini)
                .frame(width: 105)

                Picker("级别", selection: $logLevelFilter) {
                    Text("全部级别").tag(Optional<YogoLogLevel>.none)
                    ForEach([YogoLogLevel.debug, .info, .notice, .error], id: \.self) { level in
                        Text(level.rawValue).tag(Optional(level))
                    }
                }
                .controlSize(.mini)
                .frame(width: 98)

                Button("刷新") { Task { await coordinator.refreshLogs() } }
                    .controlSize(.mini)
                Button("导出 JSON…") { exportDiagnosticsWithPanel() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
            }

            if let exportPath = coordinator.lastExportPath {
                Text("最近导出：\(exportPath)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            if filteredLogs.isEmpty {
                Text("暂无匹配的诊断日志")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(filteredLogs.prefix(40).enumerated()), id: \.offset) { _, entry in
                        HStack(alignment: .top, spacing: 8) {
                            Text(Self.timestampFormatter.string(from: entry.timestamp))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text("[\(entry.category.rawValue)/\(entry.level.rawValue)]")
                                .font(.caption2.monospaced())
                                .foregroundStyle(entry.level == .error ? .red : .secondary)
                            Text(entry.message)
                                .font(.caption2)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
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
