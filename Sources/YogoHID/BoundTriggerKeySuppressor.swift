import ApplicationServices
import CoreGraphics
import Foundation
import os

/// Suppresses macOS character/action output for bound trigger virtual keycodes
/// (such as numpad digits/operators) using a session `CGEventTap` on a dedicated
/// serial RunLoop thread. Synthetic shortcuts tagged with `syntheticEventTag`
/// always pass through.
public final class BoundTriggerKeySuppressor: @unchecked Sendable {
    public static let syntheticEventTag: Int64 = 0x594F474F // "YOGO"

    private final class Resources: @unchecked Sendable {
        private struct State: Sendable {
            var suppressedKeyCodes: Set<UInt16> = []
            var active = false
        }

        private let state = OSAllocatedUnfairLock(initialState: State())
        private var tapPort: CFMachPort?
        private var runLoopSource: CFRunLoopSource?

        var isActive: Bool {
            state.withLock { $0.active }
        }

        func setSuppressedKeyCodes(_ keyCodes: Set<UInt16>) {
            state.withLock { s in
                s.suppressedKeyCodes = keyCodes
            }
        }

        func startOnRunLoop() -> Bool {
            if let port = tapPort {
                CGEvent.tapEnable(tap: port, enable: true)
                state.withLock { $0.active = true }
                return true
            }
            guard AXIsProcessTrusted() else {
                state.withLock { $0.active = false }
                return false
            }
            let eventMask =
                (CGEventMask(1) << CGEventType.keyDown.rawValue) |
                (CGEventMask(1) << CGEventType.keyUp.rawValue)
            let context = Unmanaged.passUnretained(self).toOpaque()
            guard let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: eventMask,
                callback: { _, type, event, userInfo in
                    guard let userInfo else {
                        return Unmanaged.passUnretained(event)
                    }
                    return Unmanaged<Resources>.fromOpaque(userInfo)
                        .takeUnretainedValue()
                        .handleEvent(type: type, event: event)
                },
                userInfo: context
            ) else {
                state.withLock { $0.active = false }
                return false
            }
            guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
                CFMachPortInvalidate(port)
                state.withLock { $0.active = false }
                return false
            }
            self.tapPort = port
            self.runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
            CGEvent.tapEnable(tap: port, enable: true)
            state.withLock { $0.active = true }
            return true
        }

        func stopOnRunLoop() {
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .defaultMode)
                CFRunLoopSourceInvalidate(source)
                runLoopSource = nil
            }
            if let port = tapPort {
                CGEvent.tapEnable(tap: port, enable: false)
                CFMachPortInvalidate(port)
                tapPort = nil
            }
            state.withLock { $0.active = false }
        }

        private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let port = tapPort {
                    CGEvent.tapEnable(tap: port, enable: true)
                }
                return Unmanaged.passUnretained(event)
            }
            guard type == .keyDown || type == .keyUp else {
                return Unmanaged.passUnretained(event)
            }
            if event.getIntegerValueField(.eventSourceUserData) == BoundTriggerKeySuppressor.syntheticEventTag {
                return Unmanaged.passUnretained(event)
            }
            let rawCode = event.getIntegerValueField(.keyboardEventKeycode)
            if let keyCode = UInt16(exactly: rawCode),
               state.withLock({ $0.suppressedKeyCodes.contains(keyCode) }) {
                return nil
            }
            return Unmanaged.passUnretained(event)
        }
    }

    private let worker = HIDRunLoopThread(name: "local.yogocontrol.trigger-suppressor")
    private let resources = Resources()

    public init() {}

    deinit {
        let resources = self.resources
        worker.performIfRunning {
            resources.stopOnRunLoop()
        }
        worker.stop()
    }

    public var isActive: Bool {
        resources.isActive
    }

    @discardableResult
    public func updateSuppressedKeyCodes(_ keyCodes: Set<UInt16>) -> Bool {
        let resources = self.resources
        resources.setSuppressedKeyCodes(keyCodes)
        guard !keyCodes.isEmpty else {
            worker.performIfRunning {
                resources.stopOnRunLoop()
            }
            return false
        }
        do {
            return try worker.performSync {
                resources.startOnRunLoop()
            }
        } catch {
            return false
        }
    }

    public func stop() {
        let resources = self.resources
        resources.setSuppressedKeyCodes([])
        worker.performIfRunning {
            resources.stopOnRunLoop()
        }
    }
}
