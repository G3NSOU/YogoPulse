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
            Text("活动场景：\(coordinator.activeSceneName)")
            Text("输入监听：\(coordinator.isInputListenerRunning ? "运行中" : "已停止")")
            Text("帧率策略：\(coordinator.currentAnimationFPSDescription)")
            Text("活动图层：点阵 \(coordinator.engineStatus.activePixelLayerID ?? "无") · 背光 \(coordinator.engineStatus.activeKeyLayerID ?? "无")")
            Text("AI 任务：\(aiTasksSummary)")
            Text("输入法指示：\(coordinator.inputMethodSummaryText)")
            if let highlight = coordinator.aiSnapshot.focusedTask ?? coordinator.aiSnapshot.prominentTask {
                Text("当前焦点：\(AppCoordinator.aiTaskSummary(highlight))")
            }
            Text("Hook 状态：\(coordinator.hookSummaryText)")

            if showsWirelessBacklightWarning {
                Text("提示：2.4G 下开启背光同步限幅 3 FPS，动画可能掉帧；高帧率建议使用有线 USB。")
            }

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

        Button("静默消警（清除当前 AI 提醒）") {
            Task {
                await coordinator.silenceCurrentAIAlert()
            }
        }
        .disabled(!coordinator.aiSnapshot.hasUnacknowledgedAlert)

        Toggle("启用 AI 状态监测", isOn: aiMonitoringBinding)
        Toggle("6×6 多任务看板", isOn: multiTaskDashboardBinding)
        Toggle("旋钮长按确认（仅前台 AI 窗生效）", isOn: knobLongPressBinding)
        Toggle("启用后台输入动作", isOn: inputActionsBinding)
        Toggle("旋钮 6×6 视觉反馈", isOn: knobFeedbackBinding)
        Toggle("6×6 输入法「中/英」指示", isOn: inputMethodIndicatorBinding)

        Picker("输入法显示模式", selection: inputMethodModeBinding) {
            ForEach(InputMethodIndicatorMode.allCases, id: \.self) { mode in
                Text(mode.label).tag(mode)
            }
        }

        Picker("快速切换场景", selection: sceneBinding) {
            Text("自动（按前台应用）").tag(Optional<String>.none)
            ForEach(coordinator.configuration.scenes) { scene in
                Text(scene.name).tag(Optional(scene.id))
            }
        }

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

    private var showsWirelessBacklightWarning: Bool {
        coordinator.selectedTransport == .wireless && coordinator.disturbancePolicy != .pixelsOnly
    }

    private var connectedTransportsSummary: String {
        if coordinator.availableTransports.isEmpty {
            return "未连接"
        }
        return coordinator.availableTransports.map(\.label).joined(separator: "、")
    }

    private var aiTasksSummary: String {
        if !coordinator.enableAIMonitoring {
            return "监测已关闭"
        }
        let count = coordinator.aiSnapshot.visibleTasks.count
        if count == 0 {
            return "空闲（0 个活动任务）"
        }
        let alertText = coordinator.aiSnapshot.hasUnacknowledgedAlert ? " · 存在待消警提醒" : ""
        return "\(count) 个可见任务\(alertText)"
    }

    private var aiMonitoringBinding: Binding<Bool> {
        Binding(
            get: { coordinator.enableAIMonitoring },
            set: { newValue in
                Task {
                    await coordinator.setEnableAIMonitoring(newValue)
                }
            }
        )
    }

    private var multiTaskDashboardBinding: Binding<Bool> {
        Binding(
            get: { coordinator.enableMultiTaskDashboard },
            set: { newValue in
                Task {
                    await coordinator.setEnableMultiTaskDashboard(newValue)
                }
            }
        )
    }

    private var knobLongPressBinding: Binding<Bool> {
        Binding(
            get: { coordinator.allowKnobLongPressConfirmation },
            set: { newValue in
                Task {
                    await coordinator.setAllowKnobLongPressConfirmation(newValue)
                }
            }
        )
    }

    private var inputActionsBinding: Binding<Bool> {
        Binding(
            get: { coordinator.enableInputActions },
            set: { newValue in
                Task {
                    await coordinator.setEnableInputActions(newValue)
                }
            }
        )
    }

    private var knobFeedbackBinding: Binding<Bool> {
        Binding(
            get: { coordinator.enableKnobFeedback },
            set: { newValue in
                Task {
                    await coordinator.setEnableKnobFeedback(newValue)
                }
            }
        )
    }

    private var inputMethodIndicatorBinding: Binding<Bool> {
        Binding(
            get: { coordinator.enableInputMethodIndicator },
            set: { newValue in
                Task {
                    await coordinator.setEnableInputMethodIndicator(newValue)
                }
            }
        )
    }

    private var inputMethodModeBinding: Binding<InputMethodIndicatorMode> {
        Binding(
            get: { coordinator.inputMethodIndicatorMode },
            set: { newValue in
                Task {
                    await coordinator.setInputMethodIndicatorMode(newValue)
                }
            }
        )
    }

    private var sceneBinding: Binding<String?> {
        Binding(
            get: { coordinator.manualSceneID },
            set: { newValue in
                Task {
                    await coordinator.activateManualScene(identifier: newValue)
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
