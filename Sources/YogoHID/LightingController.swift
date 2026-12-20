import Foundation
import YogoCore

public enum LightingController {
    /// A bounded, explicitly invoked preview. Captures the current settings before sending
    /// any frame and verifies their restoration when the preview ends or fails.
    public static func preview(_ frame: LightingFrame, duration: TimeInterval = 2, transport: YogoTransport = .wired) throws -> LightingPreviewResult {
        guard duration.isFinite, duration > 0, duration <= 10 else { throw LightingFrameError.invalidDuration }
        return try DeviceOperationLock.withLock {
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
            do {
                if let pixels = frame.pixelPayload {
                    recovery.pixelsStarted = true
                    try recovery.save()
                    try send(session, command: 0x3C, payload: pixels)
                }
                if let keys = frame.keyPayload {
                    recovery.keysStarted = true
                    try recovery.save()
                    try send(session, command: 0x2E, payload: keys)
                }
                let end = Date().addingTimeInterval(duration)
                while Date() < end {
                    Thread.sleep(forTimeInterval: min(2, max(0, end.timeIntervalSinceNow)))
                    if Date() < end { try session.request(command: 0x10) }
                }
            } catch { playbackError = error }

            try finish(session, recovery: recovery)
            try PreviewRecovery.clear()
            if let playbackError { throw playbackError }
            return LightingPreviewResult(configurationWasRestored: true, originalKeyMode: original[2], originalDotMode: original[30])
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

    /// User-invoked recovery after an interruption. The persisted device identity must match.
    public static func recover(transport: YogoTransport? = nil) throws -> LightingPreviewResult? {
        try DeviceOperationLock.withLock {
            guard let recovery = try PreviewRecovery.load() else { return nil }
            if let transport, transport != recovery.transport { throw YogoHIDError.recoveryDeviceMismatch }
            let session = HIDSession(transport: recovery.transport)
            try session.open()
            defer { session.close() }
            try session.request(command: 0x10)
            defer { _ = try? session.request(command: 0x11) }
            let info = try YogoDeviceInfo(payload: session.read(command: 0x12, count: 39))
            guard recovery.matches(session: session, info: info) else { throw YogoHIDError.recoveryDeviceMismatch }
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
        let current = try session.read(command: 0x14, count: original.count)
        guard current != original else { return }
        guard LightingConfigurationRestore.permitsRestore(original: original, current: current,
            keysStarted: keysStarted, pixelsStarted: pixelsStarted) else { throw YogoHIDError.externalConfigurationChanged }
        try send(session, command: 0x15, payload: original)
        if session.transport == .wired {
            // Wired configuration reads 56 bytes and needs a separate eight-byte completion packet.
            try session.request(command: 0x15, offset: 56, length: 8, payload: [UInt8](repeating: 0, count: 8))
        }
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if try session.read(command: 0x14, count: original.count) == original { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw YogoHIDError.restorationFailed
    }
}

/// Source-compatible name for the original wired-only API.
public typealias WiredLightingController = LightingController
