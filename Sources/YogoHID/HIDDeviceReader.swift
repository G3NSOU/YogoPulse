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
            let timeout: TimeInterval
            if command == 0x3C || command == 0x2E {
                // Keep wireless streaming timeouts well below firmware 1.26's ~0.5s watchdog
                // so a dropped packet fails fast and triggers recovery without stalling frames.
                timeout = (transport == .wireless) ? 0.18 : 0.45
            } else {
                timeout = 0.8
            }
            let deadline = ProcessInfo.processInfo.systemUptime + timeout
            while response == nil && !removed && ProcessInfo.processInfo.systemUptime < deadline {
                CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.002, true)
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
                ("cmd18_defaultLayer3", 0x18, OnboardNormalLayerCodec.layerByteCount),
                ("cmd19_defaultLayer4", 0x19, OnboardNormalLayerCodec.layerByteCount),
                ("cmd1A_normalLayer", 0x1A, OnboardNormalLayerCodec.layerByteCount),
                ("cmd1C_fnLayer", 0x1C, OnboardNormalLayerCodec.layerByteCount),
                ("cmd1E_currentLayer3", 0x1E, OnboardNormalLayerCodec.layerByteCount),
                ("cmd20_currentLayer4", 0x20, OnboardNormalLayerCodec.layerByteCount),
                ("cmd22_customLighting", 0x22, 384),
                ("cmd24_customLightingSlot2", 0x24, 384),
                ("cmd26_customLightingSlot3", 0x26, 384),
                ("cmd28_customLightingSlot4", 0x28, 384),
                ("cmd2A_customLightingSlot5", 0x2A, 384),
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
                let fullMacro = try OnboardKeymapTransaction.readMacroBlock(session: session)
                rawBlocks["cmd2C_macro"] = toHex(fullMacro)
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

    /// Reads the active 384-byte keymap layer (`0x1A` Base or `0x1C` Fn) with transient IO retries.
    public static func readOnboardKeyLayer(transport: YogoTransport, layer: OnboardKeyLayer) throws -> [UInt8] {
        try retryOnTransientIO {
            try OnboardKeymapTransaction.readLayer(session: HIDSession(transport: transport), layer: layer)
        }
    }

    /// Reads the factory default 384-byte keymap layer (`0x16` Base or `0x17` Fn) with transient IO retries.
    public static func readOnboardDefaultKeyLayer(transport: YogoTransport, layer: OnboardKeyLayer) throws -> [UInt8] {
        try retryOnTransientIO {
            try OnboardKeymapTransaction.readDefaultLayer(session: HIDSession(transport: transport), layer: layer)
        }
    }

    /// Reads the raw `0x2C` macro block (read-only, up to 1024 bytes).
    public static func readOnboardMacroBlock(transport: YogoTransport) throws -> [UInt8] {
        try retryOnTransientIO {
            let session = HIDSession(transport: transport)
            try session.open()
            defer { session.close() }
            try session.request(command: 0x10)
            defer { _ = try? session.request(command: 0x11) }
            let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
            guard info.matchesKeyboard(on: transport) else {
                throw YogoHIDError.mismatchedDevice
            }
            return try OnboardKeymapTransaction.readMacroBlock(session: session)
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
            layer: .base,
            patches: patches,
            backupDirectory: backupDirectory,
            reason: reason
        )
    }

    /// Writes a full 384-byte draft keymap layer (`0x1A/0x1B` or `0x1C/0x1D`) inside a caller-locked transaction.
    public static func writeOnboardKeyLayer(
        transport: YogoTransport,
        layer: OnboardKeyLayer,
        updatedBytes: [UInt8],
        backupDirectory: URL,
        reason: String = "yogopulse-onboard-keymap"
    ) throws -> OnboardKeymapWriteResult {
        let session = HIDSession(transport: transport)
        return try OnboardKeymapTransaction.applyFullLayer(
            session: session,
            layer: layer,
            updatedBytes: updatedBytes,
            backupDirectory: backupDirectory,
            reason: reason
        )
    }

    /// Writes a validated `0x2D` macro library (`AA 55`, `<= 1024B`) inside a caller-locked transaction.
    public static func writeOnboardMacroBlock(
        transport: YogoTransport,
        updatedBytes: [UInt8],
        backupDirectory: URL,
        reason: String = "yogopulse-onboard-macro",
        allowOverwriteUnrecognized: Bool = false
    ) throws -> OnboardMacroWriteResult {
        let session = HIDSession(transport: transport)
        return try OnboardMacroTransaction.apply(
            session: session,
            updatedBytes: updatedBytes,
            backupDirectory: backupDirectory,
            reason: reason,
            allowOverwriteUnrecognized: allowOverwriteUnrecognized
        )
    }

    /// Restores a backed-up or snapshot `0x2C/0x2D` macro library inside a caller-locked transaction.
    public static func restoreOnboardMacroBlock(
        transport: YogoTransport,
        originalBytes: [UInt8]
    ) throws -> OnboardMacroLibrary {
        let session = HIDSession(transport: transport)
        return try OnboardMacroTransaction.restore(session: session, originalBytes: originalBytes)
    }

    /// Restores a full 384-byte normal layer (`0x1A / 0x1B`) snapshot inside a caller-locked transaction.
    public static func restoreOnboardNormalLayer(
        transport: YogoTransport,
        originalBytes: [UInt8]
    ) throws {
        try restoreOnboardKeyLayer(transport: transport, layer: .base, originalBytes: originalBytes)
    }

    /// Restores a full 384-byte keymap layer (`0x1A/0x1B` or `0x1C/0x1D`) inside a caller-locked transaction.
    public static func restoreOnboardKeyLayer(
        transport: YogoTransport,
        layer: OnboardKeyLayer,
        originalBytes: [UInt8]
    ) throws {
        let session = HIDSession(transport: transport)
        try OnboardKeymapTransaction.restore(session: session, layer: layer, originalBytes: originalBytes)
    }

    public static func readOnboardSettings64(transport: YogoTransport) throws -> YogoOnboardSettings {
        let session = HIDSession(transport: transport)
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }
        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: transport) else {
            throw YogoHIDError.mismatchedDevice
        }
        return try YogoOnboardSettings(rawBytes: OnboardSettingsTransaction.readFull64(session: session))
    }

    public static func writeOnboardSettings64(
        transport: YogoTransport,
        patch: OnboardSettingsPatch,
        backupDirectory: URL,
        reason: String = "yogopulse-onboard-settings"
    ) throws -> OnboardSettingsWriteResult {
        try OnboardSettingsTransaction.apply(
            session: HIDSession(transport: transport),
            patch: patch,
            backupDirectory: backupDirectory,
            reason: reason
        )
    }

    public static func restoreOnboardSettings64(
        transport: YogoTransport,
        originalBytes: [UInt8]
    ) throws -> YogoOnboardSettings {
        try OnboardSettingsTransaction.restore(
            session: HIDSession(transport: transport),
            originalBytes: originalBytes
        )
    }

    private static func isTransientIOError(_ error: Error) -> Bool {
        if case YogoHIDError.timeout = error { return true }
        if case YogoHIDError.sendFailed = error { return true }
        return false
    }

    private static func retryOnTransientIO<T>(
        attempts: Int = 2,
        delay: TimeInterval = 0.12,
        _ operation: () throws -> T
    ) throws -> T {
        var lastError: Error?
        for attempt in 0..<max(1, attempts) {
            do {
                return try operation()
            } catch {
                lastError = error
                if attempt + 1 < attempts && isTransientIOError(error) {
                    Thread.sleep(forTimeInterval: delay)
                    continue
                }
                throw error
            }
        }
        throw lastError!
    }

    public static func readOnboardCustomBacklight(transport: YogoTransport) throws -> [UInt8] {
        try retryOnTransientIO {
            try OnboardCustomBacklightTransaction.read(session: HIDSession(transport: transport))
        }
    }

    public static func writeOnboardCustomBacklight(
        transport: YogoTransport,
        keys: [RGBColor],
        backupDirectory: URL,
        reason: String = "yogopulse-custom-backlight",
        saveBackup: Bool = true
    ) throws -> (backupURL: URL, latestBackupURL: URL, applied384: [UInt8]) {
        var didBeginWrite = false
        do {
            return try OnboardCustomBacklightTransaction.apply(
                session: HIDSession(transport: transport),
                keys: keys,
                backupDirectory: backupDirectory,
                reason: reason,
                saveBackup: saveBackup,
                onBeforeWrite: { didBeginWrite = true }
            )
        } catch where !didBeginWrite && isTransientIOError(error) {
            Thread.sleep(forTimeInterval: 0.12)
            return try OnboardCustomBacklightTransaction.apply(
                session: HIDSession(transport: transport),
                keys: keys,
                backupDirectory: backupDirectory,
                reason: reason,
                saveBackup: saveBackup
            )
        }
    }

    public static func restoreOnboardCustomBacklight(
        transport: YogoTransport,
        original384: [UInt8]
    ) throws {
        var didBeginWrite = false
        do {
            try OnboardCustomBacklightTransaction.restore(
                session: HIDSession(transport: transport),
                original384: original384,
                onBeforeWrite: { didBeginWrite = true }
            )
        } catch where !didBeginWrite && isTransientIOError(error) {
            Thread.sleep(forTimeInterval: 0.12)
            try OnboardCustomBacklightTransaction.restore(
                session: HIDSession(transport: transport),
                original384: original384
            )
        }
    }

    public static func readOnboardDotMatrix(transport: YogoTransport) throws -> [UInt8] {
        try retryOnTransientIO {
            try OnboardDotMatrixTransaction.read(session: HIDSession(transport: transport))
        }
    }

    public static func writeOnboardDotMatrix(
        transport: YogoTransport,
        pixels: [RGBColor],
        backupDirectory: URL,
        reason: String = "yogopulse-custom-dot-matrix"
    ) throws -> (backupURL: URL, latestBackupURL: URL, applied108: [UInt8]) {
        var didBeginWrite = false
        do {
            return try OnboardDotMatrixTransaction.apply(
                session: HIDSession(transport: transport),
                pixels: pixels,
                backupDirectory: backupDirectory,
                reason: reason,
                onBeforeWrite: { didBeginWrite = true }
            )
        } catch where !didBeginWrite && isTransientIOError(error) {
            Thread.sleep(forTimeInterval: 0.12)
            return try OnboardDotMatrixTransaction.apply(
                session: HIDSession(transport: transport),
                pixels: pixels,
                backupDirectory: backupDirectory,
                reason: reason
            )
        }
    }

    public static func restoreOnboardDotMatrix(
        transport: YogoTransport,
        original108: [UInt8]
    ) throws {
        var didBeginWrite = false
        do {
            try OnboardDotMatrixTransaction.restore(
                session: HIDSession(transport: transport),
                original108: original108,
                onBeforeWrite: { didBeginWrite = true }
            )
        } catch where !didBeginWrite && isTransientIOError(error) {
            Thread.sleep(forTimeInterval: 0.12)
            try OnboardDotMatrixTransaction.restore(
                session: HIDSession(transport: transport),
                original108: original108
            )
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

/// Deterministic, mock-testable 384-byte keymap layer transaction engine (`0x1A/0x1B` Base & `0x1C/0x1D` Fn).
/// Always backs up the current 384B table atomically before writing (retaining 30 timestamped backups),
/// polls with Flash-settle verification, and rolls back to the original 384B on any verification mismatch.
public enum OnboardKeymapTransaction {
    public static func readLayer(session: HIDTransportSession, layer: OnboardKeyLayer) throws -> [UInt8] {
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }
        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }
        let bytes = try session.read(command: layer.readCommand, count: OnboardNormalLayerCodec.layerByteCount)
        guard bytes.count == OnboardNormalLayerCodec.layerByteCount else {
            throw OnboardKeymapError.invalidLayerLength(expected: OnboardNormalLayerCodec.layerByteCount, actual: bytes.count)
        }
        return bytes
    }

    public static func readDefaultLayer(session: HIDTransportSession, layer: OnboardKeyLayer) throws -> [UInt8] {
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }
        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }
        let bytes = try session.read(command: layer.defaultCommand, count: OnboardNormalLayerCodec.layerByteCount)
        guard bytes.count == OnboardNormalLayerCodec.layerByteCount else {
            throw OnboardKeymapError.invalidLayerLength(expected: OnboardNormalLayerCodec.layerByteCount, actual: bytes.count)
        }
        return bytes
    }

    /// Reads the `0x2C` macro block using an already-opened vendor session (read-only, capped at 1024B).
    public static func readMacroBlock(session: HIDTransportSession) throws -> [UInt8] {
        let firstChunkLength = min(session.transport.payloadCapacity, 16)
        let header = try session.request(command: 0x2C, offset: 0, length: firstChunkLength, payload: [])
        if header.count >= 4, header[0] == 0xAA, header[1] == 0x55 {
            let totalLength = min(OnboardMacroLibrary.maxCapacityBytes, max(firstChunkLength, Int(header[2]) | (Int(header[3]) << 8)))
            var fullMacro = header
            var offset = header.count
            while offset < totalLength {
                let len = min(session.transport.payloadCapacity, totalLength - offset)
                fullMacro += try session.request(command: 0x2C, offset: offset, length: len, payload: [])
                offset += len
            }
            return fullMacro
        }
        return header
    }

    public static func apply(
        session: HIDTransportSession,
        layer: OnboardKeyLayer = .base,
        patches: [OnboardSlotPatch],
        backupDirectory: URL,
        reason: String = "yogopulse-side-knob-remap",
        maxVerifyPolls: Int = 6,
        pollInterval: TimeInterval = 0.05,
        sleepAction: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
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

        let original = try session.read(command: layer.readCommand, count: OnboardNormalLayerCodec.layerByteCount)
        guard original.count == OnboardNormalLayerCodec.layerByteCount else {
            throw OnboardKeymapError.invalidLayerLength(
                expected: OnboardNormalLayerCodec.layerByteCount,
                actual: original.count
            )
        }

        let updated = try OnboardNormalLayerCodec.apply(patches: patches, to: original)
        return try backupWriteAndVerify(
            session: session,
            info: info,
            layer: layer,
            original: original,
            updated: updated,
            patchedSlots: patches.map(\.slot),
            backupDirectory: backupDirectory,
            reason: reason,
            maxVerifyPolls: maxVerifyPolls,
            pollInterval: pollInterval,
            sleepAction: sleepAction,
            now: now
        )
    }

    public static func applyFullLayer(
        session: HIDTransportSession,
        layer: OnboardKeyLayer,
        updatedBytes: [UInt8],
        backupDirectory: URL,
        reason: String = "yogopulse-onboard-keymap",
        maxVerifyPolls: Int = 6,
        pollInterval: TimeInterval = 0.05,
        sleepAction: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        now: Date = Date()
    ) throws -> OnboardKeymapWriteResult {
        guard updatedBytes.count == OnboardNormalLayerCodec.layerByteCount else {
            throw OnboardKeymapError.invalidLayerLength(
                expected: OnboardNormalLayerCodec.layerByteCount,
                actual: updatedBytes.count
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

        let original = try session.read(command: layer.readCommand, count: OnboardNormalLayerCodec.layerByteCount)
        guard original.count == OnboardNormalLayerCodec.layerByteCount else {
            throw OnboardKeymapError.invalidLayerLength(
                expected: OnboardNormalLayerCodec.layerByteCount,
                actual: original.count
            )
        }

        let changed = OnboardKeySlotCatalog.modifiedSlots(original: original, draft: updatedBytes)
        return try backupWriteAndVerify(
            session: session,
            info: info,
            layer: layer,
            original: original,
            updated: updatedBytes,
            patchedSlots: changed,
            backupDirectory: backupDirectory,
            reason: reason,
            maxVerifyPolls: maxVerifyPolls,
            pollInterval: pollInterval,
            sleepAction: sleepAction,
            now: now
        )
    }

    public static func restore(
        session: HIDTransportSession,
        layer: OnboardKeyLayer = .base,
        originalBytes: [UInt8],
        maxVerifyPolls: Int = 6,
        pollInterval: TimeInterval = 0.05,
        sleepAction: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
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

        let before = try session.read(command: layer.readCommand, count: OnboardNormalLayerCodec.layerByteCount)
        try writeFragments(command: layer.writeCommand, payload: originalBytes, on: session)
        let verified = try verifyWithFlashSettle(
            session: session,
            command: layer.readCommand,
            expected: originalBytes,
            maxVerifyPolls: maxVerifyPolls,
            pollInterval: pollInterval,
            sleepAction: sleepAction
        )
        if !verified.matched {
            let mismatchSlot = OnboardNormalLayerCodec.firstMismatchingSlot(expected: originalBytes, actual: verified.lastReadBack)
            try? writeFragments(command: layer.writeCommand, payload: before, on: session)
            throw OnboardKeymapError.readBackMismatch(slot: mismatchSlot)
        }
    }

    private static func backupWriteAndVerify(
        session: HIDTransportSession,
        info: YogoDeviceInfo,
        layer: OnboardKeyLayer,
        original: [UInt8],
        updated: [UInt8],
        patchedSlots: [Int],
        backupDirectory: URL,
        reason: String,
        maxVerifyPolls: Int,
        pollInterval: TimeInterval,
        sleepAction: (TimeInterval) -> Void,
        now: Date
    ) throws -> OnboardKeymapWriteResult {
        let backup = try OnboardKeymapBackup(
            createdAt: now,
            transport: session.transport,
            firmwareVersion: info.firmwareVersion,
            layerCommand: layer.readCommand,
            originalBytes: original,
            reason: reason
        )
        let saved = try OnboardNormalLayerCodec.saveBackup(
            backup,
            in: backupDirectory,
            prefix: layer.backupPrefix,
            latestFileName: layer.latestBackupFileName
        )

        try writeFragments(command: layer.writeCommand, payload: updated, on: session)

        let verified = try verifyWithFlashSettle(
            session: session,
            command: layer.readCommand,
            expected: updated,
            maxVerifyPolls: maxVerifyPolls,
            pollInterval: pollInterval,
            sleepAction: sleepAction
        )
        if !verified.matched {
            let mismatchSlot = OnboardNormalLayerCodec.firstMismatchingSlot(expected: updated, actual: verified.lastReadBack)
            try? writeFragments(command: layer.writeCommand, payload: original, on: session)
            throw OnboardKeymapError.readBackMismatch(slot: mismatchSlot)
        }

        return OnboardKeymapWriteResult(
            backupURL: saved.timestampedURL,
            latestBackupURL: saved.latestURL,
            originalBytes: original,
            appliedBytes: updated,
            patchedSlots: patchedSlots
        )
    }

    private static func verifyWithFlashSettle(
        session: HIDTransportSession,
        command: UInt8,
        expected: [UInt8],
        maxVerifyPolls: Int,
        pollInterval: TimeInterval,
        sleepAction: (TimeInterval) -> Void
    ) throws -> (matched: Bool, lastReadBack: [UInt8]) {
        var lastReadBack = [UInt8]()
        let polls = max(1, maxVerifyPolls)
        for attempt in 0..<polls {
            if pollInterval > 0 {
                sleepAction(pollInterval)
            }
            do {
                lastReadBack = try session.read(command: command, count: expected.count)
                if lastReadBack == expected {
                    return (true, lastReadBack)
                }
            } catch {
                if attempt + 1 < polls, isTransient(error) {
                    continue
                }
                throw error
            }
        }
        return (false, lastReadBack)
    }

    private static func isTransient(_ error: Error) -> Bool {
        if case YogoHIDError.timeout = error { return true }
        if case YogoHIDError.sendFailed = error { return true }
        return false
    }

    private static func writeFragments(command: UInt8, payload: [UInt8], on session: HIDTransportSession) throws {
        for req in HIDRequest.fragments(command: command, payload: payload, transport: session.transport, startingSequence: 0) {
            try session.request(command: req.command, offset: req.offset, length: req.length, payload: req.payload)
        }
    }
}

public struct OnboardMacroWriteResult: Equatable, Sendable {
    public let backupURL: URL
    public let latestBackupURL: URL
    public let originalBytes: [UInt8]
    public let appliedBytes: [UInt8]
    public let library: OnboardMacroLibrary

    public init(
        backupURL: URL,
        latestBackupURL: URL,
        originalBytes: [UInt8],
        appliedBytes: [UInt8],
        library: OnboardMacroLibrary
    ) {
        self.backupURL = backupURL
        self.latestBackupURL = latestBackupURL
        self.originalBytes = originalBytes
        self.appliedBytes = appliedBytes
        self.library = library
    }
}

/// Deterministic, mock-testable `0x2C / 0x2D` onboard macro library transaction engine (`<= 1024B`).
/// Never treats unreadable existing `0x2C` bytes as an empty library; always backs up atomically
/// before writing `0x2D`, polls Flash read-back, and rolls back automatically on mismatch.
public enum OnboardMacroTransaction {
    public static func readMacro(session: HIDTransportSession) throws -> [UInt8] {
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }
        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }
        return try OnboardKeymapTransaction.readMacroBlock(session: session)
    }

    public static func apply(
        session: HIDTransportSession,
        updatedBytes: [UInt8],
        backupDirectory: URL,
        reason: String = "yogopulse-onboard-macro",
        allowOverwriteUnrecognized: Bool = false,
        maxVerifyPolls: Int = 6,
        pollInterval: TimeInterval = 0.05,
        sleepAction: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        now: Date = Date()
    ) throws -> OnboardMacroWriteResult {
        let targetLibrary = try OnboardMacroCodec.decode(updatedBytes)
        guard updatedBytes.count <= OnboardMacroLibrary.maxCapacityBytes else {
            throw OnboardMacroError.exceedsMaxCapacity(
                actual: updatedBytes.count,
                max: OnboardMacroLibrary.maxCapacityBytes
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

        let original = try OnboardKeymapTransaction.readMacroBlock(session: session)
        let originalDecoded = try? OnboardMacroCodec.decode(original)
        if originalDecoded == nil && !OnboardMacroCodec.isAllZeroOrEmpty(original) && !allowOverwriteUnrecognized {
            let preview = original.prefix(8).map { String(format: "%02X", $0) }.joined(separator: " ")
            throw OnboardMacroError.unrecognizedExistingData("前 \(min(8, original.count)) 字节：\(preview)")
        }

        let backup = OnboardMacroBackup(
            createdAt: now,
            transport: session.transport,
            firmwareVersion: info.firmwareVersion,
            originalBytes: original,
            reason: reason
        )
        let saved = try OnboardMacroBackupStore.saveBackup(backup, in: backupDirectory)

        try writeMacroFragments(payload: updatedBytes, on: session)

        let verified = try verifyMacroWithFlashSettle(
            session: session,
            expected: updatedBytes,
            maxVerifyPolls: maxVerifyPolls,
            pollInterval: pollInterval,
            sleepAction: sleepAction
        )
        if !verified {
            if let rollback = originalDecoded?.rawBytes,
               rollback.count <= OnboardMacroLibrary.maxCapacityBytes {
                try? writeMacroFragments(payload: rollback, on: session)
            }
            throw OnboardMacroError.readBackMismatch
        }

        return OnboardMacroWriteResult(
            backupURL: saved.timestampedURL,
            latestBackupURL: saved.latestURL,
            originalBytes: original,
            appliedBytes: updatedBytes,
            library: targetLibrary
        )
    }

    @discardableResult
    public static func restore(
        session: HIDTransportSession,
        originalBytes: [UInt8],
        maxVerifyPolls: Int = 6,
        pollInterval: TimeInterval = 0.05,
        sleepAction: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) throws -> OnboardMacroLibrary {
        let library = try OnboardMacroCodec.decode(originalBytes)
        guard originalBytes.count <= OnboardMacroLibrary.maxCapacityBytes else {
            throw OnboardMacroError.exceedsMaxCapacity(
                actual: originalBytes.count,
                max: OnboardMacroLibrary.maxCapacityBytes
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

        let before = try? OnboardKeymapTransaction.readMacroBlock(session: session)
        try writeMacroFragments(payload: originalBytes, on: session)

        let verified = try verifyMacroWithFlashSettle(
            session: session,
            expected: originalBytes,
            maxVerifyPolls: maxVerifyPolls,
            pollInterval: pollInterval,
            sleepAction: sleepAction
        )
        if !verified {
            if let before,
               let rollback = try? OnboardMacroCodec.decode(before).rawBytes,
               rollback.count <= OnboardMacroLibrary.maxCapacityBytes {
                try? writeMacroFragments(payload: rollback, on: session)
            }
            throw OnboardMacroError.readBackMismatch
        }
        return library
    }

    private static func writeMacroFragments(payload: [UInt8], on session: HIDTransportSession) throws {
        guard payload.count <= OnboardMacroLibrary.maxCapacityBytes else {
            throw OnboardMacroError.exceedsMaxCapacity(actual: payload.count, max: OnboardMacroLibrary.maxCapacityBytes)
        }
        for req in HIDRequest.fragments(command: 0x2D, payload: payload, transport: session.transport, startingSequence: 0) {
            guard req.offset + req.length <= OnboardMacroLibrary.maxCapacityBytes else {
                throw OnboardMacroError.exceedsMaxCapacity(
                    actual: req.offset + req.length,
                    max: OnboardMacroLibrary.maxCapacityBytes
                )
            }
            try session.request(command: req.command, offset: req.offset, length: req.length, payload: req.payload)
        }
    }

    private static func verifyMacroWithFlashSettle(
        session: HIDTransportSession,
        expected: [UInt8],
        maxVerifyPolls: Int,
        pollInterval: TimeInterval,
        sleepAction: (TimeInterval) -> Void
    ) throws -> Bool {
        let polls = max(1, maxVerifyPolls)
        for attempt in 0..<polls {
            if pollInterval > 0 {
                sleepAction(pollInterval)
            }
            do {
                let readBack = try OnboardKeymapTransaction.readMacroBlock(session: session)
                if readBack.count >= expected.count && Array(readBack.prefix(expected.count)) == expected {
                    return true
                }
            } catch {
                if attempt + 1 < polls, isTransient(error) {
                    continue
                }
                throw error
            }
        }
        return false
    }

    private static func isTransient(_ error: Error) -> Bool {
        if case YogoHIDError.timeout = error { return true }
        if case YogoHIDError.sendFailed = error { return true }
        return false
    }
}

/// Mock-testable 64-byte `0x14 / 0x15` full-settings transaction engine
/// (wired: 56 + 8; wireless: 24 + 24 + 16). Preserves all unknown/reserved bytes,
/// saves atomic backup before writing, verifies exact byte equality, and rolls back on mismatch.
public enum OnboardSettingsTransaction {
    public static func readFull64(session: HIDTransportSession) throws -> [UInt8] {
        switch session.transport {
        case .wired:
            let head = try session.request(command: 0x14, offset: 0, length: 56, payload: [])
            let tail = try session.request(command: 0x14, offset: 56, length: 8, payload: [])
            let combined = head + tail
            guard combined.count == YogoOnboardSettings.fullByteCount else {
                throw OnboardSettingsError.invalidLength(expected: YogoOnboardSettings.fullByteCount, actual: combined.count)
            }
            return combined
        case .wireless:
            let bytes = try session.read(command: 0x14, count: YogoOnboardSettings.fullByteCount)
            guard bytes.count == YogoOnboardSettings.fullByteCount else {
                throw OnboardSettingsError.invalidLength(expected: YogoOnboardSettings.fullByteCount, actual: bytes.count)
            }
            return bytes
        }
    }

    public static func writeFull64(bytes: [UInt8], on session: HIDTransportSession) throws {
        guard bytes.count == YogoOnboardSettings.fullByteCount else {
            throw OnboardSettingsError.invalidLength(expected: YogoOnboardSettings.fullByteCount, actual: bytes.count)
        }
        for req in HIDRequest.fragments(command: 0x15, payload: bytes, transport: session.transport, startingSequence: 0) {
            try session.request(command: req.command, offset: req.offset, length: req.length, payload: req.payload)
        }
    }

    public static func apply(
        session: HIDTransportSession,
        patch: OnboardSettingsPatch,
        backupDirectory: URL,
        reason: String = "yogopulse-onboard-settings",
        maxVerifyPolls: Int = 8,
        pollInterval: TimeInterval = 0.05,
        sleepAction: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        now: Date = Date()
    ) throws -> OnboardSettingsWriteResult {
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }

        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }

        let originalBytes = try readFull64(session: session)
        let originalSettings = try YogoOnboardSettings(rawBytes: originalBytes)

        let backup = OnboardBinaryBackup(
            createdAt: now,
            transport: session.transport,
            firmwareVersion: info.firmwareVersion,
            command: 0x14,
            originalBytes: originalBytes,
            reason: reason
        )
        let saved = try OnboardSettingsCodec.saveBackup(
            backup,
            prefix: "onboard-settings",
            latestFileName: OnboardSettingsCodec.settingsLatestFileName,
            in: backupDirectory
        )

        let updatedSettings = try originalSettings.applying(patch)
        let updatedBytes = updatedSettings.rawBytes
        try writeFull64(bytes: updatedBytes, on: session)

        var lastReadBack = [UInt8]()
        var verified = false
        for attempt in 0..<max(1, maxVerifyPolls) {
            lastReadBack = try readFull64(session: session)
            if lastReadBack == updatedBytes {
                verified = true
                break
            }
            if attempt + 1 < maxVerifyPolls {
                sleepAction(pollInterval)
            }
        }
        guard verified else {
            let mismatchOffset = OnboardSettingsCodec.firstMismatchOffset(expected: updatedBytes, actual: lastReadBack)
            try? writeFull64(bytes: originalBytes, on: session)
            throw OnboardSettingsError.readBackMismatch(command: 0x15, offset: mismatchOffset)
        }

        return OnboardSettingsWriteResult(
            backupURL: saved.timestampedURL,
            latestBackupURL: saved.latestURL,
            originalBytes: originalBytes,
            appliedBytes: updatedBytes,
            settings: updatedSettings
        )
    }

    public static func restore(
        session: HIDTransportSession,
        originalBytes: [UInt8],
        maxVerifyPolls: Int = 8,
        pollInterval: TimeInterval = 0.05,
        sleepAction: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) throws -> YogoOnboardSettings {
        guard originalBytes.count == YogoOnboardSettings.fullByteCount else {
            throw OnboardSettingsError.invalidLength(expected: YogoOnboardSettings.fullByteCount, actual: originalBytes.count)
        }
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }

        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }

        let before = try readFull64(session: session)
        try writeFull64(bytes: originalBytes, on: session)

        var lastReadBack = [UInt8]()
        for attempt in 0..<max(1, maxVerifyPolls) {
            lastReadBack = try readFull64(session: session)
            if lastReadBack == originalBytes {
                return try YogoOnboardSettings(rawBytes: originalBytes)
            }
            if attempt + 1 < maxVerifyPolls {
                sleepAction(pollInterval)
            }
        }
        let mismatchOffset = OnboardSettingsCodec.firstMismatchOffset(expected: originalBytes, actual: lastReadBack)
        try? writeFull64(bytes: before, on: session)
        throw OnboardSettingsError.readBackMismatch(command: 0x15, offset: mismatchOffset)
    }
}

