import SwiftUI
import YogoCore
import YogoHID

@main
struct YogoControlApp: App {
    var body: some Scene {
        WindowGroup("YOGO 75 PRO") {
            DeviceView()
                .frame(minWidth: 640, minHeight: 420)
        }
        .defaultSize(width: 820, height: 520)
    }
}

struct DeviceView: View {
    @State private var available: [YogoTransport] = []
    @State private var selected: YogoTransport = .wired
    @State private var snapshot: YogoDeviceSnapshot?
    @State private var busy = false
    @State private var recoveryPending = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("设备连接") {
                    Picker("连接方式", selection: $selected) {
                        ForEach(YogoTransport.allCases, id: \.self) { transport in
                            Text(transport.label).tag(transport)
                        }
                    }
                    .disabled(busy)
                    LabeledContent("HID 接口", value: available.contains(selected) ? "已发现" : "未发现")
                    HStack {
                        Button("重新扫描", action: scan).disabled(busy)
                        Button("读取设备", action: read)
                            .buttonStyle(.borderedProminent)
                            .disabled(busy || !available.contains(selected))
                        if busy { ProgressView().controlSize(.small) }
                    }
                }
                if let snapshot {
                    Section("设备信息") {
                        LabeledContent("固件", value: snapshot.info.firmwareVersion)
                        LabeledContent("协议版本", value: String(snapshot.info.protocolVersion))
                        LabeledContent("全键背光模式", value: snapshot.keyLightMode.map(String.init) ?? "未读取")
                        LabeledContent("点阵模式", value: snapshot.dotDisplayMode.map(String.init) ?? "未读取")
                    }
                }
                if recoveryPending {
                    Section("灯效恢复") {
                        Text("检测到上次未完成的灯效会话。")
                        Button("恢复原始设置", action: recover).disabled(busy || !available.contains(LightingController.pendingRecoveryTransport() ?? selected))
                    }
                }
                if snapshot != nil {
                    Section("灯效验证") {
                        Button("预览双灯效（2 秒）", action: preview)
                            .disabled(busy || recoveryPending)
                    }
                }
                if let message {
                    Section { Text(message).foregroundStyle(.secondary) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("设备")
            .onAppear(perform: scan)
            .onChange(of: selected) { _, _ in snapshot = nil; message = nil }
        }
    }

    private func scan() {
        available = YogoDeviceReader.availableTransports()
        recoveryPending = LightingController.hasPendingRecovery()
        if !available.contains(selected), let first = available.first { selected = first }
        snapshot = nil
        message = nil
    }

    private func read() {
        let transport = selected
        busy = true
        snapshot = nil
        message = nil
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached { try YogoDeviceReader.snapshot(transport: transport) }.value
                if transport == selected { snapshot = result }
            } catch {
                if transport == selected { message = error.localizedDescription }
            }
        }
    }

    private func recover() {
        busy = true
        message = nil
        Task {
            defer { busy = false; recoveryPending = LightingController.hasPendingRecovery() }
            do {
                _ = try await Task.detached { try LightingController.recover() }.value
                message = "待恢复灯效会话已清理。"
                snapshot = nil
            } catch { message = error.localizedDescription }
        }
    }

    private func preview() {
        let transport = selected
        busy = true
        message = nil
        Task {
            defer { busy = false; recoveryPending = LightingController.hasPendingRecovery() }
            do {
                let result = try await Task.detached {
                    try LightingController.preview(LightingFrame.diagnosticPattern(), duration: 2, transport: transport)
                }.value
                message = "灯效预览结束，原始配置恢复已验证（背光 \(result.originalKeyMode)，点阵 \(result.originalDotMode)）。"
            } catch {
                snapshot = nil
                message = error.localizedDescription
            }
        }
    }

}
