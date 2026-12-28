import AppKit
import SwiftUI
import YogoCore
import YogoHID

struct OnboardingView: View {
    @Bindable var coordinator: AppCoordinator
    let onSkip: () -> Void
    let onFinishOpenConsole: () -> Void
    let onFinishToMenuBar: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var currentPage: Int = 0

    private let totalPages = 8

    private var bundledAppIcon: NSImage? {
        if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: icnsURL) {
            return image
        }
        return Bundle.main.image(forResource: "AppIcon")
    }

    var body: some View {
        ZStack {
            backgroundSurface
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                    .padding(.top, 10)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 10)

                Divider().opacity(0.28)

                Group {
                    switch currentPage {
                    case 0: welcomePage
                    case 1: hardwarePage
                    case 2: aiSignalsPage
                    case 3: studioAndWidgetsPage
                    case 4: wirelessAdaptivePage
                    case 5: permissionsPage
                    case 6: sideKeyKnobPage
                    default: finishPage
                    }
                }
                .id(currentPage)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .offset(x: 16)),
                    removal: .opacity.combined(with: .offset(x: -16))
                ))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 28)
                .padding(.vertical, 18)

                Divider().opacity(0.28)

                footerBar
                    .padding(.horizontal, 26)
                    .padding(.vertical, 14)
            }
        }
        .frame(width: 780, height: 580)
        .onAppear {
            coordinator.refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            coordinator.refreshPermissions()
        }
    }

    // MARK: - Background

    private var backgroundSurface: some View {
        let isDark = (colorScheme == .dark)
        return ZStack {
            (isDark
                ? Color(red: 0.075, green: 0.082, blue: 0.102)
                : Color(red: 0.962, green: 0.968, blue: 0.980))

            RadialGradient(
                colors: [
                    Color.accentColor.opacity(isDark ? 0.16 : 0.09),
                    Color.clear
                ],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 460
            )

            RadialGradient(
                colors: [
                    Color.mint.opacity(isDark ? 0.10 : 0.06),
                    Color.clear
                ],
                center: .bottomLeading,
                startRadius: 20,
                endRadius: 380
            )
        }
    }

    // MARK: - Header & Footer

    private var headerBar: some View {
        ZStack {
            HStack(spacing: 6) {
                ForEach(0..<totalPages, id: \.self) { index in
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            currentPage = index
                        }
                    } label: {
                        Capsule(style: .continuous)
                            .fill(index == currentPage ? Color.accentColor : Color.primary.opacity(index < currentPage ? 0.36 : 0.15))
                            .frame(width: index == currentPage ? 22 : 7, height: 7)
                    }
                    .buttonStyle(.plain)
                    .help("跳转到第 \(index + 1) 步")
                }
            }

            HStack(spacing: 12) {
                StatusChip(
                    text: "第 \(currentPage + 1) / \(totalPages) 步",
                    systemImage: "sparkles",
                    color: .accentColor,
                    filled: true
                )

                Spacer(minLength: 8)

                Button("跳过引导") {
                    onSkip()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.primary.opacity(0.06))
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.6))
                )
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            if currentPage > 0 {
                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        currentPage -= 1
                    }
                } label: {
                    Label("上一步", systemImage: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            } else {
                Text("可随时在「设置与诊断 → 关于 YogoPulse」重看本教程")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            if currentPage < totalPages - 1 {
                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        currentPage += 1
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text("下一步")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                Button("完成并驻留菜单栏") {
                    onFinishToMenuBar()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button {
                    onFinishOpenConsole()
                } label: {
                    Label("进入控制台", systemImage: "arrow.right.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }

    // MARK: - Page 1: Welcome

    private var welcomePage: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 0)

            // Cohesive symmetrical Hero Stage: twin-height G1 icon + live 6×6 dot matrix
            VStack(spacing: 10) {
                HStack(spacing: 22) {
                    if let icon = bundledAppIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 88, height: 88)
                            .shadow(color: Color(red: 0.18, green: 0.72, blue: 0.88).opacity(0.24), radius: 16, y: 6)
                    } else {
                        Image(systemName: "square.grid.3x3.topleft.filled")
                            .font(.system(size: 64))
                            .foregroundStyle(Color.accentColor)
                    }

                    Rectangle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.10))
                        .frame(width: 1, height: 54)

                    TimelineView(.animation(minimumInterval: 1.0 / 18.0)) { context in
                        let frame = Self.sampleAIFrame(
                            source: .antigravity,
                            state: .working,
                            phase: context.date.timeIntervalSinceReferenceDate
                        )
                        DotMatrixPreview(pixels: frame?.pixels, cellSize: 10, spacing: 2.8)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            colorScheme == .dark
                                ? Color.white.opacity(0.035)
                                : Color.black.opacity(0.03)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(
                                    colorScheme == .dark
                                        ? Color.white.opacity(0.09)
                                        : Color.black.opacity(0.07),
                                    lineWidth: 0.8
                                )
                        )
                )

                HStack(spacing: 6) {
                    Circle()
                        .fill(Color(red: 0.16, green: 0.84, blue: 0.68))
                        .frame(width: 6, height: 6)
                    Text("ATK YOGO 75 PRO · 6×6 实时点阵")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }

            VStack(spacing: 8) {
                Text("欢迎使用 YogoPulse")
                    .font(.system(size: 30, weight: .bold, design: .rounded))

                Text("专为 ATK YOGO 75 PRO 打造的原生 macOS 智能驱动与桌面光效伙伴。\n无需网页驱动，让右上角 6×6 点阵屏、84 键背光、旋钮与双侧键恰如其分地协同。")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4.5)
                    .frame(maxWidth: 530)
            }

            // Centered 3-column frosted feature strip (calm, balanced, zero garish pills)
            HStack(spacing: 0) {
                welcomePillar(
                    icon: "swift",
                    tint: Color(red: 0.35, green: 0.65, blue: 1.0),
                    title: "原生 Swift 6",
                    subtitle: "零第三方依赖 · 轻盈低占"
                )
                pillarDivider
                welcomePillar(
                    icon: "shield.checkered",
                    tint: Color(red: 0.20, green: 0.80, blue: 0.64),
                    title: "纯 RAM 推流",
                    subtitle: "守护原厂板载闪存寿命"
                )
                pillarDivider
                welcomePillar(
                    icon: "arrow.triangle.branch",
                    tint: Color(red: 0.64, green: 0.56, blue: 1.0),
                    title: "MIT 开源共创",
                    subtitle: "欢迎 Fork 拓展与共维"
                )
            }
            .padding(.vertical, 13)
            .frame(maxWidth: 620)
            .liquidGlassCard(cornerRadius: 14)

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Text("仅完整支持带 6×6 点阵屏与旋钮的 YOGO 75 PRO；插入其他品牌或减配型号会自动隔离并友好提示。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("由 G3NSOU · 杭州九宸幻映文化传媒有限公司 打造")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    private var pillarDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.08))
            .frame(width: 0.75, height: 34)
    }

    private func welcomePillar(icon: String, tint: Color, title: String, subtitle: String) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(tint.opacity(colorScheme == .dark ? 0.16 : 0.12))
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
    }

    // MARK: - Page 2: Hardware Overview

    private var hardwarePage: some View {
        VStack(alignment: .leading, spacing: 14) {
            pageHeading(
                title: "认识你的 YOGO 75 PRO 四大超能力",
                subtitle: "YogoPulse 直接按照官方 VIA 物理键位绘制整把键盘，所见即所得。"
            )

            HardwareStageContainer(cornerRadius: 16) {
                YogoKeyboardCanvasView(
                    mode: .liveMirror,
                    frame: Self.demoBoardFrame,
                    maxBoardWidth: 510,
                    showsStatusLine: false
                )
                .padding(.vertical, 12)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
            }

            AdaptiveColumnsLayout(minColumnWidth: 320, maxColumns: 2, spacing: 12) {
                miniInfoCard(
                    number: "1",
                    title: "6×6 右上角点阵屏",
                    detail: "实时展示 AI 进度、中英文输入法角标与旋钮调节刻度，空闲时自动退回原厂点阵。",
                    icon: "square.grid.3x3.fill",
                    tint: .cyan
                )
                miniInfoCard(
                    number: "2",
                    title: "84 键背光 & 粉孤岛轴校色",
                    detail: "内置「粉孤岛轴」RGB 白平衡预设（1.00 / 0.35 / 0.35），校正半透轴体偏色，不干扰点阵屏。",
                    icon: "paintpalette.fill",
                    tint: .pink
                )
                miniInfoCard(
                    number: "3",
                    title: "旋钮 & 黑白双侧键手势",
                    detail: "支持单击、双击与长按独立绑定打开应用、发送快捷键或切换场景；前台切 App 自动跟随。",
                    icon: "dial.medium.fill",
                    tint: .purple
                )
                miniInfoCard(
                    number: "4",
                    title: "有线 ↔ 2.4G 自动守护",
                    detail: "有线 USB 最高 30 FPS；2.4G 自动在 6–20 FPS 间调节并支持打字避让，拔插/休眠后自动安全恢复原厂。",
                    icon: "cable.connector.horizontal",
                    tint: .green
                )
            }
        }
    }

    // MARK: - Page 3: AI Signals

    private var aiSignalsPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            pageHeading(
                title: "AI Agent 桌面信号灯（Codex & Antigravity）",
                subtitle: "不用频繁切窗口盯着终端，眼角余光看一眼右上角点阵就能知道任务跑到哪一步。"
            )

            TimelineView(.animation(minimumInterval: 1.0 / 18.0)) { context in
                let phase = context.date.timeIntervalSinceReferenceDate
                AdaptiveColumnsLayout(minColumnWidth: 320, maxColumns: 2, spacing: 12) {
                    aiStateCard(
                        title: "Antigravity 运行中",
                        badge: "蓝白波纹",
                        detail: "默认以 6×5 蓝白赛博波纹提示任务正在推进，可在控制台自定义主色与多任务看板布局。",
                        badgeColor: Color(red: 0.20, green: 0.62, blue: 1.0),
                        pixels: Self.sampleAIFrame(source: .antigravity, state: .working, phase: phase)?.pixels
                    )
                    aiStateCard(
                        title: "Codex 运行中",
                        badge: "紫白波纹",
                        detail: "Codex 独立呈紫白 6×5 赛博波纹；多任务并行时自动按行/九宫格分色，旋钮旋转可切换焦点。",
                        badgeColor: Color(red: 0.66, green: 0.42, blue: 1.0),
                        pixels: Self.sampleAIFrame(source: .codex, state: .working, phase: phase)?.pixels
                    )
                    aiStateCard(
                        title: "等待你确认（审批/提问）",
                        badge: "暖琥珀闪烁",
                        detail: "遇到权限审批或提问（含 1.5s 防抖识别）亮起暖琥珀提醒，按一下旋钮即可跳回窗口并消警。",
                        badgeColor: .orange,
                        pixels: Self.sampleAIFrame(source: .antigravity, state: .awaitingUser, phase: phase)?.pixels
                    )
                    aiStateCard(
                        title: "任务完成 / 限额告警",
                        badge: "青绿 / 醒目红",
                        detail: "完成时扫过右→左青绿波纹并自动退回；遇到配额耗尽或失败则切为高辨识度红灯提醒。",
                        badgeColor: .mint,
                        pixels: (Int(phase / 2.2) % 2 == 0)
                            ? Self.sampleAIFrame(source: .codex, state: .completed, phase: phase)?.pixels
                            : Self.sampleAIFrame(source: .codex, state: .failed, phase: phase)?.pixels
                    )
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("安全接入，不碰你已有的 Hook")
                        .font(.callout.weight(.semibold))
                    Text("在「AI 与小组件」页一键启用 Codex / Antigravity Hook 时，会自动备份并原样保留 orca-status、Memmy 等第三方条目。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 12, tint: .green)
        }
    }

    // MARK: - Page 4: Studio, IME & Layer Priority

    private var studioAndWidgetsPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            pageHeading(
                title: "灯效工作室、输入法角标与让位秩序",
                subtitle: "创作灯效、掌握输入法状态，同时保证所有临时信号互不抢灯。"
            )

            AdaptiveColumnsLayout(minColumnWidth: 320, maxColumns: 2, spacing: 14) {
                // Left: Lighting Studio & Brightness
                VStack(alignment: .leading, spacing: 12) {
                    Label("灯效工作室与亮度快调", systemImage: "sparkles.rectangle.stack")
                        .font(.headline)
                        .foregroundStyle(.primary)

                    studioHighlightRow(
                        icon: "paintbrush.pointed.fill",
                        tint: .pink,
                        title: "84 键 + 6×6 双画布创作",
                        detail: "点选真实键帽与点阵像素编辑关键帧，支持本地离线预览与 84 键物理扫灯校对。"
                    )
                    studioHighlightRow(
                        icon: "square.stack.3d.up.fill",
                        tint: .indigo,
                        title: "多作品素材库 & JSON 导入导出",
                        detail: "创建、复制、重命名动画作品，可一键绑定到不同场景或 AI 状态槽位。"
                    )
                    studioHighlightRow(
                        icon: "sun.max.fill",
                        tint: .orange,
                        title: "点阵亮度滑块 & F1/F2 快捷键",
                        detail: "Mac mini 无内建显示器时，可将闲置 F1/F2 或自定义组合键设为点阵屏亮度调节。"
                    )

                    Spacer(minLength: 0)

                    HStack(spacing: 6) {
                        StatusChip(text: "有线 30 FPS", systemImage: "bolt.fill", color: .green, filled: true)
                        StatusChip(text: "2.4G 自适应 6–20 FPS", systemImage: "wave.3.right", color: .blue, filled: true)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .liquidGlassCard(cornerRadius: 14)

                // Right: IME Widget + Priority Ladder
                VStack(alignment: .leading, spacing: 12) {
                    Label("「中/A」角标与图层优先级", systemImage: "globe.badge.chevron.backward")
                        .font(.headline)
                        .foregroundStyle(.primary)

                    HStack(spacing: 14) {
                        VStack(spacing: 4) {
                            DotMatrixPreview(
                                pixels: (try? InputMethodIndicatorRenderer.frame(for: .chinese))?.pixels,
                                cellSize: 8.5,
                                spacing: 2.2
                            )
                            Text("中文「中」")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        VStack(spacing: 4) {
                            DotMatrixPreview(
                                pixels: (try? InputMethodIndicatorRenderer.frame(for: .english))?.pixels,
                                cellSize: 8.5,
                                spacing: 2.2
                            )
                            Text("英文「A」")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text("使用纯 Apple Carbon HIToolbox 感知输入法（零击键记录），默认切换时亮起 1.5s 后退回原厂，也可改为常驻。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Divider().opacity(0.32)

                    Text("高优先级临时提醒会自动盖过下层，结束后立刻无感恢复：")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    VStack(spacing: 5) {
                        priorityRow(rank: "1", name: "紧急提醒（等待确认 / 失败）", color: .orange)
                        priorityRow(rank: "2", name: "旋钮调节 & 亮度瞬时反馈", color: .purple)
                        priorityRow(rank: "3", name: "AI 任务看板 / 完成波纹", color: .blue)
                        priorityRow(rank: "4", name: "输入法「中/A」角标", color: .red)
                        priorityRow(rank: "5", name: "场景常驻灯效", color: .mint)
                        priorityRow(rank: "6", name: "原厂板载灯效（默认底座）", color: .secondary)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .liquidGlassCard(cornerRadius: 14)
            }
        }
    }

    // MARK: - Page 5: 2.4G Adaptive FPS & Typing Yield

    private var wirelessAdaptivePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            pageHeading(
                title: "2.4G 无线自适应与打字避让",
                subtitle: "有线稳跑 30 FPS，2.4G 无线则按电脑忙闲自动调节，始终优先保证打字跟手。"
            )

            HStack(spacing: 10) {
                StatusChip(text: "有线 USB · 30 FPS", systemImage: "cable.connector", color: .green, filled: true)
                StatusChip(text: "2.4G 纯点阵 · 6–20 FPS", systemImage: "square.grid.3x3.fill", color: .blue, filled: true)
                StatusChip(text: "2.4G 含背光 · 3–6 FPS", systemImage: "wave.3.right", color: .purple, filled: true)
                Spacer(minLength: 0)
            }

            VStack(spacing: 12) {
                wirelessGuideCard(
                    icon: "keyboard.fill",
                    tint: .green,
                    title: "打字避让（输入永远优先）",
                    detail: "2.4G 接收器同时传输按键信号和灯光动画。你一开始打字，YogoPulse 会自动放慢动画把通道让给键盘，停打后立刻恢复流畅。"
                )

                wirelessGuideCard(
                    icon: "shield.checkered",
                    tint: .blue,
                    title: "为什么忙时要自动降到低帧率",
                    detail: "当电脑正在编译、导出或运行大型任务时，主动降回 6 FPS 可避免无线拥堵造成的卡键、吞键、动画掉帧与点阵屏失同步。"
                )

                wirelessGuideCard(
                    icon: "exclamationmark.triangle.fill",
                    tint: .orange,
                    title: "固定高帧率可能遇到什么问题",
                    detail: "在「设置与诊断」可随时切换档位；但强行固定高帧率在重负载或快打字时容易抢占通道、引发输入延迟或卡键，日常推荐保持「自适应」。"
                )
            }

            Spacer(minLength: 0)
        }
    }

    private func wirelessGuideCard(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(0.15))
                    .frame(width: 46, height: 46)
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    // MARK: - Page 6: Permissions

    private var permissionsPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            pageHeading(
                title: "授予两项 macOS 系统权限",
                subtitle: "YogoPulse 完全在本地运行，不上传任何数据，也不会记录你的普通打字内容。"
            )

            VStack(spacing: 12) {
                permissionCard(
                    title: "输入监控（Input Monitoring）",
                    subtitle: "用于识别 YOGO 75 PRO 旋钮与双侧键信号，以及 F1/F2 点阵亮度快捷键。零击键记录，不读取或保存普通打字。",
                    icon: "keyboard.badge.eye",
                    tint: .blue,
                    isAuthorized: coordinator.isInputMonitoringAuthorized,
                    buttonTitle: "前往输入监控设置",
                    action: { coordinator.openInputMonitoringSettings() }
                )

                permissionCard(
                    title: "辅助功能（Accessibility）",
                    subtitle: "仅用于执行你亲手绑定的快捷键动作、抑制触发键字符输入，以及按下旋钮时一键跳回 AI 窗口并消警。",
                    icon: "hand.point.up.left.fill",
                    tint: .purple,
                    isAuthorized: coordinator.isAccessibilityAuthorized,
                    buttonTitle: "前往辅助功能设置",
                    action: { coordinator.openAccessibilitySettings() }
                )
            }

            HStack(spacing: 12) {
                Button {
                    coordinator.refreshPermissions()
                } label: {
                    Label("刷新权限状态", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Text("授权后返回本窗口会自动刷新。即使暂不授权，AI 点阵看板、灯效工作室与白平衡校色仍可正常使用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )

            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                Text("提示：如果系统列表中仍留有旧版 YogoControl 条目，可手动将其选中并点击「-」移除，仅保留新版 YogoPulse。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Page 7: Side Keys & Rotary Knob Mapping Guide

    private var sideKeyKnobPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            pageHeading(
                title: "可选步骤：映射侧边双键与旋钮",
                subtitle: "将 M1/M2 与旋钮写入无字符输出的 F16–F20 后即可绑定双击、长按与 AI 消警，即使退出应用也不会误输数字。您也可以先点「下一步」跳过，稍后在「按键与场景」随时配置。"
            )

            SideKeyKnobGuideCard(coordinator: coordinator, style: .onboarding)

            Spacer(minLength: 0)
        }
    }

    // MARK: - Page 8: Finish & Attribution

    private var finishPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            pageHeading(
                title: "一切就绪，随时从菜单栏掌控",
                subtitle: "YogoPulse 采用无打扰常驻设计，关闭主窗口后会自动隐藏 Dock 图标，安静停留在右上角菜单栏。"
            )

            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 56, height: 56)
                    Image(systemName: "menubar.rectangle")
                        .font(.system(size: 26))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("右上角液态玻璃控制中心")
                        .font(.headline)
                    Text("点击菜单栏 6×6 极简图标即可快速切换 AI 监控、按键动作、输入法角标、打扰策略与点阵屏亮度；随时按 ⌘, 打开主控制台。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("开机自动启动 YogoPulse")
                        .font(.callout.weight(.semibold))
                    Text("通过 macOS 原生 SMAppService 管理，随系统登录静默驻留菜单栏。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { coordinator.launchAtLogin },
                    set: { newValue in Task { await coordinator.setLaunchAtLogin(newValue) } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            .padding(16)
            .liquidGlassCard(cornerRadius: 14)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "heart.text.square.fill")
                        .foregroundStyle(.pink)
                    Text("关于署名与开源共创")
                        .font(.headline)
                }
                Text("作者 / 出品：G3NSOU · 杭州九宸幻映文化传媒有限公司")
                    .font(.callout.weight(.medium))
                Text("开源协议：MIT License — 欢迎自由 Fork、二次开发、扩展新的灯效玩法、AI Agent 接入或键盘型号适配，与社区共同维护。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14, tint: .pink)

            Spacer(minLength: 0)
        }
    }

    // MARK: - Subviews

    private func pageHeading(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 22, weight: .bold, design: .rounded))
            Text(subtitle)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func miniInfoCard(number: String, title: String, detail: String, icon: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.16))
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(number)
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(tint)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(tint.opacity(0.14)))
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .liquidGlassCard(cornerRadius: 12)
    }

    private func aiStateCard(
        title: String,
        badge: String,
        detail: String,
        badgeColor: Color,
        pixels: [YogoCore.RGBColor]?
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            DotMatrixPreview(pixels: pixels, cellSize: 9, spacing: 2.5)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    StatusChip(text: badge, color: badgeColor, filled: true)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 13)
    }

    private func studioHighlightRow(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.opacity(0.15)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func priorityRow(rank: String, name: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Text(rank)
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(color == .secondary ? Color.secondary : Color.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(color == .secondary ? Color.primary.opacity(0.12) : color))
            Text(name)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(color.opacity(0.08))
        )
    }

    private func permissionCard(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        isAuthorized: Bool,
        buttonTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(0.15))
                    .frame(width: 48, height: 48)
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.headline)
                    StatusChip(
                        text: isAuthorized ? "已授权" : "未授权",
                        systemImage: isAuthorized ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                        color: isAuthorized ? .green : .orange,
                        filled: true
                    )
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            Button(isAuthorized ? "已就绪" : buttonTitle, action: action)
                .buttonStyle(.borderedProminent)
                .tint(isAuthorized ? .green : tint)
                .controlSize(.regular)
                .disabled(isAuthorized)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14, tint: isAuthorized ? .green : nil)
    }

    // MARK: - Synthetic Preview Frames

    private static let demoBoardFrame: LightingFrame? = {
        let baseKey = YogoCore.RGBColor(red: 40, green: 110, blue: 195)
        let accentKey = YogoCore.RGBColor(red: 0, green: 215, blue: 175)
        let escapeKey = YogoCore.RGBColor(red: 255, green: 140, blue: 40)
        var keys = [YogoCore.RGBColor](repeating: baseKey, count: YogoKeyLayout.keyCount)
        keys[0] = escapeKey
        // Highlight arrow keys and Space with soft mint accent for visual depth.
        for idx in [77, 72, 81, 82, 83] where idx < keys.count {
            keys[idx] = accentKey
        }
        let pixels = sampleAIFrame(source: .antigravity, state: .working, phase: 0.35)?.pixels
            ?? [YogoCore.RGBColor](repeating: accentKey, count: 36)
        return try? LightingFrame(pixels: pixels, keys: keys)
    }()

    private static func sampleAIFrame(
        source: AIEventSource,
        state: AITaskState,
        phase: TimeInterval
    ) -> LightingFrame? {
        let event = AIEvent(
            id: "onboarding-demo-\(source.rawValue)-\(state.rawValue)",
            task: AITaskID(source: source, identifier: "demo"),
            state: state,
            occurredAt: Date(timeIntervalSince1970: 0),
            title: "Demo"
        )
        var style = AILightingStyleConfig.default
        style.matrixLayout = .centeredIcon
        return AIMultiTaskMatrixRenderer.frame(
            tasks: [event],
            focusedTaskID: event.task,
            acknowledgedEventIDs: [:],
            phase: phase,
            style: style
        )
    }
}
