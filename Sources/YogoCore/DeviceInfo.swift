import Foundation

public struct YogoDeviceInfo: Codable, Equatable, Sendable {
    public let vendorID: Int
    public let productID: Int
    public let firmwareVersion: String
    public let protocolVersion: UInt8
    public let profile: UInt8
    public let hasKeyLight: Bool
    public let hasDotDisplay: Bool
    public let raw: [UInt8]

    public init(payload: [UInt8]) throws {
        guard payload.count >= 39, payload[0] == 0xAA, payload[1] == 0xBB else { throw YogoProtocolError.shortPayload }
        raw = payload
        vendorID = Int(payload[2]) | Int(payload[3]) << 8
        productID = Int(payload[4]) | Int(payload[5]) << 8
        firmwareVersion = String(format: "%x.%02x", payload[7], payload[6])
        protocolVersion = payload[8]
        profile = payload[9]
        hasKeyLight = payload[14] == 1
        // Both known YOGO PRO product IDs belong to the model with a dot display.
        hasDotDisplay = [0x119B, 0x11FF].contains(productID)
    }
    /// The dongle PID identifies the USB endpoint. Command 0x12 identifies the
    /// actual keyboard, which returns its wired PID through either transport.
    public func matchesKeyboard(on transport: YogoTransport) -> Bool {
        vendorID == YogoTransport.vendorID && productID == YogoTransport.wired.productID
    }

}

public struct YogoDeviceSnapshot: Equatable, Sendable {
    public let transport: YogoTransport
    public let info: YogoDeviceInfo
    public let configuration: [UInt8]?

    public init(transport: YogoTransport, info: YogoDeviceInfo, configuration: [UInt8]?) {
        self.transport = transport
        self.info = info
        self.configuration = configuration
    }

    public var keyLightMode: UInt8? { configuration.flatMap { $0.count > 2 ? $0[2] : nil } }
    public var dotDisplayMode: UInt8? { configuration.flatMap { $0.count > 30 ? $0[30] : nil } }
}
