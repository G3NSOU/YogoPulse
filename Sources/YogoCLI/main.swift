import Foundation
import YogoCore
import YogoHID

let arguments = Array(CommandLine.arguments.dropFirst())
do {
    if arguments == ["list"] {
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
    } else if arguments.count == 2, arguments[0] == "preview", let transport = YogoTransport(rawValue: arguments[1]) {
        let result = try WiredLightingController.preview(LightingFrame.diagnosticPattern(), duration: 2, transport: transport)
        print("预览完成；配置恢复：\(result.configurationWasRestored)，背光模式：\(result.originalKeyMode)，点阵模式：\(result.originalDotMode)")
    } else {
        print("Usage: yogoctl list | info wired | info wireless | preview wired|wireless | recover wired|wireless")
    }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
