import Foundation
import IOKit.hid
import os
import YogoCore

public enum YogoHIDError: Error, LocalizedError {
    case managerOpen(Int32)
    case unavailable(YogoTransport)
    case ambiguous(YogoTransport)
    case deviceOpen(Int32)
    case reportSize(expected: Int, actual: Int)
    case sendFailed(Int32)
    case timeout(UInt8)
    case mismatchedDevice
    case busy
    case lockUnavailable
    case externalConfigurationChanged
    case restorationFailed
    case recoveryRequired(String)
    case recoveryPending
    case recoveryDeviceMismatch
    case invalidRecovery

    public var errorDescription: String? {
        switch self {
        case .managerOpen(let code): "HID 管理器打开失败 (\(code))"
        case .unavailable(let transport): "未发现 \(transport.label) 接口"
        case .ambiguous(let transport): "发现多个 \(transport.label) 设备，无法确定目标"
        case .deviceOpen(let code): "HID 设备打开失败 (\(code))"
        case .reportSize(let expected, let actual): "HID 报文长度异常（预期 \(expected)，实际 \(actual)）"
        case .sendFailed(let code): "HID 发送失败 (\(code))"
        case .timeout(let command): String(format: "HID 指令 0x%02X 未收到回包", command)
        case .mismatchedDevice: "设备返回的 VID/PID 与所选设备不匹配"
        case .busy: "另一个 YogoControl 设备操作正在执行"
        case .lockUnavailable: "无法创建设备操作锁"
        case .externalConfigurationChanged: "检测到其他配置变化，未覆盖当前键盘设置"
        case .restorationFailed: "未能验证原始灯效配置恢复"
        case .recoveryRequired(let detail): "灯效预览清理失败：\(detail)"
        case .recoveryPending: "存在未恢复的灯效会话，请先恢复原始配置"
        case .recoveryDeviceMismatch: "连接设备与待恢复快照不匹配"
        case .invalidRecovery: "恢复快照格式无效"
        }
    }
}

final class HIDSession: HIDTransportSession, @unchecked Sendable {
    private final class Resources: @unchecked Sendable {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        let input = UnsafeMutablePointer<UInt8>.allocate(capacity: 128)
        let transport: YogoTransport
        let removedLock = OSAllocatedUnfairLock(initialState: false)

        var device: IOHIDDevice?
        var deviceScheduled = false
        var response: [UInt8]?
        var expected: HIDRequest?
        var sequence: UInt8 = 0
        var reportID: CFIndex = 0
        var managerOpened = false

        var removed: Bool {
            get { removedLock.withLock { $0 } }
            set { removedLock.withLock { $0 = newValue } }
        }

        init(transport: YogoTransport) {
            self.transport = transport
            input.initialize(repeating: 0, count: 128)
        }

        deinit {
            input.deallocate()
        }

