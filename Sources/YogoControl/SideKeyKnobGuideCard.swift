import SwiftUI
import YogoCore

enum SideKeyKnobGuideStyle {
    case onboarding
    case controlsPanel
}

/// Illustrated walkthrough for mapping the YOGO 75 PRO side keys (M1/M2) and rotary knob
/// to macOS-safe `F16–F20` trigger keys, plus explicit user-confirmed
/// one-click onboard remapping and factory restoration.
struct SideKeyKnobGuideCard: View {
    let coordinator: AppCoordinator
    let style: SideKeyKnobGuideStyle

    @State private var isExpanded = false
    @State private var showApplyConfirm = false
    @State private var showRestoreConfirm = false

    private let targetControls: Set<KeyboardControl> = [
        .sideUpper, .sideLower, .rotaryCounterclockwise, .rotaryPress, .rotaryClockwise
    ]

    private var boundTriggerCount: Int {
        coordinator.configuration.triggers.filter { targetControls.contains($0.control) }.count
    }

    private var hasLegacyNumpadTrigger: Bool {
        coordinator.configuration.triggers.contains {
            targetControls.contains($0.control) && $0.trigger.isLegacyNumpadTrigger
        }
    }

    private var allTargetsBound: Bool {
        boundTriggerCount >= 5
    }

    private var primaryActionTitle: String {
        if coordinator.isOnboardKeymapBusy { return "正在写入并回读…" }
        return hasLegacyNumpadTrigger ? "一键升级为 F16–F20" : "一键配置为 F16–F20"
    }

