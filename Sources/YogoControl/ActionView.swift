import SwiftUI
import AppKit
import YogoCore
import YogoHID

struct ActionView: View {
    private let apps = [
        ("Codex", "com.openai.codex"),
        ("Antigravity", "com.google.antigravity"),
        ("Antigravity IDE", "com.google.antigravity-ide")
    ]
    private let controls: [(String, KeyboardControl)] = [
        ("上侧键", .sideUpper), ("下侧键", .sideLower), ("旋钮按压", .rotaryPress),
        ("旋钮顺时针", .rotaryClockwise), ("旋钮逆时针", .rotaryCounterclockwise)
    ]

    @State private var monitor = DeviceInputMonitor()
    @State private var transport: YogoTransport = .wireless
    @State private var available: [YogoTransport] = []
    @State private var authorized = false
    @State private var running = false
    @State private var capture = false
    @State private var actionsEnabled = false
    @State private var configuration: ActionConfiguration?
    @State private var control: KeyboardControl = .sideUpper
    @State private var appID = "com.openai.codex"
    @State private var latestEvent: String?
    @State private var message: String?

    var body: some View {
        Form {
            Section("输入连接") {
                Picker("连接方式", selection: $transport) {
                    ForEach(YogoTransport.allCases, id: \.self) { Text($0.label).tag($0) }
                }.disabled(running)
                LabeledContent("设备接口", value: available.contains(transport) ? "已发现" : "未发现")
                LabeledContent("输入监控", value: authorized ? "已授权" : "未授权")
                HStack {
                    if !authorized {
                        Button("打开输入监控设置", action: openInputSettings)
                    }
                    Button("刷新权限与连接", action: refresh).disabled(running)
                    Button(running ? "停止监听" : "开始监听", action: toggleMonitor)
                        .disabled(!running && (!authorized || !available.contains(transport)))
                }
                if let latestEvent { LabeledContent("最近特殊键事件", value: latestEvent) }
            }

            Section("应用启动映射") {
                Picker("控件", selection: $control) {
                    ForEach(controls, id: \.1) { Text($0.0).tag($0.1) }
                }.disabled(capture)
                Picker("应用", selection: $appID) {
                    ForEach(apps, id: \.1) { Text($0.0).tag($0.1) }
                }.disabled(capture)
                LabeledContent("触发键", value: configuration?.triggers.first(where: { $0.control == control })?.trigger.label ?? "未绑定")
                Text("使用原厂驱动将目标控件设为 F13–F24 中的一个键。驱动将仅监听这些触发键。")
                    .foregroundStyle(.secondary)
                Button(capture ? "取消学习" : "学习触发键并保存") {
                    capture.toggle()
                    if capture {
                        actionsEnabled = false
                        message = "请按下已设置的 F13–F24 控件。"
                    }
                }.disabled(!running || configuration == nil)
                Toggle("启用应用启动动作", isOn: $actionsEnabled)
                    .disabled(!running || capture || configuration?.triggers.isEmpty != false)
                Button("打开所选应用（测试）") { launch(appID) }
                    .disabled(!ApplicationAction.isInstalled(appID))
            }
            if let configuration, !configuration.triggers.isEmpty {
                Section("已保存的映射") {
                    ForEach(configuration.triggers, id: \.control) { binding in
                        let action = configuration.mapping.resolve(control: binding.control, foregroundBundleID: nil)?.action
                        HStack {
                            Text(controls.first(where: { $0.1 == binding.control })?.0 ?? binding.trigger.label)
                            Spacer()
                            Text(binding.trigger.label)
                            if case let .openApplication(bundleIdentifier) = action {
                                Text(apps.first(where: { $0.1 == bundleIdentifier })?.0 ?? bundleIdentifier)
                            }
                            Button("移除") { remove(binding.control) }
                                .disabled(capture)
                        }
                    }
                }
            }
            if let message { Section { Text(message).foregroundStyle(.secondary) } }
        }
        .formStyle(.grouped)
        .onAppear {
            refresh()
            do { configuration = try ActionConfigurationStore.load() }
            catch { message = error.localizedDescription }
        }
        .onDisappear { stop() }
    }

    private func openInputSettings() {
        DeviceInputMonitor.requestAuthorization()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"),
           NSWorkspace.shared.open(url) {
            message = "在输入监控中添加 /Applications/YogoControl.app，授权后重新打开本应用。"
        } else {
            message = "请打开系统设置 → 隐私与安全性 → 输入监控，并添加 YogoControl。"
        }
    }

    private func refresh() {
        authorized = DeviceInputMonitor.isAuthorized
        available = YogoDeviceReader.availableTransports()
        if !available.contains(transport), let first = available.first { transport = first }
    }

    private func toggleMonitor() {
        if running { stop(); return }
        do {
            try monitor.start(transport: transport, onEvent: handle)
            running = true
        } catch { message = error.localizedDescription }
    }

    private func stop() {
        monitor.stop()
        running = false
        capture = false
        actionsEnabled = false
    }

    private func handle(_ event: YogoInputEvent) {
        guard event.pressed else { return }
        latestEvent = String(format: "0x%02X / 0x%02X", event.usagePage, event.usage)
        guard event.usagePage == 0x07, let usage = UInt16(exactly: event.usage),
              let trigger = try? ActionTrigger(usage: usage), let configuration else { return }
        if capture {
            do {
                let triggers = configuration.triggers.filter { $0.control != control }
                let rules = configuration.mapping.rules.filter { !($0.control == control && $0.scope == .global) }
                let updated = try ActionConfiguration(
                    mapping: ActionMapping(rules: rules + [ActionRule(control: control, action: .openApplication(bundleIdentifier: appID))]),
                    triggers: triggers + [ControlTrigger(control: control, trigger: trigger)]
                )
                try ActionConfigurationStore.save(updated)
                self.configuration = updated
                capture = false
                message = "已保存 \(trigger.label) 的应用启动映射。"
            } catch { message = error.localizedDescription }
            return
        }
        guard actionsEnabled else { return }
        let foreground = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let rule = configuration.resolve(trigger: trigger, foregroundBundleID: foreground),
           case .openApplication(let bundleIdentifier) = rule.action {
            launch(bundleIdentifier)
        }
    }

    private func remove(_ control: KeyboardControl) {
        guard let configuration else { return }
        do {
            let updated = try ActionConfiguration(mapping: ActionMapping(rules: configuration.mapping.rules.filter { $0.control != control }),
                                                  triggers: configuration.triggers.filter { $0.control != control })
            try ActionConfigurationStore.save(updated)
            self.configuration = updated
            if updated.triggers.isEmpty { actionsEnabled = false }
        } catch { message = error.localizedDescription }
    }

    private func launch(_ bundleIdentifier: String) {
        Task {
            do { try await ApplicationAction.launch(bundleIdentifier); message = "应用启动请求成功。" }
            catch { message = error.localizedDescription }
        }
    }
}
