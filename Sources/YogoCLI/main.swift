import Foundation
import YogoCore
import YogoHID

let arguments = Array(CommandLine.arguments.dropFirst())
do {
    if arguments == ["codex-status"] || (arguments.count == 2 && arguments[0] == "codex-preview") {
        let watcher = CodexSessionWatcher()
        var aggregator = AITaskAggregator()
        let now = Date()
        var accepted = 0
        for _ in 0..<6 {
            for event in await watcher.poll(now: now) {
                if aggregator.ingest(event, now: now) { accepted += 1 }
            }
        }
        print("已识别生命周期事件：\(accepted)")
        let visible = aggregator.visibleTasks(now: now)
        for state in AITaskState.allCases {
            let count = visible.filter { $0.state == state }.count
            print("\(state.rawValue): \(count)")
        }
        if arguments[0] == "codex-preview", let transport = YogoTransport(rawValue: arguments[1]), let event = visible.first,
           let playback = try AILightingPresetLibrary.playback(for: event, previewDuration: 3) {
            let result = try LightingController.play(playback,
                                                     transport: transport, shouldStop: { false })
            print("实际 Codex 状态灯效：\(event.state.rawValue)，帧数 \(result.framesSent)，配置恢复 \(result.configurationWasRestored)")
        }
    } else if arguments == ["diagnostics"] {
        let transports = YogoDeviceReader.availableTransports()
        let pending = LightingController.hasPendingRecovery()
        let supportDir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: false)
            .appendingPathComponent("YogoControl", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: supportDir.path)) ?? []
        let data = try await YogoDiagnosticsLog.shared.exportJSON(
            availableTransports: transports,
            hasPendingRecovery: pending,
            configFiles: files
        )
        if let json = String(data: data, encoding: .utf8) { print(json) }
    } else if arguments == ["input-status"] {
        print(DeviceInputMonitor.isAuthorized ? "输入监控已授权" : "尚未授予输入监控")
    } else if arguments == ["list"] {
        for transport in YogoDeviceReader.availableTransports() { print(transport.rawValue + "\t" + transport.label) }
    } else if arguments.count == 2, arguments[0] == "info", let transport = YogoTransport(rawValue: arguments[1]) {
        let device = try YogoDeviceReader.snapshot(transport: transport)
        print("\(transport.label) · 固件 \(device.info.firmwareVersion) · 协议 \(device.info.protocolVersion)")
        if let config = device.configuration {
            print("配置 \(config.map { String(format: "%02x", $0) }.joined())")
        }
    } else if arguments == ["recover", "wired"] || arguments == ["recover", "wireless"] {
        if let result = try LightingController.recover(transport: YogoTransport(rawValue: arguments[1])) {
            print("已恢复配置：背光 \(result.originalKeyMode)，点阵 \(result.originalDotMode)")
        } else {
            print("没有待恢复的灯效会话")
        }
    } else if arguments.count == 2, ["animate", "animate-cancel"].contains(arguments[0]), let transport = YogoTransport(rawValue: arguments[1]) {
        let task = Task.detached {
            try LightingController.play(LightingPlayback.diagnosticAnimation(), transport: transport, shouldStop: { Task.isCancelled })
        }
        if arguments[0] == "animate-cancel" {
            try await Task.sleep(for: .seconds(2))
            task.cancel()
        }
        let result = try await task.value
        print("动画完成；帧数 \(result.framesSent)，取消 \(result.cancelled)，配置恢复 \(result.configurationWasRestored)")
    } else if arguments.count == 2, arguments[0] == "preview", let transport = YogoTransport(rawValue: arguments[1]) {
        let result = try WiredLightingController.preview(LightingFrame.diagnosticPattern(), duration: 2, transport: transport)
        print("预览完成；配置恢复：\(result.configurationWasRestored)，背光模式：\(result.originalKeyMode)，点阵模式：\(result.originalDotMode)")
    } else {
        print("Usage: yogoctl diagnostics | codex-status | codex-preview wired|wireless | input-status | list | info wired | info wireless | preview wired|wireless | animate wired|wireless | animate-cancel wired|wireless | recover wired|wireless")
    }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