    var body: some View {
        Group {
            switch style {
            case .onboarding:
                expandedContent(compact: true)
            case .controlsPanel:
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: allTargetsBound && !hasLegacyNumpadTrigger ? "checkmark.circle.fill" : "dial.medium.fill")
                                .foregroundStyle(allTargetsBound && !hasLegacyNumpadTrigger ? Color.green : Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("侧边双键与旋钮映射指引")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    StatusChip(
                                        text: allTargetsBound ? "已绑定 5/5" : "已绑定 \(boundTriggerCount)/5",
                                        color: allTargetsBound ? .green : .orange,
                                        filled: !allTargetsBound
                                    )
                                    if hasLegacyNumpadTrigger {
                                        StatusChip(
                                            text: "旧版小键盘映射",
                                            color: .orange,
                                            filled: true
                                        )
                                    }
                                }
                                Text(hasLegacyNumpadTrigger
                                     ? "检测到旧版 Num 触发键；推荐升级为无字符输出的 F16–F20，避免退出或异常时误输数字。"
                                     : (allTargetsBound
                                        ? "已绑定独立功能键；点击展开可查看映射说明、升级 F16–F20 或一键还原原厂。"
                                        : "原厂侧键与旋钮为媒体键，建议直接在 YogoPulse 中配置为 F16–F20，无需打开官方驱动。"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 6)
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isExpanded {
                        Divider().opacity(0.32)
                        expandedContent(compact: false)
                    }
                }
                .padding(14)
                .liquidGlassCard(cornerRadius: 14, tint: (allTargetsBound && !hasLegacyNumpadTrigger) ? nil : .accentColor)
            }
        }
        .onAppear {
            if style == .controlsPanel {
                isExpanded = !allTargetsBound || hasLegacyNumpadTrigger
            }
        }
        .alert(hasLegacyNumpadTrigger ? "确认升级为 F16–F20 映射？" : "确认一键配置侧键与旋钮？", isPresented: $showApplyConfirm) {
            Button("取消", role: .cancel) {}
            Button("备份并写入") {
                Task { await coordinator.applyExperimentalSideAndKnobMapping() }
            }
        } message: {
            Text("该操作将临时停止当前灯效并恢复原厂态、自动备份当前 384B 普通层至 backups/、仅改写槽位 46/47/112/114/113 为 F16/F17/F18/F19/F20、回读校验通过后自动同步主机劫持（免手动学习）。若回读不一致将自动尝试回滚。")
        }
        .alert("确认还原原厂侧键与旋钮？", isPresented: $showRestoreConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认还原") {
                Task { await coordinator.restoreFactorySideAndKnobMapping() }
            }
        } message: {
            Text(coordinator.hasOnboardBackup
                 ? "将从最近保存的 384B 普通层备份完整恢复并执行回读校验。"
                 : "未找到历史备份，将仅把槽位 46/47/112/113/114 恢复为固件 1.26 原厂默认值并执行回读校验。")
        }
    }

    @ViewBuilder
    private func expandedContent(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 12) {
            AdaptiveColumnsLayout(minColumnWidth: 270, maxColumns: 2, spacing: 12) {
                hardwareDiagramPanel(compact: compact)
                stepsAndReasonPanel(compact: compact)
            }

            experimentalActionBar(compact: compact)
        }
    }

    private func hardwareDiagramPanel(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            Text("右侧硬件列 → 推荐触发键")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: compact ? 5 : 6) {
                // Miniature right-column bezel representation
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 24, height: 18)
                        .overlay(
                            Image(systemName: "square.grid.3x3.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(.secondary)
                        )
                    Text("6×6 点阵屏（无需改键）")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

                mappingRow(
                    symbol: "arrow.counterclockwise",
                    slotLabel: "旋钮逆时针 · 槽 112",
                    target: "F18",
                    swatch: .cyan,
                    note: nil
                )
                mappingRow(
                    symbol: "circle.inset.filled",
                    slotLabel: "旋钮按压 · 槽 114",
                    target: "F19",
                    swatch: .indigo,
                    note: nil
                )
                mappingRow(
                    symbol: "arrow.clockwise",
                    slotLabel: "旋钮顺时针 · 槽 113",
                    target: "F20",
                    swatch: .blue,
                    note: nil
                )
                mappingRow(
                    symbol: "square.fill",
                    slotLabel: "白色上侧键 M1 · 槽 46",
                    target: "F16",
                    swatch: .white,
                    useDarkIcon: true,
                    note: nil
                )
                mappingRow(
                    symbol: "square.fill",
                    slotLabel: "黑色下侧键 M2 · 槽 47",
                    target: "F17",
                    swatch: Color(white: 0.16),
                    note: nil
                )
            }
            .padding(compact ? 8 : 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.7)
                    )
            )
        }
    }

    private func mappingRow(
        symbol: String,
        slotLabel: String,
        target: String,
        swatch: Color,
        useDarkIcon: Bool = false,
        note: String?
    ) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(swatch.opacity(swatch == .white ? 0.92 : 0.85))
                .frame(width: 24, height: 20)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.6)
                )
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(useDarkIcon ? Color.black.opacity(0.8) : Color.white)
                )

            Text(slotLabel)
                .font(.caption2.weight(.medium))
                .lineLimit(1)

            Spacer(minLength: 4)

            Image(systemName: "arrow.right")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.tertiary)

            HStack(spacing: 3) {
                Text(target)
                    .font(.caption2.monospaced().weight(.semibold))
                if let note {
                    Text(note)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
            .foregroundStyle(Color.accentColor)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
    }

    private func stepsAndReasonPanel(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 9) {
            Text("为什么推荐原生写入 F16–F20？")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text("原厂侧键与旋钮默认发系统媒体键，macOS 无法区分长按/双击。YogoPulse 可直接写入无字符输出的 F16–F20（避开 F14/F15 系统亮度键），即使应用关闭或异常退出也绝不会误输入 01456 等数字。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: compact ? 5 : 6) {
                guideStepRow(number: "1", title: "方式 A：下方一键配置（推荐）", detail: "自动备份并写入 5 个槽位为 F16–F20，回读通过后同步绑定主机动作。")
                guideStepRow(number: "2", title: "方式 B：内置「板载改键」自定", detail: "无需打开官方驱动，手动修改任意侧键/旋钮后将自动同步劫持键位。")
                guideStepRow(number: "3", title: "随时一键还原原厂", detail: "保留 384B 普通层历史备份，可随时安全恢复为原厂媒体键。")
            }
        }
    }

    private func guideStepRow(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number)
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(Color.white)
                .frame(width: 17, height: 17)
                .background(Circle().fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func experimentalActionBar(compact: Bool) -> some View {
        let online = coordinator.availableTransports.contains(coordinator.selectedTransport)
        return VStack(alignment: .leading, spacing: 6) {
            FlowLayout(spacing: 8, lineSpacing: 6) {
                Button {
                    showApplyConfirm = true
                } label: {
                    Label(primaryActionTitle, systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(compact ? .small : .regular)
                .disabled(!online || coordinator.isOnboardKeymapBusy || coordinator.isBusy)

                Button {
                    showRestoreConfirm = true
                } label: {
                    Label("一键还原原厂侧键与旋钮", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
                .controlSize(compact ? .small : .regular)
                .disabled(!online || coordinator.isOnboardKeymapBusy || coordinator.isBusy)

                StatusChip(
                    text: online ? "目标：\(coordinator.selectedTransport.label)" : "请先连接键盘",
                    color: online ? .secondary : .orange,
                    filled: !online
                )
            }

            if let status = coordinator.onboardKeymapStatusMessage {
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !compact {
                Text(coordinator.hasOnboardBackup
                     ? "已存在 384B 普通层备份，随时可一键还原；板载写入仅在您手动点击并确认后执行。"
                     : "板载写入仅在您手动点击并确认后执行，写入前会自动备份当前 384B 普通层并在写后执行回读校验。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(compact ? 9 : 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.accentColor.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.20), lineWidth: 0.7)
                )
        )
    }
}
