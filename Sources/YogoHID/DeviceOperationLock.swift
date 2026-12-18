import Foundation
import Darwin

/// Prevents the CLI and the app from owning the vendor transport at the same time.
/// It does not coordinate with other vendors' applications.
struct DeviceOperationLock {
    static func directory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("YogoControl", isDirectory: true)
    }

    static func withLock<T>(_ operation: () throws -> T) throws -> T {
        let directory = try directory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("device.lock").path
        let descriptor = Darwin.open(path, O_CREAT | O_RDWR | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw YogoHIDError.lockUnavailable }
        defer { Darwin.close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw YogoHIDError.busy }
        defer { flock(descriptor, LOCK_UN) }
        return try operation()
    }
}
