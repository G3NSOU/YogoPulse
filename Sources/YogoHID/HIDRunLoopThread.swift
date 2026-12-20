import Foundation
import os

enum HIDRunLoopError: Error, Sendable {
    case stopped
}

/// Dedicated serial `Foundation.Thread` + `CFRunLoop` for IOKit HID callbacks and
/// synchronous transport operations, eliminating dependency on the caller's RunLoop.
final class HIDRunLoopThread: @unchecked Sendable {
    private final class ResultBox<Value>: @unchecked Sendable {
        var result: Result<Value, Error>?
    }

    private struct UncheckedSendable<Value>: @unchecked Sendable {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    private struct State: @unchecked Sendable {
        var runLoop: CFRunLoop?
        var keepaliveSource: CFRunLoopSource?
        var isStopped = false
        var hasExited = false
        let exitSemaphore = DispatchSemaphore(value: 0)
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private var thread: Thread!

    init(name: String, qos: QualityOfService = .userInitiated) {
        let readySemaphore = DispatchSemaphore(value: 0)
        let state = self.state

        let workerThread = Thread {
            let currentRunLoop = CFRunLoopGetCurrent()
            var context = CFRunLoopSourceContext(
                version: 0,
                info: nil,
                retain: nil,
                release: nil,
                copyDescription: nil,
                equal: nil,
                hash: nil,
                schedule: nil,
                cancel: nil,
                perform: { _ in }
            )
            let source = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context)
            if let source {
                CFRunLoopAddSource(currentRunLoop, source, .defaultMode)
            }

            let wrappedRunLoop = UncheckedSendable(currentRunLoop)
            let wrappedSource = UncheckedSendable(source)
            state.withLock { s in
                s.runLoop = wrappedRunLoop.value
                s.keepaliveSource = wrappedSource.value
            }
            readySemaphore.signal()

            while !state.withLock({ $0.isStopped }) {
                CFRunLoopRun()
            }

            let exitSemaphore = state.withLock { s -> DispatchSemaphore in
                s.isStopped = true
                s.runLoop = nil
                s.keepaliveSource = nil
                s.hasExited = true
                return s.exitSemaphore
            }
            exitSemaphore.signal()
        }
        workerThread.name = name
        workerThread.qualityOfService = qos
        self.thread = workerThread
        workerThread.start()
        readySemaphore.wait()
    }

    deinit {
        stop()
    }

    func performSync<T>(_ block: @escaping @Sendable () throws -> T) throws -> T {
        if Thread.current === thread {
            return try block()
        }

        let box = ResultBox<T>()
        let semaphore = DispatchSemaphore(value: 0)

        let scheduled = state.withLock { s -> Bool in
            guard !s.isStopped, let runLoop = s.runLoop else {
                return false
            }
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) {
                do {
                    box.result = .success(try block())
                } catch {
                    box.result = .failure(error)
                }
                semaphore.signal()
            }
            CFRunLoopWakeUp(runLoop)
            return true
        }

        guard scheduled else {
            throw HIDRunLoopError.stopped
        }

        semaphore.wait()
        return try box.result!.get()
    }

    func performIfRunning(_ block: @escaping @Sendable () -> Void) {
        if Thread.current === thread {
            block()
            return
        }

        let semaphore = DispatchSemaphore(value: 0)
        let scheduled = state.withLock { s -> Bool in
            guard !s.isStopped, let runLoop = s.runLoop else {
                return false
            }
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) {
                block()
                semaphore.signal()
            }
            CFRunLoopWakeUp(runLoop)
            return true
        }

        if scheduled {
            semaphore.wait()
        }
    }

    func stop() {
        let isOnWorker = Thread.current === thread
        let (runLoopToStop, sourceToInvalidate, exitSemaphore, shouldWait) = state.withLock {
            s -> (UncheckedSendable<CFRunLoop?>, UncheckedSendable<CFRunLoopSource?>, DispatchSemaphore, Bool) in
            let firstStop = !s.isStopped
            s.isStopped = true
            let shouldWait = !s.hasExited && !isOnWorker
            if firstStop {
                return (
                    UncheckedSendable(s.runLoop),
                    UncheckedSendable(s.keepaliveSource),
                    s.exitSemaphore,
                    shouldWait
                )
            }
            return (UncheckedSendable(nil), UncheckedSendable(nil), s.exitSemaphore, shouldWait)
        }

        if let runLoop = runLoopToStop.value {
            let wrappedRunLoop = UncheckedSendable(runLoop)
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) {
                if let source = sourceToInvalidate.value {
                    CFRunLoopRemoveSource(wrappedRunLoop.value, source, .defaultMode)
                    CFRunLoopSourceInvalidate(source)
                }
                CFRunLoopStop(wrappedRunLoop.value)
            }
            CFRunLoopWakeUp(runLoop)
        }

        if shouldWait {
            exitSemaphore.wait()
            exitSemaphore.signal()
        }
    }
}
