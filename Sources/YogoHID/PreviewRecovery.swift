import Foundation
import IOKit.hid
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
        recordedTransport = session.transport
        vendorID = info.vendorID
        productID = info.productID
        firmwareVersion = info.firmwareVersion
        serialNumber = session.device.flatMap { IOHIDDeviceGetProperty($0, kIOHIDSerialNumberKey as CFString) as? String }.flatMap { $0.isEmpty ? nil : $0 }
        locationID = session.device.flatMap { IOHIDDeviceGetProperty($0, kIOHIDLocationIDKey as CFString) as? NSNumber }.map(\.intValue)
        self.original = original
        pixelsStarted = false
        keysStarted = false
    }

    func matches(session: HIDSession, info: YogoDeviceInfo) -> Bool {
        let current = PreviewRecovery(session: session, info: info, original: original)
        guard transport == current.transport, vendorID == current.vendorID, productID == current.productID, firmwareVersion == current.firmwareVersion else { return false }
        if let serialNumber { return serialNumber == current.serialNumber }
        return locationID != nil && locationID == current.locationID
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
