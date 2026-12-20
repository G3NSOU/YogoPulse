import Foundation
import os
#if canImport(AppKit)
import AppKit
#endif

public enum SystemLifecycleEvent: Equatable, Sendable {
    case willSleep
    case didWake
    case willTerminate
}

public protocol SystemLifecycleObserving: AnyObject, Sendable {
    func start(handler: @escaping @Sendable (SystemLifecycleEvent) -> Void)
    func stop()
}

#if canImport(AppKit)
public final class AppKitSystemLifecycleObserver: SystemLifecycleObserving, @unchecked Sendable {
    private struct TokenBox: @unchecked Sendable {
        let raw: NSObjectProtocol
    }

    private struct State: Sendable {
        var handler: (@Sendable (SystemLifecycleEvent) -> Void)?
        var workspaceTokens: [TokenBox] = []
        var defaultTokens: [TokenBox] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    public init() {}

    deinit {
        stop()
    }

    public func start(handler: @escaping @Sendable (SystemLifecycleEvent) -> Void) {
        stop()

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let defaultCenter = NotificationCenter.default

        let willSleepToken = workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.emit(.willSleep)
        }

        let didWakeToken = workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.emit(.didWake)
        }

        let willTerminateToken = defaultCenter.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.emit(.willTerminate)
        }

        let workspaceTokens = [TokenBox(raw: willSleepToken), TokenBox(raw: didWakeToken)]
        let defaultTokens = [TokenBox(raw: willTerminateToken)]

        state.withLock { s in
            s.handler = handler
            s.workspaceTokens = workspaceTokens
            s.defaultTokens = defaultTokens
        }
    }

    public func stop() {
        let removed = state.withLock { s -> ([TokenBox], [TokenBox]) in
            let ws = s.workspaceTokens
            let def = s.defaultTokens
            s.handler = nil
            s.workspaceTokens.removeAll()
            s.defaultTokens.removeAll()
            return (ws, def)
        }

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for box in removed.0 {
            workspaceCenter.removeObserver(box.raw)
        }

        let defaultCenter = NotificationCenter.default
        for box in removed.1 {
            defaultCenter.removeObserver(box.raw)
        }
    }

    private func emit(_ event: SystemLifecycleEvent) {
        let handler = state.withLock { $0.handler }
        handler?(event)
    }
}
#endif
