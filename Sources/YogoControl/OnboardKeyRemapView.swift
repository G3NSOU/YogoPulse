import SwiftUI
import YogoCore
import YogoHID

/// Native macOS onboard key remapping workbench for ATK YOGO 75 PRO (`1.26`).
/// - Automatically reads hardware keymap into session cache on open and clears cache on leave.
/// - Standard/combo/preset/special/consumer edits sync directly into the local draft (one click to commit via「写入键盘」).
/// - Fire key and macro bindings write directly to the selected slot with backup & read-back verification.
/// - Toolbar「还原」restores to the exact configuration captured when entering this page.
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

    private static let allSpecialUsages: Set<UInt8> = Set(specialUsageGroups.flatMap(\.usages))

    private static let recommendedControlUsages: [(usage: UInt8, label: String)] = [
        (0x6B, "F16"),
        (0x6C, "F17"),
        (0x6D, "F18"),
        (0x6E, "F19"),
        (0x6F, "F20")
    ]

    private static let quickConsumerItems: [(usage: UInt16, label: String)] = [
        (0x00E9, "音量+"),
        (0x00EA, "音量-"),
        (0x00E2, "静音"),
        (0x00CD, "播放/暂停"),
        (0x00B6, "上一曲"),
        (0x00B5, "下一曲")
    ]

    private static let presetByID: [String: ShortcutPreset] = Dictionary(
        uniqueKeysWithValues: ShortcutPresetCatalog.all.map { ($0.id, $0) }
    )

    let coordinator: AppCoordinator

    @State private var selectedLayer: OnboardKeyLayer = .base
    @State private var selectedSlot: Int = 13 // PrtSc
    @State private var showBoardRealistic = false
    @State private var cachedKeycapLabelOverrides: [Int: String] = [:]
    @State private var allowEditProtectedFn = false
    @State private var autoSyncHostTriggers = true
    @State private var isSyncingEditor = false

    // Editor controls
    @State private var editorTab: MappingEditorTab = .standard
    @State private var recorderKeyCode: UInt16 = 21 // 4
    @State private var recorderModifiers: Set<ActionModifier> = []
    @State private var selectedSpecialUsage: UInt8? = nil // nil = 未启用
    @State private var slotSelectedPresetIDs: [Int: String] = [:]
    @State private var selectedConsumerUsage: UInt16? = nil // nil = 未选择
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

    private var protectedSlots: Set<Int> {
        [OnboardKeySlotCatalog.protectedFnSlot]
    }

    private var isBusy: Bool {
        coordinator.isReadingOnboardKeymap || coordinator.isWritingOnboardKeymap
    }

    private var selectedPreset: ShortcutPreset? {
        slotSelectedPresetIDs[selectedSlot].flatMap { Self.presetByID[$0] }
    }

    var body: some View {
        ConsolePage(spacing: 16) {
            toolbarRow
            if let message = coordinator.onboardKeymapActionMessage, !message.isEmpty {
                actionMessageStrip(message)
            }
            heroKeyboardStage
            slotEditorCard
            if editorTab == .macro {
                AdaptiveColumnsLayout(minColumnWidth: 380, maxColumns: 2, spacing: 16) {
                    changesAndSafetyCard
                    macroPreviewCard
                }
            } else {
                changesAndSafetyCard
            }
        }
        .task {
            rebuildKeycapLabelOverrides()
            syncEditorFromSelectedSlot()
            if let jumpIdx = coordinator.pendingRemapJumpMacroIndex {
                selectedMacroIndex = jumpIdx
                editorTab = .macro
                coordinator.pendingRemapJumpMacroIndex = nil
            }
            if isOnline && !hasReadLayer && !isBusy {
                await coordinator.refreshOnboardKeymap(layer: selectedLayer)
            }
        }
        .onChange(of: coordinator.pendingRemapJumpMacroIndex) { _, jumpIdx in
            guard let jumpIdx else { return }
            selectedMacroIndex = jumpIdx
            editorTab = .macro
            coordinator.pendingRemapJumpMacroIndex = nil
        }
        .onDisappear {
            coordinator.clearOnboardRemapSessionCache()
            slotSelectedPresetIDs.removeAll()
        }
        .onChange(of: selectedSlot) { _, _ in
            if selectedSlot != OnboardKeySlotCatalog.protectedFnSlot {
                allowEditProtectedFn = false
            }
            syncEditorFromSelectedSlot()
        }
        .onChange(of: selectedLayer) { _, newLayer in
            rebuildKeycapLabelOverrides()
            syncEditorFromSelectedSlot()
            if isOnline && coordinator.currentOnboardLayerBytes(for: newLayer) == nil && !isBusy {
                Task { await coordinator.refreshOnboardKeymap(layer: newLayer) }
            }
        }
        .onChange(of: coordinator.availableTransports) { _, transports in
            if transports.contains(coordinator.selectedTransport) && !hasReadLayer && !isBusy {
                Task { await coordinator.refreshOnboardKeymap(layer: selectedLayer) }
            }
        }
        .onChange(of: coordinator.onboardBaseLayerBytes) { _, _ in
            if selectedLayer == .base {
                rebuildKeycapLabelOverrides()
                syncEditorFromSelectedSlot()
            }
        }
        .onChange(of: coordinator.onboardFnLayerBytes) { _, _ in
            if selectedLayer == .fn {
                rebuildKeycapLabelOverrides()
                syncEditorFromSelectedSlot()
            }
        }
        .onChange(of: coordinator.onboardBaseDraftBytes) { _, _ in
            if selectedLayer == .base {
                rebuildKeycapLabelOverrides()
            }
        }
        .onChange(of: coordinator.onboardFnDraftBytes) { _, _ in
            if selectedLayer == .fn {
                rebuildKeycapLabelOverrides()
            }
        }
    }

    // MARK: - Top Command Bar

    private var toolbarRow: some View {
        HStack(spacing: 12) {
            layerSwitcherCluster
            Spacer(minLength: 10)
            toolbarActionCluster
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
        if coordinator.isReadingOnboardKeymap {
            StatusChip(text: "读取中…", systemImage: "arrow.triangle.2.circlepath", color: .accentColor, filled: true)
        } else if !modifiedSlots.isEmpty {
            StatusChip(
                text: "\(modifiedSlots.count) 处待写入",
                systemImage: "circle.fill",
                color: .orange,
                filled: true
            )
        } else if hasReadLayer {
            StatusChip(
                text: "已同步",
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
                Label(coordinator.isReadingOnboardKeymap ? "刷新中…" : "刷新", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(!isOnline || isBusy)
            .help("从键盘重新读取当前层配置与宏预览")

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

            Button {
                Task {
                    await coordinator.restoreOnboardKeyLayerToSessionEntry(
                        layer: selectedLayer,
                        autoSyncHostTriggers: autoSyncHostTriggers
                    )
                }
            } label: {
                Label("还原", systemImage: "arrow.uturn.backward.circle")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(!coordinator.canRestoreOnboardLayerToSessionEntry(for: selectedLayer) || isBusy)
            .help("还原为刚进入「板载改键」页面时读取的配置")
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
                return "设备离线：当前展示「\(selectedLayer.label)」默认布局，连接后将自动读取键盘配置"
            }
            if !hasReadLayer {
                return coordinator.isReadingOnboardKeymap
                    ? "正在读取「\(selectedLayer.label)」当前配置…"
                    : "等待读取「\(selectedLayer.label)」配置，也可点击右上角「刷新」重试"
            }
            return "点击任意按键、侧键 M1/M2 或旋钮即可实时编辑 · 橙色为待写入改动 · 锁标为受保护 Fn"
        }()

        return OnboardRemapKeyboardStage(
            showBoardRealistic: $showBoardRealistic,
            hint: hint,
            rotaryAngleDegrees: coordinator.rotaryAngleDegrees,
            triggers: coordinator.configuration.triggers,
            selectedSlot: selectedSlot,
            keycapLabelOverrides: cachedKeycapLabelOverrides,
            modifiedSlots: Set(modifiedSlots),
            protectedSlots: protectedSlots,
            onSelectSlot: { selectedSlot = $0 }
        )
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
                        syncEditorFromSelectedSlot()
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
                        fireKeyEditorBody(editingBlocked: editingBlocked)
                    case .macro:
                        macroBindingEditorBody(editingBlocked: editingBlocked)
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
        let accent: Color = activeHostTrigger == nil ? .accentColor : .blue
        let titleText: String = {
            if activeHostTrigger != nil {
                return "当前按键已绑定主机动作劫持。修改为其他独立按键，写入后会同步更新劫持配置；若修改为多媒体/组合键，劫持动作将失效。"
            }
            return "「\(slotName)」尚未绑定主机动作劫持。修改为 F16–F20 等独立功能键，写入后可自动同步绑定主机劫持。"
        }()

        return noticeBanner(
            systemImage: activeHostTrigger == nil ? "sparkles" : "link.circle.fill",
            color: accent,
            text: titleText
        ) {
            Toggle("写入后自动同步主机触发键", isOn: $autoSyncHostTriggers)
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

    // MARK: - Tab 1: Standard / Combo (Instant Draft Sync)

    private func standardEditorBody(control: KeyboardControl?) -> some View {
        let recommendedSlotUsage: UInt8? = control.flatMap { ctrl in
            OnboardRemapSlot.allCases.first(where: { $0.control == ctrl }).map { UInt8($0.recommendedUsage) }
        }
        let currentDraftCode = OnboardKeySlotCatalog.keyCode(at: selectedSlot, in: draftBytes)

        return VStack(alignment: .leading, spacing: 14) {
            if control != nil {
                HStack(alignment: .center, spacing: 12) {
                    formLabel("推荐触发键")
                    FlowLayout(spacing: 8, lineSpacing: 6) {
                        ForEach(Self.recommendedControlUsages, id: \.usage) { item in
                            let isSelected = currentDraftCode == .standard(modifiers: [], usage: item.usage)
                            let isDefaultForSlot = recommendedSlotUsage == item.usage
                            let action = {
                                applySpecialUsage(item.usage)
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

            // Row 1: Direct Key / Combo Recorder + Modifiers
            HStack(alignment: .center, spacing: 12) {
                formLabel("按键与组合")
                ShortcutRecorderField(
                    keyCode: $recorderKeyCode,
                    modifiers: $recorderModifiers,
                    includeModifiersInDisplay: true,
                    onCaptured: { capturedCode, capturedMods in
                        guard !isSyncingEditor else { return }
                        selectedSpecialUsage = nil
                        updateMatchedPresetID(keyCode: capturedCode, modifiers: capturedMods)
                        applyRecordedShortcut(keyCode: capturedCode, modifiers: capturedMods)
                    }
                )
                .frame(minWidth: 200, maxWidth: 320)

                HStack(spacing: 6) {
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
                                guard !isSyncingEditor else { return }
                                if enabled {
                                    recorderModifiers.insert(item.mod)
                                } else {
                                    recorderModifiers.remove(item.mod)
                                }
                                selectedSpecialUsage = nil
                                updateMatchedPresetID(keyCode: recorderKeyCode, modifiers: recorderModifiers)
                                applyRecordedShortcut(keyCode: recorderKeyCode, modifiers: recorderModifiers)
                            }
                        ))
                        .toggleStyle(.button)
                        .controlSize(.regular)
                    }
                }
                Spacer(minLength: 0)
            }

            Divider().opacity(0.24)

            // Row 2: Single-copy Preset & Special/Function Key Pickers (avoids ViewThatFits double Menu construction)
            FlowLayout(spacing: 20, lineSpacing: 12) {
                PresetPickerRow(
                    selectedPresetID: slotSelectedPresetIDs[selectedSlot],
                    selectedPreset: selectedPreset,
                    onClear: { slotSelectedPresetIDs.removeValue(forKey: selectedSlot) },
                    onSelect: { applyPreset($0) }
                )
                SpecialUsagePickerRow(
                    selectedSpecialUsage: Binding<UInt8?>(
                        get: { selectedSpecialUsage },
                        set: { newValue in
                            guard !isSyncingEditor else { return }
                            guard let usage = newValue else {
                                selectedSpecialUsage = nil
                                return
                            }
                            applySpecialUsage(usage)
                        }
                    ),
                    groups: Self.specialUsageGroups
                )
            }

            Text("提示：任意键位、修饰键、常用预设与特殊键调整都会立即更新草稿与上方键盘预览，确认无误后点击右上角「写入键盘」一次性提交。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func formLabel(_ text: String) -> some View {
        Text(text)
            .font(.callout.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(width: 88, alignment: .leading)
    }

    // MARK: - Tab 2: Consumer / Media (Instant Draft Sync)

    private var consumerEditorBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                formLabel("快捷媒体键")
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    ForEach(Self.quickConsumerItems, id: \.usage) { item in
                        let isSelected = selectedConsumerUsage == item.usage
                        let action = {
                            applyConsumerUsage(item.usage)
                        }
                        if isSelected {
                            Button(item.label, action: action)
                                .buttonStyle(.borderedProminent)
                                .controlSize(.regular)
                        } else {
                            Button(item.label, action: action)
                                .buttonStyle(.bordered)
                                .controlSize(.regular)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(alignment: .center, spacing: 12) {
                formLabel("全部选项")
                Picker("多媒体与办公键", selection: Binding<UInt16?>(
                    get: { selectedConsumerUsage },
                    set: { newValue in
                        guard !isSyncingEditor else { return }
                        guard let usage = newValue else {
                            selectedConsumerUsage = nil
                            return
                        }
                        applyConsumerUsage(usage)
                    }
                )) {
                    Text("未选择").tag(Optional<UInt16>.none)
                    Divider()
                    ForEach(OnboardConsumerCategory.allCases) { category in
                        Section(category.title) {
                            ForEach(OnboardConsumerKeyCatalog.items(in: category)) { item in
                                Text(item.title).tag(Optional(item.usage))
                            }
                        }
                    }
                }
                .labelsHidden()
                .controlSize(.regular)
                .frame(maxWidth: 280)

                Spacer(minLength: 0)
            }

            Text("点选上方任意项即可实时更新草稿（编码 `30 <lo> <hi>`），确认后点击右上角「写入键盘」提交。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Tab 3: Fire Key (Direct Write + Smooth Single-Line Sliders)

    private func fireKeyEditorBody(editingBlocked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                formLabel("连发间隔")
                smoothSingleLineSlider(value: $fireInterval, range: 1...255)
                Text("\(Int(fireInterval))")
                    .font(.callout.monospacedDigit().weight(.medium))
                    .frame(width: 42, alignment: .trailing)
                Spacer(minLength: 0)
            }

            HStack(spacing: 12) {
                formLabel("连发模式")
                Toggle("按住持续连发（count = 0xFF）", isOn: $fireHoldRepeat)
                    .toggleStyle(.switch)
                    .controlSize(.regular)
                Spacer(minLength: 0)
            }

            if !fireHoldRepeat {
                HStack(spacing: 12) {
                    formLabel("触发次数")
                    smoothSingleLineSlider(value: $fireCount, range: 1...254)
                    Text("\(Int(fireCount))")
                        .font(.callout.monospacedDigit().weight(.medium))
                        .frame(width: 42, alignment: .trailing)
                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 10) {
                Button {
                    let countByte: UInt8 = fireHoldRepeat ? 0xFF : UInt8(max(1, min(254, Int(fireCount))))
                    let keyCode = OnboardKeyCode.fireKey(
                        interval: UInt8(max(1, min(255, Int(fireInterval)))),
                        count: countByte
                    )
                    Task {
                        await coordinator.writeSingleOnboardSlotDirectly(
                            layer: selectedLayer,
                            slot: selectedSlot,
                            keyCode: keyCode,
                            autoSyncHostTriggers: autoSyncHostTriggers
                        )
                    }
                } label: {
                    Label(coordinator.isWritingOnboardKeymap ? "写入中…" : "写入键盘（火力键）", systemImage: "bolt.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(!isOnline || !hasReadLayer || isBusy || editingBlocked)

                Spacer(minLength: 0)
            }

            Text("编码为 `70 <interval> <count>`；调好参数后将直接备份并写入当前槽位（不影响其他待提交草稿）。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Tab 4: Macro Binding (Direct Write + Smooth Single-Line Slider)

    private func macroBindingEditorBody(editingBlocked: Bool) -> some View {
        let macros = coordinator.onboardMacroLibrary?.macros ?? []
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                formLabel("目标宏")
                Picker("板载宏", selection: $selectedMacroIndex) {
                    if macros.isEmpty {
                        Text("\(coordinator.onboardMacroDisplayName(for: 0))（索引 0）").tag(0)
                    } else {
                        ForEach(macros) { macro in
                            let name = coordinator.onboardMacroDisplayName(for: macro.index)
                            let label = name == "宏 #\(macro.index + 1)"
                                ? "\(name)（\(macro.actions.count) 步）"
                                : "宏 #\(macro.index + 1) · \(name)（\(macro.actions.count) 步）"
                            Text(label).tag(macro.index)
                        }
                    }
                }
                .labelsHidden()
                .controlSize(.regular)
                .frame(maxWidth: 260)

                Toggle("重复次数模式", isOn: $macroUseRepeatMode)
                    .toggleStyle(.switch)
                    .controlSize(.regular)

                Spacer(minLength: 0)
            }

            if macroUseRepeatMode {
                HStack(spacing: 12) {
                    formLabel("重复次数")
                    smoothSingleLineSlider(value: $macroRepeatCount, range: 1...255)
                    Text("\(Int(macroRepeatCount))")
                        .font(.callout.monospacedDigit().weight(.medium))
                        .frame(width: 42, alignment: .trailing)
                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 10) {
                Button {
                    let code: OnboardKeyCode = macroUseRepeatMode
                        ? .macroRepeat(index: UInt8(selectedMacroIndex), count: UInt8(max(1, min(255, Int(macroRepeatCount)))))
                        : .macro(index: UInt8(selectedMacroIndex), mode: 0)
                    Task {
                        await coordinator.writeSingleOnboardSlotDirectly(
                            layer: selectedLayer,
                            slot: selectedSlot,
                            keyCode: code,
                            autoSyncHostTriggers: autoSyncHostTriggers
                        )
                    }
                } label: {
                    Label(coordinator.isWritingOnboardKeymap ? "写入中…" : "写入键盘（绑定宏）", systemImage: "arrow.up.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(!isOnline || !hasReadLayer || isBusy || editingBlocked)

                Button {
                    coordinator.pendingMacroJumpIndex = selectedMacroIndex
                } label: {
                    Label("前往宏管理编辑", systemImage: "record.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Spacer(minLength: 0)
            }

            Text("调好参数后将直接备份并绑定到当前槽位；如需录制、修改步骤或管理宏库，请点击「前往宏管理编辑」。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Tab 5: Reset / Disable

    private var resetSlotEditorBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlowLayout(spacing: 10, lineSpacing: 8) {
                Button("撤销该键草稿") {
                    coordinator.revertOnboardDraftKey(layer: selectedLayer, slot: selectedSlot)
                    syncEditorFromSelectedSlot()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(!modifiedSlots.contains(selectedSlot))

                Button("恢复该键出厂默认") {
                    slotSelectedPresetIDs.removeValue(forKey: selectedSlot)
                    coordinator.resetOnboardDraftKeyToFactory(layer: selectedLayer, slot: selectedSlot)
                    syncEditorFromSelectedSlot()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

                Button("设为禁用（00 00 00）") {
                    slotSelectedPresetIDs.removeValue(forKey: selectedSlot)
                    coordinator.setOnboardDraftKey(layer: selectedLayer, slot: selectedSlot, keyCode: .disabled)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }

            Text("以上操作仅修改本地草稿，确认无误后点击右上角「写入键盘」提交。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func smoothSingleLineSlider(value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        Slider(
            value: Binding<Double>(
                get: { value.wrappedValue },
                set: { value.wrappedValue = $0.rounded() }
            ),
            in: range
        )
        .frame(maxWidth: 340)
    }

    // MARK: - Bottom Left Card: Changes & Safety Checks

    private var changesAndSafetyCard: some View {
        SectionCard("改动清单与安全检查", systemImage: "checkmark.shield") {
            if !modifiedSlots.isEmpty {
                Button("清空草稿") {
                    slotSelectedPresetIDs.removeAll()
                    coordinator.discardOnboardDraft(layer: selectedLayer)
                    syncEditorFromSelectedSlot()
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
                         ? "当前「\(selectedLayer.label)」无待写入改动。修改标准/组合键或多媒体键后会自动加入草稿，点击「写入键盘」一次性提交。"
                         : "进入页面后会自动读取板载键位，也可点击右上角「刷新」重试。")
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
                                    slotSelectedPresetIDs.removeValue(forKey: slot)
                                    coordinator.revertOnboardDraftKey(layer: selectedLayer, slot: slot)
                                    if slot == selectedSlot { syncEditorFromSelectedSlot() }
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

    // MARK: - Bottom Right Card: Macro Library Preview

    private var macroPreviewCard: some View {
        SectionCard("板载宏预览（0x2C）", systemImage: "text.badge.checkmark") {
            HStack(spacing: 6) {
                if let lib = coordinator.onboardMacroLibrary {
                    StatusChip(text: "\(lib.totalBytes) / \(OnboardMacroLibrary.maxCapacityBytes) B", color: .secondary)
                }
                Button("管理 / 录制") {
                    coordinator.pendingMacroJumpIndex = selectedMacroIndex
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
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
                                    let displayName = coordinator.onboardMacroDisplayName(for: macro.index)
                                    Text(displayName == "宏 #\(macro.index + 1)" ? displayName : "宏 #\(macro.index + 1) · \(displayName)")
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
                Text("进入页面自动读取后可预览键盘内已有宏。如需新建、录制或写入板载宏（0x2D），请前往「宏管理」页签。")
                    .font(.callout)
                    .lineSpacing(3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Helpers

    private func applyRecordedShortcut(keyCode: UInt16, modifiers: Set<ActionModifier>) {
        guard let usage = MacKeyCodeCatalog.hidUsage(forKeyCode: keyCode) else {
            return
        }
        let mods = OnboardHIDModifiers(actionModifiers: modifiers)
        coordinator.setOnboardDraftKey(
            layer: selectedLayer,
            slot: selectedSlot,
            keyCode: .standard(modifiers: mods, usage: usage)
        )
    }

    private func applyPreset(_ preset: ShortcutPreset) {
        isSyncingEditor = true
        slotSelectedPresetIDs[selectedSlot] = preset.id
        recorderKeyCode = preset.keyCode
        recorderModifiers = preset.modifiers
        selectedSpecialUsage = nil
        isSyncingEditor = false
        applyRecordedShortcut(keyCode: preset.keyCode, modifiers: preset.modifiers)
    }

    private func applySpecialUsage(_ usage: UInt8) {
        isSyncingEditor = true
        selectedSpecialUsage = usage
        slotSelectedPresetIDs.removeValue(forKey: selectedSlot)
        recorderModifiers = []
        if let mapped = MacKeyCodeCatalog.keyCode(forHIDUsage: usage) {
            recorderKeyCode = mapped
        }
        isSyncingEditor = false
        coordinator.setOnboardDraftKey(
            layer: selectedLayer,
            slot: selectedSlot,
            keyCode: .standard(modifiers: OnboardHIDModifiers(rawValue: 0), usage: usage)
        )
    }

    private func applyConsumerUsage(_ usage: UInt16) {
        isSyncingEditor = true
        selectedConsumerUsage = usage
        slotSelectedPresetIDs.removeValue(forKey: selectedSlot)
        isSyncingEditor = false
        coordinator.setOnboardDraftKey(
            layer: selectedLayer,
            slot: selectedSlot,
            keyCode: .consumer(usage: usage)
        )
    }

    private func updateMatchedPresetID(keyCode: UInt16, modifiers: Set<ActionModifier>) {
        if let match = ShortcutPresetCatalog.all.first(where: { $0.keyCode == keyCode && $0.modifiers == modifiers }) {
            slotSelectedPresetIDs[selectedSlot] = match.id
        } else {
            slotSelectedPresetIDs.removeValue(forKey: selectedSlot)
        }
    }

    private func rebuildKeycapLabelOverrides() {
        var map: [Int: String] = [:]
        map.reserveCapacity(OnboardKeySlotCatalog.physicalSlots.count)
        let bytes = draftBytes
        for info in OnboardKeySlotCatalog.physicalSlots {
            if let code = OnboardKeySlotCatalog.keyCode(at: info.slot, in: bytes) {
                map[info.slot] = code.shortCapLabel
            }
        }
        cachedKeycapLabelOverrides = map
    }

    private func syncEditorFromSelectedSlot() {
        guard let code = OnboardKeySlotCatalog.keyCode(at: selectedSlot, in: draftBytes) else { return }
        isSyncingEditor = true
        defer { isSyncingEditor = false }

        switch code {
        case .standard(let mods, let usage):
            editorTab = .standard
            recorderModifiers = mods.actionModifiers
            if let keyCode = MacKeyCodeCatalog.keyCode(forHIDUsage: usage) {
                recorderKeyCode = keyCode
            }
            if mods.isEmpty && Self.allSpecialUsages.contains(usage) && slotSelectedPresetIDs[selectedSlot] == nil {
                selectedSpecialUsage = usage
            } else {
                selectedSpecialUsage = nil
            }
            selectedConsumerUsage = nil
        case .consumer(let usage):
            editorTab = .consumer
            selectedConsumerUsage = usage
            selectedSpecialUsage = nil
        case .fireKey(let interval, let count):
            editorTab = .fire
            fireInterval = Double(max(1, interval))
            if count == 0xFF {
                fireHoldRepeat = true
            } else {
                fireHoldRepeat = false
                fireCount = Double(max(1, min(254, Int(count))))
            }
            selectedSpecialUsage = nil
            selectedConsumerUsage = nil
        case .macro(let index, _):
            editorTab = .macro
            selectedMacroIndex = Int(index)
            macroUseRepeatMode = false
            selectedSpecialUsage = nil
            selectedConsumerUsage = nil
        case .macroRepeat(let index, let count):
            editorTab = .macro
            selectedMacroIndex = Int(index)
            macroUseRepeatMode = true
            macroRepeatCount = Double(max(1, count))
            selectedSpecialUsage = nil
            selectedConsumerUsage = nil
        case .disabled:
            editorTab = .reset
            selectedSpecialUsage = nil
            selectedConsumerUsage = nil
        case .vendor, .raw:
            selectedSpecialUsage = nil
            selectedConsumerUsage = nil
        }
    }

    private struct PresetPickerRow: View {
        let selectedPresetID: String?
        let selectedPreset: ShortcutPreset?
        let onClear: () -> Void
        let onSelect: (ShortcutPreset) -> Void

        var body: some View {
            HStack(alignment: .center, spacing: 12) {
                Text("常用预设")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 88, alignment: .leading)
                Menu {
                    Button("未选择", action: onClear)
                    Divider()
                    ForEach(ShortcutPresetCategory.allCases) { category in
                        Menu(category.title) {
                            ForEach(ShortcutPresetCatalog.presets(in: category)) { preset in
                                Button {
                                    onSelect(preset)
                                } label: {
                                    if selectedPresetID == preset.id {
                                        Label("\(preset.title)（\(preset.shortcutText)）", systemImage: "checkmark")
                                    } else {
                                        Text("\(preset.title)（\(preset.shortcutText)）")
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Text(selectedPreset.map { "\($0.title)（\($0.shortcutText)）" } ?? "未选择")
                        .font(.callout)
                        .foregroundStyle(selectedPreset == nil ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: 196, alignment: .leading)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .padding(.leading, 10)
                .padding(.trailing, 24)
                .frame(minHeight: 26, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.7)
                        )
                )
                .overlay(alignment: .trailing) {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 9)
                        .allowsHitTesting(false)
                }
                .fixedSize()
            }
        }
    }

    private struct SpecialUsagePickerRow: View {
        @Binding var selectedSpecialUsage: UInt8?
        let groups: [SpecialUsageGroup]

        var body: some View {
            HStack(alignment: .center, spacing: 12) {
                Text("特殊 / 功能键")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 92, alignment: .leading)
                Picker("特殊或功能键", selection: $selectedSpecialUsage) {
                    Text("未启用").tag(Optional<UInt8>.none)
                    Divider()
                    ForEach(groups) { group in
                        Section(group.title) {
                            ForEach(group.usages, id: \.self) { usage in
                                Text(MacKeyCodeCatalog.hidUsageLabel(for: usage)).tag(Optional(usage))
                            }
                        }
                    }
                }
                .labelsHidden()
                .controlSize(.regular)
                .frame(minWidth: 180, maxWidth: 230)
            }
        }
    }
}

/// Isolated keyboard canvas + hover status bar so moving the mouse across keys only re-renders
/// this lightweight status line instead of rebuilding the slot editor card and large menus.
private struct OnboardRemapKeyboardStage: View {
    @Binding var showBoardRealistic: Bool
    let hint: String
    let rotaryAngleDegrees: Double
    let triggers: [ControlTrigger]
    let selectedSlot: Int
    let keycapLabelOverrides: [Int: String]
    let modifiedSlots: Set<Int>
    let protectedSlots: Set<Int>
    let onSelectSlot: (Int) -> Void

    @State private var hoveredStatus: String?

    var body: some View {
        VStack(spacing: 8) {
            Color.clear
                .aspectRatio(CGFloat(2000.0 / 760.0), contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    if showBoardRealistic {
                        RealisticKeyboardCanvasView(
                            mode: .onboardKeyRemapper,
                            frame: nil,
                            rotaryAngleDegrees: rotaryAngleDegrees,
                            triggers: triggers,
                            showsStatusLine: false,
                            statusOverride: hint,
                            onHoverStatusChange: { next in
                                if hoveredStatus != next { hoveredStatus = next }
                            },
                            selectedSlot: selectedSlot,
                            modifiedSlots: modifiedSlots,
                            onSelectSlot: onSelectSlot
                        )
                    } else {
                        YogoKeyboardCanvasView(
                            mode: .onboardKeyRemapper,
                            frame: nil,
                            rotaryAngleDegrees: rotaryAngleDegrees,
                            triggers: triggers,
                            showsStatusLine: false,
                            statusOverride: hint,
                            onHoverStatusChange: { next in
                                if hoveredStatus != next { hoveredStatus = next }
                            },
                            selectedSlot: selectedSlot,
                            keycapLabelOverrides: keycapLabelOverrides,
                            modifiedSlots: modifiedSlots,
                            protectedSlots: protectedSlots,
                            onSelectSlot: onSelectSlot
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
}
