import Foundation
import IOKit.hid
import os
import YogoCore

/// Diagnostic input event from a physical YOGO keyboard/consumer endpoint.
public struct YogoInputEvent: Sendable, Equatable {
    public let usagePage: UInt32
    public let usage: UInt32
    public let pressed: Bool
    public let transport: YogoTransport
    public let timestamp: TimeInterval

    public init(
        usagePage: UInt32,
        usage: UInt32,
        pressed: Bool,
        transport: YogoTransport = .wireless,
        timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        self.usagePage = usagePage
        self.usage = usage
        self.pressed = pressed
        self.transport = transport
        self.timestamp = timestamp
    }
}

public enum YogoInputMonitorError: Error, LocalizedError, Equatable, Sendable {
    case permissionRequired
    case openFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .permissionRequired: "需要在隐私与安全性 → 输入监控中授权当前应用"
        case .openFailed(let code): "输入 HID 接口打开失败（\(code)）"
        }
    }
}

public protocol DeviceInputMonitoring: AnyObject, Sendable {
    func start(transports: [YogoTransport]) throws
    func stop()
    func events() -> AsyncStream<YogoInputEvent>
}

/// Non-exclusive background observer for special keys (F11/F12/F13–F24, keypad,
/// PrintScreen/ScrollLock/Pause/Insert/Menu) and consumer controls
/// (volume/mute/brightness). Never reads printable text keys, never suppresses
/// input, and runs on its own dedicated serial RunLoop thread.
public final class DeviceInputMonitor: DeviceInputMonitoring, @unchecked Sendable {
    private final class Resources: @unchecked Sendable {
        private struct State: Sendable {
            var running = false
            var pressed: Set<UInt64> = []
            var continuations: [UUID: AsyncStream<YogoInputEvent>.Continuation] = [:]
            var legacyHandler: (@Sendable (YogoInputEvent) -> Void)?
        }

        private let state = OSAllocatedUnfairLock(initialState: State())
        private var manager: IOHIDManager?

        func events() -> AsyncStream<YogoInputEvent> {
            let id = UUID()
            return AsyncStream { continuation in
                state.withLock { s in
                    s.continuations[id] = continuation
                }
                continuation.onTermination = { [weak self] _ in
                    self?.removeContinuation(id)
                }
            }
        }

