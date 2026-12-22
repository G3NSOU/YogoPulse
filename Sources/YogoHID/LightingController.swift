import Foundation
import YogoCore

public enum LightingController {
    /// A bounded, explicitly invoked preview. Captures the current settings before sending
    /// any frame and verifies their restoration when the preview ends or fails.
    public static func preview(_ frame: LightingFrame, duration: TimeInterval = 2, transport: YogoTransport = .wired) throws -> LightingPreviewResult {
        guard duration.isFinite, duration > 0, duration <= 10 else { throw LightingFrameError.invalidDuration }
        return try run(frames: [frame], framesPerSecond: nil, duration: duration, transport: transport, shouldStop: { false })
    }

    /// Serial streaming with cancellation at frame boundaries and verified restoration.
    /// Calling from a detached task keeps the IOKit callback run loop off the UI thread.
    public static func play(_ playback: LightingPlayback, transport: YogoTransport,
                            shouldStop: @Sendable () -> Bool) throws -> LightingPreviewResult {
        try run(frames: playback.frames, framesPerSecond: playback.framesPerSecond, duration: playback.duration,
                transport: transport, shouldStop: shouldStop)
    }

    private static func run(frames: [LightingFrame], framesPerSecond: Double?, duration: TimeInterval?,
                            transport: YogoTransport, shouldStop: @Sendable () -> Bool) throws -> LightingPreviewResult {
        try DeviceOperationLock.withLock {
            guard try PreviewRecovery.load() == nil else { throw YogoHIDError.recoveryPending }
            let session = HIDSession(transport: transport)
            try session.open()
            defer { session.close() }
            try session.request(command: 0x10)
            defer { _ = try? session.request(command: 0x11) }
            let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
            guard info.matchesKeyboard(on: transport) else {
                throw YogoHIDError.mismatchedDevice
            }
            let original = try session.read(command: 0x14, count: transport.configurationSize)
            var recovery = PreviewRecovery(session: session, info: info, original: original)
            guard recovery.serialNumber != nil || recovery.locationID != nil else { throw YogoHIDError.recoveryDeviceMismatch }
            try recovery.save()
            var playbackError: Error?
            var framesSent = 0
            var cancelled = false
            do {
                let start = ProcessInfo.processInfo.systemUptime
                let end = duration.map { start + $0 }
                var nextFrame = start
                var nextKeepalive = start + 2
                while true {
                    if shouldStop() { cancelled = true; break }
                    guard !session.removed else { throw YogoHIDError.unavailable(transport) }
                    let now = ProcessInfo.processInfo.systemUptime
                    if let end, now >= end { break }
                    if now >= nextKeepalive {
                        try session.request(command: 0x10)
                        nextKeepalive = ProcessInfo.processInfo.systemUptime + 2
                    }
                    if now >= nextFrame {
                        let frame = frames[framesSent % frames.count]
                        if let pixels = frame.pixelPayload {
                            let isFirstPixelFrame = !recovery.pixelsStarted
                            if isFirstPixelFrame {
                                recovery.pixelsStarted = true
                                try recovery.save()
                            }
                            try send(session, command: 0x3C, payload: pixels)
                            if isFirstPixelFrame && original.count > 30 && original[30] != 0 {
                                try session.request(command: 0x3D)
                                try send(session, command: 0x3C, payload: pixels)
                            }
                        }
                        if let keys = frame.keyPayload {
                            if !recovery.keysStarted {
                                recovery.keysStarted = true
                                try recovery.save()
                            }
                            try send(session, command: 0x2E, payload: keys)
                        }
                        framesSent += 1
                        // Skip backlog rather than burst stale frames after a slow packet.
                        if let framesPerSecond {
                            nextFrame = max(now + 1 / framesPerSecond, ProcessInfo.processInfo.systemUptime)
                        } else {
                            let refreshInterval = max(
                                LightingSessionStateMachine.defaultStreamRefreshInterval,
                                1.0 / transport.maxAnimationFPS(includesBacklight: frame.keys != nil)
                            )
                            nextFrame = max(now + refreshInterval, ProcessInfo.processInfo.systemUptime)
                        }
                    }
                    let nextWake = min(nextFrame, nextKeepalive, end ?? .infinity)
                    let wait = min(0.05, max(0, nextWake - ProcessInfo.processInfo.systemUptime))
                    if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                }
            } catch { playbackError = error }

            try finish(session, recovery: recovery)
            try PreviewRecovery.clear()
            if let playbackError { throw playbackError }
            return LightingPreviewResult(configurationWasRestored: true, originalKeyMode: original[2], originalDotMode: original[30], framesSent: framesSent, cancelled: cancelled)
        }
    }

