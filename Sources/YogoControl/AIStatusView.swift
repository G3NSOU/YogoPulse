import SwiftUI
import YogoCore
import YogoHID

struct AIStatusView: View {
    @State private var watcher = CodexSessionWatcher()
    @State private var aggregator = AITaskAggregator()
    @State private var tasks: [AIEvent] = []
    @State private var watching = false
    @State private var automaticLighting = false
    @State private var transport: YogoTransport = .wireless
    @State private var available: [YogoTransport] = []
    @State private var lastShown: String?
    @State private var playback: Task<LightingPreviewResult, Error>?
    @State private var playbackID: UUID?
    @State private var message: String?

    var body: some View {
        Form {
            Section("Codex 任务来源") {
                Toggle("读取本机任务状态", isOn: $watching)
                LabeledContent("事件监测", value: watching ? "读取中" : "已停止")
                LabeledContent("当前任务数量", value: String(tasks.count))
            }
            Section("任务") {
                if tasks.isEmpty {
                    Text("暂无正在显示的任务").foregroundStyle(.secondary)
                }
                ForEach(tasks) { event in
                    Label(event.task.source == .codex ? "Codex · \(label(event.state))" : "Antigravity · \(label(event.state))",
                          systemImage: icon(event.state))
                }
            }
            Section("键盘提示") {
                Picker("连接方式", selection: $transport) {
                    ForEach(YogoTransport.allCases, id: \.self) { Text($0.label).tag($0) }
                }.disabled(playback != nil)
                Button("刷新设备") { refresh() }
                Toggle("状态变化时播放 6 秒提示灯效", isOn: $automaticLighting)
                    .disabled(!watching || !available.contains(transport))
                if playback != nil {
                    Button("停止提示灯效") { automaticLighting = false; playback?.cancel() }
                } else {
                    Button("预览当前状态") {
                        if let event = tasks.first { show(event) }
                    }.disabled(tasks.isEmpty || !available.contains(transport))
                }
            }
            if let message { Section { Text(message).foregroundStyle(.secondary) } }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onDisappear { watching = false; automaticLighting = false; playback?.cancel() }
        .onChange(of: watching) { _, active in
            if !active { automaticLighting = false; playback?.cancel(); tasks = [] }
        }
        .onChange(of: automaticLighting) { _, active in
            if active { lastShown = nil }
            else { playback?.cancel() }
        }
        .task(id: watching) {
            guard watching else { return }
            while !Task.isCancelled {
                let now = Date()
                let events = await watcher.poll(now: now)
                guard !Task.isCancelled else { break }
                for event in events { aggregator.ingest(event, now: now) }
                aggregator.prune(now: now)
                tasks = aggregator.visibleTasks(now: now)
                if automaticLighting, let event = tasks.first, lastShown != event.id {
                    if let playback {
                        let cancelledID = playbackID
                        playback.cancel()
                        _ = try? await playback.value
                        if playbackID == cancelledID { self.playback = nil; playbackID = nil }
                    }
                    guard !Task.isCancelled, automaticLighting else { break }
                    if playback == nil {
                        lastShown = event.id
                        show(event)
                    }
                }
                do { try await Task.sleep(for: .seconds(2)) } catch { break }
            }
        }
    }

    private func refresh() {
        available = YogoDeviceReader.availableTransports()
        if !available.contains(transport), let first = available.first { transport = first }
    }

    private func show(_ event: AIEvent) {
        guard playback == nil else { return }
        let selectedTransport = transport
        let preset: LightingPlayback
        do {
            guard let resolved = try AILightingPresetLibrary.playback(for: event) else {
                message = "任务已取消，保留原始灯效。"
                return
            }
            preset = resolved
        } catch {
            message = error.localizedDescription
            return
        }
        let task = Task.detached {
            try LightingController.play(preset, transport: selectedTransport, shouldStop: { Task.isCancelled })
        }
        let id = UUID()
        playbackID = id
        playback = task
        Task {
            defer {
                if playbackID == id { playback = nil; playbackID = nil }
            }
            do {
                let result = try await task.value
                if playbackID == id { message = "提示灯效结束（\(result.framesSent) 帧），配置已恢复。" }
            } catch {
                if playbackID == id {
                    automaticLighting = false
                    message = error.localizedDescription
                }
            }
        }
    }

    private func label(_ state: AITaskState) -> String {
        switch state {
        case .working: "进行中"
        case .awaitingUser: "等待确认"
        case .completed: "完成"
        case .failed: "失败"
        case .cancelled: "取消"
        }
    }

    private func icon(_ state: AITaskState) -> String {
        switch state {
        case .working: "ellipsis.circle"
        case .awaitingUser: "questionmark.circle"
        case .completed: "checkmark.circle"
        case .failed: "xmark.circle"
        case .cancelled: "minus.circle"
        }
    }
}
