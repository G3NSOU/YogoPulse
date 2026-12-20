import Foundation
import Darwin
import os

public protocol DeviceLockToken: AnyObject, Sendable {
    func release()
}

public protocol DeviceLocking: Sendable {
    func acquire() throws -> any DeviceLockToken
}

public final class FileDeviceLockToken: DeviceLockToken, @unchecked Sendable {
    private let descriptorLock: OSAllocatedUnfairLock<Int32?>

    init(fileDescriptor: Int32) {
        self.descriptorLock = OSAllocatedUnfairLock(initialState: fileDescriptor)
    }

    deinit {
        release()
    }

    public func release() {
        let descriptor = descriptorLock.withLock { state -> Int32? in
            let current = state
            state = nil
            return current
        }
        guard let descriptor else { return }
        _ = flock(descriptor, LOCK_UN)
        _ = Darwin.close(descriptor)
    }
}

public struct FileDeviceOperationLock: DeviceLocking, Sendable {
    private let directoryURL: URL?

    public init(directoryURL: URL? = nil) {
        self.directoryURL = directoryURL
    }

    public func acquire() throws -> any DeviceLockToken {
        let directory = try directoryURL ?? DeviceOperationLock.directory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("device.lock").path
        let descriptor = Darwin.open(path, O_CREAT | O_RDWR | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw YogoHIDError.lockUnavailable }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            _ = Darwin.close(descriptor)
            throw YogoHIDError.busy
        }
        return FileDeviceLockToken(fileDescriptor: descriptor)
    }
}

/// Prevents the CLI and the app from owning the vendor transport at the same time.
/// It does not coordinate with other vendors' applications.
struct DeviceOperationLock {
    static func directory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("YogoControl", isDirectory: true)
    }

    static func withLock<T>(_ operation: () throws -> T) throws -> T {
        let token = try FileDeviceOperationLock().acquire()
        defer { token.release() }
        return try operation()
    }
}
