import Testing
import YogoCore

@Test func frameFragmentationMatchesBothTransports() throws {
    let frame = Array(0..<UInt8(72))
    let wired = HIDRequest.fragments(command: 0x3C, payload: frame, transport: .wired, startingSequence: 255)
    let wireless = HIDRequest.fragments(command: 0x3C, payload: frame, transport: .wireless, startingSequence: 255)
    #expect(wired.map(\.length) == [56, 16])
    #expect(wireless.map(\.offset) == [0, 24, 48])
    #expect(wireless.map(\.length) == [24, 24, 24])
    #expect(wireless.map(\.sequence) == [255, 0, 1])
    #expect(try wired[1].bytes(for: .wired).count == 64)
    #expect(try wireless[0].bytes(for: .wireless).count == 32)
}

@Test func readResponseMatchesCommandSequenceAndOffset() throws {
    let request = HIDRequest(command: 0x14, offset: 24, length: 2, sequence: 7)
    let response: [UInt8] = [0xAA, 0x14, 24, 0, 2, 7, 0, 0x55, 17, 32]
    #expect(try request.responsePayload(from: response) == [17, 32])
    #expect(try request.responsePayload(from: [0] + response) == [17, 32])
    var rejected = response
    rejected[7] = 0x0F
    #expect(throws: YogoProtocolError.rejected(command: 0x14, status: 0x0F)) { try request.responsePayload(from: rejected) }
    #expect(throws: YogoProtocolError.shortPayload) { try request.responsePayload(from: Array(response.dropLast())) }
    var wrongOffset = response
    wrongOffset[2] = 0
    #expect(throws: YogoProtocolError.unexpectedResponse) { try request.responsePayload(from: wrongOffset) }
}

@Test func rgb565LittleEndian() {
    #expect(RGBColor(red: 255, green: 0, blue: 0).rgb565 == [0, 0xf8])
    #expect(RGBColor(red: 0, green: 255, blue: 0).rgb565 == [0xe0, 0x07])
    #expect(RGBColor(red: 0, green: 0, blue: 255).rgb565 == [0x1f, 0])
}

@Test func deviceInfoFromObservedPayload() throws {
    let payload: [UInt8] = [0xaa,0xbb,0x3b,0x37,0x9b,0x11,0x26,0x01,0x03,0x01,0,0x02,0x80,0x04,0x01,0x15,0x5a,0x04,0x01,0,0x04,0x21,0x5a,0x04,0,0,0x04,0x0c,0x5a,0x04,0,0x01,0x0c,0x06,0x06,0x5a,0x04,0x01,0]
    let info = try YogoDeviceInfo(payload: payload)
    #expect(info.firmwareVersion == "1.26")
    #expect(info.protocolVersion == 3)
    #expect(info.productID == 0x119B)
    #expect(info.hasDotDisplay)
}