/// Mock-testable `0x22 / 0x23` 384-byte custom per-key backlight transaction engine.
public enum OnboardCustomBacklightTransaction {
    public static func read(session: HIDTransportSession) throws -> [UInt8] {
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }
        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }
        let bytes = try session.read(command: 0x22, count: OnboardCustomBacklightCodec.blockByteCount)
        guard bytes.count == OnboardCustomBacklightCodec.blockByteCount else {
            throw OnboardSettingsError.invalidLength(expected: OnboardCustomBacklightCodec.blockByteCount, actual: bytes.count)
        }
        return bytes
    }

    public static func apply(
        session: HIDTransportSession,
        keys: [RGBColor],
        backupDirectory: URL,
        reason: String = "yogopulse-custom-backlight",
        saveBackup: Bool = true,
        maxVerifyPolls: Int = 6,
        pollInterval: TimeInterval = 0.05,
        sleepAction: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        onBeforeWrite: (() -> Void)? = nil,
        now: Date = Date()
    ) throws -> (backupURL: URL, latestBackupURL: URL, applied384: [UInt8]) {
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }

        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }

        let original = try session.read(command: 0x22, count: OnboardCustomBacklightCodec.blockByteCount)
        guard original.count == OnboardCustomBacklightCodec.blockByteCount else {
            throw OnboardSettingsError.invalidLength(expected: OnboardCustomBacklightCodec.blockByteCount, actual: original.count)
        }

        let latestURL = backupDirectory.appendingPathComponent(OnboardSettingsCodec.customBacklightLatestFileName)
        let saved: (timestampedURL: URL, latestURL: URL)
        if saveBackup {
            let backup = OnboardBinaryBackup(
                createdAt: now,
                transport: session.transport,
                firmwareVersion: info.firmwareVersion,
                command: 0x22,
                originalBytes: original,
                reason: reason
            )
            saved = try OnboardSettingsCodec.saveBackup(
                backup,
                prefix: "onboard-custom-backlight",
                latestFileName: OnboardSettingsCodec.customBacklightLatestFileName,
                in: backupDirectory
            )
        } else {
            saved = (latestURL, latestURL)
        }

        let updated = try OnboardCustomBacklightCodec.encodeKeys(keys, preserving: original)
        onBeforeWrite?()
        try writeFragments(command: 0x23, payload: updated, on: session)
        let verified = try verifyWithFlashSettle(
            session: session,
            command: 0x22,
            expected: updated,
            maxVerifyPolls: maxVerifyPolls,
            pollInterval: pollInterval,
            sleepAction: sleepAction
        )
        if !verified.matched {
            let offset = OnboardSettingsCodec.firstMismatchOffset(expected: updated, actual: verified.lastReadBack)
            try? writeFragments(command: 0x23, payload: original, on: session)
            throw OnboardSettingsError.readBackMismatch(command: 0x23, offset: offset)
        }
        return (saved.timestampedURL, saved.latestURL, updated)
    }

    public static func restore(
        session: HIDTransportSession,
        original384: [UInt8],
        maxVerifyPolls: Int = 6,
        pollInterval: TimeInterval = 0.05,
        sleepAction: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        onBeforeWrite: (() -> Void)? = nil
    ) throws {
        guard original384.count == OnboardCustomBacklightCodec.blockByteCount else {
            throw OnboardSettingsError.invalidLength(expected: OnboardCustomBacklightCodec.blockByteCount, actual: original384.count)
        }
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }
        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }
        let before = try session.read(command: 0x22, count: OnboardCustomBacklightCodec.blockByteCount)
        onBeforeWrite?()
        try writeFragments(command: 0x23, payload: original384, on: session)
        let verified = try verifyWithFlashSettle(
            session: session,
            command: 0x22,
            expected: original384,
            maxVerifyPolls: maxVerifyPolls,
            pollInterval: pollInterval,
            sleepAction: sleepAction
        )
        if !verified.matched {
            let offset = OnboardSettingsCodec.firstMismatchOffset(expected: original384, actual: verified.lastReadBack)
            try? writeFragments(command: 0x23, payload: before, on: session)
            throw OnboardSettingsError.readBackMismatch(command: 0x23, offset: offset)
        }
    }

    private static func verifyWithFlashSettle(
        session: HIDTransportSession,
        command: UInt8,
        expected: [UInt8],
        maxVerifyPolls: Int,
        pollInterval: TimeInterval,
        sleepAction: (TimeInterval) -> Void
    ) throws -> (matched: Bool, lastReadBack: [UInt8]) {
        var lastReadBack = [UInt8]()
        let polls = max(1, maxVerifyPolls)
        for attempt in 0..<polls {
            if pollInterval > 0 {
                sleepAction(pollInterval)
            }
            do {
                lastReadBack = try session.read(command: command, count: expected.count)
                if lastReadBack == expected {
                    return (true, lastReadBack)
                }
            } catch {
                if attempt + 1 < polls,
                   (isTransient(error)) {
                    continue
                }
                throw error
            }
        }
        return (false, lastReadBack)
    }

    private static func isTransient(_ error: Error) -> Bool {
        if case YogoHIDError.timeout = error { return true }
        if case YogoHIDError.sendFailed = error { return true }
        return false
    }

    private static func writeFragments(command: UInt8, payload: [UInt8], on session: HIDTransportSession) throws {
        for req in HIDRequest.fragments(command: command, payload: payload, transport: session.transport, startingSequence: 0) {
            try session.request(command: req.command, offset: req.offset, length: req.length, payload: req.payload)
        }
    }
}

