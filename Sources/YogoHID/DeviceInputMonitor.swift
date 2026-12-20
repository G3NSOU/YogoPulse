import Foundation
import IOKit.hid
import YogoCore

/// Diagnostic input event from the selected physical YOGO endpoint.
public struct YogoInputEvent: Sendable, Equatable {
    public let usagePage: UInt32
    public let usage: UInt32
    public let pressed: Bool
}

public enum YogoInputMonitorError: Error, LocalizedError {
    case permissionRequired
    case openFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .permissionRequired: "需要在隐私与安全性 → 输入监控中授权当前应用"
        case .openFailed(let code): "输入 HID 接口打开失败（\(code)）"
        }
    }
}

/// Non-exclusive observer for special keys. It intentionally does not read
/// printable keyboard keys and never suppresses or synthesizes input.
@MainActor
public final class DeviceInputMonitor {
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    private var running = false
    private var pressed = Set<UInt64>()
    private var onEvent: ((YogoInputEvent) -> Void)?

    public init() {}

    isolated deinit { stop() }

    public static var isAuthorized: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    public static func requestAuthorization() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    public func start(transport: YogoTransport, onEvent: @escaping (YogoInputEvent) -> Void) throws {
        stop()
        guard Self.isAuthorized else { throw YogoInputMonitorError.permissionRequired }
        let matching: [[String: Int]] = [
            [kIOHIDVendorIDKey: YogoTransport.vendorID, kIOHIDProductIDKey: transport.productID,
             kIOHIDPrimaryUsagePageKey: 1, kIOHIDPrimaryUsageKey: 6],
            [kIOHIDVendorIDKey: YogoTransport.vendorID, kIOHIDProductIDKey: transport.productID,
             kIOHIDPrimaryUsagePageKey: 12, kIOHIDPrimaryUsageKey: 1]
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        let result = IOHIDManagerOpen(manager, 0)
        guard result == kIOReturnSuccess else { throw YogoInputMonitorError.openFailed(result) }
        self.onEvent = onEvent
        running = true
        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context else { return }
            let element = IOHIDValueGetElement(value)
            let usagePage = IOHIDElementGetUsagePage(element)
            let usage = IOHIDElementGetUsage(element)
            let pressed = IOHIDValueGetIntegerValue(value) != 0
            // F11, F12 and F13–F24 plus consumer controls. Ignore ordinary text.
            guard (usagePage == 0x07 && ((0x44...0x45).contains(usage) || (0x68...0x73).contains(usage))) ||
                  (usagePage == 0x0C && usage > 0) else { return }
            MainActor.assumeIsolated {
                let monitor = Unmanaged<DeviceInputMonitor>.fromOpaque(context).takeUnretainedValue()
                monitor.receive(YogoInputEvent(usagePage: usagePage, usage: usage, pressed: pressed))
            }
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    }

    public func stop() {
        guard running else { return }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(manager, 0)
        running = false
        pressed.removeAll()
        onEvent = nil
    }

    private func receive(_ event: YogoInputEvent) {
        let key = UInt64(event.usagePage) << 32 | UInt64(event.usage)
        if event.pressed {
            guard pressed.insert(key).inserted else { return }
        } else {
            guard pressed.remove(key) != nil else { return }
        }
        onEvent?(event)
    }
}
