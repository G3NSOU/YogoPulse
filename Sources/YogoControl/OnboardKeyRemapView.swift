import SwiftUI
import YogoCore
import YogoHID

/// Native macOS onboard key remapping workbench for ATK YOGO 75 PRO (`1.26`).
/// Writes strictly on explicit user commit via `OnboardKeymapTransaction` (`0x1A/0x1B` Base & `0x1C/0x1D` Fn),
/// never on every click, because firmware `1.26` calls Flash save (`0x20415f0`) on every `0x1B/0x1D` packet.
struct OnboardKeyRemapView: View {
    private enum MappingEditorTab: String, CaseIterable, Identifiable {
        case standard
        case consumer
        case fire
        case macro
        case reset

        var id: String { rawValue }
        var label: String {
            switch self {
            case .standard: "标准 / 组合键"
            case .consumer: "多媒体与办公"
            case .fire: "火力连发键"
            case .macro: "板载宏绑定"
            case .reset: "重置 / 禁用"
            }
        }
    }

    private struct SpecialUsageGroup: Identifiable {
        let id: String
        let title: String
        let usages: [UInt8]
    }

    private static let specialUsageGroups: [SpecialUsageGroup] = [
        SpecialUsageGroup(
            id: "fn-ext",
            title: "扩展功能键（推荐 F16–F20）",
            usages: Array(0x68...0x73)
        ),
        SpecialUsageGroup(
            id: "numpad",
            title: "小键盘（兼容旧映射）",
            usages: [0x62, 0x59, 0x5A, 0x5B, 0x5C, 0x5D, 0x5E, 0x5F, 0x60, 0x61, 0x63, 0x54, 0x55, 0x56, 0x57, 0x58, 0x53]
        ),
        SpecialUsageGroup(
            id: "system",
            title: "系统与编辑键",
            usages: [0x39, 0x46, 0x47, 0x48, 0x49, 0x65]
        ),
        SpecialUsageGroup(
            id: "modifiers",
            title: "独立修饰键",
            usages: [0xE0, 0xE1, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7]
        )
    ]

    private static let recommendedControlUsages: [(usage: UInt8, label: String)] = [
        (0x6B, "F16"),
        (0x6C, "F17"),
        (0x6D, "F18"),
        (0x6E, "F19"),
        (0x6F, "F20")
    ]

    let coordinator: AppCoordinator

    @State private var selectedLayer: OnboardKeyLayer = .base
    @State private var selectedSlot: Int = 13 // PrtSc
    @State private var showBoardRealistic = false
    @State private var hoveredStatus: String?
    @State private var allowEditProtectedFn = false
    @State private var autoSyncHostTriggers = true
    @State private var confirmFactoryRestore = false

    // Editor controls
    @State private var editorTab: MappingEditorTab = .standard
    @State private var recorderKeyCode: UInt16 = 21 // 4
    @State private var recorderModifiers: Set<ActionModifier> = []
    @State private var selectedSpecialUsage: UInt8 = 0x6B // F16
    @State private var selectedConsumerUsage: UInt16 = 0x00E9 // VOL+
    @State private var fireInterval: Double = 20
    @State private var fireCount: Double = 5
    @State private var fireHoldRepeat = false
    @State private var selectedMacroIndex: Int = 0
    @State private var macroUseRepeatMode = false
    @State private var macroRepeatCount: Double = 1

    private var isOnline: Bool {
        coordinator.availableTransports.contains(coordinator.selectedTransport)
    }

    private var hasReadLayer: Bool {
        coordinator.currentOnboardLayerBytes(for: selectedLayer) != nil
    }

    private var draftBytes: [UInt8] {
        coordinator.draftOnboardLayerBytes(for: selectedLayer)
    }

    private var modifiedSlots: [Int] {
        coordinator.modifiedOnboardSlots(for: selectedLayer)
    }

    private var conflicts: [OnboardKeymapConflict] {
        coordinator.onboardKeymapConflicts(for: selectedLayer, autoSyncHostTriggers: autoSyncHostTriggers)
    }

    private var keycapLabelOverrides: [Int: String] {
        var map: [Int: String] = [:]
        map.reserveCapacity(OnboardKeySlotCatalog.physicalSlots.count)
        let bytes = draftBytes
        for info in OnboardKeySlotCatalog.physicalSlots {
            if let code = OnboardKeySlotCatalog.keyCode(at: info.slot, in: bytes) {
                map[info.slot] = code.shortCapLabel
            }
        }
        return map
    }

