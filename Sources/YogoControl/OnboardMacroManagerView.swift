import AppKit
import SwiftUI
import YogoCore
import YogoHID

/// Full onboard macro recording, step-timeline editing, and safe `0x2D` write workbench
/// for ATK YOGO 75 PRO (`FW 1.26`, `AA 55`, 1024B hard limit, verified `bit7 == 1` press polarity).
struct OnboardMacroManagerView: View {
    private enum DelayMode: String, CaseIterable, Identifiable {
        case fixed
        case real

        var id: String { rawValue }
        var label: String {
            switch self {
            case .fixed: "固定延迟"
            case .real: "真实延迟"
            }
        }
    }

    let coordinator: AppCoordinator

    @State private var selectedMacroIndex: Int = 0
    @State private var isRecording = false
    @State private var delayMode: DelayMode = .fixed
    @State private var fixedDelayMs: Int = 20
    @State private var recorderStatusHint: String?

    @State private var insertKeyCode: UInt16 = 8 // C
    @State private var insertModifiers: Set<ActionModifier> = [.command]
    @State private var allowOverwriteUnrecognized = false

    @State private var pendingDeleteIndex: Int?
    @State private var showDeleteConfirm = false
    @State private var nameDraft: String = ""

    private var isOnline: Bool {
        coordinator.availableTransports.contains(coordinator.selectedTransport)
    }

    private var isBusy: Bool {
        coordinator.isReadingOnboardMacros || coordinator.isWritingOnboardMacro
    }

    private var draftBytesCount: Int {
        coordinator.onboardMacroDraftByteCount
    }

    private var capacityRatio: Double {
        Double(draftBytesCount) / Double(OnboardMacroLibrary.maxCapacityBytes)
    }

    private var isOverCapacity: Bool {
        draftBytesCount > OnboardMacroLibrary.maxCapacityBytes
    }

    private var selectedMacro: OnboardMacroEntry? {
        guard coordinator.onboardMacroDraftEntries.indices.contains(selectedMacroIndex) else {
            return nil
        }
        return coordinator.onboardMacroDraftEntries[selectedMacroIndex]
    }

