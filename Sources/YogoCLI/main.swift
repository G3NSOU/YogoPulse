import Darwin
import Foundation
import YogoCore
import YogoHID

private func runHookProbe(arguments: [String]) {
    var eventName = "Unknown"
    var outputPath: String?
    var idx = 1
    while idx < arguments.count {
        let arg = arguments[idx]
        if arg == "--event", idx + 1 < arguments.count {
            eventName = arguments[idx + 1]
            idx += 2
        } else if arg == "--out", idx + 1 < arguments.count {
            outputPath = arguments[idx + 1]
            idx += 2
        } else {
            idx += 1
        }
    }

    let response = HookProbeSanitizer.stdoutResponse(forEvent: eventName)
    if !response.isEmpty, let responseData = response.data(using: .utf8) {
        try? FileHandle.standardOutput.write(contentsOf: responseData)
    }

    let stdinData = (try? FileHandle.standardInput.read(upToCount: 262_144)) ?? Data()
    let record = HookProbeSanitizer.sanitize(stdinData: stdinData, cliEvent: eventName)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard var line = try? encoder.encode(record) else { return }
    line.append(0x0A)

    let targetURL: URL
    if let outputPath {
        targetURL = URL(fileURLWithPath: outputPath)
    } else if let appSupport = try? FileManager.default.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
    ) {
        targetURL = appSupport
            .appendingPathComponent("YogoControl", isDirectory: true)
            .appendingPathComponent("m3-cp1-agy-hook-probe.jsonl")
    } else {
        targetURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/YogoControl/m3-cp1-agy-hook-probe.jsonl")
    }

    let parentDir = targetURL.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

    let fd = open(targetURL.path, O_WRONLY | O_CREAT | O_APPEND, S_IRUSR | S_IWUSR)
    guard fd >= 0 else { return }
    defer { close(fd) }

    line.withUnsafeBytes { rawBuffer in
        guard let base = rawBuffer.baseAddress else { return }
        var written = 0
        while written < rawBuffer.count {
            let result = write(fd, base.advanced(by: written), rawBuffer.count - written)
            if result <= 0 { break }
            written += result
        }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "hook-probe" {
    runHookProbe(arguments: arguments)
    exit(0)
}
if arguments.first == "event" {
    HookEventIngestion.runCLI(arguments: Array(arguments.dropFirst()))
    exit(0)
}
private enum HookTargetScope: String {
    case all
    case antigravity
    case codex

    init?(cliValue: String) {
        switch cliValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "all": self = .all
        case "antigravity", "agy": self = .antigravity
        case "codex": self = .codex
        default: return nil
        }
    }
}

private func parseHookTargetScope(_ args: ArraySlice<String>) -> HookTargetScope? {
    let items = Array(args)
    if items.isEmpty { return .all }
    if items.count == 2, items[0] == "--source" {
        return HookTargetScope(cliValue: items[1])
    }
    return nil
}

private func formatAGYState(_ state: HookInstallState) -> String {
    switch state {
    case .notInstalled: "未安装"
    case .probeInstalled: "探针模式 (hook-probe)"
    case .enabled: "已启用 (yogoctl event)"
    case .disabled: "已停用"
    case .missingConfigFile: "配置文件不存在"
    }
}

private func formatCodexState(_ state: CodexHookInstallState) -> String {
    switch state {
    case .notInstalled: "未安装"
    case .enabled: "已启用 (yogoctl event)"
    case .partial(let installed, let expected): "部分启用 (\(installed)/\(expected))"
    case .missingConfigFile: "配置文件不存在"
    }
}

private func printHookStatus(_ status: DualHookStatus, manager: HookConfigManager) {
    print("Antigravity (\(manager.agyHooksURL.path)): \(formatAGYState(status.agy.state)) | 备份: \(status.agy.hasBackup ? "有" : "无") | orca-status 原样保留: \(status.agy.orcaUntouched ? "是" : "异常")")
    print("Codex (\(manager.codexHooksURL.path)): \(formatCodexState(status.codex.state)) | 备份: \(status.codex.hasBackup ? "有" : "无") | 现有非 Yogo 条目: \(status.codex.existingEntryCount)")
}

private func runHooksCommand(arguments: [String]) throws {
    let manager = HookConfigManager()
    let sub = arguments.dropFirst()
    guard let action = sub.first else {
        print("Usage: yogoctl hooks status | enable|disable|uninstall [--source all|antigravity|codex]")
        return
    }
    if action == "status", sub.count == 1 {
        printHookStatus(manager.status(), manager: manager)
        return
    }
    guard let scope = parseHookTargetScope(sub.dropFirst()) else {
        print("Usage: yogoctl hooks status | enable|disable|uninstall [--source all|antigravity|codex]")
        return
    }
    switch action {
    case "enable":
        if scope == .all || scope == .antigravity { try manager.enableAGY() }
        if scope == .all || scope == .codex { try manager.enableCodex() }
        printHookStatus(manager.status(), manager: manager)
    case "disable":
        if scope == .all || scope == .antigravity { try manager.disableAGY() }
        if scope == .all || scope == .codex { try manager.disableCodex() }
        printHookStatus(manager.status(), manager: manager)
    case "uninstall":
        if scope == .all || scope == .antigravity { try manager.uninstallAGY() }
        if scope == .all || scope == .codex { try manager.uninstallCodex() }
        printHookStatus(manager.status(), manager: manager)
    default:
        print("Usage: yogoctl hooks status | enable|disable|uninstall [--source all|antigravity|codex]")
    }
}

do {
    if arguments.first == "hooks" {
        try runHooksCommand(arguments: arguments)
    } else if arguments == ["codex-status"] || (arguments.count == 2 && arguments[0] == "codex-preview") {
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
        print("Usage: yogoctl event [--source antigravity|codex|custom] [--event <name>] [--task-id <id>] [--title <text>] [--out <path>] [--state <path>] | hooks status|enable|disable|uninstall [--source all|antigravity|codex] | hook-probe --event <name> [--out <path>] | diagnostics | codex-status | codex-preview wired|wireless | input-status | list | info wired | info wireless | preview wired|wireless | animate wired|wireless | animate-cancel wired|wireless | recover wired|wireless")
    }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