    /// Reports whether a previous session needs explicit recovery; never sends HID reports.
    public static func hasPendingRecovery() -> Bool {
        guard let url = try? PreviewRecovery.url() else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    public static func pendingRecoveryTransport() -> YogoTransport? {
        (try? PreviewRecovery.load())?.transport
    }

    /// User-invoked recovery after an interruption. Matches exact transport first,
    /// and permits cross-transport recovery when `transport` is specified and serial matches.
    public static func recover(transport: YogoTransport? = nil) throws -> LightingPreviewResult? {
        try DeviceOperationLock.withLock {
            guard let recovery = try PreviewRecovery.load() else { return nil }
            let targetTransport = transport ?? recovery.transport
            let allowCross = targetTransport != recovery.transport
            let session = HIDSession(transport: targetTransport)
            try session.open()
            defer { session.close() }
            try session.request(command: 0x10)
            defer { _ = try? session.request(command: 0x11) }
            let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
            guard recovery.matches(session: session, info: info, allowCrossTransport: allowCross) else {
                throw YogoHIDError.recoveryDeviceMismatch
            }
            try finish(session, recovery: recovery)
            try PreviewRecovery.clear()
            return LightingPreviewResult(configurationWasRestored: true, originalKeyMode: recovery.original[2], originalDotMode: recovery.original[30])
        }
    }

    private static func finish(_ session: HIDSession, recovery: PreviewRecovery) throws {
        var cleanupErrors: [String] = []
        if recovery.keysStarted {
            do { try session.request(command: 0x2F) }
            catch { cleanupErrors.append(error.localizedDescription) }
        }
        if recovery.pixelsStarted {
            do { try session.request(command: 0x3D) }
            catch { cleanupErrors.append(error.localizedDescription) }
        }
        // Only restore the mode differences proven to be caused by stream termination.
        do { try restore(session, original: recovery.original, keysStarted: recovery.keysStarted, pixelsStarted: recovery.pixelsStarted) }
        catch { cleanupErrors.append(error.localizedDescription) }
        if !cleanupErrors.isEmpty { throw YogoHIDError.recoveryRequired(cleanupErrors.joined(separator: "；")) }
    }

    private static func send(_ session: HIDSession, command: UInt8, payload: [UInt8]) throws {
        for offset in stride(from: 0, to: payload.count, by: session.transport.payloadCapacity) {
            let chunk = Array(payload[offset..<min(payload.count, offset + session.transport.payloadCapacity)])
            try session.request(command: command, offset: offset, length: chunk.count, payload: chunk)
        }
    }

    private static func restore(_ session: HIDSession, original: [UInt8], keysStarted: Bool, pixelsStarted: Bool) throws {
        let targetCount = session.transport.configurationSize
        let current = try session.read(command: 0x14, count: targetCount)
        let commonCount = min(original.count, current.count)
        let originalPrefix = Array(original.prefix(commonCount))
        let currentPrefix = Array(current.prefix(commonCount))
        guard currentPrefix != originalPrefix else { return }
        guard LightingConfigurationRestore.permitsRestore(original: originalPrefix, current: currentPrefix,
            keysStarted: keysStarted, pixelsStarted: pixelsStarted) else { throw YogoHIDError.externalConfigurationChanged }
        let payloadToWrite: [UInt8]
        if original.count == targetCount {
            payloadToWrite = original
        } else if targetCount == 64 && original.count == 56 {
            payloadToWrite = original + Array(current.dropFirst(56))
        } else if targetCount == 56 && original.count == 64 {
            payloadToWrite = Array(original.prefix(56))
        } else {
            throw YogoHIDError.invalidRecovery
        }
        try send(session, command: 0x15, payload: payloadToWrite)
        if session.transport == .wired {
            // Wired configuration reads 56 bytes and needs a separate eight-byte completion packet.
            let completion = original.count == 64 ? Array(original.dropFirst(56)) : [UInt8](repeating: 0, count: 8)
            try session.request(command: 0x15, offset: 56, length: 8, payload: completion)
        }
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if try session.read(command: 0x14, count: targetCount) == payloadToWrite { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw YogoHIDError.restorationFailed
    }
}

/// Source-compatible name for the original wired-only API.
public typealias WiredLightingController = LightingController