        func openOnRunLoop() throws {
            closeOnRunLoop()
            removed = false
            response = nil
            expected = nil

            IOHIDManagerSetDeviceMatching(manager, [
                kIOHIDVendorIDKey: YogoTransport.vendorID,
                kIOHIDProductIDKey: transport.productID,
                kIOHIDPrimaryUsagePageKey: YogoTransport.usagePage,
                kIOHIDPrimaryUsageKey: YogoTransport.usage
            ] as CFDictionary)
            let managerResult = IOHIDManagerOpen(manager, 0)
            guard managerResult == kIOReturnSuccess else { throw YogoHIDError.managerOpen(managerResult) }
            managerOpened = true

            do {
                let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
                guard !devices.isEmpty else { throw YogoHIDError.unavailable(transport) }
                guard devices.count == 1, let selected = devices.first else { throw YogoHIDError.ambiguous(transport) }
                let result = IOHIDDeviceOpen(selected, 0)
                guard result == kIOReturnSuccess else { throw YogoHIDError.deviceOpen(result) }
                device = selected
                let actualSize = (IOHIDDeviceGetProperty(selected, kIOHIDMaxOutputReportSizeKey as CFString) as? NSNumber)?.intValue ?? 0
                guard actualSize == transport.reportSize else {
                    throw YogoHIDError.reportSize(expected: transport.reportSize, actual: actualSize)
                }
                let elements = IOHIDDeviceCopyMatchingElements(
                    selected,
                    [kIOHIDElementTypeKey: kIOHIDElementTypeOutput] as CFDictionary,
                    0
                ) as? [IOHIDElement] ?? []
                reportID = elements.map { CFIndex(IOHIDElementGetReportID($0)) }.first(where: { $0 != 0 }) ?? 0
                let context = Unmanaged.passUnretained(self).toOpaque()
                IOHIDDeviceRegisterInputReportCallback(selected, input, 128, { context, _, _, _, _, bytes, count in
                    guard let context else { return }
                    let resources = Unmanaged<Resources>.fromOpaque(context).takeUnretainedValue()
                    let raw = Array(UnsafeBufferPointer(start: bytes, count: count))
                    guard let expected = resources.expected else { return }
                    let normalized = raw.count >= 9 && raw[0] != 0xAA && raw[1] == 0xAA ? Array(raw.dropFirst()) : raw
                    guard normalized.count >= 8, normalized[0] == 0xAA, normalized[1] == expected.command,
                          normalized[5] == expected.sequence else { return }
                    resources.response = raw
                }, context)
                IOHIDDeviceRegisterRemovalCallback(selected, { context, _, _ in
                    guard let context else { return }
                    Unmanaged<Resources>.fromOpaque(context).takeUnretainedValue().removed = true
                }, context)
                IOHIDDeviceScheduleWithRunLoop(selected, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
                deviceScheduled = true
            } catch {
                closeOnRunLoop()
                throw error
            }
        }

        func closeOnRunLoop() {
            if let device {
                IOHIDDeviceRegisterInputReportCallback(device, input, 128, nil, nil)
                IOHIDDeviceRegisterRemovalCallback(device, nil, nil)
                if deviceScheduled {
                    IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
                    deviceScheduled = false
                }
                IOHIDDeviceClose(device, 0)
                self.device = nil
            }
            if managerOpened {
                IOHIDManagerClose(manager, 0)
                managerOpened = false
            }
            expected = nil
            response = nil
        }

        func deviceIdentityOnRunLoop(info: YogoDeviceInfo) -> HIDDeviceIdentity {
            let serial = device.flatMap { IOHIDDeviceGetProperty($0, kIOHIDSerialNumberKey as CFString) as? String }
            let location = device.flatMap { IOHIDDeviceGetProperty($0, kIOHIDLocationIDKey as CFString) as? NSNumber }.map(\.intValue)
            return HIDDeviceIdentity(
                transport: transport,
                vendorID: info.vendorID,
                productID: info.productID,
                firmwareVersion: info.firmwareVersion,
                serialNumber: serial,
                locationID: location
            )
        }

        func requestOnRunLoop(command: UInt8, offset: Int, length: Int, payload: [UInt8]) throws -> [UInt8] {
            guard let device, !removed else { throw YogoHIDError.unavailable(transport) }
            let request = HIDRequest(command: command, offset: offset, length: length, sequence: sequence, payload: payload)
            sequence &+= 1
            let bytes = try request.bytes(for: transport)
            expected = request
            response = nil
            defer {
                expected = nil
                response = nil
            }
            let result = bytes.withUnsafeBufferPointer {
                IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, reportID, $0.baseAddress!, $0.count)
            }
            guard result == kIOReturnSuccess else { throw YogoHIDError.sendFailed(result) }
            let deadline = Date().addingTimeInterval(0.8)
            while response == nil && !removed && Date() < deadline {
                CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.01, true)
            }
            guard !removed else { throw YogoHIDError.unavailable(transport) }
            guard let response else { throw YogoHIDError.timeout(command) }
            return try request.responsePayload(from: response)
        }

