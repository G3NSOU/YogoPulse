import SwiftUI
import YogoCore
import YogoHID

struct OverviewView: View {
    let coordinator: AppCoordinator

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                layerPriorityStrip

                YogoKeyboardCanvasView(
                    mode: .liveMirror,
                    frame: coordinator.engineStatus.activeCompositeFrame,
                    highlightedControl: coordinator.recentTriggeredControl,
                    triggers: coordinator.configuration.triggers,
                    compact: false
                )

                HStack(alignment: .top, spacing: 14) {
                    channelsCard
                    hardwareCard
                    quickStatusCard
                }

                if let status = coordinator.engineStatus.lastErrorMessage ?? coordinator.statusMessage {
                    HStack(spacing: 8) {
                        Image(systemName: coordinator.engineStatus.lastErrorMessage != nil ? "exclamationmark.triangle.fill" : "info.circle")
                            .foregroundStyle(coordinator.engineStatus.lastErrorMessage != nil ? Color.red : Color.secondary)
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(coordinator.engineStatus.lastErrorMessage != nil ? .red : .secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .liquidGlassCard(cornerRadius: 10)
                }
            }
            .padding(22)
        }
    }

    private var layerPriorityStrip: some View {
        HStack(spacing: 8) {
            Text("活跃图层")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            layerBadge(title: "点阵", value: coordinator.engineStatus.activePixelLayerID ?? "原厂板载", isActive: coordinator.engineStatus.activePixelLayerID != nil)
            layerBadge(title: "背光", value: coordinator.engineStatus.activeKeyLayerID ?? "原厂板载", isActive: coordinator.engineStatus.activeKeyLayerID != nil)

            Spacer()

            Text(coordinator.currentAnimationFPSDescription)
                .font(.caption)
                .foregroundStyle(coordinator.selectedTransport == .wireless && coordinator.disturbancePolicy != .pixelsOnly ? .orange : .secondary)
        }
    }

    private func layerBadge(title: String, value: String, isActive: Bool) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption2.monospaced())
                .foregroundStyle(isActive ? Color.accentColor : .secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(isActive ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
        )
    }

    private var channelsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("通道与优先级", systemImage: "square.3.layers.3d")
                .font(.subheadline.weight(.semibold))
            Text("紧急 60 > 旋钮 50 > 预览 40 > 完成 35 > AI 30 > 小组件 20 > 场景 10")
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
            Divider().opacity(0.4)
            LabeledContent("打扰策略", value: policyShortName)
                .font(.caption)
            LabeledContent("活动层数", value: "\(coordinator.engineStatus.layerCount)")
                .font(.caption)
            LabeledContent("HID 会话", value: coordinator.engineStatus.isSessionOpen ? "持锁推流中" : "已释放（空闲）")
                .font(.caption)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    private var hardwareCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("设备与固件", systemImage: "keyboard")
                .font(.subheadline.weight(.semibold))
            Divider().opacity(0.4)
            if let snapshot = coordinator.deviceSnapshot {
                LabeledContent("固件版本", value: "\(snapshot.info.firmwareVersion)（协议 \(snapshot.info.protocolVersion)）")
                    .font(.caption)
                LabeledContent("背光 / 点阵模式", value: "\(snapshot.keyLightMode.map(String.init) ?? "-") / \(snapshot.dotDisplayMode.map(String.init) ?? "-")")
                    .font(.caption)
            } else {
                Text("尚未执行只读快照读取，点击右上角「只读刷新」获取当前模式。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("读取设备快照") {
                Task { await coordinator.readDeviceSnapshot() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(
                coordinator.isBusy
                    || !coordinator.availableTransports.contains(coordinator.selectedTransport)
                    || coordinator.engineStatus.phase == .active
            )
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    private var quickStatusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("快捷状态", systemImage: "bolt.circle")
                .font(.subheadline.weight(.semibold))
            Divider().opacity(0.4)
            LabeledContent("活动场景", value: coordinator.activeSceneName)
                .font(.caption)
            LabeledContent("AI 任务", value: coordinator.enableAIMonitoring ? "\(coordinator.aiSnapshot.visibleTasks.count) 个可见" : "已关闭")
                .font(.caption)
            LabeledContent("输入法角标", value: coordinator.inputMethodSummaryText)
                .font(.caption)
            Spacer(minLength: 0)
            Button("清除活动图层并恢复原厂") {
                Task { await coordinator.recoverOrRestore() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(coordinator.isBusy || (!coordinator.engineStatus.hasPendingRecovery && coordinator.engineStatus.phase != .active))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    private var policyShortName: String {
        switch coordinator.disturbancePolicy {
        case .dotMatrixWithUrgentBacklight: "Plan A 默认"
        case .bothChannels: "全通道联动"
        case .pixelsOnly: "仅点阵"
        }
    }
}