/// Mock-testable `0x3A / 0x3B` 108-byte static 6×6 dot-matrix transaction engine.
public enum OnboardDotMatrixTransaction {
    public static func read(session: HIDTransportSession) throws -> [UInt8] {
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }
        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }
        let bytes = try session.read(command: 0x3A, count: OnboardStaticDotSlot.byteCount)
        guard bytes.count == OnboardStaticDotSlot.byteCount else {
            throw OnboardSettingsError.invalidLength(expected: OnboardStaticDotSlot.byteCount, actual: bytes.count)
        }
        return bytes
    }

    public static func apply(
        session: HIDTransportSession,
        pixels: [RGBColor],
        backupDirectory: URL,
        reason: String = "yogopulse-custom-dot-matrix",
        maxVerifyPolls: Int = 6,
        pollInterval: TimeInterval = 0.05,
        sleepAction: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        onBeforeWrite: (() -> Void)? = nil,
        now: Date = Date()
    ) throws -> (backupURL: URL, latestBackupURL: URL, applied108: [UInt8]) {
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }

        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }

        let original = try session.read(command: 0x3A, count: OnboardStaticDotSlot.byteCount)
        guard original.count == OnboardStaticDotSlot.byteCount else {
            throw OnboardSettingsError.invalidLength(expected: OnboardStaticDotSlot.byteCount, actual: original.count)
        }

        let backup = OnboardBinaryBackup(
            createdAt: now,
            transport: session.transport,
            firmwareVersion: info.firmwareVersion,
            command: 0x3A,
            originalBytes: original,
            reason: reason
        )
        let saved = try OnboardSettingsCodec.saveBackup(
            backup,
            prefix: "onboard-dot-matrix",
            latestFileName: OnboardSettingsCodec.dotMatrixLatestFileName,
            in: backupDirectory
        )

        let updated = try OnboardStaticDotSlot.encode108Bytes(from: pixels)
        onBeforeWrite?()
        try writeFragments(command: 0x3B, payload: updated, on: session)
        let verified = try verifyWithFlashSettle(
            session: session,
            command: 0x3A,
            expected: updated,
            maxVerifyPolls: maxVerifyPolls,
            pollInterval: pollInterval,
            sleepAction: sleepAction
        )
        if !verified.matched {
            let offset = OnboardSettingsCodec.firstMismatchOffset(expected: updated, actual: verified.lastReadBack)
            try? writeFragments(command: 0x3B, payload: original, on: session)
            throw OnboardSettingsError.readBackMismatch(command: 0x3B, offset: offset)
        }
        return (saved.timestampedURL, saved.latestURL, updated)
    }

    public static func restore(
        session: HIDTransportSession,
        original108: [UInt8],
        maxVerifyPolls: Int = 6,
        pollInterval: TimeInterval = 0.05,
        sleepAction: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        onBeforeWrite: (() -> Void)? = nil
    ) throws {
        guard original108.count == OnboardStaticDotSlot.byteCount else {
            throw OnboardSettingsError.invalidLength(expected: OnboardStaticDotSlot.byteCount, actual: original108.count)
        }
        try session.open()
        defer { session.close() }
        try session.request(command: 0x10)
        defer { _ = try? session.request(command: 0x11) }
        let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
        guard info.matchesKeyboard(on: session.transport) else {
            throw YogoHIDError.mismatchedDevice
        }
        let before = try session.read(command: 0x3A, count: OnboardStaticDotSlot.byteCount)
        onBeforeWrite?()
        try writeFragments(command: 0x3B, payload: original108, on: session)
        let verified = try verifyWithFlashSettle(
            session: session,
            command: 0x3A,
            expected: original108,
            maxVerifyPolls: maxVerifyPolls,
            pollInterval: pollInterval,
            sleepAction: sleepAction
        )
        if !verified.matched {
            let offset = OnboardSettingsCodec.firstMismatchOffset(expected: original108, actual: verified.lastReadBack)
            try? writeFragments(command: 0x3B, payload: before, on: session)
            throw OnboardSettingsError.readBackMismatch(command: 0x3B, offset: offset)
        }
    }

    private static func verifyWithFlashSettle(
        session: HIDTransportSession,
        command: UInt8,
        expected: [UInt8],
        maxVerifyPolls: Int,
        pollInterval: TimeInterval,
        sleepAction: (TimeInterval) -> Void
    ) throws -> (matched: Bool, lastReadBack: [UInt8]) {
        var lastReadBack = [UInt8]()
        let polls = max(1, maxVerifyPolls)
        for attempt in 0..<polls {
            if pollInterval > 0 {
                sleepAction(pollInterval)
            }
            do {
                lastReadBack = try session.read(command: command, count: expected.count)
                if lastReadBack == expected {
                    return (true, lastReadBack)
                }
            } catch {
                if attempt + 1 < polls, isTransient(error) {
                    continue
                }
                throw error
            }
        }
        return (false, lastReadBack)
    }

    private static func isTransient(_ error: Error) -> Bool {
        if case YogoHIDError.timeout = error { return true }
        if case YogoHIDError.sendFailed = error { return true }
        return false
    }

    private static func writeFragments(command: UInt8, payload: [UInt8], on session: HIDTransportSession) throws {
        for req in HIDRequest.fragments(command: command, payload: payload, transport: session.transport, startingSequence: 0) {
            try session.request(command: req.command, offset: req.offset, length: req.length, payload: req.payload)
        }
    }
}

