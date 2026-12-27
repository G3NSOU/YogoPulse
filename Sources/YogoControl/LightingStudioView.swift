import AppKit
import SwiftUI
import UniformTypeIdentifiers
import YogoCore
import YogoHID

struct LightingStudioView: View {
    enum StudioMode: String, CaseIterable, Identifiable {
        case onboard
        case custom

        var id: String { rawValue }
        var label: String {
            switch self {
            case .onboard: "原厂板载"
            case .custom: "自定义动画"
            }
        }
        var systemImage: String {
            switch self {
            case .onboard: "dial.low.fill"
            case .custom: "film.stack"
            }
        }
    }

    private enum EditorTool: String, CaseIterable, Identifiable {
        case brush
        case eyedropper
        case erase

        var id: String { rawValue }
        var label: String {
            switch self {
            case .brush: "画笔"
            case .eyedropper: "吸管"
            case .erase: "擦除"
            }
        }
        var systemImage: String {
            switch self {
            case .brush: "paintbrush.fill"
            case .eyedropper: "eyedropper"
            case .erase: "eraser.fill"
            }
        }
    }

    private let paletteSwatches: [YogoCore.RGBColor] = [
        YogoCore.RGBColor(red: 0, green: 215, blue: 175),
        YogoCore.RGBColor(red: 0, green: 140, blue: 255),
        YogoCore.RGBColor(red: 190, green: 30, blue: 255),
        YogoCore.RGBColor(red: 255, green: 168, blue: 0),
        YogoCore.RGBColor(red: 255, green: 72, blue: 52),
        YogoCore.RGBColor(red: 0, green: 210, blue: 95),
        YogoCore.RGBColor(red: 255, green: 255, blue: 255)
    ]

    let coordinator: AppCoordinator

    // Library selection & draft timeline
    @State private var selectedLibraryID: UUID?
    @State private var draftName = ""
    @State private var draftDuration: TimeInterval = 2.0
    @State private var draftLoops = true
    @State private var draftInterpolation: LightingInterpolation = .linear
    @State private var draftHasPixels = true
    @State private var draftHasKeys = false
    @State private var draftKeyframes: [LightingKeyframe] = []
    @State private var selectedKeyframeIndex = 0
    @State private var isDirty = false
    @State private var suppressDirtyTracking = false

    // Tools & local offline playback
    @State private var activeTool: EditorTool = .brush
    @State private var brushColor = YogoCore.RGBColor(red: 0, green: 215, blue: 175)
    @State private var customColor = Color(red: 0, green: 215 / 255, blue: 175 / 255)
    @State private var isLocalPlaying = false
    @State private var localElapsed: TimeInterval = 0
    @State private var playbackTask: Task<Void, Never>?

    // Library CRUD helpers
    @State private var newWorkName = ""
    @State private var newWorkIncludeBacklight = false
    @State private var renamingID: UUID?
    @State private var renameDraft = ""
    @State private var importConflictPolicy: LightingImportConflictPolicy = .renameAndReassignID

    // Hardware scanner drawer
    @State private var studioMode: StudioMode = .onboard
    @State private var showScannerDrawer = false
    @State private var scannerKeyIndex = 0
    @State private var showPixelRealistic = false
    @State private var showBoardRealistic = false
    @State private var hoveredBoardStatus: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            studioModeBar
            Divider().opacity(0.22)

