import AppKit
import SwiftUI
import UniformTypeIdentifiers
import YogoCore
import YogoHID

struct LightingStudioView: View {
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
    @State private var showScannerDrawer = false
    @State private var scannerKeyIndex = 0

    var body: some View {
        HStack(spacing: 0) {
            librarySidebar
                .frame(width: 232)

            Divider().opacity(0.4)

            VStack(spacing: 0) {
                if coordinator.selectedTransport == .wireless && draftHasKeys {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("2.4G 下含背光动画限幅 3 FPS，动画可能掉帧（有线 USB 支持最高 30 FPS）")
                        Spacer()
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.12))
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        editorToolbar
                        dualCanvasStage
                        keyframeTimelineCard
                        scannerDrawer
                    }
                    .padding(18)
                }
            }
        }
        .onAppear {
            loadInitialSelection()
        }
        .onDisappear {
            stopLocalPlayback()
        }
    }

    // MARK: - Left Sidebar: Built-in + User Library

    private var librarySidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("素材库")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("内置示例（4）")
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
                                Spacer()
                                Button("预览") {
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
                                }
                                .buttonStyle(.borderless)
                                .help("存入我的素材库")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .liquidGlassTile(isActive: false, cornerRadius: 9)
                            .padding(.horizontal, 8)
                        }
                    }

                    Divider().opacity(0.35).padding(.horizontal, 10)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("我的作品（\(coordinator.configuration.animations.count)/\(LightingLibrary.defaultMaxItems)）")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)

                        if coordinator.configuration.animations.isEmpty {
                            Text("暂未保存自定义作品")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(coordinator.configuration.animations) { saved in
                                userWorkRow(saved)
                            }
                        }
                    }
                }
                .padding(.bottom, 8)
            }

            Divider().opacity(0.4)

            VStack(spacing: 6) {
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

                    Spacer()

                    Button("导入") { importLibraryWithPanel() }
                        .controlSize(.small)
                    Button("导出库") { exportWholeLibraryWithPanel() }
                        .controlSize(.small)
                        .disabled(coordinator.configuration.animations.isEmpty)
                }
                Picker("冲突策略", selection: $importConflictPolicy) {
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
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(saved.animation.name)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .lineLimit(1)
                        if isAmbient {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    Text("\(String(format: "%.1f", saved.animation.duration))s · \(saved.animation.keyframes.count) 帧")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("预览") { Task { await coordinator.previewLibraryAnimation(saved.animation) } }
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
                    .controlSize(.mini)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .liquidGlassTile(isActive: isSelected, cornerRadius: 9)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            loadWork(saved)
        }
    }

    // MARK: - Center: Toolbar + Dual Canvas

    private var editorToolbar: some View {
        HStack(spacing: 10) {
            TextField("作品名称", text: $draftName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 170)
                .onChange(of: draftName) { _, _ in isDirty = true }

            Picker("工具", selection: $activeTool) {
                ForEach(EditorTool.allCases) { tool in
                    Label(tool.label, systemImage: tool.systemImage).tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 190)

            HStack(spacing: 4) {
                ForEach(Array(paletteSwatches.enumerated()), id: \.offset) { _, swatch in
                    Circle()
                        .fill(swatch.swiftUIColor)
                        .frame(width: 18, height: 18)
                        .overlay(
                            Circle().stroke(brushColor == swatch ? Color.primary : Color.white.opacity(0.25), lineWidth: brushColor == swatch ? 2 : 0.7)
                        )
                        .onTapGesture {
                            brushColor = swatch
                            customColor = swatch.swiftUIColor
                            activeTool = .brush
                        }
                }
                ColorPicker("", selection: $customColor, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 24)
                    .onChange(of: customColor) { _, newColor in
                        if let rgb = rgbColor(from: newColor) {
                            brushColor = rgb
                            activeTool = .brush
                        }
                    }
            }

            Spacer()

            Button("全填当前色") { fillCurrentKeyframe(with: brushColor) }
                .controlSize(.small)
            Button("清空帧") { fillCurrentKeyframe(with: YogoCore.RGBColor(red: 0, green: 0, blue: 0)) }
                .controlSize(.small)
        }
    }

    private var dualCanvasStage: some View {
        let displayFrame = currentDisplayFrame

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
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
                Spacer()
                if isLocalPlaying {
                    Text(String(format: "离线播放中 %.2fs / %.2fs", localElapsed, draftDuration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                }
            }

            HStack(alignment: .center, spacing: 14) {
                YogoKeyboardCanvasView(
                    mode: .keyPainter,
                    frame: displayFrame,
                    compact: true,
                    onTapKey: { keyIndex in
                        guard draftHasKeys else { return }
                        applyTool(toKey: keyIndex)
                    },
                    onTapPixel: { pixelIndex in
                        guard draftHasPixels else { return }
                        applyTool(toPixel: pixelIndex)
                    }
                )
            }
        }
    }

    // MARK: - Bottom: Keyframe Timeline & Offline Playback

    private var keyframeTimelineCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    toggleLocalPlayback()
                } label: {
                    Label(isLocalPlaying ? "暂停" : "离线播放", systemImage: isLocalPlaying ? "pause.fill" : "play.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Slider(value: $localElapsed, in: 0...max(0.1, draftDuration))
                    .frame(maxWidth: 200)
                    .disabled(isLocalPlaying)

                Picker("插值", selection: $draftInterpolation) {
                    Text("线性").tag(LightingInterpolation.linear)
                    Text("阶跃").tag(LightingInterpolation.step)
                }
                .pickerStyle(.segmented)
                .frame(width: 110)
                .onChange(of: draftInterpolation) { _, _ in isDirty = true }

                Toggle("循环", isOn: $draftLoops)
                    .controlSize(.small)
                    .onChange(of: draftLoops) { _, _ in isDirty = true }

                Stepper(value: $draftDuration, in: 0.5...30.0, step: 0.5) {
                    Text(String(format: "%.1fs", draftDuration))
                        .font(.caption.monospacedDigit())
                }
                .controlSize(.small)
                .onChange(of: draftDuration) { _, newValue in
                    clampKeyframes(to: newValue)
                    isDirty = true
                }

                Spacer()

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
                .controlSize(.small)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(draftKeyframes.enumerated()), id: \.element.id) { idx, kf in
                        let selected = (idx == selectedKeyframeIndex)
                        VStack(spacing: 4) {
                            DotMatrix6x6View(pixels: kf.frame.pixels, cellSize: 5, spacing: 1.5)
                                .padding(4)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.85)))
                            Text(String(format: "#%d · %.2fs", idx + 1, kf.time))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(selected ? Color.accentColor : .secondary)
                        }
                        .padding(6)
                        .liquidGlassTile(isActive: selected, cornerRadius: 10)
                        .onTapGesture {
                            stopLocalPlayback()
                            selectedKeyframeIndex = idx
                            localElapsed = kf.time
                        }
                    }

                    VStack(spacing: 6) {
                        Button { addKeyframe() } label: {
                            Label("添加帧", systemImage: "plus")
                                .font(.caption2)
                        }
                        .controlSize(.mini)
                        Button { duplicateSelectedKeyframe() } label: {
                            Label("复制帧", systemImage: "doc.on.doc")
                                .font(.caption2)
                        }
                        .controlSize(.mini)
                        Button(role: .destructive) { removeSelectedKeyframe() } label: {
                            Label("删除帧", systemImage: "trash")
                                .font(.caption2)
                        }
                        .controlSize(.mini)
                        .disabled(draftKeyframes.count <= 1)
                    }
                    .padding(.leading, 4)
                }
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 14)
    }

    // MARK: - Collapsible M4-CP1 84-Key Hardware Scanner Drawer

    private var scannerDrawer: some View {
        DisclosureGroup(isExpanded: $showScannerDrawer) {
            VStack(alignment: .leading, spacing: 8) {
                Text(YogoKeyLayout.unmappedHardwareControlsNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let summary = coordinator.activeScannerSummary {
                    Label(summary, systemImage: "lightbulb.max.fill")
                        .font(.caption)
                        .foregroundStyle(.cyan)
                }
                HStack(spacing: 8) {
                    ForEach(KeyLayoutScanMode.allCases) { mode in
                        Button(mode.label) {
                            Task { await coordinator.startKeyLayoutScan(mode: mode) }
                        }
                        .controlSize(.small)
                    }
                    Button("停止扫灯", role: .destructive) {
                        Task { await coordinator.stopKeyLayoutScan() }
                    }
                    .controlSize(.small)
                }
                HStack(spacing: 6) {
                    Text("单行：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(0..<YogoKeyLayout.rowCount, id: \.self) { row in
                        Button("R\(row)") { Task { await coordinator.highlightSingleRow(row) } }
                            .controlSize(.mini)
                    }
                    Spacer()
                    Button("上一个") {
                        scannerKeyIndex = (scannerKeyIndex + YogoKeyLayout.keyCount - 1) % YogoKeyLayout.keyCount
                        Task { await coordinator.highlightSingleKey(scannerKeyIndex) }
                    }
                    .controlSize(.mini)
                    if let pos = YogoKeyLayout.position(for: scannerKeyIndex) {
                        Text("#\(pos.index) \(pos.label) (R\(pos.row),C\(pos.column))")
                            .font(.caption2.monospaced())
                            .frame(minWidth: 138)
                    }
                    Button("下一个") {
                        scannerKeyIndex = (scannerKeyIndex + 1) % YogoKeyLayout.keyCount
                        Task { await coordinator.highlightSingleKey(scannerKeyIndex) }
                    }
                    .controlSize(.mini)
                }
            }
            .padding(.top, 8)
        } label: {
            Label("84 键硬件坐标扫灯核验工具", systemImage: "viewfinder")
                .font(.caption.weight(.semibold))
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 12)
    }

    // MARK: - Editing Logic

    private var currentDisplayFrame: LightingFrame? {
        if isLocalPlaying, let anim = try? buildDraftAnimation() {
            return try? anim.frame(at: localElapsed)
        }
        guard draftKeyframes.indices.contains(selectedKeyframeIndex) else { return nil }
        return draftKeyframes[selectedKeyframeIndex].frame
    }

    private func loadInitialSelection() {
        if let first = coordinator.configuration.animations.first {
            loadWork(first)
        } else if let template = try? LightingBuiltInPresets.makeStarterTemplate(name: "未命名作品", includeBacklight: false) {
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
        }
    }

    private func loadWork(_ saved: SavedLightingAnimation) {
        stopLocalPlayback()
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
    }

    private func applyTool(toPixel index: Int) {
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
        guard let anim = try? buildDraftAnimation() else { return }
        Task { await coordinator.previewLibraryAnimation(anim) }
    }

    private func toggleLocalPlayback() {
        if isLocalPlaying {
            stopLocalPlayback()
            return
        }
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