public struct WirelessBenchmarkCaseResult: Codable, Equatable, Sendable {
    public let channel: String
    public let strategy: String
    public let targetFPS: Double
    public let actualFPS: Double
    public let framesAttempted: Int
    public let framesSucceeded: Int
    public let packetsSent: Int
    public let avgPacketsPerFrame: Double
    public let errorCount: Int
    public let rttP50Ms: Double
    public let rttP95Ms: Double
    public let rttMaxMs: Double
}

public struct WirelessBenchmarkReport: Codable, Equatable, Sendable {
    public let capturedAt: Date
    public let transport: YogoTransport
    public let durationPerCaseSeconds: Double
    public let singlePacketRTTP50Ms: Double
    public let singlePacketRTTP95Ms: Double
    public let singlePacketRTTMaxMs: Double
    public let results: [WirelessBenchmarkCaseResult]
    public let configurationRestored: Bool
}

/// Controlled, recovery-protected 2.4G / wired throughput benchmark comparing
/// full-frame vs dirty-range differential streaming across target frame rates.
/// Only executed when explicitly invoked by the user via `yogopulse-cli wireless-bench`.
public enum WirelessBenchmarkRunner {
    public static func run(
        transport: YogoTransport = .wireless,
        fpsList: [Double] = [10, 15, 20, 25, 30],
        durationPerCase: TimeInterval = 2.0,
        includeDot: Bool = true,
        includeBacklight: Bool = true
    ) throws -> WirelessBenchmarkReport {
        try DeviceOperationLock.withLock {
            let store = FileRecoveryStore()
            guard try store.load() == nil else {
                throw LightingSessionError.recoveryPending
            }
            let session = HIDSession(transport: transport)
            var results: [WirelessBenchmarkCaseResult] = []

            // 1. Measure single-packet read RTT (command 0x10 ping).
            let probeRTTs: [Double] = try {
                try session.open()
                defer { session.close() }
                var samples: [Double] = []
                for _ in 0..<25 {
                    let start = ProcessInfo.processInfo.systemUptime
                    _ = try session.request(command: 0x10)
                    samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000.0)
                }
                _ = try? session.request(command: 0x11)
                return samples.sorted()
            }()

            func percentile(_ sorted: [Double], _ p: Double) -> Double {
                guard !sorted.isEmpty else { return 0 }
                let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
                return (sorted[idx] * 100.0).rounded() / 100.0
            }

            let black = RGBColor(red: 0, green: 0, blue: 0)
            let cyan = RGBColor(red: 0, green: 215, blue: 235)
            let purple = RGBColor(red: 170, green: 60, blue: 255)

            func makeDotFrame(step: Int) -> LightingFrame {
                var pixels = [RGBColor](repeating: black, count: 36)
                let head = step % 36
                pixels[head] = cyan
                pixels[(head + 35) % 36] = purple
                return try! LightingFrame(pixels: pixels, keys: nil)
            }

            func makeKeyFrame(step: Int) -> LightingFrame {
                var keys = [RGBColor](repeating: black, count: YogoKeyLayout.keyCount)
                let head = step % YogoKeyLayout.keyCount
                keys[head] = cyan
                keys[(head + 1) % YogoKeyLayout.keyCount] = purple
                return try! LightingFrame(pixels: nil, keys: keys)
            }

            var configs: [(channel: String, isDot: Bool, differential: Bool)] = []
            if includeDot {
                configs.append(("dot(0x3C)", true, false))
                configs.append(("dot(0x3C)", true, true))
            }
            if includeBacklight {
                configs.append(("backlight(0x2E)", false, false))
                configs.append(("backlight(0x2E)", false, true))
            }

            var allRestored = true
            for cfg in configs {
                for targetFPS in fpsList where targetFPS > 0 {
                    let benchSession = HIDSession(transport: transport)
                    let benchMachine = LightingSessionStateMachine(
                        session: benchSession,
                        recoveryStore: store,
                        enableDifferentialStreaming: cfg.differential
                    )
                    var rtts: [Double] = []
                    var attempted = 0
                    var succeeded = 0
                    var errors = 0
                    var packets = 0
                    let start = ProcessInfo.processInfo.systemUptime
                    let interval = 1.0 / targetFPS
                    var step = 0
                    while (ProcessInfo.processInfo.systemUptime - start) < durationPerCase {
                        let frameStart = ProcessInfo.processInfo.systemUptime
                        let frame = cfg.isDot ? makeDotFrame(step: step) : makeKeyFrame(step: step)
                        attempted += 1
                        let prevCount = estimatePacketCount(isDot: cfg.isDot, differential: cfg.differential, isFirst: step == 0, transport: transport)
                        do {
                            let sent = try benchMachine.apply(frame: frame, now: frameStart - start, refreshInterval: nil)
                            if sent {
                                succeeded += 1
                                packets += prevCount
                            }
                            rtts.append((ProcessInfo.processInfo.systemUptime - frameStart) * 1000.0)
                        } catch {
                            errors += 1
                        }
                        step += 1
                        let nextAt = start + Double(step) * interval
                        let remaining = nextAt - ProcessInfo.processInfo.systemUptime
                        if remaining > 0.001 {
                            Thread.sleep(forTimeInterval: remaining)
                        }
                    }
                    let elapsed = max(0.001, ProcessInfo.processInfo.systemUptime - start)
                    do {
                        try benchMachine.endAndRestore()
                    } catch {
                        benchMachine.handleDisconnect()
                        allRestored = false
                    }
                    rtts.sort()
                    results.append(WirelessBenchmarkCaseResult(
                        channel: cfg.channel,
                        strategy: cfg.differential ? "differential" : "full",
                        targetFPS: targetFPS,
                        actualFPS: ((Double(succeeded) / elapsed) * 100.0).rounded() / 100.0,
                        framesAttempted: attempted,
                        framesSucceeded: succeeded,
                        packetsSent: packets,
                        avgPacketsPerFrame: succeeded > 0 ? ((Double(packets) / Double(succeeded)) * 100.0).rounded() / 100.0 : 0,
                        errorCount: errors,
                        rttP50Ms: percentile(rtts, 0.50),
                        rttP95Ms: percentile(rtts, 0.95),
                        rttMaxMs: rtts.last.map { ($0 * 100.0).rounded() / 100.0 } ?? 0
                    ))
                }
            }

            return WirelessBenchmarkReport(
                capturedAt: Date(),
                transport: transport,
                durationPerCaseSeconds: durationPerCase,
                singlePacketRTTP50Ms: percentile(probeRTTs, 0.50),
                singlePacketRTTP95Ms: percentile(probeRTTs, 0.95),
                singlePacketRTTMaxMs: probeRTTs.last.map { ($0 * 100.0).rounded() / 100.0 } ?? 0,
                results: results,
                configurationRestored: allRestored && (try? store.load()) == nil
            )
        }
    }

    private static func estimatePacketCount(isDot: Bool, differential: Bool, isFirst: Bool, transport: YogoTransport) -> Int {
        if isFirst || !differential {
            let total = isDot ? 72 : 170
            return (total + transport.payloadCapacity - 1) / transport.payloadCapacity
        }
        return 1
    }
}
