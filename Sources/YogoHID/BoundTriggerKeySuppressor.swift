#if canImport(AppKit)
import AppKit
#endif
import ApplicationServices
import CoreGraphics
import Foundation
import os
import YogoCore

/// Suppresses macOS character/action output for bound trigger virtual keycodes
/// (such as numpad digits/operators) and optionally intercepts system keyboard /
/// display brightness keys (F1/F2) or custom shortcuts to drive the 6×6 dot-matrix
/// brightness using a session `CGEventTap` on a dedicated serial RunLoop thread.
/// Synthetic shortcuts tagged with `syntheticEventTag` always pass through.
public final class BoundTriggerKeySuppressor: @unchecked Sendable {
    public static let syntheticEventTag: Int64 = 0x594F474F // "YOGO"

    private final class Resources: @unchecked Sendable {
        private struct State: Sendable {
            var suppressedKeyCodes: Set<UInt16> = []
            var brightnessShortcut: DotMatrixBrightnessShortcutConfig = .default
            var onBrightnessDelta: (@Sendable (Double) -> Void)?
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

        func updateConfig(
            suppressedKeyCodes: Set<UInt16>,
            brightnessShortcut: DotMatrixBrightnessShortcutConfig,
            onBrightnessDelta: (@Sendable (Double) -> Void)?
        ) {
            state.withLock { s in
                s.suppressedKeyCodes = suppressedKeyCodes
                s.brightnessShortcut = brightnessShortcut
                s.onBrightnessDelta = onBrightnessDelta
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
                (CGEventMask(1) << CGEventType.keyUp.rawValue) |
                (CGEventMask(1) << 14) // NX_SYSDEFINED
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

            // Intercept NX_SYSDEFINED (14) aux media keys (keyboard illumination / display brightness).
            if type.rawValue == 14 {
                #if canImport(AppKit)
                let (shortcut, callback) = state.withLock { ($0.brightnessShortcut, $0.onBrightnessDelta) }
                guard shortcut.mode != .disabled,
                      let nsEvent = NSEvent(cgEvent: event),
                      nsEvent.subtype.rawValue == 8 else {
                    return Unmanaged.passUnretained(event)
                }
                let data1 = nsEvent.data1
                let mediaKeyCode = (data1 & 0xFFFF0000) >> 16
                let keyState = (data1 & 0xFF00) >> 8
                guard keyState == 0x0A || keyState == 0x0B else {
                    return Unmanaged.passUnretained(event)
                }
                let isKeyDown = (keyState == 0x0A)
                switch shortcut.match(.systemMediaKey(code: mediaKeyCode, isKeyDown: isKeyDown)) {
                case .ignore:
                    return Unmanaged.passUnretained(event)
                case .consumeOnly:
                    return nil
                case .adjust(let delta):
                    callback?(delta)
                    return nil
                }
                #else
                return Unmanaged.passUnretained(event)
                #endif
            }

            guard type == .keyDown || type == .keyUp else {
                return Unmanaged.passUnretained(event)
            }
            if event.getIntegerValueField(.eventSourceUserData) == BoundTriggerKeySuppressor.syntheticEventTag {
                return Unmanaged.passUnretained(event)
            }
            let rawCode = event.getIntegerValueField(.keyboardEventKeycode)
            let snapshot = state.withLock { ($0.suppressedKeyCodes, $0.brightnessShortcut, $0.onBrightnessDelta) }
            if let keyCode = UInt16(exactly: rawCode) {
                if snapshot.0.contains(keyCode) {
                    return nil
                }
                if snapshot.1.mode != .disabled {
                    // Explicitly ignore .maskSecondaryFn and .maskNumericPad so plain F1/F2 match cleanly.
                    var modifiers: Set<ActionModifier> = []
                    let flags = event.flags
                    if flags.contains(.maskCommand) { modifiers.insert(.command) }
                    if flags.contains(.maskControl) { modifiers.insert(.control) }
                    if flags.contains(.maskAlternate) { modifiers.insert(.option) }
                    if flags.contains(.maskShift) { modifiers.insert(.shift) }
                    switch snapshot.1.match(.keyEvent(keyCode: keyCode, modifiers: modifiers, isKeyDown: type == .keyDown)) {
                    case .ignore:
                        break
                    case .consumeOnly:
                        return nil
                    case .adjust(let delta):
                        snapshot.2?(delta)
                        return nil
                    }
                }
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
        update(suppressedKeyCodes: keyCodes, brightnessShortcut: .default, onBrightnessDelta: nil)
    }

    @discardableResult
    public func update(
        suppressedKeyCodes: Set<UInt16>,
        brightnessShortcut: DotMatrixBrightnessShortcutConfig,
        onBrightnessDelta: (@Sendable (Double) -> Void)?
    ) -> Bool {
        let resources = self.resources
        resources.updateConfig(
            suppressedKeyCodes: suppressedKeyCodes,
            brightnessShortcut: brightnessShortcut,
            onBrightnessDelta: onBrightnessDelta
        )
        guard !suppressedKeyCodes.isEmpty || brightnessShortcut.mode != .disabled else {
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
        resources.updateConfig(
            suppressedKeyCodes: [],
            brightnessShortcut: .default,
            onBrightnessDelta: nil
        )
        worker.performIfRunning {
            resources.stopOnRunLoop()
        }
    }
}