            if studioMode == .onboard {
                OnboardLightingStudioView(coordinator: coordinator)
            } else {
                customAnimationBody
            }
        }
        .onAppear {
            loadInitialSelection()
        }
        .onDisappear {
            stopLocalPlayback()
        }
    }

    private var studioModeBar: some View {
        HStack {
            CapsuleSegmentedControl(
                selection: Binding<StudioMode>(
                    get: { studioMode },
                    set: { next in
                        if next != .custom {
                            stopLocalPlayback()
                        }
                        withAnimation(.easeInOut(duration: 0.18)) {
                            studioMode = next
                        }
                    }
                ),
                options: StudioMode.allCases.map {
                    CapsuleSegmentOption(value: $0, label: $0.label, systemImage: $0.systemImage)
                },
                style: .primaryNav
            )
            Spacer(minLength: 8)
            Text(studioMode == .onboard
                 ? "原厂 84 键 22 模式 · 6×6 点阵 14 预设 · 5 槽本地静态图"
                 : "关键帧时间轴 · 素材库 CRUD · 导入导出与扫灯核对")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
    }

    private var customAnimationBody: some View {
        HStack(alignment: .top, spacing: 0) {
            librarySidebar
                .frame(width: 222)
                .liquidGlassCard(cornerRadius: 14)
                .padding(.leading, 18)
                .padding(.top, 16)
                .padding(.bottom, 26)

            VStack(spacing: 0) {
                if coordinator.selectedTransport == .wireless && draftHasKeys {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(
                            coordinator.wirelessSmoothnessTier == .adaptive
                                ? "2.4G 下含背光动画自适应 3–6 FPS，打字或高负载自动让位防卡键（有线 USB 支持最高 30 FPS）"
                                : "2.4G 下含背光动画当前档位限幅 \(Int(coordinator.wirelessSmoothnessTier.maxFPS(includesBacklight: true))) FPS，动画可能掉帧（有线 USB 支持最高 30 FPS）"
                        )
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(0.12))
                    )
                    .padding(.horizontal, 22)
                    .padding(.top, 16)
                }

                ConsolePage(spacing: 14) {
                    heroKeyboardStage
                    pixelAndToolRow
                    keyframeTimelineCard
                    scannerDrawer
                }
            }
        }
    }

    // MARK: - Left Sidebar: Built-in + User Library

    private var librarySidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("素材库", systemImage: "square.stack.3d.up")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(coordinator.configuration.animations.count)/\(LightingLibrary.defaultMaxItems)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Divider().opacity(0.25).padding(.horizontal, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.caption2)
                                .foregroundStyle(Color.accentColor)
                            Text("自制 AI 动效样本")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)

                        ForEach(LightingBuiltInPresets.aiTemplates) { preset in
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(preset.title.replacingOccurrences(of: "AI 样本 · ", with: ""))
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Text("\(preset.aiSlot?.label ?? "AI") · \(preset.includesBacklight ? "含背光" : "纯点阵")")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Button("预览") {
                                    stopLocalPlayback()
                                    Task { await coordinator.previewLibraryAnimation(preset.animation, label: preset.title) }
                                }
                                .buttonStyle(.borderless)
                                .font(.caption2)
                                Button {
                                    Task {
                                        await coordinator.saveBuiltInPresetToLibrary(preset)
                                        if let added = coordinator.configuration.animations.last {
                                            loadWork(added)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "square.and.pencil")
                                        .font(.system(size: 12))
                                }
                                .buttonStyle(.borderless)
                                .help("以此样本新建并开始编辑")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .liquidGlassTile(isActive: false, accent: .accentColor, cornerRadius: 9)
                            .padding(.horizontal, 8)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("内置氛围示例")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)

                        ForEach(LightingBuiltInPresets.all) { preset in
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(preset.title)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Text(preset.includesBacklight ? "含背光" : "纯点阵")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Button("预览") {
                                    stopLocalPlayback()
                                    Task { await coordinator.previewLibraryAnimation(preset.animation, label: preset.title) }
                                }
                                .buttonStyle(.borderless)
                                .font(.caption2)
                                Button {
                                    Task {
                                        await coordinator.saveBuiltInPresetToLibrary(preset)
                                        if let added = coordinator.configuration.animations.last {
                                            loadWork(added)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "plus.circle")
                                        .font(.system(size: 13))
                                }
                                .buttonStyle(.borderless)
                                .help("存入我的素材库")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .liquidGlassTile(isActive: false, cornerRadius: 9)
                            .padding(.horizontal, 8)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("我的作品")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)

                        if coordinator.configuration.animations.isEmpty {
                            Text("暂未保存自定义作品")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(coordinator.configuration.animations) { saved in
                                userWorkRow(saved)
                            }
                        }
                    }
                }
                .padding(.vertical, 10)
            }

            Divider().opacity(0.25).padding(.horizontal, 10)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    TextField("新作品名称", text: $newWorkName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                    Toggle("背光", isOn: $newWorkIncludeBacklight)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                }

                HStack(spacing: 6) {
                    Button("新建") {
                        let name = newWorkName
                        let withKeys = newWorkIncludeBacklight
                        Task {
                            await coordinator.createCustomAnimation(name: name, includeBacklight: withKeys)
                            if let last = coordinator.configuration.animations.last {
                                loadWork(last)
                                newWorkName = ""
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(newWorkName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Spacer(minLength: 0)

                    Button("导入") { importLibraryWithPanel() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("导出") { exportWholeLibraryWithPanel() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(coordinator.configuration.animations.isEmpty)
                }

                Picker("导入冲突", selection: $importConflictPolicy) {
                    ForEach(LightingImportConflictPolicy.allCases, id: \.self) { policy in
                        Text(policy.label).tag(policy)
                    }
                }
                .labelsHidden()
                .controlSize(.mini)
            }
            .padding(10)
        }
    }

    private func userWorkRow(_ saved: SavedLightingAnimation) -> some View {
        let isSelected = (selectedLibraryID == saved.id)
        let isAmbient = coordinator.configuration.scenes.contains { $0.ambientAnimationID == saved.id }
        let boundAISlots = coordinator.aiLightingStyle.boundSlots(for: saved.id)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(saved.animation.name)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .lineLimit(1)
                        if isAmbient {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    HStack(spacing: 4) {
                        Text("\(String(format: "%.1f", saved.animation.duration))s · \(saved.animation.keyframes.count) 帧")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if let firstSlot = boundAISlots.first {
                            Text(boundAISlots.count > 1 ? "\(firstSlot.shortBadge)+\(boundAISlots.count - 1)" : firstSlot.shortBadge)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                        }
                    }
                }
                Spacer(minLength: 4)
                Menu {
                    Button("键盘预览") {
                        stopLocalPlayback()
                        Task { await coordinator.previewLibraryAnimation(saved.animation) }
                    }
                    Menu("绑定为 AI 动效") {
                        ForEach(AIAnimationSlot.allCases) { slot in
                            let isBound = coordinator.aiLightingStyle.customAnimationID(for: slot) == saved.id
                            Button {
                                Task {
                                    await coordinator.bindLibraryAnimation(isBound ? nil : saved.id, to: slot)
                                }
                            } label: {
                                HStack {
                                    Text(slot.label)
                                    if isBound {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                    Button("复制") { Task { await coordinator.duplicateLibraryAnimation(id: saved.id) } }
                    Button("重命名") {
                        renamingID = saved.id
                        renameDraft = saved.animation.name
                    }
                    Button("导出单作品…") { exportItemWithPanel(saved) }
                    Divider()
                    Button("删除", role: .destructive) {
                        let deleting = saved.id
                        Task {
                            await coordinator.deleteLibraryAnimation(id: deleting)
                            if selectedLibraryID == deleting {
                                loadInitialSelection()
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            if renamingID == saved.id {
                HStack(spacing: 4) {
                    TextField("新名称", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.mini)
                    Button("好") {
                        let target = saved.id
                        let name = renameDraft
                        renamingID = nil
                        Task {
                            await coordinator.renameLibraryAnimation(id: target, to: name)
                            if selectedLibraryID == target {
                                draftName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .liquidGlassTile(isActive: isSelected, cornerRadius: 9)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            loadWork(saved)
        }
    }

    // MARK: - Top Row: Frameless Full-Width Hero Keyboard (Overview-Style + Bottom-Right 画板/实景 Switch)

    private var heroKeyboardStage: some View {
        let displayFrame = currentDisplayFrame
        let liveSynced = isKeyboardPreviewActive
        let statusHint: String = {
            if liveSynced {
                return showBoardRealistic
                    ? "键盘实时同步预览中（与实体键盘及下方点阵屏同步）"
                    : "键盘实时同步预览中（点击按键可退出预览并涂色）"
            }
            if isLocalPlaying {
                return "离线播放预览中（仅本地界面演示，不发送至键盘）"
            }
            if showBoardRealistic {
                return draftHasKeys
                    ? "实景整机预览 · 右下角切「画板」可逐键精准涂色"
                    : "实景整机预览 · 开启背光通道后可在画板模式下逐键涂色"
            }
            return draftHasKeys
                ? "点击或拖动按键即可涂色（悬浮查看按键灯位编号）"
                : "画板整机预览 · 开启背光通道后可直接点击或拖动按键涂色"
        }()

        return VStack(spacing: 8) {
            Color.clear
                .aspectRatio(CGFloat(2000.0 / 760.0), contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    if showBoardRealistic {
                        RealisticKeyboardCanvasView(
                            mode: .liveMirror,
                            frame: displayFrame,
                            rotaryAngleDegrees: coordinator.rotaryAngleDegrees,
                            triggers: coordinator.configuration.triggers,
                            showsStatusLine: false,
                            statusOverride: statusHint,
                            onTapDotMatrix: draftHasPixels ? {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    showPixelRealistic.toggle()
                                }
                            } : nil,
                            onHoverStatusChange: { hoveredBoardStatus = $0 }
                        )
                    } else {
                        YogoKeyboardCanvasView(
                            mode: draftHasKeys ? .keyPainter : .liveMirror,
                            frame: displayFrame,
                            rotaryAngleDegrees: coordinator.rotaryAngleDegrees,
                            triggers: coordinator.configuration.triggers,
                            showsStatusLine: false,
                            statusOverride: statusHint,
                            onTapKey: { keyIndex in
                                guard draftHasKeys else { return }
                                applyTool(toKey: keyIndex)
                            },
                            onTapPixel: { pixelIndex in
                                guard draftHasPixels else { return }
                                applyTool(toPixel: pixelIndex)
                            },
                            onHoverStatusChange: { hoveredBoardStatus = $0 }
                        )
                    }
                }

            HStack(alignment: .center, spacing: 8) {
                Image(systemName: showBoardRealistic ? "camera.metering.matrix" : (draftHasKeys ? "hand.point.up.left" : "eye"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(hoveredBoardStatus ?? statusHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                CapsuleSegmentedControl(
                    selection: Binding<Bool>(
                        get: { showBoardRealistic },
                        set: { newValue in
                            hoveredBoardStatus = nil
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showBoardRealistic = newValue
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
            .frame(height: 24)
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Second Row: 6×6 Dot-Matrix Card + Channels & Brush Tools Card

    private var pixelAndToolRow: some View {
        let displayFrame = currentDisplayFrame

        return Group {
            if draftHasPixels {
                AdaptiveColumnsLayout(minColumnWidth: 280, maxColumns: 2, spacing: 14) {
                    dotMatrixCard(
                        displayFrame: displayFrame,
                        showingRealisticDot: showPixelRealistic
                    )
                    brushAndChannelsCard
                }
            } else {
                brushAndChannelsCard
            }
        }
    }

    private func dotMatrixCard(
        displayFrame: LightingFrame?,
        showingRealisticDot: Bool
    ) -> some View {
        SectionCard(
            "点阵屏预览",
            systemImage: "square.grid.3x3"
        ) {
            HStack(spacing: 6) {
                if !showingRealisticDot {
                    StatusChip(text: activeTool.label, color: .accentColor, filled: true)
                }
                CapsuleSegmentedControl(
                    selection: Binding<Bool>(
                        get: { showPixelRealistic },
                        set: { newValue in
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showPixelRealistic = newValue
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
        } content: {
            VStack {
                Spacer(minLength: 0)
                HStack {
                    Spacer(minLength: 0)
                    Group {
                        if showingRealisticDot {
                            FlutedGlassDotMatrixView(
                                pixels: displayFrame?.pixels,
                                size: 196,
                                showsHint: false
                            )
                        } else {
                            DotMatrix6x6View(
                                pixels: displayFrame?.pixels,
                                cellSize: 24,
                                spacing: 5,
                                interactive: true,
                                onTapPixel: { idx in
                                    applyTool(toPixel: idx)
                                }
                            )
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(YogoBoardPalette.screenBezel)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                                    )
                            )
                        }
                    }
                    .frame(width: 196, height: 196)
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
        }
    }

    private var brushAndChannelsCard: some View {
        SectionCard("通道与画笔工具", systemImage: "paintbrush.pointed") {
            if isKeyboardPreviewActive {
                StatusChip(
                    text: "键盘实时同步",
                    systemImage: "dot.radiowaves.left.and.right",
                    color: .green,
                    filled: true
                )
            } else if isLocalPlaying {
                StatusChip(
                    text: String(format: "离线 %.1f / %.1fs", localElapsed, draftDuration),
                    systemImage: "play.fill",
                    color: .accentColor,
                    filled: true
                )
            } else if isDirty {
                StatusChip(text: "未保存", color: .orange, filled: true)
            }
        } content: {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    TextField("作品名称", text: $draftName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .onChange(of: draftName) { _, _ in
                            if !suppressDirtyTracking { isDirty = true }
                        }

                    if let selectedID = selectedLibraryID {
                        let boundSlots = coordinator.aiLightingStyle.boundSlots(for: selectedID)
                        Menu {
                            ForEach(AIAnimationSlot.allCases) { slot in
                                let isBound = coordinator.aiLightingStyle.customAnimationID(for: slot) == selectedID
                                Button {
                                    Task {
                                        await coordinator.bindLibraryAnimation(isBound ? nil : selectedID, to: slot)
                                    }
                                } label: {
                                    HStack {
                                        Text(slot.label)
                                        if isBound {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            Label(
                                boundSlots.isEmpty
                                    ? "绑定 AI"
                                    : "已绑：\(boundSlots.map(\.shortBadge).joined(separator: "/"))",
                                systemImage: "sparkles"
                            )
                            .font(.caption.weight(.medium))
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)
                        .fixedSize()
                    }
                }

                FlowLayout(spacing: 12, lineSpacing: 6) {
                    Toggle("点阵通道 (6×6)", isOn: Binding(
                        get: { draftHasPixels },
                        set: { toggleChannelPixels($0) }
                    ))
                    .controlSize(.small)

                    Toggle("背光通道 (84 键)", isOn: Binding(
                        get: { draftHasKeys },
                        set: { toggleChannelKeys($0) }
                    ))
                    .controlSize(.small)
                }

                Divider().opacity(0.3)

                CapsuleSegmentedControl(
                    selection: $activeTool,
                    options: EditorTool.allCases.map {
                        CapsuleSegmentOption(value: $0, label: $0.label, systemImage: $0.systemImage)
                    },
                    style: .regular,
                    expandsToFill: true
                )

                FlowLayout(spacing: 6, lineSpacing: 8) {
                    HStack(spacing: 5) {
                        ForEach(Array(paletteSwatches.enumerated()), id: \.offset) { _, swatch in
                            Circle()
                                .fill(swatch.swiftUIColor)
                                .frame(width: 19, height: 19)
                                .overlay(
                                    Circle().strokeBorder(
                                        brushColor == swatch ? Color.primary : Color.primary.opacity(0.18),
                                        lineWidth: brushColor == swatch ? 2 : 0.7
                                    )
                                )
                                .onTapGesture {
                                    brushColor = swatch
                                    customColor = swatch.swiftUIColor
                                    activeTool = .brush
                                }
                        }
                        Divider()
                            .frame(height: 16)
                            .padding(.horizontal, 2)

                        ColorPicker("", selection: $customColor, supportsOpacity: false)
                            .labelsHidden()
                            .fixedSize()
                            .onChange(of: customColor) { _, newColor in
                                if let rgb = rgbColor(from: newColor) {
                                    brushColor = rgb
                                    activeTool = .brush
                                }
                            }
                    }

                    HStack(spacing: 6) {
                        Button("全填当前色") { fillCurrentKeyframe(with: brushColor) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("清空当前帧") { fillCurrentKeyframe(with: YogoCore.RGBColor(red: 0, green: 0, blue: 0)) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                        Menu {
                            if let pixels = currentDisplayFrame?.pixels, pixels.count == 36 {
                                Section("当前帧 6×6 点阵 → 原厂静态槽") {
                                    ForEach(1...5, id: \.self) { slotIdx in
                                        Button("存入槽位 #\(slotIdx)") {
                                            coordinator.sendAnimationFrameToOnboardDotSlot(pixels: pixels, slotIndex: slotIdx)
                                            withAnimation(.easeInOut(duration: 0.18)) {
                                                studioMode = .onboard
                                            }
                                        }
                                    }
                                }
                            }
                            if let keys = currentDisplayFrame?.keys, keys.count == YogoKeyLayout.keyCount {
                                Section("当前帧 84 键背光 → 本地背光静态槽") {
                                    ForEach(1...5, id: \.self) { slotIdx in
                                        Button("存入背光槽位 #\(slotIdx)") {
                                            coordinator.sendAnimationFrameToOnboardBacklightSlot(keys: keys, slotIndex: slotIdx)
                                            withAnimation(.easeInOut(duration: 0.18)) {
                                                studioMode = .onboard
                                            }
                                        }
                                    }
                                }
                            }
                        } label: {
                            Label("存入原厂静态槽", systemImage: "square.and.arrow.down.on.square")
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(currentDisplayFrame == nil)
                    }
                }

                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Keyframe Timeline & Offline Playback

    private var keyframeTimelineCard: some View {
        SectionCard("关键帧时间轴", systemImage: "film.stack") {
            HStack(spacing: 6) {
                Button("保存改动") { saveCurrentWork() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!isDirty && selectedLibraryID != nil)

                Button("键盘预览") { previewCurrentDraft() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                Button("停止") {
                    Task { await coordinator.stopLibraryPreview() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                FlowLayout(spacing: 10, lineSpacing: 8) {
                    Button {
                        toggleLocalPlayback()
                    } label: {
                        Label(isLocalPlaying ? "暂停" : "离线播放", systemImage: isLocalPlaying ? "pause.fill" : "play.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    HStack(spacing: 6) {
                        Slider(value: $localElapsed, in: 0...max(0.1, draftDuration))
                            .frame(width: 150)
                            .disabled(isLocalPlaying)
                        Text(String(format: "%.1f / %.1fs", localElapsed, draftDuration))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    CapsuleSegmentedControl(
                        selection: $draftInterpolation,
                        options: [
                            CapsuleSegmentOption(value: LightingInterpolation.linear, label: "线性"),
                            CapsuleSegmentOption(value: LightingInterpolation.step, label: "阶跃")
                        ],
                        style: .compact
                    )
                    .onChange(of: draftInterpolation) { _, _ in
                        if !suppressDirtyTracking { isDirty = true }
                    }

                    Toggle("循环", isOn: $draftLoops)
                        .controlSize(.small)
                        .onChange(of: draftLoops) { _, _ in
                            if !suppressDirtyTracking { isDirty = true }
                        }

                    Stepper(value: $draftDuration, in: 0.5...30.0, step: 0.5) {
                        Text(String(format: "时长 %.1fs", draftDuration))
                            .font(.caption.monospacedDigit())
                    }
                    .controlSize(.small)
                    .onChange(of: draftDuration) { _, newValue in
                        if !suppressDirtyTracking {
                            clampKeyframes(to: newValue)
                            isDirty = true
                        }
                    }
                }

                Divider().opacity(0.3)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(draftKeyframes.enumerated()), id: \.element.id) { idx, kf in
                            let selected = (idx == selectedKeyframeIndex)
                            VStack(spacing: 5) {
                                DotMatrix6x6View(pixels: kf.frame.pixels, cellSize: 5.5, spacing: 1.5)
                                    .padding(5)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(YogoBoardPalette.screenBezel))
                                Text(String(format: "#%d · %.2fs", idx + 1, kf.time))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                            }
                            .padding(7)
                            .liquidGlassTile(isActive: selected, cornerRadius: 10)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                stopLocalPlayback()
                                stopKeyboardPreviewIfNeeded()
                                selectedKeyframeIndex = idx
                                localElapsed = kf.time
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Button { addKeyframe() } label: {
                                Label("添加帧", systemImage: "plus")
                                    .font(.caption2)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            Button { duplicateSelectedKeyframe() } label: {
                                Label("复制帧", systemImage: "doc.on.doc")
                                    .font(.caption2)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            Button(role: .destructive) { removeSelectedKeyframe() } label: {
                                Label("删除帧", systemImage: "trash")
                                    .font(.caption2)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(draftKeyframes.count <= 1)
                        }
                        .padding(.leading, 4)
                    }
                }
            }
        }
    }

    // MARK: - Collapsible M4-CP1 84-Key Hardware Scanner Drawer

    private var scannerDrawer: some View {
        DisclosureGroup(isExpanded: $showScannerDrawer) {
            VStack(alignment: .leading, spacing: 10) {
                Text(YogoKeyLayout.unmappedHardwareControlsNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let summary = coordinator.activeScannerSummary {
                    Label(summary, systemImage: "lightbulb.max.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.cyan)
                }

                FlowLayout(spacing: 8, lineSpacing: 6) {
                    ForEach(KeyLayoutScanMode.allCases) { mode in
                        Button(mode.label) {
                            Task { await coordinator.startKeyLayoutScan(mode: mode) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Button("停止扫灯", role: .destructive) {
                        Task { await coordinator.stopKeyLayoutScan() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                FlowLayout(spacing: 6, lineSpacing: 6) {
                    Text("单行高亮：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(0..<YogoKeyLayout.rowCount, id: \.self) { row in
                        Button("R\(row)") { Task { await coordinator.highlightSingleRow(row) } }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }

                    Button("上一个") {
                        scannerKeyIndex = (scannerKeyIndex + YogoKeyLayout.keyCount - 1) % YogoKeyLayout.keyCount
                        Task { await coordinator.highlightSingleKey(scannerKeyIndex) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    if let pos = YogoKeyLayout.position(for: scannerKeyIndex) {
                        Text("#\(pos.index) \(pos.label) (R\(pos.row),C\(pos.column))")
                            .font(.caption2.monospaced())
                            .padding(.horizontal, 6)
                    }

                    Button("下一个") {
                        scannerKeyIndex = (scannerKeyIndex + 1) % YogoKeyLayout.keyCount
                        Task { await coordinator.highlightSingleKey(scannerKeyIndex) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .padding(.top, 8)
        } label: {
            Label("84 键硬件坐标扫灯核验工具", systemImage: "viewfinder")
                .font(.subheadline.weight(.medium))
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 12)
    }

    // MARK: - Editing Logic

    private var isKeyboardPreviewActive: Bool {
        let studioLayers: Set<String> = [
            AppCoordinator.libraryPreviewLayerID,
            AppCoordinator.keyScannerLayerID
        ]
        let pixelActive = coordinator.engineStatus.activePixelLayerID.map { studioLayers.contains($0) } ?? false
        let keyActive = coordinator.engineStatus.activeKeyLayerID.map { studioLayers.contains($0) } ?? false
        return pixelActive || keyActive
    }

    private var currentDisplayFrame: LightingFrame? {
        if isLocalPlaying, let anim = try? buildDraftAnimation() {
            return try? anim.frame(at: localElapsed)
        }
        if isKeyboardPreviewActive, let liveFrame = coordinator.engineStatus.activeCompositeFrame {
            return liveFrame
        }
        guard draftKeyframes.indices.contains(selectedKeyframeIndex) else { return nil }
        return draftKeyframes[selectedKeyframeIndex].frame
    }

    private func loadInitialSelection() {
        if let first = coordinator.configuration.animations.first {
            loadWork(first)
        } else if let template = try? LightingBuiltInPresets.makeStarterTemplate(name: "未命名作品", includeBacklight: false) {
            suppressDirtyTracking = true
            selectedLibraryID = nil
            draftName = template.name
            draftDuration = template.duration
            draftLoops = template.loops
            draftInterpolation = template.interpolation
            draftKeyframes = template.keyframes
            draftHasPixels = true
            draftHasKeys = false
            selectedKeyframeIndex = 0
            localElapsed = 0
            isDirty = false
            DispatchQueue.main.async {
                suppressDirtyTracking = false
                isDirty = false
            }
        }
    }

    private func loadWork(_ saved: SavedLightingAnimation) {
        stopLocalPlayback()
        suppressDirtyTracking = true
        selectedLibraryID = saved.id
        draftName = saved.animation.name
        draftDuration = saved.animation.duration
        draftLoops = saved.animation.loops
        draftInterpolation = saved.animation.interpolation
        draftKeyframes = saved.animation.keyframes
        draftHasPixels = saved.animation.keyframes.first?.frame.pixels != nil
        draftHasKeys = saved.animation.keyframes.first?.frame.keys != nil
        selectedKeyframeIndex = 0
        localElapsed = 0
        isDirty = false
        DispatchQueue.main.async {
            suppressDirtyTracking = false
            isDirty = false
        }
    }

    private func applyTool(toPixel index: Int) {
        stopLocalPlayback()
        stopKeyboardPreviewIfNeeded()
        guard draftKeyframes.indices.contains(selectedKeyframeIndex),
              var pixels = draftKeyframes[selectedKeyframeIndex].frame.pixels,
              pixels.indices.contains(index) else { return }
        switch activeTool {
        case .brush:
            pixels[index] = brushColor
        case .erase:
            pixels[index] = YogoCore.RGBColor(red: 0, green: 0, blue: 0)
        case .eyedropper:
            brushColor = pixels[index]
            customColor = pixels[index].swiftUIColor
            return
        }
        replaceCurrentKeyframeFrame(pixels: pixels, keys: draftKeyframes[selectedKeyframeIndex].frame.keys)
    }

    private func applyTool(toKey index: Int) {
        stopLocalPlayback()
        stopKeyboardPreviewIfNeeded()
        guard draftKeyframes.indices.contains(selectedKeyframeIndex),
              var keys = draftKeyframes[selectedKeyframeIndex].frame.keys,
              keys.indices.contains(index) else { return }
        switch activeTool {
        case .brush:
            keys[index] = brushColor
        case .erase:
            keys[index] = YogoCore.RGBColor(red: 0, green: 0, blue: 0)
        case .eyedropper:
            brushColor = keys[index]
            customColor = keys[index].swiftUIColor
            return
        }
        replaceCurrentKeyframeFrame(pixels: draftKeyframes[selectedKeyframeIndex].frame.pixels, keys: keys)
    }

    private func fillCurrentKeyframe(with color: YogoCore.RGBColor) {
        guard draftKeyframes.indices.contains(selectedKeyframeIndex) else { return }
        let pixels = draftHasPixels ? Array(repeating: color, count: 36) : nil
        let keys = draftHasKeys ? Array(repeating: color, count: YogoKeyLayout.keyCount) : nil
        replaceCurrentKeyframeFrame(pixels: pixels, keys: keys)
    }

    private func replaceCurrentKeyframeFrame(pixels: [YogoCore.RGBColor]?, keys: [YogoCore.RGBColor]?) {
        guard let newFrame = try? LightingFrame(pixels: pixels, keys: keys),
              draftKeyframes.indices.contains(selectedKeyframeIndex) else { return }
        let existing = draftKeyframes[selectedKeyframeIndex]
        draftKeyframes[selectedKeyframeIndex] = LightingKeyframe(id: existing.id, time: existing.time, frame: newFrame)
        isDirty = true
    }

    private func toggleChannelPixels(_ enable: Bool) {
        guard enable || draftHasKeys else { return }
        draftHasPixels = enable
        let black = YogoCore.RGBColor(red: 0, green: 0, blue: 0)
        draftKeyframes = draftKeyframes.compactMap { kf in
            let nextPixels = enable ? (kf.frame.pixels ?? Array(repeating: black, count: 36)) : nil
            guard let frame = try? LightingFrame(pixels: nextPixels, keys: kf.frame.keys) else { return nil }
            return LightingKeyframe(id: kf.id, time: kf.time, frame: frame)
        }
        isDirty = true
    }

    private func toggleChannelKeys(_ enable: Bool) {
        guard enable || draftHasPixels else { return }
        draftHasKeys = enable
        let black = YogoCore.RGBColor(red: 0, green: 0, blue: 0)
        draftKeyframes = draftKeyframes.compactMap { kf in
            let nextKeys = enable ? (kf.frame.keys ?? Array(repeating: black, count: YogoKeyLayout.keyCount)) : nil
            guard let frame = try? LightingFrame(pixels: kf.frame.pixels, keys: nextKeys) else { return nil }
            return LightingKeyframe(id: kf.id, time: kf.time, frame: frame)
        }
        isDirty = true
    }

    private func addKeyframe() {
        guard let last = draftKeyframes.last else { return }
        let step = max(0.1, min(0.5, draftDuration / 4.0))
        var nextTime = last.time + step
        if nextTime > draftDuration {
            draftDuration = nextTime
        } else if nextTime <= last.time {
            nextTime = last.time + 0.1
            draftDuration = max(draftDuration, nextTime)
        }
        let copy = LightingKeyframe(id: UUID(), time: nextTime, frame: last.frame)
        draftKeyframes.append(copy)
        selectedKeyframeIndex = draftKeyframes.count - 1
        isDirty = true
    }

    private func duplicateSelectedKeyframe() {
        guard draftKeyframes.indices.contains(selectedKeyframeIndex) else { return }
        let source = draftKeyframes[selectedKeyframeIndex]
        let nextTime: TimeInterval
        if selectedKeyframeIndex + 1 < draftKeyframes.count {
            let following = draftKeyframes[selectedKeyframeIndex + 1].time
            let mid = (source.time + following) / 2.0
            guard mid > source.time && mid < following else { return }
            nextTime = mid
        } else {
            nextTime = source.time + 0.5
            draftDuration = max(draftDuration, nextTime)
        }
        let inserted = LightingKeyframe(id: UUID(), time: nextTime, frame: source.frame)
        draftKeyframes.insert(inserted, at: selectedKeyframeIndex + 1)
        selectedKeyframeIndex += 1
        isDirty = true
    }

    private func removeSelectedKeyframe() {
        guard draftKeyframes.count > 1, draftKeyframes.indices.contains(selectedKeyframeIndex) else { return }
        draftKeyframes.remove(at: selectedKeyframeIndex)
        if selectedKeyframeIndex == 0, let first = draftKeyframes.first, first.time != 0 {
            draftKeyframes[0] = LightingKeyframe(id: first.id, time: 0, frame: first.frame)
        }
        selectedKeyframeIndex = min(selectedKeyframeIndex, draftKeyframes.count - 1)
        isDirty = true
    }

    private func clampKeyframes(to newDuration: TimeInterval) {
        let count = draftKeyframes.count
        guard count > 1 else { return }
        if (draftKeyframes.last?.time ?? 0) > newDuration {
            let step = newDuration / Double(count - 1)
            draftKeyframes = draftKeyframes.enumerated().map { idx, kf in
                LightingKeyframe(id: kf.id, time: Double(idx) * step, frame: kf.frame)
            }
        }
    }

    private func buildDraftAnimation() throws -> LightingAnimation {
        try LightingAnimation(
            name: draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名作品" : draftName,
            duration: draftDuration,
            loops: draftLoops,
            interpolation: draftInterpolation,
            keyframes: draftKeyframes
        )
    }

    private func saveCurrentWork() {
        guard let anim = try? buildDraftAnimation() else { return }
        if let id = selectedLibraryID {
            Task {
                await coordinator.updateLibraryAnimation(id: id, animation: anim)
                isDirty = false
            }
        } else {
            Task {
                await coordinator.createCustomAnimation(name: anim.name, includeBacklight: draftHasKeys)
                if let added = coordinator.configuration.animations.last {
                    await coordinator.updateLibraryAnimation(id: added.id, animation: anim)
                    selectedLibraryID = added.id
                    isDirty = false
                }
            }
        }
    }

    private func previewCurrentDraft() {
        stopLocalPlayback()
        guard let anim = try? buildDraftAnimation() else { return }
        Task { await coordinator.previewLibraryAnimation(anim) }
    }

    private func stopKeyboardPreviewIfNeeded() {
        guard isKeyboardPreviewActive else { return }
        Task {
            await coordinator.stopLibraryPreview()
            if coordinator.activeScannerSummary != nil {
                await coordinator.stopKeyLayoutScan()
            }
        }
    }

    private func toggleLocalPlayback() {
        if isLocalPlaying {
            stopLocalPlayback()
            return
        }
        stopKeyboardPreviewIfNeeded()
        isLocalPlaying = true
        playbackTask = Task { @MainActor in
            let tick: TimeInterval = 1.0 / 24.0
            while !Task.isCancelled && isLocalPlaying {
                try? await Task.sleep(for: .milliseconds(Int(tick * 1000)))
                let next = localElapsed + tick
                if next >= draftDuration {
                    if draftLoops {
                        localElapsed = next.truncatingRemainder(dividingBy: draftDuration)
                    } else {
                        localElapsed = draftDuration
                        isLocalPlaying = false
                    }
                } else {
                    localElapsed = next
                }
            }
        }
    }

    private func stopLocalPlayback() {
        isLocalPlaying = false
        playbackTask?.cancel()
        playbackTask = nil
    }

    private func rgbColor(from color: Color) -> YogoCore.RGBColor? {
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return YogoCore.RGBColor(
            red: UInt8(min(255, max(0, (ns.redComponent * 255).rounded()))),
            green: UInt8(min(255, max(0, (ns.greenComponent * 255).rounded()))),
            blue: UInt8(min(255, max(0, (ns.blueComponent * 255).rounded())))
        )
    }

    private func exportItemWithPanel(_ item: SavedLightingAnimation) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(item.animation.name.replacingOccurrences(of: "/", with: "-")).json"
        if panel.runModal() == .OK, let url = panel.url {
            Task { await coordinator.exportLibraryItemJSON(id: item.id, to: url) }
        }
    }

    private func exportWholeLibraryWithPanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "yogo-lighting-library.json"
        if panel.runModal() == .OK, let url = panel.url {
            Task { await coordinator.exportWholeLibraryJSON(to: url) }
        }
    }

    private func importLibraryWithPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            let policy = importConflictPolicy
            Task {
                await coordinator.importLibraryJSON(from: url, conflictPolicy: policy)
                if let last = coordinator.configuration.animations.last {
                    loadWork(last)
                }
            }
        }
    }
}
