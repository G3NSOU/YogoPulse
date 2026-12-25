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
        case .busy: "另一个 YogoPulse 设备操作正在执行"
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
            let (request, response) = try sendAndWaitOnRunLoop(command: command, offset: offset, length: length, payload: payload)
            return try request.responsePayload(from: response)
        }

        func requestRawOnRunLoop(
            command: UInt8,
            offset: Int,
            length: Int,
            payload: [UInt8],
            minimumPayloadCount: Int
        ) throws -> [UInt8] {
            let (request, response) = try sendAndWaitOnRunLoop(command: command, offset: offset, length: length, payload: payload)
            return try request.responseBody(from: response, minimumPayloadCount: minimumPayloadCount)
        }

        private func sendAndWaitOnRunLoop(
            command: UInt8,
            offset: Int,
            length: Int,
            payload: [UInt8]
        ) throws -> (HIDRequest, [UInt8]) {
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
            return (request, response)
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
        self.worker = HIDRunLoopThread(name: "local.yogopulse.hid.\(transport.rawValue)")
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

    func requestRaw(
        command: UInt8,
        offset: Int = 0,
        length: Int = 0,
        payload: [UInt8] = [],
        minimumPayloadCount: Int
    ) throws -> [UInt8] {
        let resources = self.resources
        return try runSync {
            try resources.requestRawOnRunLoop(
                command: command,
                offset: offset,
                length: length,
                payload: payload,
                minimumPayloadCount: minimumPayloadCount
            )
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

    /// Reads device information, configuration, and battery status through the selected endpoint.
    public static func snapshot(transport: YogoTransport) throws -> YogoDeviceSnapshot {
        try DeviceOperationLock.withLock {
            try readSnapshot(transport: transport)
        }
    }

    /// Reads command `0x30 power_info` over a short serialized session and immediately releases the lock.
    public static func readBattery(transport: YogoTransport) throws -> YogoBatteryStatus {
        try DeviceOperationLock.withLock {
            let session = HIDSession(transport: transport)
            try session.open()
            defer { session.close() }
            try session.request(command: 0x10)
            do {
                let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
                guard info.matchesKeyboard(on: transport) else {
                    throw YogoHIDError.mismatchedDevice
                }
                let body = try session.requestRaw(
                    command: 0x30,
                    offset: 0,
                    length: 0,
                    payload: [],
                    minimumPayloadCount: 2
                )
                let battery = try YogoBatteryStatus(responseBytes: body, transport: transport)
                try session.request(command: 0x11)
                return battery
            } catch {
                _ = try? session.request(command: 0x11)
                throw error
            }
        }
    }

    /// Fault-tolerant single-session read-only dump for firmware verification and backup.
    /// Never sends any write command (`0x15`, `0x1B`, `0x23`, `0x2D`, `0x31`, `0x3B`).
    public static func readOnboardDump(transport: YogoTransport) throws -> YogoOnboardReadOnlyDump {
        try DeviceOperationLock.withLock {
            let session = HIDSession(transport: transport)
            try session.open()
            defer { session.close() }

            var rawBlocks: [String: String] = [:]
            var errors: [String: String] = [:]
            var info: YogoDeviceInfo?
            var battery: YogoBatteryStatus?
            var settings: YogoOnboardSettings?
            var inspectedSlots: [OnboardSlotInspection] = []

            func toHex(_ bytes: [UInt8]) -> String {
                bytes.map { String(format: "%02x", $0) }.joined()
            }

            try session.request(command: 0x10)
            defer { _ = try? session.request(command: 0x11) }

            do {
                let infoBytes = try session.read(command: 0x12, count: 39)
                rawBlocks["cmd12_deviceInfo"] = toHex(infoBytes)
                let decoded = try YogoDeviceInfo(payload: infoBytes)
                guard decoded.matchesKeyboard(on: transport) else {
                    throw YogoHIDError.mismatchedDevice
                }
                info = decoded
            } catch {
                errors["cmd12_deviceInfo"] = error.localizedDescription
                throw error
            }

            do {
                let configBytes = try session.read(command: 0x14, count: transport.configurationSize)
                rawBlocks["cmd14_settings"] = toHex(configBytes)
                settings = try? YogoOnboardSettings(rawBytes: configBytes)
            } catch {
                errors["cmd14_settings"] = error.localizedDescription
            }

            if transport == .wired {
                do {
                    let tail = try session.request(command: 0x14, offset: 56, length: 8, payload: [])
                    rawBlocks["cmd14_wiredTail8BProbe"] = toHex(tail)
                } catch {
                    errors["cmd14_wiredTail8BProbe"] = error.localizedDescription
                }
            }

            do {
                let body = try session.requestRaw(
                    command: 0x30,
                    offset: 0,
                    length: 0,
                    payload: [],
                    minimumPayloadCount: 2
                )
                rawBlocks["cmd30_battery"] = toHex(body)
                battery = try YogoBatteryStatus(responseBytes: body, transport: transport)
            } catch {
                errors["cmd30_battery"] = error.localizedDescription
            }

            let layerReads: [(key: String, command: UInt8, count: Int)] = [
                ("cmd16_defaultNormalLayer", 0x16, OnboardNormalLayerCodec.layerByteCount),
                ("cmd17_defaultFnLayer", 0x17, OnboardNormalLayerCodec.layerByteCount),
                ("cmd1A_normalLayer", 0x1A, OnboardNormalLayerCodec.layerByteCount),
                ("cmd1C_fnLayer", 0x1C, OnboardNormalLayerCodec.layerByteCount),
                ("cmd22_customLighting", 0x22, 384),
                ("cmd3A_dotMatrixFrame", 0x3A, 108),
                ("cmd34_ledChannelsCandidate", 0x34, 252)
            ]

            for entry in layerReads {
                do {
                    let data = try session.read(command: entry.command, count: entry.count)
                    rawBlocks[entry.key] = toHex(data)
                    if entry.command == 0x1A {
                        inspectedSlots = OnboardNormalLayerCodec.inspectTargetSlots(from: data)
                    }
                } catch {
                    errors[entry.key] = error.localizedDescription
                }
            }

            do {
                let firstChunkLength = min(transport.payloadCapacity, 16)
                let header = try session.request(command: 0x2C, offset: 0, length: firstChunkLength, payload: [])
                if header.count >= 4, header[0] == 0xAA, header[1] == 0x55 {
                    let totalLength = min(1024, max(firstChunkLength, Int(header[2]) | (Int(header[3]) << 8)))
                    var fullMacro = header
                    var offset = header.count
                    while offset < totalLength {
                        let len = min(transport.payloadCapacity, totalLength - offset)
                        fullMacro += try session.request(command: 0x2C, offset: offset, length: len, payload: [])
                        offset += len
                    }
                    rawBlocks["cmd2C_macro"] = toHex(fullMacro)
                } else {
                    rawBlocks["cmd2C_macro"] = toHex(header)
                }
            } catch {
                errors["cmd2C_macro"] = error.localizedDescription
            }

            return YogoOnboardReadOnlyDump(
                transport: transport,
                deviceInfo: info,
                battery: battery,
                onboardSettings: settings,
                rawBlocksHex: rawBlocks,
                targetNormalSlots: inspectedSlots,
                errors: errors
            )
        }
    }

    /// Writes targeted normal-layer (`0x1A / 0x1B`) slots inside a caller-locked serialized transaction.
    /// Caller must hold `DeviceOperationLock` (typically via `LightingEngine.performOnboardKeymapTransaction`).
    public static func writeOnboardNormalLayerSlots(
        transport: YogoTransport,
        patches: [OnboardSlotPatch],
        backupDirectory: URL,
        reason: String = "yogopulse-side-knob-remap"
    ) throws -> OnboardKeymapWriteResult {
        let session = HIDSession(transport: transport)
        return try OnboardKeymapTransaction.apply(
            session: session,
            patches: patches,
            backupDirectory: backupDirectory,
            reason: reason
        )
    }

    /// Restores a full 384-byte normal layer (`0x1A / 0x1B`) snapshot inside a caller-locked transaction.
    public static func restoreOnboardNormalLayer(
        transport: YogoTransport,
        originalBytes: [UInt8]
    ) throws {
        let session = HIDSession(transport: transport)
        try OnboardKeymapTransaction.restore(session: session, originalBytes: originalBytes)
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
            let battery: YogoBatteryStatus? = (try? session.requestRaw(
                command: 0x30,
                offset: 0,
                length: 0,
                payload: [],
                minimumPayloadCount: 2
            )).flatMap { try? YogoBatteryStatus(responseBytes: $0, transport: transport) }
            try session.request(command: 0x11)
            return YogoDeviceSnapshot(transport: transport, info: info, configuration: configuration, battery: battery)
        } catch {
            _ = try? session.request(command: 0x11)
            throw error
        }
    }
}

/// Deterministic, mock-testable `0x1A / 0x1B` 384-byte normal-layer transaction engine.
/// Always backs up the current 384B table atomically before writing, verifies exact read-back,
/// and attempts rollback to the original 384B on any verification mismatch.
public enum OnboardKeymapTransaction {
    public static func apply(
        session: HIDTransportSession,
        patches: [OnboardSlotPatch],
        backupDirectory: URL,
        reason: String = "yogopulse-side-knob-remap",
        now: Date = Date()
    ) throws -> OnboardKeymapWriteResult {
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }

        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }

        let original = try session.read(command: 0x1A, count: OnboardNormalLayerCodec.layerByteCount)
        guard original.count == OnboardNormalLayerCodec.layerByteCount else {
            throw OnboardKeymapError.invalidLayerLength(
                expected: OnboardNormalLayerCodec.layerByteCount,
                actual: original.count
            )
        }

        let backup = try OnboardKeymapBackup(
            createdAt: now,
            transport: session.transport,
            firmwareVersion: info.firmwareVersion,
            layerCommand: 0x1A,
            originalBytes: original,
            reason: reason
        )
        let saved = try OnboardNormalLayerCodec.saveBackup(backup, in: backupDirectory)

        let updated = try OnboardNormalLayerCodec.apply(patches: patches, to: original)
        try writeFragments(command: 0x1B, payload: updated, on: session)

        let readBack = try session.read(command: 0x1A, count: OnboardNormalLayerCodec.layerByteCount)
        if readBack != updated {
            let mismatchSlot = OnboardNormalLayerCodec.firstMismatchingSlot(expected: updated, actual: readBack)
            try? writeFragments(command: 0x1B, payload: original, on: session)
            throw OnboardKeymapError.readBackMismatch(slot: mismatchSlot)
        }

        return OnboardKeymapWriteResult(
            backupURL: saved.timestampedURL,
            latestBackupURL: saved.latestURL,
            originalBytes: original,
            appliedBytes: updated,
            patchedSlots: patches.map(\.slot)
        )
    }

    public static func restore(
        session: HIDTransportSession,
        originalBytes: [UInt8]
    ) throws {
        guard originalBytes.count == OnboardNormalLayerCodec.layerByteCount else {
            throw OnboardKeymapError.invalidLayerLength(
                expected: OnboardNormalLayerCodec.layerByteCount,
                actual: originalBytes.count
            )
        }

        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }

        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }

        let before = try session.read(command: 0x1A, count: OnboardNormalLayerCodec.layerByteCount)
        try writeFragments(command: 0x1B, payload: originalBytes, on: session)
        let readBack = try session.read(command: 0x1A, count: OnboardNormalLayerCodec.layerByteCount)
        if readBack != originalBytes {
            let mismatchSlot = OnboardNormalLayerCodec.firstMismatchingSlot(expected: originalBytes, actual: readBack)
            try? writeFragments(command: 0x1B, payload: before, on: session)
            throw OnboardKeymapError.readBackMismatch(slot: mismatchSlot)
        }
    }

    private static func writeFragments(command: UInt8, payload: [UInt8], on session: HIDTransportSession) throws {
        for req in HIDRequest.fragments(command: command, payload: payload, transport: session.transport, startingSequence: 0) {
            try session.request(command: req.command, offset: req.offset, length: req.length, payload: req.payload)
        }
    }
}
