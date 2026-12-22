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
    #expect(info.dotMatrixRows == 6)
    #expect(info.dotMatrixColumns == 6)
    #expect(info.hasDotDisplay)
    #expect(info.matchesKeyboard(on: .wired))
    #expect(info.matchesKeyboard(on: .wireless))
}

@Test func nonProAndLitePayloadsAreRejected() throws {
    // 1. Same PID 0x119B but lacking enabled 6×6 dot-matrix capability (e.g. non-PRO / lite model).
    var litePayload: [UInt8] = [0xaa,0xbb,0x3b,0x37,0x9b,0x11,0x26,0x01,0x03,0x01,0,0x02,0x80,0x04,0x01,0x15,0x5a,0x04,0x01,0,0x04,0x21,0x5a,0x04,0,0,0x04,0x0c,0x5a,0x04,0,0x01,0x0c,0x00,0x00,0x5a,0x04,0x00,0]
    let liteInfo = try YogoDeviceInfo(payload: litePayload)
    #expect(!liteInfo.hasDotDisplay)
    #expect(!liteInfo.matchesKeyboard(on: .wired))
    #expect(!liteInfo.matchesKeyboard(on: .wireless))

    // 2. Rows/columns present as 6×6 but screen-enable flag (byte 37) disabled.
    litePayload[33] = 6
    litePayload[34] = 6
    litePayload[37] = 0
    let disabledScreen = try YogoDeviceInfo(payload: litePayload)
    #expect(!disabledScreen.hasDotDisplay)
    #expect(!disabledScreen.matchesKeyboard(on: .wired))

    // 3. Different ATK product ID (0x119A) even with 6×6 flags set.
    var otherPID = litePayload
    otherPID[4] = 0x9A
    otherPID[37] = 1
    let otherModel = try YogoDeviceInfo(payload: otherPID)
    #expect(!otherModel.hasDotDisplay)
    #expect(!otherModel.matchesKeyboard(on: .wired))
    #expect(!otherModel.matchesKeyboard(on: .wireless))
}

@Test func lightingFrameGeometry() throws {
    let color = RGBColor(red: 0, green: 255, blue: 0)
    let frame = try LightingFrame(pixels: Array(repeating: color, count: 36), keys: Array(repeating: color, count: 84))
    #expect(frame.pixelPayload?.count == 72)
    #expect(frame.keyPayload?.count == 170)
    #expect(frame.keyPayload?.suffix(2) == [0, 0])
    #expect(throws: LightingFrameError.invalidPixelCount(35)) { try LightingFrame(pixels: Array(repeating: color, count: 35)) }
    #expect(throws: LightingFrameError.invalidKeyCount(85)) { try LightingFrame(keys: Array(repeating: color, count: 85)) }
}

@Test func configurationRestoreAcceptsOnlyObservedModeTransitions() {
    var original = [UInt8](repeating: 0, count: 56)
    original[2] = 6
    original[30] = 5
    var current = original
    current[2] = 4
    current[30] = 0
    #expect(LightingConfigurationRestore.permitsRestore(original: original, current: current, keysStarted: true, pixelsStarted: true))
    #expect(!LightingConfigurationRestore.permitsRestore(original: original, current: current, keysStarted: true, pixelsStarted: false))
    current[3] = 50
    #expect(!LightingConfigurationRestore.permitsRestore(original: original, current: current, keysStarted: true, pixelsStarted: true))
}

@Test func wirelessConfigurationRestoresAll64Bytes() {
    var original = [UInt8](repeating: 0, count: 64)
    original[2] = 6
    original[30] = 5
    let fragments = HIDRequest.fragments(command: 0x15, payload: original, transport: .wireless, startingSequence: 0)
    #expect(fragments.map(\.length) == [24, 24, 16])
    var changed = original
    changed[2] = 4
    changed[30] = 0
    #expect(LightingConfigurationRestore.permitsRestore(original: original, current: changed, keysStarted: true, pixelsStarted: true))
    changed[63] = 1
    #expect(!LightingConfigurationRestore.permitsRestore(original: original, current: changed, keysStarted: true, pixelsStarted: true))
}

@Test func playbackRequiresConsistentChannelsAndValidCadence() throws {
    let color = RGBColor(red: 1, green: 2, blue: 3)
    let pixel = try LightingFrame(pixels: Array(repeating: color, count: 36))
    let key = try LightingFrame(keys: Array(repeating: color, count: 84))
    #expect(throws: LightingFrameError.inconsistentChannels) {
        try LightingPlayback(frames: [pixel, key])
    }
    #expect(throws: LightingFrameError.invalidPlayback) {
        try LightingPlayback(frames: [pixel], framesPerSecond: 0)
    }
    let animation = try LightingPlayback.diagnosticAnimation()
    #expect(animation.frames.count == 6)
    #expect(animation.frames[0] != animation.frames[1])
    #expect(animation.framesPerSecond == 3)
}