        func startOnRunLoop(
            transports: [YogoTransport],
            legacyHandler: (@Sendable (YogoInputEvent) -> Void)?
        ) throws {
            stopOnRunLoop()
            guard DeviceInputMonitor.isAuthorized else {
                throw YogoInputMonitorError.permissionRequired
            }
            let targets = transports.isEmpty ? YogoTransport.allCases : Array(Set(transports))
            let hidManager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
            var matching: [[String: Int]] = []
            for transport in targets {
                matching.append([
                    kIOHIDVendorIDKey: YogoTransport.vendorID,
                    kIOHIDProductIDKey: transport.productID,
                    kIOHIDPrimaryUsagePageKey: 1,
                    kIOHIDPrimaryUsageKey: 6
                ])
                matching.append([
                    kIOHIDVendorIDKey: YogoTransport.vendorID,
                    kIOHIDProductIDKey: transport.productID,
                    kIOHIDPrimaryUsagePageKey: 12,
                    kIOHIDPrimaryUsageKey: 1
                ])
            }
            IOHIDManagerSetDeviceMatchingMultiple(hidManager, matching as CFArray)
            let result = IOHIDManagerOpen(hidManager, 0)
            guard result == kIOReturnSuccess else {
                throw YogoInputMonitorError.openFailed(result)
            }
            self.manager = hidManager
            state.withLock { s in
                s.running = true
                s.pressed.removeAll()
                s.legacyHandler = legacyHandler
            }
            let context = Unmanaged.passUnretained(self).toOpaque()
            IOHIDManagerRegisterInputValueCallback(hidManager, { context, _, _, value in
                guard let context else { return }
                let element = IOHIDValueGetElement(value)
                let usagePage = IOHIDElementGetUsagePage(element)
                let usage = IOHIDElementGetUsage(element)
                let pressed = IOHIDValueGetIntegerValue(value) != 0
                // F11, F12, supported ActionTrigger keys (F13–F24, keypad, Windows specials),
                // plus consumer controls. Ordinary text keys are ignored.
                let isSupportedKey = usagePage == 0x07 && (
                    (0x44...0x45).contains(usage) ||
                    UInt16(exactly: usage).map(ActionTrigger.isSupported(usage:)) == true
                )
                guard isSupportedKey || (usagePage == 0x0C && usage > 0) else { return }
                let device = IOHIDElementGetDevice(element)
                let pid = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue
                let transport: YogoTransport = pid == YogoTransport.wired.productID ? .wired : .wireless
                let event = YogoInputEvent(
                    usagePage: usagePage,
                    usage: usage,
                    pressed: pressed,
                    transport: transport,
                    timestamp: ProcessInfo.processInfo.systemUptime
                )
                Unmanaged<Resources>.fromOpaque(context).takeUnretainedValue().receive(event)
            }, context)
            IOHIDManagerScheduleWithRunLoop(hidManager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        }

        func stopOnRunLoop() {
            if let hidManager = manager {
                IOHIDManagerRegisterInputValueCallback(hidManager, nil, nil)
                IOHIDManagerUnscheduleFromRunLoop(hidManager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
                IOHIDManagerClose(hidManager, 0)
                self.manager = nil
            }
            state.withLock { s in
                s.running = false
                s.pressed.removeAll()
                s.legacyHandler = nil
            }
        }

        func finishContinuations() {
            let all = state.withLock { s -> [AsyncStream<YogoInputEvent>.Continuation] in
                let list = Array(s.continuations.values)
                s.continuations.removeAll()
                return list
            }
            for continuation in all {
                continuation.finish()
            }
        }

        private func receive(_ event: YogoInputEvent) {
            let key = UInt64(event.usagePage) << 32 | UInt64(event.usage)
            let delivery = state.withLock { s -> (Bool, [AsyncStream<YogoInputEvent>.Continuation], (@Sendable (YogoInputEvent) -> Void)?) in
                guard s.running else { return (false, [], nil) }
                if event.pressed {
                    guard s.pressed.insert(key).inserted else { return (false, [], nil) }
                } else {
                    guard s.pressed.remove(key) != nil else { return (false, [], nil) }
                }
                return (true, Array(s.continuations.values), s.legacyHandler)
            }
            guard delivery.0 else { return }
            for continuation in delivery.1 {
                continuation.yield(event)
            }
            delivery.2?(event)
        }

        private func removeContinuation(_ id: UUID) {
            state.withLock { s in
                _ = s.continuations.removeValue(forKey: id)
            }
        }
    }

    private let worker = HIDRunLoopThread(name: "local.yogocontrol.input-monitor")
    private let resources = Resources()

    public init() {}

    deinit {
        let resources = self.resources
        worker.performIfRunning {
            resources.stopOnRunLoop()
        }
        worker.stop()
        resources.finishContinuations()
    }

    public static var isAuthorized: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    public static func requestAuthorization() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    public func start(transports: [YogoTransport] = YogoTransport.allCases) throws {
        let resources = self.resources
        try worker.performSync {
            try resources.startOnRunLoop(transports: transports, legacyHandler: nil)
        }
    }

    public func start(transport: YogoTransport, onEvent: @escaping @Sendable (YogoInputEvent) -> Void) throws {
        let resources = self.resources
        try worker.performSync {
            try resources.startOnRunLoop(transports: [transport], legacyHandler: onEvent)
        }
    }

    public func stop() {
        let resources = self.resources
        worker.performIfRunning {
            resources.stopOnRunLoop()
        }
    }

    public func events() -> AsyncStream<YogoInputEvent> {
        resources.events()
    }
}
