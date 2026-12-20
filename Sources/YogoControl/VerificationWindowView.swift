import AppKit
import SwiftUI
import UniformTypeIdentifiers
import YogoCore
import YogoHID

struct VerificationWindowView: View {
    let coordinator: AppCoordinator

    var body: some View {
        NavigationStack {
            Form {
                deviceAndRecoverySection
                scenePolicyAndLayerSection
                diagnosticsSection
            }
            .formStyle(.grouped)
            .navigationTitle("YOGO 75 PRO 开发验证")
            .task {
                await coordinator.refreshLogs()
            }
        }
    }

    // MARK: - 1. 设备连接与恢复

    private var deviceAndRecoverySection: some View {
        Section("设备连接与恢复") {
            Picker("目标接口", selection: transportBinding) {
                ForEach(YogoTransport.allCases, id: \.self) { transport in
                    Text(transport.label).tag(transport)
                }
            }
            .disabled(coordinator.isBusy)

            LabeledContent("已发现接口") {
                Text(
                    coordinator.availableTransports.isEmpty
                        ? "未发现设备"
                        : coordinator.availableTransports.map(\.label).joined(separator: "、")
                )
                .foregroundStyle(coordinator.availableTransports.isEmpty ? .secondary : .primary)
            }

            LabeledContent("引擎状态", value: coordinator.phaseDisplayText)
            LabeledContent("HID 会话", value: coordinator.engineStatus.isSessionOpen ? "已打开" : "已关闭")

            HStack {
                Button("读取设备信息 (只读 0x12/0x14)") {
                    Task {
                        await coordinator.readDeviceSnapshot()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    coordinator.isBusy
                        || !coordinator.availableTransports.contains(coordinator.selectedTransport)
                        || coordinator.engineStatus.phase == .active
                )

                if coordinator.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if let snapshot = coordinator.deviceSnapshot {
                LabeledContent("读取接口", value: snapshot.transport.label)
                LabeledContent("固件版本", value: snapshot.info.firmwareVersion)
                LabeledContent("协议版本", value: String(snapshot.info.protocolVersion))
                LabeledContent("全键背光模式", value: snapshot.keyLightMode.map(String.init) ?? "未读取")
                LabeledContent("点阵模式", value: snapshot.dotDisplayMode.map(String.init) ?? "未读取")
            }

            LabeledContent("待恢复记录 (pending-lighting-recovery.json)") {
                if coordinator.engineStatus.hasPendingRecovery {
                    let transportName = coordinator.engineStatus.pendingRecoveryTransport?.label ?? "未知接口"
                    Text("存在（\(transportName)）")
                        .foregroundStyle(.orange)
                } else {
                    Text("无")
                        .foregroundStyle(.secondary)
                }
            }

            Button("恢复原始配置") {
                Task {
                    await coordinator.recoverOrRestore()
                }
            }
            .disabled(
                coordinator.isBusy
                    || (!coordinator.engineStatus.hasPendingRecovery && coordinator.engineStatus.phase != .active)
            )
        }
    }

    // MARK: - 2. 场景 / 策略 / 图层合成验证

    private var scenePolicyAndLayerSection: some View {
        Section("场景 / 策略 / 图层合成验证") {
            Picker("打扰策略", selection: policyBinding) {
                ForEach(LightingDisturbancePolicy.allCases, id: \.self) { policy in
                    Text(policy.label).tag(policy)
                }
            }
            .disabled(coordinator.isBusy)

            LabeledContent("当前活动场景", value: coordinator.activeSceneName)
            LabeledContent("点阵层 (Pixel)", value: coordinator.engineStatus.activePixelLayerID ?? "空闲")
            LabeledContent("背光层 (Key)", value: coordinator.engineStatus.activeKeyLayerID ?? "空闲")
            LabeledContent(
                "活动图层栈 (\(coordinator.engineStatus.layerCount))",
                value: coordinator.engineStatus.activeLayerIDs.isEmpty
                    ? "无"
                    : coordinator.engineStatus.activeLayerIDs.joined(separator: "、")
            )

            VStack(alignment: .leading, spacing: 8) {
                Text("显式触发验证图层（仅点击触发）")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button("AI 进行中") {
                        Task { await coordinator.triggerVerificationLayer(.aiWorking) }
                    }
                    Button("紧急提醒") {
                        Task { await coordinator.triggerVerificationLayer(.urgentAlert) }
                    }
                    Button("旋钮反馈") {
                        Task { await coordinator.triggerVerificationLayer(.transientFeedback) }
                    }
                    Button("静态诊断帧") {
                        Task { await coordinator.triggerVerificationLayer(.staticDiagnostic) }
                    }
                    Button("清除并恢复", role: .destructive) {
                        Task { await coordinator.clearAllLayers() }
                    }
                    .disabled(coordinator.engineStatus.layerCount == 0 && coordinator.engineStatus.phase != .active)
                }
                .disabled(coordinator.isBusy)
            }
        }
    }

    // MARK: - 3. 诊断日志与导出

    private var diagnosticsSection: some View {
        Section("诊断日志与导出") {
            if let errorMessage = coordinator.engineStatus.lastErrorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            } else if let statusMessage = coordinator.statusMessage {
                Label(statusMessage, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("刷新日志") {
                    Task {
                        await coordinator.refreshLogs()
                    }
                }

                Button("导出诊断 JSON") {
                    exportWithSavePanel()
                }
            }

            if let exportPath = coordinator.lastExportPath {
                LabeledContent("最近导出路径", value: exportPath)
            }

            if coordinator.recentLogs.isEmpty {
                Text("暂无诊断日志记录")
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(coordinator.recentLogs.suffix(30).reversed().enumerated()), id: \.offset) { _, entry in
                        HStack(alignment: .top, spacing: 8) {
                            Text(Self.timestampFormatter.string(from: entry.timestamp))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text("[\(entry.category.rawValue)/\(entry.level.rawValue)]")
                                .font(.caption.monospaced())
                                .foregroundStyle(entry.level == .error ? .red : .secondary)
                            Text(entry.message)
                                .font(.caption)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Bindings & Helpers

    private var transportBinding: Binding<YogoTransport> {
        Binding(
            get: { coordinator.selectedTransport },
            set: { newValue in
                Task {
                    await coordinator.selectTransport(newValue)
                }
            }
        )
    }

    private var policyBinding: Binding<LightingDisturbancePolicy> {
        Binding(
            get: { coordinator.disturbancePolicy },
            set: { newValue in
                Task {
                    await coordinator.setDisturbancePolicy(newValue)
                }
            }
        )
    }

    private func exportWithSavePanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "yogocontrol-diagnostics.json"
        panel.title = "导出诊断 JSON"
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await coordinator.exportDiagnostics(to: url)
            }
        }
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
