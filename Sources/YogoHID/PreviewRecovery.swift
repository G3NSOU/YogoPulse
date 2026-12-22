import Foundation
import os
import YogoCore

struct PreviewRecovery: Codable, Equatable {
    private let recordedTransport: YogoTransport?
    var transport: YogoTransport { recordedTransport ?? .wired }
    let vendorID: Int
    let productID: Int
    let firmwareVersion: String
    let serialNumber: String?
    let locationID: Int?
    let original: [UInt8]
    var pixelsStarted: Bool
    var keysStarted: Bool

    init(session: HIDSession, info: YogoDeviceInfo, original: [UInt8]) {
        let identity = session.deviceIdentity(info: info)
        recordedTransport = identity.transport
        vendorID = identity.vendorID
        productID = identity.productID
        firmwareVersion = identity.firmwareVersion
        serialNumber = identity.serialNumber
        locationID = identity.locationID
        self.original = original
        pixelsStarted = false
        keysStarted = false
    }

    func matches(session: HIDSession, info: YogoDeviceInfo, allowCrossTransport: Bool = false) -> Bool {
        let current = session.deviceIdentity(info: info)
        guard vendorID == current.vendorID,
              productID == current.productID,
              firmwareVersion == current.firmwareVersion else { return false }
        if transport == current.transport {
            if let serialNumber { return serialNumber == current.serialNumber }
            return locationID != nil && locationID == current.locationID
        }
        guard allowCrossTransport,
              let serialNumber, !serialNumber.isEmpty,
              let currentSerial = current.serialNumber, !currentSerial.isEmpty else {
            return false
        }
        return serialNumber == currentSerial
    }

    static func url() throws -> URL {
        try DeviceOperationLock.directory().appendingPathComponent("pending-lighting-recovery.json")
    }

    static func load() throws -> PreviewRecovery? {
        let path = try url()
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        let record = try JSONDecoder().decode(PreviewRecovery.self, from: Data(contentsOf: path))
        guard record.vendorID == YogoTransport.vendorID, record.productID == YogoTransport.wired.productID,
              record.original.count == record.transport.configurationSize else { throw YogoHIDError.invalidRecovery }
        return record
    }

    func save() throws { try JSONEncoder().encode(self).write(to: Self.url(), options: .atomic) }
    static func clear() throws { try FileManager.default.removeItem(at: url()) }
}

public final class FileRecoveryStore: RecoveryStore, @unchecked Sendable {
    public let fileURL: URL
    private let lock = OSAllocatedUnfairLock()

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else if let directory = try? DeviceOperationLock.directory() {
            self.fileURL = directory.appendingPathComponent("pending-lighting-recovery.json")
        } else {
            self.fileURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/YogoControl/pending-lighting-recovery.json")
        }
    }

    public func load() throws -> SessionRecoveryRecord? {
        try lock.withLock {
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
            let record = try JSONDecoder().decode(SessionRecoveryRecord.self, from: Data(contentsOf: fileURL))
            guard record.vendorID == YogoTransport.vendorID,
                  record.productID == YogoTransport.wired.productID,
                  record.original.count == record.transport.configurationSize else {
                throw YogoHIDError.invalidRecovery
            }
            return record
        }
    }

    public func save(_ record: SessionRecoveryRecord) throws {
        try lock.withLock {
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(record)
            try data.write(to: fileURL, options: .atomic)
        }
    }

    public func clear() throws {
        try lock.withLock {
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
            do {
                try FileManager.default.removeItem(at: fileURL)
            } catch CocoaError.fileNoSuchFile {
                return
            }
        }
    }
}
