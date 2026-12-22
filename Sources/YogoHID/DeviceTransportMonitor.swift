import Foundation
import IOKit.hid
import os
import YogoCore

public enum TransportEvent: Equatable, Sendable {
    case initial([YogoTransport])
    case connected(YogoTransport, available: [YogoTransport])
    case disconnected(YogoTransport, available: [YogoTransport])
}

public protocol DeviceTransportMonitoring: AnyObject, Sendable {
    var currentTransports: [YogoTransport] { get }
    func start() throws
    func stop()
    func events() -> AsyncStream<TransportEvent>
}

public final class DeviceTransportMonitor: DeviceTransportMonitoring, @unchecked Sendable {
    private final class Resources: @unchecked Sendable {
        private struct State {
            var isRunning = false
            var trackedDevices: [ObjectIdentifier: YogoTransport] = [:]
            var sortedTransports: [YogoTransport] = []
            var continuations: [UUID: AsyncStream<TransportEvent>.Continuation] = [:]
        }

        private let state = OSAllocatedUnfairLock(initialState: State())
        private var manager: IOHIDManager?

        var currentTransports: [YogoTransport] {
            state.withLock { $0.sortedTransports }
        }

        func events() -> AsyncStream<TransportEvent> {
            let id = UUID()
            return AsyncStream { continuation in
                state.withLock { s in
                    s.continuations[id] = continuation
                    continuation.yield(.initial(s.sortedTransports))
                }
                continuation.onTermination = { [weak self] _ in
                    self?.removeContinuation(id)
                }
            }
        }

        func startOnRunLoop() throws {
            if state.withLock({ $0.isRunning }) {
                return
            }

            let hidManager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
            let matching: [[String: Int]] = [
                [
                    kIOHIDVendorIDKey: YogoTransport.vendorID,
                    kIOHIDProductIDKey: YogoTransport.wired.productID,
                    kIOHIDPrimaryUsagePageKey: YogoTransport.usagePage,
                    kIOHIDPrimaryUsageKey: YogoTransport.usage
                ],
                [
                    kIOHIDVendorIDKey: YogoTransport.vendorID,
                    kIOHIDProductIDKey: YogoTransport.wireless.productID,
                    kIOHIDPrimaryUsagePageKey: YogoTransport.usagePage,
                    kIOHIDPrimaryUsageKey: YogoTransport.usage
                ]
            ]
            IOHIDManagerSetDeviceMatchingMultiple(hidManager, matching as CFArray)

            let openResult = IOHIDManagerOpen(hidManager, 0)
            guard openResult == kIOReturnSuccess else {
                throw YogoHIDError.managerOpen(openResult)
            }

            self.manager = hidManager
            let context = Unmanaged.passUnretained(self).toOpaque()
            IOHIDManagerRegisterDeviceMatchingCallback(hidManager, { context, _, _, device in
                guard let context else { return }
                Unmanaged<Resources>.fromOpaque(context).takeUnretainedValue()
                    .handleDeviceMatched(device)
            }, context)
            IOHIDManagerRegisterDeviceRemovalCallback(hidManager, { context, _, _, device in
                guard let context else { return }
                Unmanaged<Resources>.fromOpaque(context).takeUnretainedValue()
                    .handleDeviceRemoved(device)
            }, context)
            IOHIDManagerScheduleWithRunLoop(hidManager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)

            let initialDevices = (IOHIDManagerCopyDevices(hidManager) as? Set<IOHIDDevice>) ?? []
            let seeded: [(ObjectIdentifier, YogoTransport)] = initialDevices.compactMap { device in
                guard let transport = Self.transport(for: device) else { return nil }
                return (ObjectIdentifier(device), transport)
            }
            state.withLock { s in
                s.trackedDevices.removeAll()
                for (key, transport) in seeded {
                    s.trackedDevices[key] = transport
                }
                s.sortedTransports = Self.sortedTransports(from: s.trackedDevices)
                s.isRunning = true
                let event = TransportEvent.initial(s.sortedTransports)
                for continuation in s.continuations.values {
                    continuation.yield(event)
                }
            }
        }