    var body: some View {
        ConsolePage(spacing: 16) {
            toolbarRow

            if let msg = coordinator.onboardMacroActionMessage, !msg.isEmpty {
                statusStrip(msg, isWarning: msg.contains("异常") || msg.contains("失败") || msg.contains("超限"))
            }

            if let err = coordinator.onboardMacroParseError {
                unrecognizedDataBanner(err)
            }

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    macroListCard
                        .frame(width: 348)
                    macroEditorCard
                        .frame(minWidth: 460, maxWidth: .infinity)
                }
                VStack(spacing: 16) {
                    macroListCard
                    macroEditorCard
                }
            }
        }
        .task {
            if let jump = coordinator.pendingMacroJumpIndex {
                selectedMacroIndex = jump
                coordinator.pendingMacroJumpIndex = nil
            }
            syncNameDraft()
            if isOnline && coordinator.onboardMacroLibrary == nil && coordinator.onboardMacroParseError == nil && !isBusy {
                await coordinator.refreshOnboardMacros()
                clampSelection()
                syncNameDraft()
            } else {
                coordinator.syncOnboardMacroSessionEntryIfClean()
            }
        }
        .onChange(of: coordinator.pendingMacroJumpIndex) { _, jump in
            guard let jump else { return }
            selectedMacroIndex = jump
            coordinator.pendingMacroJumpIndex = nil
            clampSelection()
            syncNameDraft()
        }
        .onChange(of: selectedMacroIndex) { _, _ in
            stopRecordingIfNeeded()
            syncNameDraft()
        }
        .onChange(of: coordinator.onboardMacroDraftEntries.count) { _, _ in
            clampSelection()
            syncNameDraft()
        }
        .onDisappear {
            stopRecordingIfNeeded()
        }
        .background(
            MacroKeyEventRecorderProbe(
                isRecording: $isRecording,
                delayMode: delayMode,
                fixedDelayMs: fixedDelayMs,
                onAppendAction: { action in
                    appendAction(action)
                },
                onFinishWithReleases: { releases in
                    appendActions(releases)
                }
            )
        )
        .confirmationDialog(
            "删除宏会改变后续宏的板载索引",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            if let idx = pendingDeleteIndex {
                Button("仅清空步骤（保持索引不变）") {
                    clearMacroSteps(at: idx)
                    pendingDeleteIndex = nil
                }
                Button("仍要删除（后续宏索引将前移）", role: .destructive) {
                    coordinator.deleteOnboardMacroDraft(at: idx)
                    clampSelection()
                    syncNameDraft()
                    pendingDeleteIndex = nil
                }
            }
            Button("取消", role: .cancel) {
                pendingDeleteIndex = nil
            }
        } message: {
            if let idx = pendingDeleteIndex {
                let bound = coordinator.boundSlots(forMacroIndex: idx)
                let note = bound.isEmpty ? "后续宏可能已被键盘槽位引用。" : "当前槽位绑定：\(bound.joined(separator: "、"))。"
                Text("删除「\(coordinator.onboardMacroDisplayName(for: idx))」后，编号大于 #\(idx + 1) 的宏索引会前移一位。\(note)")
            }
        }
    }

    // MARK: - Top Toolbar

    private var toolbarRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                capacityCluster
                Spacer(minLength: 10)
                actionCluster
            }
            VStack(alignment: .leading, spacing: 10) {
                capacityCluster
                HStack {
                    actionCluster
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var capacityCluster: some View {
        let capColor: Color = isOverCapacity ? .red : (capacityRatio >= 0.85 ? .orange : .accentColor)
        return HStack(spacing: 10) {
            StatusChip(
                text: "\(draftBytesCount) / \(OnboardMacroLibrary.maxCapacityBytes) B · \(coordinator.onboardMacroDraftEntries.count) 条宏",
                systemImage: "memorychip",
                color: capColor,
                filled: isOverCapacity || capacityRatio >= 0.85
            )

            if coordinator.isReadingOnboardMacros {
                StatusChip(text: "读取中…", systemImage: "arrow.triangle.2.circlepath", color: .accentColor, filled: true)
            } else if coordinator.hasUnsavedOnboardMacroChanges {
                StatusChip(text: "有未写入改动", systemImage: "circle.fill", color: .orange, filled: true)
            } else if coordinator.onboardMacroLibrary != nil {
                StatusChip(text: "已同步", systemImage: "checkmark.circle.fill", color: .green, filled: true)
            } else {
                StatusChip(
                    text: isOnline ? "未读取" : "设备离线",
                    systemImage: isOnline ? "arrow.down.circle" : "bolt.slash",
                    color: isOnline ? .secondary : .orange,
                    filled: !isOnline
                )
            }
        }
    }

    private var actionCluster: some View {
        HStack(spacing: 8) {
            Button {
                stopRecordingIfNeeded()
                Task {
                    await coordinator.refreshOnboardMacros()
                    clampSelection()
                    syncNameDraft()
                }
            } label: {
                Label(coordinator.isReadingOnboardMacros ? "刷新中…" : "刷新", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(!isOnline || isBusy)

            Menu {
                Button("还原为进入页面时快照") {
                    stopRecordingIfNeeded()
                    Task {
                        await coordinator.restoreOnboardMacrosToSessionEntry()
                        clampSelection()
                        syncNameDraft()
                    }
                }
                .disabled(!coordinator.canRestoreOnboardMacrosToSessionEntry)

                Button("从最近备份文件恢复") {
                    stopRecordingIfNeeded()
                    Task {
                        await coordinator.restoreOnboardMacrosFromBackup()
                        clampSelection()
                        syncNameDraft()
                    }
                }
                .disabled(!isOnline || !coordinator.hasOnboardMacroBackup)
            } label: {
                Label("还原", systemImage: "arrow.uturn.backward.circle")
            }
            .menuStyle(.borderedButton)
            .fixedSize()
            .controlSize(.regular)
            .disabled(isBusy || (!coordinator.canRestoreOnboardMacrosToSessionEntry && !coordinator.hasOnboardMacroBackup))

            Button {
                stopRecordingIfNeeded()
                Task {
                    await coordinator.commitOnboardMacroDraft(allowOverwriteUnrecognized: allowOverwriteUnrecognized)
                }
            } label: {
                Label(
                    coordinator.isWritingOnboardMacro ? "写入中…" : "写入键盘 (0x2D)",
                    systemImage: "arrow.up.circle.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(
                !isOnline
                    || isBusy
                    || isOverCapacity
                    || !coordinator.hasUnsavedOnboardMacroChanges
                    || (coordinator.onboardMacroParseError != nil && !allowOverwriteUnrecognized)
            )
        }
    }

    private func statusStrip(_ text: String, isWarning: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            if isBusy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .font(.callout)
                    .foregroundStyle(isWarning ? Color.orange : Color.accentColor)
            }
            Text(text)
                .font(.callout)
                .foregroundStyle(isWarning ? .orange : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassTile(isActive: false, cornerRadius: 12)
    }

    private func unrecognizedDataBanner(_ error: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(.orange)
            Text("原有 0x2C 宏区无法识别（\(error)），默认禁止盲写覆盖。")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Toggle("确认强制覆盖", isOn: $allowOverwriteUnrecognized)
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassTile(isActive: true, accent: .orange, cornerRadius: 12)
    }

    // MARK: - Left Card: Macro List & Templates

    private var macroListCard: some View {
        SectionCard("板载宏列表", systemImage: "list.bullet.rectangle") {
            HStack(spacing: 6) {
                Menu {
                    Button("区域截屏（⌃⇧⌘4）") {
                        addTemplate(
                            name: "区域截屏",
                            actions: [
                                .modifierPress(.leftGUI, delayMs: 20),
                                .modifierPress(.leftControl, delayMs: 20),
                                .modifierPress(.leftShift, delayMs: 20),
                                .keyPress(0x21, delayMs: 25),
                                .keyRelease(0x21, delayMs: 20),
                                .modifierRelease(.leftShift, delayMs: 20),
                                .modifierRelease(.leftControl, delayMs: 20),
                                .modifierRelease(.leftGUI, delayMs: 20)
                            ]
                        )
                    }
                    Button("复制粘贴（⌘C → ⌘V）") {
                        addTemplate(
                            name: "复制粘贴",
                            actions: [
                                .modifierPress(.leftGUI, delayMs: 20),
                                .keyPress(0x06, delayMs: 25),
                                .keyRelease(0x06, delayMs: 20),
                                .modifierRelease(.leftGUI, delayMs: 30),
                                .modifierPress(.leftGUI, delayMs: 20),
                                .keyPress(0x19, delayMs: 25),
                                .keyRelease(0x19, delayMs: 20),
                                .modifierRelease(.leftGUI, delayMs: 20)
                            ]
                        )
                    }
                    Button("全选复制（⌘A → ⌘C）") {
                        addTemplate(
                            name: "全选复制",
                            actions: [
                                .modifierPress(.leftGUI, delayMs: 20),
                                .keyPress(0x04, delayMs: 25),
                                .keyRelease(0x04, delayMs: 20),
                                .modifierRelease(.leftGUI, delayMs: 30),
                                .modifierPress(.leftGUI, delayMs: 20),
                                .keyPress(0x06, delayMs: 25),
                                .keyRelease(0x06, delayMs: 20),
                                .modifierRelease(.leftGUI, delayMs: 20)
                            ]
                        )
                    }
                } label: {
                    Label("模板", systemImage: "sparkles")
                }
                .menuStyle(.borderedButton)
                .fixedSize()
                .controlSize(.small)

                Button {
                    createEmptyMacro()
                } label: {
                    Label("新建", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        } content: {
            if coordinator.onboardMacroDraftEntries.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("当前还没有板载宏。点击右上角「新建」或「模板」创建第一条宏，随后在右侧录制按键序列并点击「写入键盘 (0x2D)」。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("宏容量上限为 1024 B（含 8B 头部 + 每宏 6B 索引与长度头 + 每步 4B，约可存 250 步）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 12)
            } else {
                VStack(spacing: 8) {
                    ForEach(coordinator.onboardMacroDraftEntries) { macro in
                        macroRow(macro)
                    }
                }
            }
        }
    }

    private func macroRow(_ macro: OnboardMacroEntry) -> some View {
        let isSelected = (macro.index == selectedMacroIndex)
        let bound = coordinator.boundSlots(forMacroIndex: macro.index)
        let customName = coordinator.onboardMacroDisplayName(for: macro.index)
        let title = customName == "宏 #\(macro.index + 1)" ? customName : "宏 #\(macro.index + 1) · \(customName)"

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(macro.actions.count) 步 · \(macro.encodedBodyByteCount) B")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if !bound.isEmpty {
                    FlowLayout(spacing: 4, lineSpacing: 4) {
                        ForEach(bound, id: \.self) { label in
                            StatusChip(text: label, systemImage: "link", color: .accentColor, filled: false)
                        }
                    }
                } else {
                    Text(macro.actions.isEmpty ? "空宏（未录入步骤）" : macro.summaryText)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                selectedMacroIndex = macro.index
            }

            HStack(spacing: 4) {
                Button {
                    duplicateMacro(at: macro.index)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("复制宏")

                Button(role: .destructive) {
                    requestDeleteMacro(at: macro.index)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("删除或清空此宏")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.09),
                            lineWidth: isSelected ? 1.1 : 0.7
                        )
                )
        )
    }

    // MARK: - Right Card: Live Recorder & Step Timeline Editor

    private var macroEditorCard: some View {
        SectionCard(
            selectedMacro.map { "宏 #\($0.index + 1) 录制与编辑" } ?? "宏录制与编辑",
            systemImage: "record.circle",
            tint: isRecording ? .red : .accentColor
        ) {
            if let macro = selectedMacro {
                StatusChip(
                    text: "\(macro.encodedBodyByteCount) B · \(macro.actions.count) 步",
                    color: isOverCapacity ? .red : .secondary
                )
            }
        } content: {
            if let macro = selectedMacro {
                let unreleased = OnboardMacroCodec.unreleasedPresses(in: macro.actions)
                let bound = coordinator.boundSlots(forMacroIndex: macro.index)

                VStack(alignment: .leading, spacing: 14) {
                    // Name row (local label only; firmware stores index)
                    HStack(spacing: 10) {
                        Text("显示名称")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .leading)
                        TextField("例如：区域截屏、复制粘贴", text: $nameDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                coordinator.setOnboardMacroName(nameDraft, forIndex: macro.index)
                            }
                            .onChange(of: nameDraft) { _, newValue in
                                coordinator.setOnboardMacroName(newValue, forIndex: macro.index)
                            }
                    }

                    // Recording bar
                    VStack(alignment: .leading, spacing: 10) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) {
                                recordToggleButton
                                CapsuleSegmentedControl(
                                    selection: $delayMode,
                                    options: DelayMode.allCases.map {
                                        CapsuleSegmentOption(value: $0, label: $0.label)
                                    },
                                    style: .compact
                                )
                                if delayMode == .fixed {
                                    HStack(spacing: 4) {
                                        TextField("", value: $fixedDelayMs, format: .number)
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 54)
                                            .onChange(of: fixedDelayMs) { _, val in
                                                fixedDelayMs = max(0, min(65_535, val))
                                            }
                                        Text("ms")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                recordToggleButton
                                HStack(spacing: 8) {
                                    CapsuleSegmentedControl(
                                        selection: $delayMode,
                                        options: DelayMode.allCases.map {
                                            CapsuleSegmentOption(value: $0, label: $0.label)
                                        },
                                        style: .compact
                                    )
                                    if delayMode == .fixed {
                                        TextField("", value: $fixedDelayMs, format: .number)
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 54)
                                        Text("ms")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }

                        if isRecording {
                            Text("正在录制按键（仅作用于本窗口，无需额外权限）… 直接按下并松开键盘组合，再点击「停止录制」。停止时会自动补齐未松开的修饰键。")
                                .font(.caption)
                                .foregroundStyle(.red.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                        } else if let hint = recorderStatusHint {
                            Text(hint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .liquidGlassTile(isActive: isRecording, accent: .red, cornerRadius: 12)

                    // Quick combo insert + bulk delay + clear
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("插入组合")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 58, alignment: .leading)
                            ShortcutRecorderField(
                                keyCode: $insertKeyCode,
                                modifiers: $insertModifiers,
                                includeModifiersInDisplay: true
                            )
                            .frame(maxWidth: 210)
                            Button("追加 ↓+↑") {
                                insertComboShortcut(keyCode: insertKeyCode, modifiers: insertModifiers)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Spacer(minLength: 0)
                        }

                        HStack(spacing: 8) {
                            Text("批量延迟")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 58, alignment: .leading)
                            ForEach([10, 20, 50], id: \.self) { ms in
                                Button("\(ms)ms") {
                                    applyUniformDelay(UInt16(ms))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(macro.actions.isEmpty)
                            }
                            Spacer(minLength: 4)
                            Button("清空步骤", role: .destructive) {
                                clearMacroSteps(at: macro.index)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(macro.actions.isEmpty)
                        }
                    }

                    // Safety warnings
                    if isOverCapacity {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.octagon.fill")
                                .foregroundStyle(.red)
                            Text("总字节数已超过固件上限 1024 B（当前 \(draftBytesCount) B），请删减步骤或宏条数后再写入。")
                                .font(.caption)
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.red.opacity(0.10)))
                    }

                    if !unreleased.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("检测到 \(unreleased.count) 个未松开的按键/修饰键（\(unreleased.map(\.keyDisplayName).joined(separator: "、"))），执行后可能导致卡键。")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 6)
                            Button("补齐松开") {
                                let releases = OnboardMacroCodec.closingReleaseActions(
                                    for: macro.actions,
                                    delayMs: UInt16(max(1, min(65_535, fixedDelayMs)))
                                )
                                appendActions(releases)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.mini)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.orange.opacity(0.11)))
                    }

                    // Step timeline list
                    if macro.actions.isEmpty {
                        Text("尚无动作步骤。点击「开始录制」直接敲击按键，或使用上方「插入组合」快速添加。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 10)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(Array(macro.actions.enumerated()), id: \.offset) { stepIdx, action in
                                    stepRow(macroIndex: macro.index, stepIndex: stepIdx, action: action, total: macro.actions.count)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .frame(minHeight: 160, maxHeight: 310)
                    }

                    Divider().opacity(0.28)

                    // Binding summary + jump
                    HStack(spacing: 8) {
                        Image(systemName: "link")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(bound.isEmpty ? "当前未绑定到任何物理键位。" : "已绑定：\(bound.joined(separator: "、"))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 8)
                        Button("去板载改键绑定此宏") {
                            coordinator.pendingRemapJumpMacroIndex = macro.index
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            } else {
                Text("请从左侧选择一条宏，或点击「新建」开始录制。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var recordToggleButton: some View {
        Button {
            if isRecording {
                stopRecordingIfNeeded()
            } else {
                recorderStatusHint = nil
                isRecording = true
            }
        } label: {
            Label(
                isRecording ? "停止录制" : "开始录制",
                systemImage: isRecording ? "stop.circle.fill" : "record.circle"
            )
            .fontWeight(.semibold)
        }
        .buttonStyle(.borderedProminent)
        .tint(isRecording ? .red : .accentColor)
        .controlSize(.regular)
    }

    private func stepRow(macroIndex: Int, stepIndex: Int, action: OnboardMacroAction, total: Int) -> some View {
        HStack(spacing: 8) {
            Text(String(format: "%02d", stepIndex + 1))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 24, alignment: .trailing)

            Text(action.isKeyDown ? "↓ 按下" : "↑ 松开")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(action.isKeyDown ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(action.isKeyDown ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.08))
                )

            Text(action.keyDisplayName)
                .font(.caption.monospaced().weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                )

            Spacer(minLength: 4)

            HStack(spacing: 3) {
                TextField(
                    "",
                    value: Binding<Int>(
                        get: { Int(action.delayMs) },
                        set: { val in
                            let clamped = UInt16(max(0, min(65_535, val)))
                            updateStep(at: stepIndex, in: macroIndex, with: action.withDelay(clamped))
                        }
                    ),
                    format: .number
                )
                .textFieldStyle(.roundedBorder)
                .frame(width: 52)
                .font(.caption.monospacedDigit())
                Text("ms")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 2) {
                Button {
                    moveStep(from: stepIndex, to: stepIndex - 1, in: macroIndex)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(stepIndex == 0)

                Button {
                    moveStep(from: stepIndex, to: stepIndex + 1, in: macroIndex)
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(stepIndex + 1 >= total)

                Button(role: .destructive) {
                    removeStep(at: stepIndex, in: macroIndex)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
                )
        )
    }

    // MARK: - Actions & Draft Mutations

    private func clampSelection() {
        let count = coordinator.onboardMacroDraftEntries.count
        if count == 0 {
            selectedMacroIndex = 0
        } else if selectedMacroIndex >= count {
            selectedMacroIndex = count - 1
        } else if selectedMacroIndex < 0 {
            selectedMacroIndex = 0
        }
    }

    private func syncNameDraft() {
        guard let macro = selectedMacro else {
            nameDraft = ""
            return
        }
        let custom = coordinator.onboardMacroNames[macro.index] ?? ""
        if nameDraft != custom {
            nameDraft = custom
        }
    }

    private func stopRecordingIfNeeded() {
        guard isRecording else { return }
        isRecording = false
    }

    private func createEmptyMacro() {
        stopRecordingIfNeeded()
        var copy = coordinator.onboardMacroDraftEntries
        let newIndex = copy.count
        copy.append(OnboardMacroEntry(index: newIndex, offset: 0, actions: []))
        coordinator.updateOnboardMacroDraft(copy)
        selectedMacroIndex = newIndex
        nameDraft = ""
    }

    private func addTemplate(name: String, actions: [OnboardMacroAction]) {
        stopRecordingIfNeeded()
        var copy = coordinator.onboardMacroDraftEntries
        let newIndex = copy.count
        copy.append(OnboardMacroEntry(index: newIndex, offset: 0, actions: actions))
        coordinator.updateOnboardMacroDraft(copy)
        coordinator.setOnboardMacroName(name, forIndex: newIndex)
        selectedMacroIndex = newIndex
        nameDraft = name
        recorderStatusHint = "已从模板添加「\(name)」（\(actions.count) 步）。"
    }

    private func duplicateMacro(at index: Int) {
        stopRecordingIfNeeded()
        let list = coordinator.onboardMacroDraftEntries
        guard list.indices.contains(index) else { return }
        var copy = list
        let newIndex = copy.count
        copy.append(OnboardMacroEntry(index: newIndex, offset: 0, actions: list[index].actions))
        coordinator.updateOnboardMacroDraft(copy)
        let origName = coordinator.onboardMacroDisplayName(for: index)
        coordinator.setOnboardMacroName("\(origName) 副本", forIndex: newIndex)
        selectedMacroIndex = newIndex
        syncNameDraft()
    }

    private func requestDeleteMacro(at index: Int) {
        stopRecordingIfNeeded()
        let count = coordinator.onboardMacroDraftEntries.count
        let affectsSubsequent = (index < count - 1) || !coordinator.boundSlots(forMacroIndex: index).isEmpty
        if affectsSubsequent {
            pendingDeleteIndex = index
            showDeleteConfirm = true
        } else {
            coordinator.deleteOnboardMacroDraft(at: index)
            clampSelection()
            syncNameDraft()
        }
    }

    private func clearMacroSteps(at index: Int) {
        var copy = coordinator.onboardMacroDraftEntries
        guard copy.indices.contains(index) else { return }
        copy[index] = OnboardMacroEntry(index: index, offset: copy[index].offset, actions: [])
        coordinator.updateOnboardMacroDraft(copy)
    }

    private func appendAction(_ action: OnboardMacroAction) {
        appendActions([action])
    }

    private func appendActions(_ newActions: [OnboardMacroAction]) {
        guard !newActions.isEmpty else { return }
        var copy = coordinator.onboardMacroDraftEntries
        guard copy.indices.contains(selectedMacroIndex) else { return }
        var actions = copy[selectedMacroIndex].actions
        actions.append(contentsOf: newActions)
        copy[selectedMacroIndex] = OnboardMacroEntry(index: selectedMacroIndex, offset: copy[selectedMacroIndex].offset, actions: actions)
        coordinator.updateOnboardMacroDraft(copy)
        recorderStatusHint = "已记录 \(actions.count) 步。"
    }

    private func insertComboShortcut(keyCode: UInt16, modifiers: Set<ActionModifier>) {
        guard let usage = MacKeyCodeCatalog.hidUsage(forKeyCode: keyCode) else {
            recorderStatusHint = "该按键暂不支持插入 HID 宏动作。"
            return
        }
        let d = UInt16(max(1, min(65_535, fixedDelayMs)))
        var orderedMods: [OnboardHIDModifiers] = []
        if modifiers.contains(.command) { orderedMods.append(.leftGUI) }
        if modifiers.contains(.control) { orderedMods.append(.leftControl) }
        if modifiers.contains(.option)  { orderedMods.append(.leftAlt) }
        if modifiers.contains(.shift)   { orderedMods.append(.leftShift) }

        var seq: [OnboardMacroAction] = []
        for mod in orderedMods {
            seq.append(.modifierPress(mod, delayMs: d))
        }
        seq.append(.keyPress(usage, delayMs: max(d, 25)))
        seq.append(.keyRelease(usage, delayMs: d))
        for mod in orderedMods.reversed() {
            seq.append(.modifierRelease(mod, delayMs: d))
        }
        appendActions(seq)
    }

    private func applyUniformDelay(_ delayMs: UInt16) {
        var copy = coordinator.onboardMacroDraftEntries
        guard copy.indices.contains(selectedMacroIndex) else { return }
        let updated = copy[selectedMacroIndex].actions.map { $0.withDelay(delayMs) }
        copy[selectedMacroIndex] = OnboardMacroEntry(index: selectedMacroIndex, offset: copy[selectedMacroIndex].offset, actions: updated)
        coordinator.updateOnboardMacroDraft(copy)
    }

    private func updateStep(at stepIndex: Int, in macroIndex: Int, with action: OnboardMacroAction) {
        var copy = coordinator.onboardMacroDraftEntries
        guard copy.indices.contains(macroIndex) else { return }
        var actions = copy[macroIndex].actions
        guard actions.indices.contains(stepIndex) else { return }
        actions[stepIndex] = action
        copy[macroIndex] = OnboardMacroEntry(index: macroIndex, offset: copy[macroIndex].offset, actions: actions)
        coordinator.updateOnboardMacroDraft(copy)
    }

    private func moveStep(from source: Int, to destination: Int, in macroIndex: Int) {
        var copy = coordinator.onboardMacroDraftEntries
        guard copy.indices.contains(macroIndex) else { return }
        var actions = copy[macroIndex].actions
        guard actions.indices.contains(source), actions.indices.contains(destination) else { return }
        let item = actions.remove(at: source)
        actions.insert(item, at: destination)
        copy[macroIndex] = OnboardMacroEntry(index: macroIndex, offset: copy[macroIndex].offset, actions: actions)
        coordinator.updateOnboardMacroDraft(copy)
    }

    private func removeStep(at stepIndex: Int, in macroIndex: Int) {
        var copy = coordinator.onboardMacroDraftEntries
        guard copy.indices.contains(macroIndex) else { return }
        var actions = copy[macroIndex].actions
        guard actions.indices.contains(stepIndex) else { return }
        actions.remove(at: stepIndex)
        copy[macroIndex] = OnboardMacroEntry(index: macroIndex, offset: copy[macroIndex].offset, actions: actions)
        coordinator.updateOnboardMacroDraft(copy)
    }
}

private struct OnboardMacroSplitHintKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

private extension EnvironmentValues {
    var onboardMacroSplitHint: Bool {
        get { self[OnboardMacroSplitHintKey.self] }
        set { self[OnboardMacroSplitHintKey.self] = newValue }
    }
}

/// Zero-permission local AppKit event monitor capturing real `keyDown`, `keyUp`, and left/right
/// modifier `flagsChanged` events strictly while `isRecording == true`.
private struct MacroKeyEventRecorderProbe: NSViewRepresentable {
    @Binding var isRecording: Bool
    let delayMode: AnyHashable
    let fixedDelayMs: Int
    let onAppendAction: (OnboardMacroAction) -> Void
    let onFinishWithReleases: ([OnboardMacroAction]) -> Void

    func makeNSView(context: Context) -> ProbeNSView {
        ProbeNSView()
    }

    func updateNSView(_ nsView: ProbeNSView, context: Context) {
        let isReal = String(describing: delayMode).contains("real")
        nsView.useRealDelay = isReal
        nsView.fixedDelayMs = UInt16(max(0, min(65_535, fixedDelayMs)))
        nsView.onAppendAction = onAppendAction
        nsView.onFinishWithReleases = onFinishWithReleases
        nsView.setRecording(isRecording)
    }

    static func dismantleNSView(_ nsView: ProbeNSView, coordinator: ()) {
        nsView.setRecording(false)
    }

    final class ProbeNSView: NSView {
        var useRealDelay = false
        var fixedDelayMs: UInt16 = 20
        var onAppendAction: ((OnboardMacroAction) -> Void)?
        var onFinishWithReleases: (([OnboardMacroAction]) -> Void)?

        nonisolated(unsafe) private var monitor: Any?
        private var lastTimestamp: TimeInterval?
        private var pressedModifiers: [OnboardHIDModifiers] = []
        private var pressedUsages: [UInt8] = []
        private var lastModifierFlags: NSEvent.ModifierFlags = []

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        func setRecording(_ active: Bool) {
            if active {
                startMonitorIfNeeded()
            } else {
                stopMonitorAndReleaseOpen()
            }
        }

        private func startMonitorIfNeeded() {
            guard monitor == nil else { return }
            lastTimestamp = nil
            pressedModifiers.removeAll()
            pressedUsages.removeAll()
            lastModifierFlags = []
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        private func stopMonitorAndReleaseOpen() {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil

            var releases: [OnboardMacroAction] = []
            for usage in pressedUsages.reversed() {
                releases.append(.keyRelease(usage, delayMs: fixedDelayMs))
            }
            for mod in pressedModifiers.reversed() {
                releases.append(.modifierRelease(mod, delayMs: fixedDelayMs))
            }
            pressedUsages.removeAll()
            pressedModifiers.removeAll()
            lastTimestamp = nil
            if !releases.isEmpty {
                let callback = onFinishWithReleases
                DispatchQueue.main.async {
                    callback?(releases)
                }
            }
        }

        private func computeDelay(eventTime: TimeInterval) -> UInt16 {
            defer { lastTimestamp = eventTime }
            guard useRealDelay, let prev = lastTimestamp else {
                return fixedDelayMs
            }
            let ms = Int(((eventTime - prev) * 1000.0).rounded())
            return UInt16(max(1, min(65_535, ms)))
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            if event.type == .flagsChanged {
                guard let bit = MacKeyCodeCatalog.modifierBit(forKeyCode: event.keyCode) else {
                    return nil
                }
                let isDown = isModifierKeyPressed(event: event, bit: bit)
                lastModifierFlags = event.modifierFlags
                let delay = computeDelay(eventTime: event.timestamp)
                if isDown {
                    if !pressedModifiers.contains(bit) {
                        pressedModifiers.append(bit)
                    }
                    let action = OnboardMacroAction.modifierPress(bit, delayMs: delay)
                    DispatchQueue.main.async { [weak self] in self?.onAppendAction?(action) }
                } else {
                    pressedModifiers.removeAll { $0 == bit }
                    let action = OnboardMacroAction.modifierRelease(bit, delayMs: delay)
                    DispatchQueue.main.async { [weak self] in self?.onAppendAction?(action) }
                }
                return nil
            }

            if event.type == .keyDown && event.isARepeat {
                return nil
            }
            guard let usage = MacKeyCodeCatalog.hidUsage(forKeyCode: event.keyCode) else {
                return nil
            }
            let delay = computeDelay(eventTime: event.timestamp)
            if event.type == .keyDown {
                if !pressedUsages.contains(usage) {
                    pressedUsages.append(usage)
                }
                let action = OnboardMacroAction.keyPress(usage, delayMs: delay)
                DispatchQueue.main.async { [weak self] in self?.onAppendAction?(action) }
            } else if event.type == .keyUp {
                pressedUsages.removeAll { $0 == usage }
                let action = OnboardMacroAction.keyRelease(usage, delayMs: delay)
                DispatchQueue.main.async { [weak self] in self?.onAppendAction?(action) }
            }
            return nil
        }

        private func isModifierKeyPressed(event: NSEvent, bit: OnboardHIDModifiers) -> Bool {
            let groupFlag: NSEvent.ModifierFlags
            switch bit {
            case .leftControl, .rightControl: groupFlag = .control
            case .leftShift, .rightShift:     groupFlag = .shift
            case .leftAlt, .rightAlt:         groupFlag = .option
            case .leftGUI, .rightGUI:         groupFlag = .command
            default:                          return false
            }
            let nowSet = event.modifierFlags.contains(groupFlag)
            let wasSet = lastModifierFlags.contains(groupFlag)
            if nowSet != wasSet {
                return nowSet
            }
            // Same modifier family toggled while another side is held -> infer via tracked state.
            return !pressedModifiers.contains(bit)
        }
    }
}
