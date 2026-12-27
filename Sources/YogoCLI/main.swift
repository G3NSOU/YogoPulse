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
            .appendingPathComponent("YogoPulse", isDirectory: true)
            .appendingPathComponent("m3-cp1-agy-hook-probe.jsonl")
    } else {
        targetURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/YogoPulse/m3-cp1-agy-hook-probe.jsonl")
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

private struct HookCLIOptions {
    var scope: HookTargetScope = .all
    var agyHooksURL: URL?
    var codexHooksURL: URL?
    var codexConfigURL: URL?
    var backupDirectoryURL: URL?
}

private let hooksUsage = "Usage: yogopulse-cli hooks status|enable|disable|uninstall [--source all|antigravity|codex] [--agy-hooks <path>] [--codex-hooks <path>] [--codex-config <path>] [--backup-dir <path>]"

private func parseHookCLIOptions(_ args: ArraySlice<String>, allowSource: Bool) -> HookCLIOptions? {
    var options = HookCLIOptions()
    let items = Array(args)
    var idx = 0
    while idx < items.count {
        let flag = items[idx]
        guard idx + 1 < items.count else { return nil }
        let value = items[idx + 1]
        switch flag {
        case "--source":
            guard allowSource, let scope = HookTargetScope(cliValue: value) else { return nil }
            options.scope = scope
        case "--agy-hooks":
            options.agyHooksURL = URL(fileURLWithPath: value)
        case "--codex-hooks":
            options.codexHooksURL = URL(fileURLWithPath: value)
        case "--codex-config":
            options.codexConfigURL = URL(fileURLWithPath: value)
        case "--backup-dir":
            options.backupDirectoryURL = URL(fileURLWithPath: value, isDirectory: true)
        default:
            return nil
        }
        idx += 2
    }
    return options
}

private func formatAGYState(_ state: HookInstallState) -> String {
    switch state {
    case .notInstalled: "未安装"
    case .probeInstalled: "探针模式 (hook-probe)"
    case .enabled: "已启用 (yogopulse-cli event)"
    case .disabled: "已停用"
    case .missingConfigFile: "配置文件不存在"
    }
}

private func formatCodexState(_ state: CodexHookInstallState) -> String {
    switch state {
    case .notInstalled: "未安装"
    case .enabled: "已启用 (yogopulse-cli event)"
    case .pendingTrust(let trusted, let installed): "待 Codex 信任 (\(trusted)/\(installed))（请在终端运行 codex 后输入 /hooks 放行；放行前由 JSONL 自动兜底）"
    case .partial(let installed, let expected): "部分启用 (\(installed)/\(expected))"
    case .missingConfigFile: "配置文件不存在"
    }
}

private func printHookStatus(_ status: DualHookStatus, manager: HookConfigManager) {
    print("Antigravity (\(manager.agyHooksURL.path)): \(formatAGYState(status.agy.state)) | 备份: \(status.agy.hasBackup ? "有" : "无") | orca-status 原样保留: \(status.agy.orcaUntouched ? "是" : "异常")")
    print("Codex (\(manager.codexHooksURL.path)): \(formatCodexState(status.codex.state)) | 备份: \(status.codex.hasBackup ? "有" : "无") | 现有非 Yogo 条目: \(status.codex.existingEntryCount)")
}

private func runHooksCommand(arguments: [String]) throws {
    let sub = arguments.dropFirst()
    guard let action = sub.first else {
        FileHandle.standardError.write(Data("\(hooksUsage)\n".utf8))
        exit(2)
    }
    guard let options = parseHookCLIOptions(sub.dropFirst(), allowSource: action != "status") else {
        FileHandle.standardError.write(Data("\(hooksUsage)\n".utf8))
        exit(2)
    }
    let defaultManager = HookConfigManager()
    let manager = HookConfigManager(
        agyHooksURL: options.agyHooksURL ?? defaultManager.agyHooksURL,
        codexHooksURL: options.codexHooksURL ?? defaultManager.codexHooksURL,
        codexConfigURL: options.codexConfigURL ?? defaultManager.codexConfigURL,
        backupDirectoryURL: options.backupDirectoryURL ?? defaultManager.backupDirectoryURL,
        yogoctlPath: defaultManager.yogoctlPath
    )
    switch action {
    case "status":
        printHookStatus(manager.status(), manager: manager)
    case "enable":
        if options.scope == .all || options.scope == .antigravity { try manager.enableAGY() }
        if options.scope == .all || options.scope == .codex { try manager.enableCodex() }
        printHookStatus(manager.status(), manager: manager)
    case "disable":
        if options.scope == .all || options.scope == .antigravity { try manager.disableAGY() }
        if options.scope == .all || options.scope == .codex { try manager.disableCodex() }
        printHookStatus(manager.status(), manager: manager)
    case "uninstall":
        if options.scope == .all || options.scope == .antigravity { try manager.uninstallAGY() }
        if options.scope == .all || options.scope == .codex { try manager.uninstallCodex() }
        printHookStatus(manager.status(), manager: manager)
    default:
        FileHandle.standardError.write(Data("\(hooksUsage)\n".utf8))
        exit(2)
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
            .appendingPathComponent("YogoPulse", isDirectory: true)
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
    } else if arguments.first == "battery", arguments.count <= 2 {
        let transport: YogoTransport
        if arguments.count == 2 {
            guard let parsed = YogoTransport(rawValue: arguments[1]) else {
                FileHandle.standardError.write(Data("无效通道：\(arguments[1])（请使用 wired 或 wireless）\n".utf8))
                exit(2)
            }
            transport = parsed
        } else {
            let online = YogoDeviceReader.availableTransports()
            guard let picked = online.contains(.wired) ? .wired : online.first else {
                FileHandle.standardError.write(Data("未检测到在线的 YOGO 75 PRO 设备\n".utf8))
                exit(1)
            }
            transport = picked
        }
        let battery = try YogoDeviceReader.readBattery(transport: transport)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(battery)
        if let json = String(data: data, encoding: .utf8) { print(json) }
    } else if arguments.first == "onboard-dump" {
        var requestedTransport: YogoTransport?
        var outPath: String?
        var idx = 1
        while idx < arguments.count {
            let arg = arguments[idx]
            if arg == "--out", idx + 1 < arguments.count {
                outPath = arguments[idx + 1]
                idx += 2
            } else if let parsed = YogoTransport(rawValue: arg) {
                requestedTransport = parsed
                idx += 1
            } else {
                FileHandle.standardError.write(Data("Usage: yogopulse-cli onboard-dump [wired|wireless] [--out <file.json>]\n".utf8))
                exit(2)
            }
        }
        let transport: YogoTransport
        if let requestedTransport {
            transport = requestedTransport
        } else {
            let online = YogoDeviceReader.availableTransports()
            guard let picked = online.contains(.wired) ? .wired : online.first else {
                FileHandle.standardError.write(Data("未检测到在线的 YOGO 75 PRO 设备\n".utf8))
                exit(1)
            }
            transport = picked
        }
        let dump = try YogoDeviceReader.readOnboardDump(transport: transport)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(dump)
        if let outPath {
            let outURL = URL(fileURLWithPath: outPath)
            try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: outURL, options: .atomic)
            print("已导出只读板载快照：\(outURL.path)（错误项：\(dump.errors.count)）")
            if let tail = dump.rawBlocksHex["cmd14_wiredTail8BProbe"] {
                print("  0x14 有线尾 8B (56..63): \(tail)")
            }
            let diffPairs: [(label: String, defKey: String, curKey: String)] = [
                ("Base (0x1A vs 0x16)", "cmd16_defaultNormalLayer", "cmd1A_normalLayer"),
                ("Fn (0x1C vs 0x17)", "cmd17_defaultFnLayer", "cmd1C_fnLayer"),
                ("Layer3 (0x1E vs 0x18)", "cmd18_defaultLayer3", "cmd1E_currentLayer3"),
                ("Layer4 (0x20 vs 0x19)", "cmd19_defaultLayer4", "cmd20_currentLayer4")
            ]
            for pair in diffPairs {
                if let defHex = dump.rawBlocksHex[pair.defKey],
                   let curHex = dump.rawBlocksHex[pair.curKey],
                   defHex.count == curHex.count,
                   defHex.count == OnboardNormalLayerCodec.layerByteCount * 2 {
                    let defChars = Array(defHex)
                    let curChars = Array(curHex)
                    var diffCount = 0
                    for slot in 0..<OnboardNormalLayerCodec.slotCount {
                        let start = slot * 6
                        if defChars[start..<(start + 6)] != curChars[start..<(start + 6)] {
                            diffCount += 1
                        }
                    }
                    print("  \(pair.label): \(diffCount) 个差异槽位")
                } else if let err = dump.errors[pair.curKey] ?? dump.errors[pair.defKey] {
                    print("  \(pair.label): 失败（\(err)）")
                }
            }
            if let macroHex = dump.rawBlocksHex["cmd2C_macro"] {
                let prefix = String(macroHex.prefix(32))
                print("  cmd2C_macro: \(macroHex.count / 2)B · header=\(prefix)")
            } else if let err = dump.errors["cmd2C_macro"] {
                print("  cmd2C_macro: 失败（\(err)）")
            }
            let slotKeys = ["cmd24_customLightingSlot2", "cmd26_customLightingSlot3", "cmd28_customLightingSlot4", "cmd2A_customLightingSlot5"]
            for key in slotKeys {
                if let hex = dump.rawBlocksHex[key] {
                    print("  \(key): \(hex.count / 2)B 已读取")
                } else if let err = dump.errors[key] {
                    print("  \(key): 失败（\(err)）")
                }
            }
        } else if let json = String(data: data, encoding: .utf8) {
            print(json)
        }
    } else if arguments.first == "wireless-bench" {
        var transport: YogoTransport = .wireless
        var fpsList: [Double] = [10, 15, 20, 25, 30]
        var duration: TimeInterval = 2.0
        var includeDot = true
        var includeBacklight = true
        var idx = 1
        while idx < arguments.count {
            let arg = arguments[idx]
            if arg == "--fps", idx + 1 < arguments.count {
                let parsed = arguments[idx + 1]
                    .split(separator: ",")
                    .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                    .filter { $0 > 0 && $0 <= 60 }
                if !parsed.isEmpty { fpsList = parsed }
                idx += 2
            } else if arg == "--duration", idx + 1 < arguments.count {
                if let val = Double(arguments[idx + 1]), val > 0.2, val <= 15.0 {
                    duration = val
                }
                idx += 2
            } else if arg == "--mode", idx + 1 < arguments.count {
                switch arguments[idx + 1] {
                case "dot": includeDot = true; includeBacklight = false
                case "backlight": includeDot = false; includeBacklight = true
                case "both": includeDot = true; includeBacklight = true
                default:
                    FileHandle.standardError.write(Data("无效模式：\(arguments[idx + 1])（请使用 dot、backlight 或 both）\n".utf8))
                    exit(2)
                }
                idx += 2
            } else if let parsed = YogoTransport(rawValue: arg) {
                transport = parsed
                idx += 1
            } else {
                FileHandle.standardError.write(Data("Usage: yogopulse-cli wireless-bench [wired|wireless] [--fps 10,15,20,25,30] [--duration 2.0] [--mode dot|backlight|both]\n".utf8))
                exit(2)
            }
        }
        print("开始 \(transport.label) 吞吐基准测试（每档 \(String(format: "%.1f", duration))s，FPS=\(fpsList.map { String(Int($0)) }.joined(separator: ","))）...")
        let report = try WirelessBenchmarkRunner.run(
            transport: transport,
            fpsList: fpsList,
            durationPerCase: duration,
            includeDot: includeDot,
            includeBacklight: includeBacklight
        )
        print(String(format: "单包 0x10 RTT: p50=%.2fms p95=%.2fms max=%.2fms | 恢复状态=%@",
                     report.singlePacketRTTP50Ms,
                     report.singlePacketRTTP95Ms,
                     report.singlePacketRTTMaxMs,
                     report.configurationRestored ? "已恢复" : "异常，请执行 recover"))
        for row in report.results {
            print(String(format: "  %-16s %-12s target=%2.0f FPS  actual=%5.2f FPS  ok=%3d/%-3d  err=%d  avgPkt=%.2f  p95=%.2fms",
                         (row.channel as NSString).utf8String!,
                         (row.strategy as NSString).utf8String!,
                         row.targetFPS,
                         row.actualFPS,
                         row.framesSucceeded,
                         row.framesAttempted,
                         row.errorCount,
                         row.avgPacketsPerFrame,
                         row.rttP95Ms))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let json = String(data: try encoder.encode(report), encoding: .utf8) {
            print(json)
        }
    } else if arguments.count == 2, arguments[0] == "info", let transport = YogoTransport(rawValue: arguments[1]) {
        let device = try YogoDeviceReader.snapshot(transport: transport)
        print("\(transport.label) · 固件 \(device.info.firmwareVersion) · 协议 \(device.info.protocolVersion)")
        if let battery = device.battery {
            print("电量 \(battery.detailText)（rawLevel=\(battery.rawLevel), rawChargeState=\(battery.rawChargeState)）")
        }
        if let settings = device.onboardSettings {
            print("板载模式：背光 \(settings.backlightModeName)(\(settings.backlightMode)) 亮度 \(settings.backlightBrightness) · 点阵 \(settings.dotMatrixModeName)(\(settings.dotMatrixMode)) 亮度 \(settings.dotMatrixBrightness) · \(settings.rolloverLabel) · \(settings.systemModeLabel) · 低延迟 \(settings.isLowLatencyEnabled ? "开" : "关") · 休眠 \(settings.sleepTimeoutLabel)")
        }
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
        print("Usage: yogopulse-cli event [--source antigravity|codex|custom] [--event <name>] [--task-id <id>] [--title <text>] [--out <path>] [--state <path>] | hooks status|enable|disable|uninstall [--source all|antigravity|codex] [--agy-hooks <path>] [--codex-hooks <path>] [--codex-config <path>] [--backup-dir <path>] | hook-probe --event <name> [--out <path>] | diagnostics | battery [wired|wireless] | onboard-dump [wired|wireless] [--out <path>] | wireless-bench [wired|wireless] [--fps 10,15,20,25,30] [--duration 2.0] [--mode dot|backlight|both] | codex-status | codex-preview wired|wireless | input-status | list | info wired | info wireless | preview wired|wireless | animate wired|wireless | animate-cancel wired|wireless | recover wired|wireless")
    }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
