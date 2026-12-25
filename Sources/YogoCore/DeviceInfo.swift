import Foundation

public struct YogoDeviceInfo: Codable, Equatable, Sendable {
    public let vendorID: Int
    public let productID: Int
    public let firmwareVersion: String
    public let protocolVersion: UInt8
    public let profile: UInt8
    public let hasKeyLight: Bool
    public let hasDotDisplay: Bool
    public let dotMatrixRows: Int
    public let dotMatrixColumns: Int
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
        dotMatrixRows = Int(payload[33])
        dotMatrixColumns = Int(payload[34])
        // Require both known YOGO 75 PRO IDs AND an enabled 6×6 dot-matrix capability in 0x12
        // so non-PRO / lite models lacking the matrix screen are explicitly rejected.
        hasDotDisplay = [0x119B, 0x11FF].contains(productID)
            && dotMatrixRows == 6
            && dotMatrixColumns == 6
            && payload[37] == 1
    }
    /// The dongle PID identifies the USB endpoint. Command 0x12 identifies the
    /// actual keyboard, which returns its wired PID and 6×6 matrix capability through either transport.
    public func matchesKeyboard(on transport: YogoTransport) -> Bool {
        vendorID == YogoTransport.vendorID && productID == YogoTransport.wired.productID && hasDotDisplay
    }

    // Extended capability fields from 39-byte command 0x12 response (read-only, Codable-safe).
    public var keyboardID: UInt8 { raw.count > 10 ? raw[10] : 0 }
    public var backlightModeCount: Int { raw.count > 15 ? Int(raw[15]) : 0 }
    public var backlightMaxBrightness: Int { raw.count > 16 ? Int(raw[16]) : 0 }
    public var backlightMaxSpeed: Int { raw.count > 17 ? Int(raw[17]) : 0 }
    public var backlightCustomSlotCount: Int { raw.count > 18 ? Int(raw[18]) : 0 }
    public var hasLogoLight: Bool { raw.count > 19 ? raw[19] == 1 : false }
    public var hasSideLight: Bool { raw.count > 25 ? raw[25] == 1 : false }
    public var dotMatrixModeCount: Int { raw.count > 32 ? Int(raw[32]) : 0 }
    public var hasRotaryEncoder: Bool { raw.count > 37 ? raw[37] == 1 : false }
    public var hasLCD: Bool { raw.count > 38 ? raw[38] == 1 : false }
}

public struct YogoDeviceSnapshot: Equatable, Sendable {
    public let transport: YogoTransport
    public let info: YogoDeviceInfo
    public let configuration: [UInt8]?
    public let battery: YogoBatteryStatus?
    public let onboardSettings: YogoOnboardSettings?

    public init(
        transport: YogoTransport,
        info: YogoDeviceInfo,
        configuration: [UInt8]?,
        battery: YogoBatteryStatus? = nil,
        onboardSettings: YogoOnboardSettings? = nil
    ) {
        self.transport = transport
        self.info = info
        self.configuration = configuration
        self.battery = battery
        self.onboardSettings = onboardSettings ?? configuration.flatMap { try? YogoOnboardSettings(rawBytes: $0) }
    }

    public var keyLightMode: UInt8? { configuration.flatMap { $0.count > 2 ? $0[2] : nil } }
    public var dotDisplayMode: UInt8? { configuration.flatMap { $0.count > 30 ? $0[30] : nil } }
}
