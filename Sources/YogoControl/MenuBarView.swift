import AppKit
import SwiftUI
import YogoCore
import YogoHID

struct MenuBarView: View {
    let coordinator: AppCoordinator
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Section {
            Text("已连接设备：\(connectedTransportsSummary)")
            Text("目标接口：\(coordinator.selectedTransport.label)\(isSelectedTransportOnline ? "（在线）" : "（未连接）")")
            Text("引擎状态：\(coordinator.phaseDisplayText)")
            Text("活动图层：点阵 \(coordinator.engineStatus.activePixelLayerID ?? "无") · 背光 \(coordinator.engineStatus.activeKeyLayerID ?? "无")")

            if coordinator.engineStatus.hasPendingRecovery {
                let pendingLabel = coordinator.engineStatus.pendingRecoveryTransport?.label ?? "未知接口"
                Text("警告：存在待恢复灯效快照（\(pendingLabel)）")
            }

            if let errorMessage = coordinator.engineStatus.lastErrorMessage {
                Text("异常：\(errorMessage)")
            }
        }

        Divider()

        Button("恢复原始灯效") {
            Task {
                await coordinator.recoverOrRestore()
            }
        }
        .disabled(coordinator.isBusy || (!coordinator.engineStatus.hasPendingRecovery && coordinator.engineStatus.phase != .active))

        Picker("打扰策略", selection: policyBinding) {
            ForEach(LightingDisturbancePolicy.allCases, id: \.self) { policy in
                Text(Self.policyLabel(policy)).tag(policy)
            }
        }

        Picker("目标接口", selection: transportBinding) {
            ForEach(YogoTransport.allCases, id: \.self) { transport in
                let online = coordinator.availableTransports.contains(transport)
                Text("\(transport.label)\(online ? "（已连接）" : "")").tag(transport)
            }
        }

        Divider()

        Button("打开开发验证窗口...") {
            openWindow(id: "verification")
            NSApp.activate()
        }

        Button("退出 YogoControl") {
            coordinator.quitApp()
        }
        .keyboardShortcut("q")
    }

    private var isSelectedTransportOnline: Bool {
        coordinator.availableTransports.contains(coordinator.selectedTransport)
    }

    private var connectedTransportsSummary: String {
        if coordinator.availableTransports.isEmpty {
            return "未连接"
        }
        return coordinator.availableTransports.map(\.label).joined(separator: "、")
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

    private static func policyLabel(_ policy: LightingDisturbancePolicy) -> String {
        switch policy {
        case .dotMatrixWithUrgentBacklight: "Plan A 默认：仅点阵（紧急联动背光）"
        case .bothChannels: "点阵与背光均联动"
        case .pixelsOnly: "仅点阵（永不接管背光）"
        }
    }
}