        func readOnRunLoop(command: UInt8, count: Int) throws -> [UInt8] {
            var data: [UInt8] = []
            for offset in stride(from: 0, to: count, by: transport.payloadCapacity) {
                let length = min(transport.payloadCapacity, count - offset)
                data += try requestOnRunLoop(command: command, offset: offset, length: length, payload: [])
            }
            return data
        }
    }

    private let worker: HIDRunLoopThread
    private let resources: Resources

    let transport: YogoTransport

    var removed: Bool {
        get { resources.removed }
        set { resources.removed = newValue }
    }

    var isRemoved: Bool { resources.removed }

    init(transport: YogoTransport) {
        self.transport = transport
        self.resources = Resources(transport: transport)
        self.worker = HIDRunLoopThread(name: "local.yogocontrol.hid.\(transport.rawValue)")
    }

    deinit {
        let resources = self.resources
        worker.performIfRunning {
            resources.closeOnRunLoop()
        }
        worker.stop()
    }

    func open() throws {
        let resources = self.resources
        try runSync {
            try resources.openOnRunLoop()
        }
    }

    func close() {
        let resources = self.resources
        worker.performIfRunning {
            resources.closeOnRunLoop()
        }
    }

    func deviceIdentity(info: YogoDeviceInfo) -> HIDDeviceIdentity {
        let resources = self.resources
        return (try? worker.performSync {
            resources.deviceIdentityOnRunLoop(info: info)
        }) ?? HIDDeviceIdentity(
            transport: transport,
            vendorID: info.vendorID,
            productID: info.productID,
            firmwareVersion: info.firmwareVersion,
            serialNumber: nil,
            locationID: nil
        )
    }

    @discardableResult
    func request(command: UInt8, offset: Int = 0, length: Int = 0, payload: [UInt8] = []) throws -> [UInt8] {
        let resources = self.resources
        return try runSync {
            try resources.requestOnRunLoop(command: command, offset: offset, length: length, payload: payload)
        }
    }

    func read(command: UInt8, count: Int) throws -> [UInt8] {
        let resources = self.resources
        return try runSync {
            try resources.readOnRunLoop(command: command, count: count)
        }
    }

    private func runSync<T>(_ block: @escaping @Sendable () throws -> T) throws -> T {
        do {
            return try worker.performSync(block)
        } catch HIDRunLoopError.stopped {
            throw YogoHIDError.unavailable(transport)
        }
    }
}

public enum YogoDeviceReader {
    /// Only vendor-interface enumeration, with no HID messages sent.
    public static func availableTransports() -> [YogoTransport] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: YogoTransport.vendorID,
            kIOHIDPrimaryUsagePageKey: YogoTransport.usagePage,
            kIOHIDPrimaryUsageKey: YogoTransport.usage
        ] as CFDictionary)
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        return YogoTransport.allCases.filter { transport in
            devices.contains { device in
                (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue == transport.productID
            }
        }
    }

    /// Reads device information and configuration through the selected endpoint.
    public static func snapshot(transport: YogoTransport) throws -> YogoDeviceSnapshot {
        try DeviceOperationLock.withLock {
            try readSnapshot(transport: transport)
        }
    }

    private static func readSnapshot(transport: YogoTransport) throws -> YogoDeviceSnapshot {
        let session = HIDSession(transport: transport)
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        do {
            let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
            guard info.matchesKeyboard(on: transport) else {
                throw YogoHIDError.mismatchedDevice
            }
            let configuration = try session.read(command: 0x14, count: transport.configurationSize)
            try session.request(command: 0x11)
            return YogoDeviceSnapshot(transport: transport, info: info, configuration: configuration)
        } catch {
            _ = try? session.request(command: 0x11)
            throw error
        }
    }
}
