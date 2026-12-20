import SwiftUI
import AppKit
import YogoCore
import YogoHID

private struct EditableLightingFrame: Identifiable {
    let id: UUID
    var time: Double
    var pixels: [YogoCore.RGBColor]
    var keys: [YogoCore.RGBColor]

    init(id: UUID = UUID(), time: Double, pixels: [YogoCore.RGBColor], keys: [YogoCore.RGBColor]) {
        self.id = id
        self.time = time
        self.pixels = pixels
        self.keys = keys
    }
}

private enum LightingStudioStore {
    static func url() throws -> URL {
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
            .appendingPathComponent("YogoControl", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("lighting-animation.json")
    }

    static func load() throws -> LightingAnimation? {
        let path = try url()
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        return try JSONDecoder().decode(LightingAnimation.self, from: Data(contentsOf: path))
    }

    static func save(_ animation: LightingAnimation) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(animation).write(to: url(), options: .atomic)
    }
}

private extension YogoCore.RGBColor {
    static let off = YogoCore.RGBColor(red: 0, green: 0, blue: 0)
    var swiftUIColor: Color { Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255) }
}

struct LightingStudioView: View {
    // Physical LED order from the verified original music-sync layout.
    private let keyboardRows: [[Int?]] = [
        Array(0...15).map(Optional.some),
        Array(16...29).map(Optional.some) + [nil, nil],
        Array(30...44).map(Optional.some) + [nil],
        Array(45...58).map(Optional.some) + [nil, nil],
        Array(59...72).map(Optional.some) + [nil, nil],
        [73, 74, 75, nil, 76, nil, nil, nil, nil, 77, 78, 79, 80, 81, 82, 83]
    ]
    @State private var name = "我的灯效"
    @State private var frames = [
        EditableLightingFrame(time: 0, pixels: Array(repeating: .off, count: 36), keys: Array(repeating: .off, count: 84))
    ]
    @State private var selectedFrame = 0
    @State private var duration = 2.0
    @State private var includePixels = true
    @State private var includeKeys = true
    @State private var loops = true
    @State private var interpolation: LightingInterpolation = .linear
    @State private var brush = Color.cyan
    @State private var available: [YogoTransport] = []
    @State private var transport: YogoTransport = .wireless
    @State private var playing: Task<LightingPreviewResult, Error>?
    @State private var message: String?
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    TextField("动画名称", text: $name).textFieldStyle(.roundedBorder)
                    Button("保存动画", action: save).disabled(playing != nil)
                    Button("读取动画", action: load).disabled(playing != nil)
                }
                HStack {
                    Toggle("6×6 点阵", isOn: $includePixels)
                    Toggle("键盘 RGB", isOn: $includeKeys)
                    Toggle("循环", isOn: $loops)
                    Picker("过渡", selection: $interpolation) {
                        Text("线性").tag(LightingInterpolation.linear)
                        Text("逐帧").tag(LightingInterpolation.step)
                    }
                }
                HStack {
                    Stepper("时长 \(duration, specifier: "%.1f") 秒", value: $duration, in: minimumDuration...60, step: 0.5)
                    ColorPicker("画笔", selection: $brush, supportsOpacity: false)
                }

                HStack {
                    Picker("关键帧", selection: $selectedFrame) {
                        ForEach(frames.indices, id: \.self) { index in
                            Text(String(format: "%.1f 秒", frames[index].time)).tag(index)
                        }
                    }
                    Button("复制并添加", action: addFrame).disabled(frames.last!.time + 0.5 >= 60)
                    Button("删除", action: removeFrame).disabled(selectedFrame == 0)
                    if selectedFrame > 0 {
                        Stepper("时间 \(frames[selectedFrame].time, specifier: "%.1f") 秒",
                                value: $frames[selectedFrame].time,
                                in: frameRange, step: 0.5)
                    }
                }
                if includePixels {
                    GroupBox("点阵") {
                        HStack {
                            VStack(spacing: 4) {
                                ForEach(0..<6) { row in
                                    HStack(spacing: 4) {
                                        ForEach(0..<6) { column in
                                            let index = row * 6 + column
                                            colorCell(frames[selectedFrame].pixels[index], size: 25,
                                                      label: "点阵 \(row + 1), \(column + 1)") {
                                                frames[selectedFrame].pixels[index] = brushRGB
                                            }
                                        }
                                    }
                                }
                            }
                            Spacer()
                            VStack {
                                Button("填充点阵") { frames[selectedFrame].pixels = Array(repeating: brushRGB, count: 36) }
                                Button("清空点阵") { frames[selectedFrame].pixels = Array(repeating: .off, count: 36) }
                            }
                        }
                    }
                }
                if includeKeys {
                    GroupBox("按键背光") {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(keyboardRows.indices, id: \.self) { row in
                                HStack(spacing: 4) {
                                    ForEach(keyboardRows[row].indices, id: \.self) { column in
                                        if let index = keyboardRows[row][column] {
                                            colorCell(frames[selectedFrame].keys[index], size: 25, label: "LED \(index)") {
                                                frames[selectedFrame].keys[index] = brushRGB
                                            }
                                        } else {
                                            Color.clear.frame(width: 25, height: 25)
                                        }
                                    }
                                }
                            }
                            HStack {
                                Button("填充背光") { frames[selectedFrame].keys = Array(repeating: brushRGB, count: 84) }
                                Button("清空背光") { frames[selectedFrame].keys = Array(repeating: .off, count: 84) }
                            }
                        }
                    }
                }
                HStack {
                    Picker("预览设备", selection: $transport) {
                        ForEach(YogoTransport.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.disabled(playing != nil)
                    Button("刷新设备", action: refresh).disabled(playing != nil)
                    if playing != nil {
                        Button("停止并恢复") { playing?.cancel() }
                    } else {
                        Button("预览动画（12 秒以内）", action: play)
                            .buttonStyle(.borderedProminent)
                            .disabled(!available.contains(transport) || (!includeKeys && !includePixels))
                    }
                }
                if let message { Text(message).foregroundStyle(.secondary) }
            }
            .padding(20)
            .frame(maxWidth: 850)
        }
        .onAppear { refresh(); if !loaded { loaded = true; load() } }
        .onDisappear { playing?.cancel() }
    }

    private var brushRGB: YogoCore.RGBColor {
        let color = NSColor(brush).usingColorSpace(.deviceRGB) ?? .white
        func component(_ value: CGFloat) -> UInt8 { UInt8((min(1, max(0, value)) * 255).rounded()) }
        return YogoCore.RGBColor(red: component(color.redComponent),
                                 green: component(color.greenComponent), blue: component(color.blueComponent))
    }

    private var minimumDuration: Double { max(0.5, (frames.last?.time ?? 0) + 0.5) }

    private var frameRange: ClosedRange<Double> {
        let lower = frames[selectedFrame - 1].time + 0.5
        let upper = selectedFrame + 1 < frames.count ? frames[selectedFrame + 1].time - 0.5 : duration - 0.5
        return lower...max(lower, upper)
    }

    private func colorCell(_ color: YogoCore.RGBColor, size: Double, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 5)
                .fill(color.swiftUIColor)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.secondary.opacity(0.35)))
                .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .disabled(playing != nil)
    }

    private func addFrame() {
        let next = frames.last!.time + 0.5
        let source = frames[selectedFrame]
        frames.append(EditableLightingFrame(time: next, pixels: source.pixels, keys: source.keys))
        selectedFrame = frames.count - 1
        duration = max(duration, next + 0.5)
    }

    private func removeFrame() {
        guard selectedFrame > 0 else { return }
        frames.remove(at: selectedFrame)
        selectedFrame -= 1
    }

    private func animation() throws -> LightingAnimation {
        let keyframes = try frames.map {
            LightingKeyframe(id: $0.id, time: $0.time, frame: try LightingFrame(
                pixels: includePixels ? $0.pixels : nil, keys: includeKeys ? $0.keys : nil))
        }
        return try LightingAnimation(name: name, duration: duration, loops: loops,
                                     interpolation: interpolation, keyframes: keyframes)
    }

    private func save() {
        do { try LightingStudioStore.save(animation()); message = "动画已保存。" }
        catch { message = error.localizedDescription }
    }

    private func load() {
        do {
            guard let animation = try LightingStudioStore.load() else { return }
            guard animation.duration <= 60, let last = animation.keyframes.last,
                  last.time <= 59.5 else { throw LightingAnimationError.invalidDuration }
            // Studio edits on a half-second grid; preserve original keyframes exactly.
            name = animation.name
            duration = max(animation.duration, last.time + 0.5)
            loops = animation.loops
            interpolation = animation.interpolation
            includePixels = animation.keyframes[0].frame.pixels != nil
            includeKeys = animation.keyframes[0].frame.keys != nil
            frames = animation.keyframes.map { keyframe in
                EditableLightingFrame(id: keyframe.id, time: keyframe.time,
                                      pixels: keyframe.frame.pixels ?? Array(repeating: .off, count: 36),
                                      keys: keyframe.frame.keys ?? Array(repeating: .off, count: 84))
            }
            selectedFrame = 0
        } catch { message = error.localizedDescription }
    }

    private func refresh() {
        available = YogoDeviceReader.availableTransports()
        if !available.contains(transport), let first = available.first { transport = first }
    }

    private func play() {
        do {
            let playback = try animation().playback(previewDuration: 12)
            let selectedTransport = transport
            let task = Task.detached {
                try LightingController.play(playback, transport: selectedTransport, shouldStop: { Task.isCancelled })
            }
            playing = task
            Task {
                defer { playing = nil }
                do {
                    let result = try await task.value
                    message = "预览结束（\(result.framesSent) 帧），原始配置已恢复。"
                } catch { message = error.localizedDescription }
            }
        } catch { message = error.localizedDescription }
    }
}