        func stopOnRunLoop() {
            if let hidManager = manager {
                IOHIDManagerRegisterDeviceMatchingCallback(hidManager, nil, nil)
                IOHIDManagerRegisterDeviceRemovalCallback(hidManager, nil, nil)
                IOHIDManagerUnscheduleFromRunLoop(hidManager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
                IOHIDManagerClose(hidManager, 0)
                self.manager = nil
            }
            state.withLock { s in
                s.isRunning = false
                s.trackedDevices.removeAll()
                s.sortedTransports = []
            }
        }

        func finishContinuations() {
            let remaining = state.withLock { s -> [AsyncStream<TransportEvent>.Continuation] in
                let all = Array(s.continuations.values)
                s.continuations.removeAll()
                return all
            }
            for continuation in remaining {
                continuation.finish()
            }
        }

        private func handleDeviceMatched(_ device: IOHIDDevice) {
            guard let transport = Self.transport(for: device) else { return }
            let key = ObjectIdentifier(device)
            state.withLock { s in
                guard s.isRunning else { return }
                guard s.trackedDevices[key] == nil else { return }
                let previous = s.sortedTransports
                s.trackedDevices[key] = transport
                let updated = Self.sortedTransports(from: s.trackedDevices)
                s.sortedTransports = updated
                if !previous.contains(transport) && updated != previous {
                    let event = TransportEvent.connected(transport, available: updated)
                    for continuation in s.continuations.values {
                        continuation.yield(event)
                    }
                }
            }
        }

        private func handleDeviceRemoved(_ device: IOHIDDevice) {
            let key = ObjectIdentifier(device)
            state.withLock { s in
                guard s.isRunning else { return }
                guard let removedTransport = s.trackedDevices.removeValue(forKey: key) else { return }
                let updated = Self.sortedTransports(from: s.trackedDevices)
                s.sortedTransports = updated
                if !updated.contains(removedTransport) {
                    let event = TransportEvent.disconnected(removedTransport, available: updated)
                    for continuation in s.continuations.values {
                        continuation.yield(event)
                    }
                }
            }
        }

        private func removeContinuation(_ id: UUID) {
            state.withLock { s in
                _ = s.continuations.removeValue(forKey: id)
            }
        }

        private static func transport(for device: IOHIDDevice) -> YogoTransport? {
            guard let pid = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue else {
                return nil
            }
            return YogoTransport.allCases.first { $0.productID == pid }
        }

        private static func sortedTransports(from tracked: [ObjectIdentifier: YogoTransport]) -> [YogoTransport] {
            let present = Set(tracked.values)
            return YogoTransport.allCases.filter { present.contains($0) }
        }
    }

    private let worker = HIDRunLoopThread(name: "local.yogopulse.transport-monitor")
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

    public var currentTransports: [YogoTransport] {
        resources.currentTransports
    }

    public func start() throws {
        let resources = self.resources
        try worker.performSync {
            try resources.startOnRunLoop()
        }
    }

    public func stop() {
        let resources = self.resources
        worker.performIfRunning {
            resources.stopOnRunLoop()
        }
    }

    public func events() -> AsyncStream<TransportEvent> {
        resources.events()
    }

    /// Read-only snapshot of connected ATK (`0x373B`) vendor-HID keyboards whose PID
    /// is not one of the supported YOGO 75 PRO endpoints (`0x119B` / `0x11FF`).
    public static func detectedUnsupportedATKDevices() -> [String] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: YogoTransport.vendorID,
            kIOHIDPrimaryUsagePageKey: YogoTransport.usagePage
        ] as CFDictionary)
        guard IOHIDManagerOpen(manager, 0) == kIOReturnSuccess else {
            return []
        }
        defer { IOHIDManagerClose(manager, 0) }
        let supportedPIDs = Set(YogoTransport.allCases.map(\.productID))
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        var names = Set<String>()
        for device in devices {
            guard let pid = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue,
                  !supportedPIDs.contains(pid) else {
                continue
            }
            if let product = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !product.isEmpty {
                names.insert(product)
            } else {
                names.insert(String(format: "ATK (0x%04X)", pid))
            }
        }
        return names.sorted()
    }
}
