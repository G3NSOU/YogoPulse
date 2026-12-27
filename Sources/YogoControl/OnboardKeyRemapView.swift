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
            case .standard: "标准/组合"
            case .consumer: "多媒体"
            case .fire: "火力键"
            case .macro: "板载宏"
            case .reset: "还原"
            }
        }
    }

    let coordinator: AppCoordinator

    @State private var selectedLayer: OnboardKeyLayer = .base
    @State private var selectedSlot: Int = 13 // PrtSc (non-critical convenient preview default)
    @State private var showBoardRealistic = false
    @State private var hoveredStatus: String?
    @State private var allowEditProtectedFn = false
    @State private var confirmFactoryRestore = false

    // Editor controls
    @State private var editorTab: MappingEditorTab = .standard
    @State private var recorderKeyCode: UInt16 = 21 // 4
    @State private var recorderModifiers: Set<ActionModifier> = []
    @State private var selectedSpecialUsage: UInt8 = 0x46 // PrtSc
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
        coordinator.onboardKeymapConflicts(for: selectedLayer)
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
        ConsolePage(spacing: 14) {
            toolbarRow
            if let message = coordinator.onboardKeymapActionMessage, !message.isEmpty {
                actionMessageStrip(message)
            }
            heroKeyboardStage
            AdaptiveColumnsLayout(minColumnWidth: 340, maxColumns: 2, spacing: 14) {
                slotEditorCard
                changesAndMacroCard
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

    // MARK: - Toolbar

    private var toolbarRow: some View {
        HStack(spacing: 10) {
            CapsuleSegmentedControl(
                selection: $selectedLayer,
                options: OnboardKeyLayer.allCases.map {
                    CapsuleSegmentOption(value: $0, label: $0.label)
                },
                style: .regular
            )

            Spacer(minLength: 8)

            Button {
                Task { await coordinator.refreshOnboardKeymap(layer: selectedLayer) }
            } label: {
                Label(coordinator.isReadingOnboardKeymap ? "读取中…" : "从键盘读取", systemImage: "arrow.down.circle")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!isOnline || isBusy)

            Button {
                Task { await coordinator.commitOnboardKeymapDraft(layer: selectedLayer) }
            } label: {
                let count = modifiedSlots.count
                Label(count > 0 ? "写入键盘 (\(count))" : "写入键盘", systemImage: "arrow.up.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!isOnline || !hasReadLayer || modifiedSlots.isEmpty || isBusy)

            Button("还原备份") {
                Task { await coordinator.restoreOnboardKeyLayerFromBackup(layer: selectedLayer) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!isOnline || !coordinator.hasOnboardLayerBackup(for: selectedLayer) || isBusy)

            Button("恢复当前层出厂") {
                confirmFactoryRestore = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!isOnline || isBusy)
        }
    }

    private func actionMessageStrip(_ text: String) -> some View {
        HStack(spacing: 8) {
            if isBusy {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(Color.accentColor)
            }
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .liquidGlassTile(isActive: false, cornerRadius: 10)
    }

    // MARK: - Hero Keyboard Canvas (Zero-Jump 2000/760)

    private var heroKeyboardStage: some View {
        let hint: String = {
            if !isOnline {
                return "设备离线：当前展示「\(selectedLayer.label)」默认布局，连接后点击「从键盘读取」即可编辑"
            }
            if !hasReadLayer {
                return "点击右上角「从键盘读取」获取当前硬件真实键位（草稿编辑不会写 Flash，点击「写入键盘」后才统一提交）"
            }
            return "「\(selectedLayer.label)」· 点击任意按键、侧键 M1/M2 或旋钮编辑映射（橙色为待写入改动，锁标为受保护 Fn）"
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

            HStack(alignment: .center, spacing: 8) {
                Image(systemName: showBoardRealistic ? "camera.metering.matrix" : "keyboard")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(hoveredStatus ?? hint)
                    .font(.caption)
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
            .frame(height: 24)
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Left Card: Selected Slot Editor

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

        return SectionCard("当前槽位映射", systemImage: "square.and.pencil") {
            StatusChip(text: "槽 #\(selectedSlot)", color: .accentColor, filled: false)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(info?.displayName ?? "槽 #\(selectedSlot)")
                            .font(.headline)
                        Text("出厂：\(factoryCode?.displayTitle ?? "未知")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("草稿：\(draftCode?.displayTitle ?? "未知")")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(modifiedSlots.contains(selectedSlot) ? .orange : .primary)
                            .lineLimit(1)
                        if let currentCode {
                            Text("板载：\(currentCode.displayTitle)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            Text("板载：未读取")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if isProtected {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(.orange)
                        Text("槽 #90 为系统 Fn 层切换键，误改后可能失去 Fn 组合功能。")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                        Spacer(minLength: 6)
                        Toggle("允许修改", isOn: $allowEditProtectedFn)
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.orange.opacity(0.12))
                    )
                }

                CapsuleSegmentedControl(
                    selection: $editorTab,
                    options: MappingEditorTab.allCases.map {
                        CapsuleSegmentOption(value: $0, label: $0.label)
                    },
                    style: .compact,
                    expandsToFill: true
                )
                .disabled(editingBlocked)

                Group {
                    switch editorTab {
                    case .standard:
                        standardEditorBody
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

    private var standardEditorBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ShortcutRecorderField(
                    keyCode: $recorderKeyCode,
                    modifiers: $recorderModifiers,
                    includeModifiersInDisplay: true
                )
                Button("应用") {
                    applyRecordedShortcut()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            HStack(spacing: 6) {
                Text("修饰键")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                    .controlSize(.small)
                }
                Spacer(minLength: 4)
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
                    Text("常用预设")
                        .font(.caption)
                }
                .controlSize(.small)
            }

            Divider().opacity(0.3)

            HStack(spacing: 8) {
                Text("特殊/修饰键")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("特殊或修饰键", selection: $selectedSpecialUsage) {
                    ForEach(MacKeyCodeCatalog.selectableSpecialHIDUsages, id: \.self) { usage in
                        Text(MacKeyCodeCatalog.hidUsageLabel(for: usage)).tag(usage)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 160)
                Button("设为该键") {
                    coordinator.setOnboardDraftKey(
                        layer: selectedLayer,
                        slot: selectedSlot,
                        keyCode: .standard(modifiers: OnboardHIDModifiers(rawValue: 0), usage: selectedSpecialUsage)
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Text("提示：组合键通过标准 HID `0x10` 三元组直绑（如 ⌃⇧⌘4 = `10 0B 21`）；请先用备用键核对 Mac 档位下的修饰映射与释放行为。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var consumerEditorBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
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
                .controlSize(.small)

                Button("应用") {
                    coordinator.setOnboardDraftKey(
                        layer: selectedLayer,
                        slot: selectedSlot,
                        keyCode: .consumer(usage: selectedConsumerUsage)
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            Text("多媒体 / Consumer Control 编码为 `30 <lo> <hi>`，支持音量、播放控制、屏幕亮度与常用办公键。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var fireKeyEditorBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("间隔")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .leading)
                Slider(value: $fireInterval, in: 1...255, step: 1)
                Text("\(Int(fireInterval))")
                    .font(.caption.monospacedDigit())
                    .frame(width: 34, alignment: .trailing)
            }

            Toggle("按住持续连发（count = 0xFF）", isOn: $fireHoldRepeat)
                .toggleStyle(.switch)
                .controlSize(.small)

            if !fireHoldRepeat {
                HStack(spacing: 10) {
                    Text("次数")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .leading)
                    Slider(value: $fireCount, in: 1...254, step: 1)
                    Text("\(Int(fireCount))")
                        .font(.caption.monospacedDigit())
                        .frame(width: 34, alignment: .trailing)
                }
            }

            Button("应用火力键") {
                let countByte: UInt8 = fireHoldRepeat ? 0xFF : UInt8(max(1, min(254, Int(fireCount))))
                coordinator.setOnboardDraftKey(
                    layer: selectedLayer,
                    slot: selectedSlot,
                    keyCode: .fireKey(interval: UInt8(max(1, min(255, Int(fireInterval)))), count: countByte)
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Text("编码为 `70 <interval> <count>`；实机间隔单位与手感建议在 L3 用备用键测试。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var macroBindingEditorBody: some View {
        let macros = coordinator.onboardMacroLibrary?.macros ?? []
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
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
                .controlSize(.small)

                Toggle("重复次数模式", isOn: $macroUseRepeatMode)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if macroUseRepeatMode {
                HStack(spacing: 10) {
                    Text("重复")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .leading)
                    Slider(value: $macroRepeatCount, in: 1...255, step: 1)
                    Text("\(Int(macroRepeatCount))")
                        .font(.caption.monospacedDigit())
                        .frame(width: 34, alignment: .trailing)
                }
            }

            Button("绑定该宏") {
                let code: OnboardKeyCode = macroUseRepeatMode
                    ? .macroRepeat(index: UInt8(selectedMacroIndex), count: UInt8(max(1, min(255, Int(macroRepeatCount)))))
                    : .macro(index: UInt8(selectedMacroIndex), mode: 0)
                coordinator.setOnboardDraftKey(layer: selectedLayer, slot: selectedSlot, keyCode: code)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Text("v1.4.0 支持将任意槽位绑定到键盘中已有的宏（完整宏录制与 `0x2D` 写入将于 v1.4.1 提供）。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var resetSlotEditorBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button("撤销该键草稿") {
                    coordinator.revertOnboardDraftKey(layer: selectedLayer, slot: selectedSlot)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!modifiedSlots.contains(selectedSlot))

                Button("恢复该键出厂默认") {
                    coordinator.resetOnboardDraftKeyToFactory(layer: selectedLayer, slot: selectedSlot)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("设为禁用") {
                    coordinator.setOnboardDraftKey(layer: selectedLayer, slot: selectedSlot, keyCode: .disabled)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Text("以上操作仅修改本地草稿，不会立即写 Flash；确认无误后请点击右上角「写入键盘」。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Right Card: Changes, Safety Checks & Read-Only Macro Preview

    private var changesAndMacroCard: some View {
        VStack(spacing: 14) {
            SectionCard("改动摘要与安全检查", systemImage: "checkmark.shield") {
                if !modifiedSlots.isEmpty {
                    Button("清空草稿") {
                        coordinator.discardOnboardDraft(layer: selectedLayer)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    if !conflicts.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(conflicts) { conflict in
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                    Text(conflict.message)
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.orange.opacity(0.12))
                        )
                    }

                    if modifiedSlots.isEmpty {
                        Text(hasReadLayer
                             ? "当前「\(selectedLayer.label)」无待写入改动。固件 1.26 每个 `0x1B/0x1D` 写包均会落盘保存，因此仅在点击「写入键盘」时一次性提交。"
                             : "尚未读取板载键位。点击右上角「从键盘读取」后即可安全编辑并校验差异。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(modifiedSlots, id: \.self) { slot in
                                    let slotInfo = OnboardKeySlotCatalog.info(forSlot: slot)
                                    let orig = coordinator.currentOnboardLayerBytes(for: selectedLayer).flatMap {
                                        OnboardKeySlotCatalog.keyCode(at: slot, in: $0)
                                    }
                                    let next = OnboardKeySlotCatalog.keyCode(at: slot, in: draftBytes)
                                    HStack(spacing: 8) {
                                        Button {
                                            selectedSlot = slot
                                        } label: {
                                            HStack(spacing: 6) {
                                                Text(slotInfo?.displayName ?? "#\(slot)")
                                                    .font(.caption.weight(.semibold))
                                                Text("\(orig?.shortCapLabel ?? "?") → \(next?.shortCapLabel ?? "?")")
                                                    .font(.caption2.monospaced())
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                        Spacer(minLength: 4)
                                        Button {
                                            coordinator.revertOnboardDraftKey(layer: selectedLayer, slot: slot)
                                        } label: {
                                            Image(systemName: "arrow.uturn.backward")
                                                .font(.caption2)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .help("撤销此槽位改动")
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .liquidGlassTile(isActive: selectedSlot == slot, cornerRadius: 8)
                                }
                            }
                        }
                        .frame(maxHeight: 150)
                    }
                }
            }

            SectionCard("板载宏只读预览（0x2C）", systemImage: "text.badge.checkmark") {
                if let lib = coordinator.onboardMacroLibrary {
                    StatusChip(text: "\(lib.totalBytes) / \(OnboardMacroLibrary.maxCapacityBytes) B", color: .secondary)
                }
            } content: {
                if let err = coordinator.onboardMacroParseError {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.octagon.fill")
                            .foregroundStyle(.orange)
                        Text("宏解析异常（已拒绝当作空宏库）：\(err)")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                } else if let lib = coordinator.onboardMacroLibrary {
                    if lib.macros.isEmpty {
                        Text("当前板载未存放宏（\(lib.totalBytes) B）。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(lib.macros) { macro in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text("宏 #\(macro.index + 1)")
                                            .font(.caption.weight(.semibold))
                                        Text("\(macro.actions.count) 步 · offset \(macro.offset)")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                    }
                                    Text(macro.summaryText)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .liquidGlassTile(isActive: false, cornerRadius: 8)
                            }
                        }
                    }
                } else {
                    Text("点击「从键盘读取」后可只读解析键盘内已有宏（v1.4.0 暂为只读预览，录制与 `0x2D` 写入将于 v1.4.1 提供）。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
