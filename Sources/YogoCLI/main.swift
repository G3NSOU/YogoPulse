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
    } else {
        print("Usage: yogoctl list | info wired | info wireless")
    }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