    private var protectedSlots: Set<Int> {
        [OnboardKeySlotCatalog.protectedFnSlot]
    }

    private var isBusy: Bool {
        coordinator.isReadingOnboardKeymap || coordinator.isWritingOnboardKeymap
    }

    var body: some View {
        ConsolePage(spacing: 16) {
            toolbarRow
            if let message = coordinator.onboardKeymapActionMessage, !message.isEmpty {
                actionMessageStrip(message)
            }
            heroKeyboardStage
            slotEditorCard
            AdaptiveColumnsLayout(minColumnWidth: 380, maxColumns: 2, spacing: 16) {
                changesAndSafetyCard
                macroPreviewCard
            }
        }
        .onAppear {
            syncEditorFromSelectedSlot()
        }
        .onChange(of: selectedSlot) { _, _ in
            if selectedSlot != OnboardKeySlotCatalog.protectedFnSlot {
                allowEditProtectedFn = false
            }
            syncEditorFromSelectedSlot()
        }
        .onChange(of: selectedLayer) { _, _ in
            syncEditorFromSelectedSlot()
        }
        .onChange(of: coordinator.onboardBaseLayerBytes) { _, _ in
            if selectedLayer == .base { syncEditorFromSelectedSlot() }
        }
        .onChange(of: coordinator.onboardFnLayerBytes) { _, _ in
            if selectedLayer == .fn { syncEditorFromSelectedSlot() }
        }
        .confirmationDialog(
            "确认将「\(selectedLayer.label)」恢复为出厂默认？",
            isPresented: $confirmFactoryRestore,
            titleVisibility: .visible
        ) {
            Button("恢复「\(selectedLayer.label)」出厂（保留灯效/休眠/宏）", role: .destructive) {
                Task { await coordinator.restoreOnboardKeyLayerToFactory(layer: selectedLayer) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅将只读出厂键位表（\(String(format: "0x%02X", selectedLayer.defaultCommand))）写回当前层（\(String(format: "0x%02X", selectedLayer.writeCommand))），写前自动备份现有 384B；不会清空您的板载灯效、休眠时间或宏。")
        }
    }

    // MARK: - Top Command Bar

    private var toolbarRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                layerSwitcherCluster
                Spacer(minLength: 10)
                toolbarActionCluster
            }
            VStack(alignment: .leading, spacing: 10) {
                layerSwitcherCluster
                HStack {
                    toolbarActionCluster
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var layerSwitcherCluster: some View {
        HStack(spacing: 10) {
            CapsuleSegmentedControl(
                selection: $selectedLayer,
                options: OnboardKeyLayer.allCases.map {
                    CapsuleSegmentOption(value: $0, label: $0.label)
                },
                style: .regular
            )
            layerStatusChip
        }
    }

    @ViewBuilder
    private var layerStatusChip: some View {
        if !modifiedSlots.isEmpty {
            StatusChip(
                text: "\(modifiedSlots.count) 处待写入",
                systemImage: "circle.fill",
                color: .orange,
                filled: true
            )
        } else if hasReadLayer {
            StatusChip(
                text: "已读取",
                systemImage: "checkmark.circle.fill",
                color: .green,
                filled: true
            )
        } else {
            StatusChip(
                text: isOnline ? "未读取" : "设备离线",
                systemImage: isOnline ? "arrow.down.circle" : "bolt.slash",
                color: isOnline ? .secondary : .orange,
                filled: !isOnline
            )
        }
    }

    private var toolbarActionCluster: some View {
        HStack(spacing: 8) {
            Button {
                Task { await coordinator.refreshOnboardKeymap(layer: selectedLayer) }
            } label: {
                Label(coordinator.isReadingOnboardKeymap ? "读取中…" : "从键盘读取", systemImage: "arrow.down.circle")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(!isOnline || isBusy)

            Button {
                Task {
                    await coordinator.commitOnboardKeymapDraft(
                        layer: selectedLayer,
                        autoSyncHostTriggers: autoSyncHostTriggers
                    )
                }
            } label: {
                let count = modifiedSlots.count
                Label(count > 0 ? "写入键盘 (\(count))" : "写入键盘", systemImage: "arrow.up.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(!isOnline || !hasReadLayer || modifiedSlots.isEmpty || isBusy)

            Menu {
                Button {
                    Task { await coordinator.restoreOnboardKeyLayerFromBackup(layer: selectedLayer) }
                } label: {
                    Label("还原最近备份", systemImage: "clock.arrow.circlepath")
                }
                .disabled(!isOnline || !coordinator.hasOnboardLayerBackup(for: selectedLayer) || isBusy)

                Divider()

                Button(role: .destructive) {
                    confirmFactoryRestore = true
                } label: {
                    Label("恢复当前层出厂", systemImage: "arrow.counterclockwise")
                }
                .disabled(!isOnline || isBusy)
            } label: {
                Label("还原与重置", systemImage: "arrow.uturn.backward.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.7)
                    )
            )
            .controlSize(.regular)
            .disabled(!isOnline || isBusy)
        }
    }

    private func actionMessageStrip(_ text: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            if isBusy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "info.circle.fill")
                    .font(.callout)
                    .foregroundStyle(Color.accentColor)
            }
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassTile(isActive: false, cornerRadius: 12)
    }

    // MARK: - Hero Keyboard Canvas (Zero-Jump 2000/760)

    private var heroKeyboardStage: some View {
        let hint: String = {
            if !isOnline {
                return "设备离线：当前展示「\(selectedLayer.label)」默认布局，连接后点击「从键盘读取」即可编辑"
            }
            if !hasReadLayer {
                return "点击右上角「从键盘读取」获取硬件真实键位（草稿编辑不会写 Flash，点击「写入键盘」后统一提交）"
            }
            return "点击任意按键、侧键 M1/M2 或旋钮编辑映射 · 橙色为待写入改动 · 锁标为受保护 Fn"
        }()

        return VStack(spacing: 8) {
            Color.clear
                .aspectRatio(CGFloat(2000.0 / 760.0), contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    if showBoardRealistic {
                        RealisticKeyboardCanvasView(
                            mode: .onboardKeyRemapper,
                            frame: nil,
                            rotaryAngleDegrees: coordinator.rotaryAngleDegrees,
                            triggers: coordinator.configuration.triggers,
                            showsStatusLine: false,
                            statusOverride: hint,
                            onHoverStatusChange: { hoveredStatus = $0 },
                            selectedSlot: selectedSlot,
                            modifiedSlots: Set(modifiedSlots),
                            onSelectSlot: { selectedSlot = $0 }
                        )
                    } else {
                        YogoKeyboardCanvasView(
                            mode: .onboardKeyRemapper,
                            frame: nil,
                            rotaryAngleDegrees: coordinator.rotaryAngleDegrees,
                            triggers: coordinator.configuration.triggers,
                            showsStatusLine: false,
                            statusOverride: hint,
                            onHoverStatusChange: { hoveredStatus = $0 },
                            selectedSlot: selectedSlot,
                            keycapLabelOverrides: keycapLabelOverrides,
                            modifiedSlots: Set(modifiedSlots),
                            protectedSlots: protectedSlots,
                            onSelectSlot: { selectedSlot = $0 }
                        )
                    }
                }

            HStack(alignment: .center, spacing: 10) {
                Image(systemName: showBoardRealistic ? "camera.metering.matrix" : "keyboard")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(hoveredStatus ?? hint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                CapsuleSegmentedControl(
                    selection: Binding<Bool>(
                        get: { showBoardRealistic },
                        set: { newValue in
                            hoveredStatus = nil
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
            .frame(minHeight: 26)
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Full-Width Primary Slot Editor Card

    private var slotEditorCard: some View {
        let info = OnboardKeySlotCatalog.info(forSlot: selectedSlot)
        let isProtected = OnboardKeySlotCatalog.isProtectedFnSlot(selectedSlot)
        let editingBlocked = isProtected && !allowEditProtectedFn
        let factoryCode = OnboardKeySlotCatalog.keyCode(
            at: selectedSlot,
            in: coordinator.defaultOnboardLayerBytes(for: selectedLayer)
        )
        let currentCode = coordinator.currentOnboardLayerBytes(for: selectedLayer).flatMap {
            OnboardKeySlotCatalog.keyCode(at: selectedSlot, in: $0)
        }
        let draftCode = OnboardKeySlotCatalog.keyCode(at: selectedSlot, in: draftBytes)
        let isModified = modifiedSlots.contains(selectedSlot)
        let control = (selectedLayer == .base) ? info?.control : nil
        let activeHostTrigger = control.flatMap { ctrl in
            coordinator.configuration.triggers.first(where: { $0.control == ctrl })?.trigger
        }
        let replacingMacro = (currentCode?.isMacroBinding == true) && (draftCode?.isMacroBinding == false)

        return SectionCard("当前槽位键位编辑", systemImage: "square.and.pencil") {
            HStack(spacing: 8) {
                StatusChip(text: "槽 #\(selectedSlot)", color: .accentColor, filled: false)
                if isModified {
                    Button {
                        coordinator.revertOnboardDraftKey(layer: selectedLayer, slot: selectedSlot)
                    } label: {
                        Label("撤销此键", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                slotHeaderSummary(
                    title: info?.displayName ?? "槽 #\(selectedSlot)",
                    categoryText: control != nil ? "侧键 · 旋钮控件" : (isProtected ? "受保护系统键" : "主键区"),
                    factoryCode: factoryCode,
                    currentCode: currentCode,
                    draftCode: draftCode,
                    isModified: isModified
                )

                if isProtected {
                    noticeBanner(
                        systemImage: "lock.shield.fill",
                        color: .orange,
                        text: "槽 #90 为系统 Fn 层切换键，误改后可能无法使用 Fn 组合功能。如确需调整请先开启右侧开关。"
                    ) {
                        Toggle("允许修改", isOn: $allowEditProtectedFn)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }

                if let control {
                    hardwareControlInterceptionBanner(
                        control: control,
                        slotName: info?.displayName ?? "该控件",
                        activeHostTrigger: activeHostTrigger
                    )
                }

                if replacingMacro, let orig = currentCode, let next = draftCode {
                    noticeBanner(
                        systemImage: "exclamationmark.triangle.fill",
                        color: .orange,
                        text: "该按键当前绑定板载宏「\(orig.displayTitle)」，写入后将被替换为「\(next.displayTitle)」（不会删除键盘宏区数据，可随时重新绑回）。"
                    ) { EmptyView() }
                }

                CapsuleSegmentedControl(
                    selection: $editorTab,
                    options: MappingEditorTab.allCases.map {
                        CapsuleSegmentOption(value: $0, label: $0.label)
                    },
                    style: .regular,
                    expandsToFill: true
                )
                .disabled(editingBlocked)

                Group {
                    switch editorTab {
                    case .standard:
                        standardEditorBody(control: control)
                    case .consumer:
                        consumerEditorBody
                    case .fire:
                        fireKeyEditorBody
                    case .macro:
                        macroBindingEditorBody
                    case .reset:
                        resetSlotEditorBody
                    }
                }
                .disabled(editingBlocked)
                .opacity(editingBlocked ? 0.55 : 1.0)
            }
        }
    }

    private func slotHeaderSummary(
        title: String,
        categoryText: String,
        factoryCode: OnboardKeyCode?,
        currentCode: OnboardKeyCode?,
        draftCode: OnboardKeyCode?,
        isModified: Bool
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                slotTitleBlock(title: title, categoryText: categoryText)
                Spacer(minLength: 12)
                comparisonBadges(
                    factoryText: factoryCode?.displayTitle ?? "未知",
                    currentText: currentCode?.displayTitle ?? "未读取",
                    draftText: draftCode?.displayTitle ?? "未知",
                    isModified: isModified
                )
            }
            VStack(alignment: .leading, spacing: 10) {
                slotTitleBlock(title: title, categoryText: categoryText)
                comparisonBadges(
                    factoryText: factoryCode?.displayTitle ?? "未知",
                    currentText: currentCode?.displayTitle ?? "未读取",
                    draftText: draftCode?.displayTitle ?? "未知",
                    isModified: isModified
                )
            }
        }
    }

    private func slotTitleBlock(title: String, categoryText: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.title3.weight(.semibold))
                .lineLimit(1)
            StatusChip(text: categoryText, color: .secondary, filled: false)
        }
    }

    private func comparisonBadges(
        factoryText: String,
        currentText: String,
        draftText: String,
        isModified: Bool
    ) -> some View {
        HStack(spacing: 8) {
            comparisonPill(label: "出厂", value: factoryText, accent: .secondary, highlighted: false)
            comparisonPill(label: "板载", value: currentText, accent: .secondary, highlighted: false)
            comparisonPill(label: "草稿", value: draftText, accent: isModified ? .orange : .accentColor, highlighted: isModified)
        }
    }

    private func comparisonPill(label: String, value: String, accent: Color, highlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(highlighted ? accent : .primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(highlighted ? accent.opacity(0.14) : Color.primary.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(highlighted ? accent.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 0.8)
                )
        )
    }

    private func hardwareControlInterceptionBanner(
        control: KeyboardControl,
        slotName: String,
        activeHostTrigger: ActionTrigger?
    ) -> some View {
        let isLegacy = activeHostTrigger?.isLegacyNumpadTrigger == true
        let accent: Color = activeHostTrigger == nil ? .accentColor : (isLegacy ? .orange : .blue)
        let titleText: String = {
            guard let trigger = activeHostTrigger else {
                return "「\(slotName)」尚未绑定 YogoPulse 主机动作劫持。写入无字符输出的 F16–F20（或其他独立功能键）后，勾选右侧开关可自动完成绑定。"
            }
            if isLegacy {
                return "「\(slotName)」当前已绑定主机动作劫持（旧版小键盘「\(trigger.label)」）。推荐改为下方的 F16–F20，写入后自动无缝更新劫持键位，免手动重新学习。"
            }
            return "「\(slotName)」当前已绑定主机动作劫持（「\(trigger.label)」）。若直接修改为其他独立功能键，写入后会自动同步更新劫持；若改为多媒体/组合键，原主机动作将自动解除。"
        }()

        return noticeBanner(
            systemImage: activeHostTrigger == nil ? "sparkles" : "link.circle.fill",
            color: accent,
            text: titleText
        ) {
            Toggle("写入后自动同步主机触发键（免手动学习）", isOn: $autoSyncHostTriggers)
                .toggleStyle(.switch)
                .controlSize(.small)
                .fixedSize()
        }
        .id("ctrl-banner-\(selectedSlot)")
    }

    private func noticeBanner<Trailing: View>(
        systemImage: String,
        color: Color,
        text: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: systemImage)
                    .font(.callout)
                    .foregroundStyle(color)
                Text(text)
                    .font(.callout)
                    .lineSpacing(3)
                    .foregroundStyle(.primary.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                trailing()
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: systemImage)
                        .font(.callout)
                        .foregroundStyle(color)
                        .padding(.top, 2)
                    Text(text)
                        .font(.callout)
                        .lineSpacing(3)
                        .foregroundStyle(.primary.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                }
                trailing()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(color.opacity(0.11))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(color.opacity(0.28), lineWidth: 0.8)
                )
        )
    }

    private func standardEditorBody(control: KeyboardControl?) -> some View {
        let recommendedSlotUsage: UInt8? = control.flatMap { ctrl in
            OnboardRemapSlot.allCases.first(where: { $0.control == ctrl }).map { UInt8($0.recommendedUsage) }
        }
        let currentDraftCode = OnboardKeySlotCatalog.keyCode(at: selectedSlot, in: draftBytes)

        return VStack(alignment: .leading, spacing: 14) {
            if control != nil {
                HStack(spacing: 10) {
                    Text("推荐触发键")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    FlowLayout(spacing: 8, lineSpacing: 6) {
                        ForEach(Self.recommendedControlUsages, id: \.usage) { item in
                            let isSelected = currentDraftCode == .standard(modifiers: [], usage: item.usage)
                            let isDefaultForSlot = recommendedSlotUsage == item.usage
                            let action = {
                                coordinator.setOnboardDraftKey(
                                    layer: selectedLayer,
                                    slot: selectedSlot,
                                    keyCode: .standard(modifiers: [], usage: item.usage)
                                )
                                selectedSpecialUsage = item.usage
                            }
                            let label = HStack(spacing: 4) {
                                Text(item.label)
                                    .font(.callout.monospaced().weight(.semibold))
                                if isDefaultForSlot {
                                    Text("默认")
                                        .font(.caption2)
                                        .opacity(isSelected ? 0.92 : 0.72)
                                }
                            }
                            if isSelected {
                                Button(action: action) { label }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.regular)
                            } else {
                                Button(action: action) { label }
                                    .buttonStyle(.bordered)
                                    .tint(isDefaultForSlot ? Color.accentColor.opacity(0.8) : .secondary)
                                    .controlSize(.regular)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    recorderCluster
                    Spacer(minLength: 8)
                    presetAndApplyCluster
                }
                VStack(alignment: .leading, spacing: 10) {
                    recorderCluster
                    presetAndApplyCluster
                }
            }

            Divider().opacity(0.28)

            HStack(spacing: 12) {
                Text("特殊 / 功能键")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("特殊或功能键", selection: $selectedSpecialUsage) {
                    ForEach(Self.specialUsageGroups) { group in
                        Section(group.title) {
                            ForEach(group.usages, id: \.self) { usage in
                                Text(MacKeyCodeCatalog.hidUsageLabel(for: usage)).tag(usage)
                            }
                        }
                    }
                }
                .labelsHidden()
                .controlSize(.regular)
                .frame(maxWidth: 260)

                Button("设为该键") {
                    coordinator.setOnboardDraftKey(
                        layer: selectedLayer,
                        slot: selectedSlot,
                        keyCode: .standard(modifiers: OnboardHIDModifiers(rawValue: 0), usage: selectedSpecialUsage)
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Spacer(minLength: 0)
            }

            Text("提示：组合键通过标准 HID `0x10` 三元组直绑（例如 ⌃⇧⌘4 = `10 0B 21`）；所有编辑仅更新本地草稿，确认后点击右上角「写入键盘」一次性提交。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var recorderCluster: some View {
        HStack(spacing: 8) {
            ShortcutRecorderField(
                keyCode: $recorderKeyCode,
                modifiers: $recorderModifiers,
                includeModifiersInDisplay: true
            )
            .frame(minWidth: 200, maxWidth: 280)

            ForEach([
                (label: "⌃", mod: ActionModifier.control),
                (label: "⌥", mod: ActionModifier.option),
                (label: "⇧", mod: ActionModifier.shift),
                (label: "⌘", mod: ActionModifier.command)
            ], id: \.label) { item in
                let on = recorderModifiers.contains(item.mod)
                Toggle(item.label, isOn: Binding(
                    get: { on },
                    set: { enabled in
                        if enabled {
                            recorderModifiers.insert(item.mod)
                        } else {
                            recorderModifiers.remove(item.mod)
                        }
                    }
                ))
                .toggleStyle(.button)
                .controlSize(.regular)
            }
        }
    }

    private var presetAndApplyCluster: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(ShortcutPresetCategory.allCases) { category in
                    Menu(category.title) {
                        ForEach(ShortcutPresetCatalog.presets(in: category)) { preset in
                            Button("\(preset.title)（\(preset.shortcutText)）") {
                                recorderKeyCode = preset.keyCode
                                recorderModifiers = preset.modifiers
                                applyRecordedShortcut()
                            }
                        }
                    }
                }
            } label: {
                Label("常用预设", systemImage: "list.bullet")
            }
            .fixedSize()
            .controlSize(.regular)

            Button("应用到草稿") {
                applyRecordedShortcut()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
        }
    }

    private var consumerEditorBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("多媒体 / 办公键")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("多媒体与办公键", selection: $selectedConsumerUsage) {
                    ForEach(OnboardConsumerCategory.allCases) { category in
                        Section(category.title) {
                            ForEach(OnboardConsumerKeyCatalog.items(in: category)) { item in
                                Text(item.title).tag(item.usage)
                            }
                        }
                    }
                }
                .labelsHidden()
                .controlSize(.regular)
                .frame(maxWidth: 280)

                Button("应用到草稿") {
                    coordinator.setOnboardDraftKey(
                        layer: selectedLayer,
                        slot: selectedSlot,
                        keyCode: .consumer(usage: selectedConsumerUsage)
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

                Spacer(minLength: 0)
            }

            Text("Consumer Control 编码为 `30 <lo> <hi>`，支持系统音量、播放控制、屏幕亮度与常用办公键。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var fireKeyEditorBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("连发间隔")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 72, alignment: .leading)
                Slider(value: $fireInterval, in: 1...255, step: 1)
                    .frame(maxWidth: 320)
                Text("\(Int(fireInterval))")
                    .font(.callout.monospacedDigit().weight(.medium))
                    .frame(width: 40, alignment: .trailing)
                Spacer(minLength: 0)
            }

            Toggle("按住持续连发（count = 0xFF）", isOn: $fireHoldRepeat)
                .toggleStyle(.switch)
                .controlSize(.regular)

            if !fireHoldRepeat {
                HStack(spacing: 12) {
                    Text("触发次数")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .leading)
                    Slider(value: $fireCount, in: 1...254, step: 1)
                        .frame(maxWidth: 320)
                    Text("\(Int(fireCount))")
                        .font(.callout.monospacedDigit().weight(.medium))
                        .frame(width: 40, alignment: .trailing)
                    Spacer(minLength: 0)
                }
            }

            HStack {
                Button("应用火力键到草稿") {
                    let countByte: UInt8 = fireHoldRepeat ? 0xFF : UInt8(max(1, min(254, Int(fireCount))))
                    coordinator.setOnboardDraftKey(
                        layer: selectedLayer,
                        slot: selectedSlot,
                        keyCode: .fireKey(interval: UInt8(max(1, min(255, Int(fireInterval)))), count: countByte)
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                Spacer(minLength: 0)
            }

            Text("编码为 `70 <interval> <count>`；建议在 L3 先用备用键核对间隔单位与触发手感。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var macroBindingEditorBody: some View {
        let macros = coordinator.onboardMacroLibrary?.macros ?? []
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("目标宏")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("板载宏", selection: $selectedMacroIndex) {
                    if macros.isEmpty {
                        Text("宏 #1（索引 0）").tag(0)
                    } else {
                        ForEach(macros) { macro in
                            Text("宏 #\(macro.index + 1)（\(macro.actions.count) 步）").tag(macro.index)
                        }
                    }
                }
                .labelsHidden()
                .controlSize(.regular)
                .frame(maxWidth: 240)

                Toggle("重复次数模式", isOn: $macroUseRepeatMode)
                    .toggleStyle(.switch)
                    .controlSize(.regular)

                Spacer(minLength: 0)
            }

            if macroUseRepeatMode {
                HStack(spacing: 12) {
                    Text("重复次数")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .leading)
                    Slider(value: $macroRepeatCount, in: 1...255, step: 1)
                        .frame(maxWidth: 320)
                    Text("\(Int(macroRepeatCount))")
                        .font(.callout.monospacedDigit().weight(.medium))
                        .frame(width: 40, alignment: .trailing)
                    Spacer(minLength: 0)
                }
            }

            HStack {
                Button("绑定该宏到草稿") {
                    let code: OnboardKeyCode = macroUseRepeatMode
                        ? .macroRepeat(index: UInt8(selectedMacroIndex), count: UInt8(max(1, min(255, Int(macroRepeatCount)))))
                        : .macro(index: UInt8(selectedMacroIndex), mode: 0)
                    coordinator.setOnboardDraftKey(layer: selectedLayer, slot: selectedSlot, keyCode: code)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                Spacer(minLength: 0)
            }

            Text("当前支持将任意槽位绑定到键盘中已有的宏（完整宏录制与 `0x2D` 写入将于后续版本提供）。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var resetSlotEditorBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlowLayout(spacing: 10, lineSpacing: 8) {
                Button("撤销该键草稿") {
                    coordinator.revertOnboardDraftKey(layer: selectedLayer, slot: selectedSlot)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(!modifiedSlots.contains(selectedSlot))

                Button("恢复该键出厂默认") {
                    coordinator.resetOnboardDraftKeyToFactory(layer: selectedLayer, slot: selectedSlot)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

                Button("设为禁用（00 00 00）") {
                    coordinator.setOnboardDraftKey(layer: selectedLayer, slot: selectedSlot, keyCode: .disabled)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }

            Text("以上操作仅修改本地草稿，不会立即写 Flash；确认无误后请点击右上角「写入键盘」。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Bottom Left Card: Changes & Safety Checks

    private var changesAndSafetyCard: some View {
        SectionCard("改动清单与安全检查", systemImage: "checkmark.shield") {
            if !modifiedSlots.isEmpty {
                Button("清空草稿") {
                    coordinator.discardOnboardDraft(layer: selectedLayer)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                if !conflicts.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(conflicts) { conflict in
                            let color: Color = conflict.isWarning ? .orange : .teal
                            let icon = conflict.isWarning ? "exclamationmark.triangle.fill" : "arrow.triangle.2.circlepath.circle.fill"
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: icon)
                                    .font(.callout)
                                    .foregroundStyle(color)
                                    .padding(.top, 1)
                                Text(conflict.message)
                                    .font(.callout)
                                    .lineSpacing(3)
                                    .foregroundStyle(color)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(color.opacity(0.12))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(color.opacity(0.30), lineWidth: 0.8)
                                    )
                            )
                        }
                    }
                }

                if modifiedSlots.isEmpty {
                    Text(hasReadLayer
                         ? "当前「\(selectedLayer.label)」无待写入改动。固件 1.26 每个 `0x1B/0x1D` 写包均会落盘保存，因此仅在点击「写入键盘」时一次性提交。"
                         : "尚未读取板载键位。点击右上角「从键盘读取」后即可安全编辑并校验差异。")
                        .font(.callout)
                        .lineSpacing(3)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 8) {
                        ForEach(modifiedSlots, id: \.self) { slot in
                            let slotInfo = OnboardKeySlotCatalog.info(forSlot: slot)
                            let orig = coordinator.currentOnboardLayerBytes(for: selectedLayer).flatMap {
                                OnboardKeySlotCatalog.keyCode(at: slot, in: $0)
                            }
                            let next = OnboardKeySlotCatalog.keyCode(at: slot, in: draftBytes)
                            let isSelected = selectedSlot == slot

                            HStack(alignment: .center, spacing: 10) {
                                Button {
                                    selectedSlot = slot
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(slotInfo?.displayName ?? "槽 #\(slot)")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text("\(orig?.shortCapLabel ?? "?")  →  \(next?.shortCapLabel ?? "?")")
                                            .font(.callout.monospaced())
                                            .foregroundStyle(isSelected ? Color.primary : .secondary)
                                            .lineLimit(1)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Spacer(minLength: 6)

                                Button {
                                    coordinator.revertOnboardDraftKey(layer: selectedLayer, slot: slot)
                                } label: {
                                    Image(systemName: "arrow.uturn.backward")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("撤销此槽位改动")
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(
                                                isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.10),
                                                lineWidth: 0.9
                                            )
                                    )
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: - Bottom Right Card: Read-Only Macro Preview

    private var macroPreviewCard: some View {
        SectionCard("板载宏只读预览（0x2C）", systemImage: "text.badge.checkmark") {
            if let lib = coordinator.onboardMacroLibrary {
                StatusChip(text: "\(lib.totalBytes) / \(OnboardMacroLibrary.maxCapacityBytes) B", color: .secondary)
            }
        } content: {
            if let err = coordinator.onboardMacroParseError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                    Text("宏解析异常（已拒绝当作空宏库）：\(err)")
                        .font(.callout)
                        .lineSpacing(3)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.orange.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.orange.opacity(0.30), lineWidth: 0.8)
                        )
                )
            } else if let lib = coordinator.onboardMacroLibrary {
                if lib.macros.isEmpty {
                    Text("当前板载未存放宏（\(lib.totalBytes) B）。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(lib.macros) { macro in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("宏 #\(macro.index + 1)")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer(minLength: 8)
                                    Text("\(macro.actions.count) 步 · offset \(macro.offset)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Text(macro.summaryText)
                                    .font(.callout.monospaced())
                                    .lineSpacing(3)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8)
                                    )
                            )
                        }
                    }
                }
            } else {
                Text("点击「从键盘读取」后可只读解析键盘内已有宏。当前版本暂为只读预览，录制与 `0x2D` 写入将于后续版本提供。")
                    .font(.callout)
                    .lineSpacing(3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Helpers

    private func applyRecordedShortcut() {
        guard let usage = MacKeyCodeCatalog.hidUsage(forKeyCode: recorderKeyCode) else {
            return
        }
        let mods = OnboardHIDModifiers(actionModifiers: recorderModifiers)
        coordinator.setOnboardDraftKey(
            layer: selectedLayer,
            slot: selectedSlot,
            keyCode: .standard(modifiers: mods, usage: usage)
        )
    }

    private func syncEditorFromSelectedSlot() {
        guard let code = OnboardKeySlotCatalog.keyCode(at: selectedSlot, in: draftBytes) else { return }
        switch code {
        case .standard(let mods, let usage):
            editorTab = .standard
            recorderModifiers = mods.actionModifiers
            if let keyCode = MacKeyCodeCatalog.keyCode(forHIDUsage: usage) {
                recorderKeyCode = keyCode
            }
            if MacKeyCodeCatalog.selectableSpecialHIDUsages.contains(usage) {
                selectedSpecialUsage = usage
            }
        case .consumer(let usage):
            editorTab = .consumer
            selectedConsumerUsage = usage
        case .fireKey(let interval, let count):
            editorTab = .fire
            fireInterval = Double(max(1, interval))
            if count == 0xFF {
                fireHoldRepeat = true
            } else {
                fireHoldRepeat = false
                fireCount = Double(max(1, min(254, Int(count))))
            }
        case .macro(let index, _):
            editorTab = .macro
            selectedMacroIndex = Int(index)
            macroUseRepeatMode = false
        case .macroRepeat(let index, let count):
            editorTab = .macro
            selectedMacroIndex = Int(index)
            macroUseRepeatMode = true
            macroRepeatCount = Double(max(1, count))
        case .disabled:
            editorTab = .reset
        case .vendor, .raw:
            break
        }
    }
}
