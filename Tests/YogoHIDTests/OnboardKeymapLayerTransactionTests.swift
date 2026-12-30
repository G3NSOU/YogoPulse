import Foundation
import os
import Testing
import YogoCore
import YogoHID

private func makeKeymapInfo39() -> [UInt8] {
    var payload = [UInt8](repeating: 0, count: 39)
    payload[0] = 0xAA
    payload[1] = 0xBB
    payload[2] = 0x3B
    payload[3] = 0x37
    payload[4] = 0x9B
    payload[5] = 0x11
    payload[6] = 0x26
    payload[7] = 0x01
    payload[8] = 0x03
    payload[14] = 1
    payload[33] = 6
    payload[34] = 6
    payload[37] = 1
    return payload
}

private final class KeymapLayerMockSession: HIDTransportSession, @unchecked Sendable {
    struct State {
        var baseLayer: [UInt8]
        var fnLayer: [UInt8]
        var defaultBase: [UInt8]
        var defaultFn: [UInt8]
        var macroBlock: [UInt8]
        var macroWrites: [(offset: Int, length: Int)] = []
        var writeCommands: [UInt8] = []
        var readCommands: [UInt8] = []
        var corruptReadBackRemaining: Int = 0
        var transientReadFailuresRemaining: Int = 0
        var corruptMacroReadBack = false
    }

    let transport: YogoTransport
    private let state: OSAllocatedUnfairLock<State>

    init(
        transport: YogoTransport,
        corruptReadBackRemaining: Int = 0,
        transientReadFailuresRemaining: Int = 0
    ) {
        self.transport = transport
        let defBase = OnboardKeySlotCatalog.defaultLayerBytes(for: .base)
        let defFn = OnboardKeySlotCatalog.defaultLayerBytes(for: .fn)
        let macroHex = "aa552e00010000000a00080000001400088214000182140002821900218114002101140002021400010214000802"
        var macroBytes: [UInt8] = []
        var idx = macroHex.startIndex
        while idx < macroHex.endIndex {
            let next = macroHex.index(idx, offsetBy: 2)
            macroBytes.append(UInt8(macroHex[idx..<next], radix: 16)!)
            idx = next
        }
        self.state = OSAllocatedUnfairLock(initialState: State(
            baseLayer: defBase,
            fnLayer: defFn,
            defaultBase: defBase,
            defaultFn: defFn,
            macroBlock: macroBytes,
            corruptReadBackRemaining: corruptReadBackRemaining,
            transientReadFailuresRemaining: transientReadFailuresRemaining
        ))
    }

    var isRemoved: Bool { false }
    var baseLayer: [UInt8] { state.withLock { $0.baseLayer } }
    var fnLayer: [UInt8] { state.withLock { $0.fnLayer } }
    var macroBlock: [UInt8] {
        get { state.withLock { $0.macroBlock } }
        set { state.withLock { $0.macroBlock = newValue } }
    }
    var macroWrites: [(offset: Int, length: Int)] { state.withLock { $0.macroWrites } }
    var corruptMacroReadBack: Bool {
        get { state.withLock { $0.corruptMacroReadBack } }
        set { state.withLock { $0.corruptMacroReadBack = newValue } }
    }
    var writeCommands: [UInt8] { state.withLock { $0.writeCommands } }

    func open() throws {}
    func close() {}

    func deviceIdentity(info: YogoDeviceInfo) -> HIDDeviceIdentity {
        HIDDeviceIdentity(
            transport: transport,
            vendorID: info.vendorID,
            productID: info.productID,
            firmwareVersion: info.firmwareVersion,
            serialNumber: "MOCK-KEYMAP",
            locationID: 999
        )
    }

    @discardableResult
    func request(command: UInt8, offset: Int, length: Int, payload: [UInt8]) throws -> [UInt8] {
        try state.withLock { s in
            switch command {
            case 0x10, 0x11:
                return []
            case 0x12:
                return makeKeymapInfo39()
            case 0x16:
                s.readCommands.append(command)
                return Array(s.defaultBase[offset..<min(s.defaultBase.count, offset + length)])
            case 0x17:
                s.readCommands.append(command)
                return Array(s.defaultFn[offset..<min(s.defaultFn.count, offset + length)])
            case 0x1A:
                s.readCommands.append(command)
                if !s.writeCommands.isEmpty && s.transientReadFailuresRemaining > 0 {
                    s.transientReadFailuresRemaining -= 1
                    throw YogoHIDError.timeout(command)
                }
                var data = Array(s.baseLayer[offset..<min(s.baseLayer.count, offset + length)])
                if !s.writeCommands.isEmpty && s.corruptReadBackRemaining > 0 && offset == 0 && !data.isEmpty {
                    data[0] ^= 0xFF
                    if offset + length >= s.baseLayer.count {
                        s.corruptReadBackRemaining -= 1
                    }
                }
                return data
            case 0x1C:
                s.readCommands.append(command)
                if !s.writeCommands.isEmpty && s.transientReadFailuresRemaining > 0 {
                    s.transientReadFailuresRemaining -= 1
                    throw YogoHIDError.timeout(command)
                }
                var data = Array(s.fnLayer[offset..<min(s.fnLayer.count, offset + length)])
                if !s.writeCommands.isEmpty && s.corruptReadBackRemaining > 0 && offset == 0 && !data.isEmpty {
                    data[0] ^= 0xFF
                    if offset + length >= s.fnLayer.count {
                        s.corruptReadBackRemaining -= 1
                    }
                }
                return data
            case 0x1B:
                s.writeCommands.append(command)
                if offset + payload.count <= s.baseLayer.count {
                    s.baseLayer.replaceSubrange(offset..<(offset + payload.count), with: payload)
                }
                return []
            case 0x1D:
                s.writeCommands.append(command)
                if offset + payload.count <= s.fnLayer.count {
                    s.fnLayer.replaceSubrange(offset..<(offset + payload.count), with: payload)
                }
                return []
            case 0x2C:
                s.readCommands.append(command)
                let end = min(s.macroBlock.count, offset + length)
                guard offset < end else { return [] }
                var data = Array(s.macroBlock[offset..<end])
                if s.corruptMacroReadBack && !s.macroWrites.isEmpty && offset == 0 && data.count > 10 {
                    data[data.count - 1] ^= 0xFF
                }
                return data
            case 0x2D:
                s.writeCommands.append(command)
                s.macroWrites.append((offset: offset, length: payload.count))
                let requiredEnd = offset + payload.count
                if requiredEnd <= OnboardMacroLibrary.maxCapacityBytes {
                    if s.macroBlock.count < requiredEnd {
                        s.macroBlock.append(contentsOf: repeatElement(0, count: requiredEnd - s.macroBlock.count))
                    }
                    s.macroBlock.replaceSubrange(offset..<requiredEnd, with: payload)
                }
                return []
            default:
                return []
            }
        }
    }

    func read(command: UInt8, count: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        var offset = 0
        while offset < count {
            let chunk = min(transport.payloadCapacity, count - offset)
            out += try request(command: command, offset: offset, length: chunk, payload: [])
            offset += chunk
        }
        return out
    }
}

@Suite("v1.4.0 Onboard Keymap Layer Transactions Tests")
struct OnboardKeymapLayerTransactionTests {
    @Test("Fn layer 0x1C/0x1D applyFullLayer backs up, retries transient Flash settle timeout, and verifies")
    func fnLayerWriteAndSettleRetry() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogo-fn-tx-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let session = KeymapLayerMockSession(transport: .wired, transientReadFailuresRemaining: 2)
        let originalFn = OnboardKeySlotCatalog.defaultLayerBytes(for: .fn)
        let updatedFn = try OnboardKeySlotCatalog.setting(
            slot: 13,
            keyCode: .consumer(usage: 0x00E9),
            in: originalFn
        )

        var slept = 0
        let result = try OnboardKeymapTransaction.applyFullLayer(
            session: session,
            layer: .fn,
            updatedBytes: updatedFn,
            backupDirectory: dir,
            reason: "test-fn",
            maxVerifyPolls: 5,
            pollInterval: 0.01,
            sleepAction: { _ in slept += 1 }
        )

        #expect(slept == 3) // 2 transient failures + 1 settled read
        #expect(result.patchedSlots == [13])
        #expect(session.fnLayer == updatedFn)
        #expect(session.writeCommands.allSatisfy { $0 == 0x1D })
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(OnboardKeyLayer.fn.latestBackupFileName).path))
        // Untouched base layer must stay identical
        #expect(session.baseLayer == OnboardKeySlotCatalog.defaultLayerBytes(for: .base))
    }

    @Test("Base layer read-back mismatch triggers automatic rollback to original 384B")
    func baseLayerMismatchRollsBack() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogo-base-rollback-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let session = KeymapLayerMockSession(transport: .wireless, corruptReadBackRemaining: 10)
        let originalBase = OnboardKeySlotCatalog.defaultLayerBytes(for: .base)
        let updatedBase = try OnboardKeySlotCatalog.setting(
            slot: 13,
            keyCode: .standard(modifiers: [.leftControl, .leftShift, .leftGUI], usage: 0x21),
            in: originalBase
        )

        #expect(throws: OnboardKeymapError.readBackMismatch(slot: 0)) {
            try OnboardKeymapTransaction.applyFullLayer(
                session: session,
                layer: .base,
                updatedBytes: updatedBase,
                backupDirectory: dir,
                maxVerifyPolls: 2,
                pollInterval: 0.0,
                sleepAction: { _ in }
            )
        }
        #expect(session.baseLayer == originalBase)
    }

    @Test("readMacroBlock fetches complete 46B header+payload on both wired and wireless")
    func readMacroBlockBothTransports() throws {
        for transport in YogoTransport.allCases {
            let session = KeymapLayerMockSession(transport: transport)
            let raw = try OnboardKeymapTransaction.readMacroBlock(session: session)
            let lib = try OnboardMacroCodec.decode(raw)
            #expect(lib.totalBytes == 46)
            #expect(lib.macroCount == 1)
            #expect(lib.macros[0].actions.count == 8)
            #expect(lib.macros[0].actions.prefix(4).allSatisfy { $0.isKeyDown })
            #expect(lib.macros[0].actions.suffix(4).allSatisfy { !$0.isKeyDown })
        }
    }

    @Test("OnboardMacroTransaction.apply backs up, fragments 0x2D within 1024B, and verifies on wired and wireless")
    func macroTransactionApplyBothTransports() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogo-macro-tx-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let m1: [OnboardMacroAction] = [
            .modifierPress(.leftGUI, delayMs: 20),
            .keyPress(0x06, delayMs: 25),
            .keyRelease(0x06, delayMs: 20),
            .modifierRelease(.leftGUI, delayMs: 20)
        ]
        let m2: [OnboardMacroAction] = [
            .modifierPress(.leftGUI, delayMs: 20),
            .keyPress(0x19, delayMs: 25),
            .keyRelease(0x19, delayMs: 20),
            .modifierRelease(.leftGUI, delayMs: 20)
        ]
        let updated = try OnboardMacroCodec.encode(macros: [m1, m2])

        for transport in YogoTransport.allCases {
            let session = KeymapLayerMockSession(transport: transport)
            let originalMacro = session.macroBlock
            let result = try OnboardMacroTransaction.apply(
                session: session,
                updatedBytes: updated,
                backupDirectory: dir,
                maxVerifyPolls: 2,
                pollInterval: 0.0,
                sleepAction: { _ in }
            )
            #expect(result.originalBytes == originalMacro)
            #expect(result.appliedBytes == updated)
            #expect(result.library.macroCount == 2)
            #expect(Array(session.macroBlock.prefix(updated.count)) == updated)
            #expect(session.macroWrites.allSatisfy { $0.offset + $0.length <= OnboardMacroLibrary.maxCapacityBytes })
            #expect(session.macroWrites.allSatisfy { $0.length <= transport.payloadCapacity })
            let loadedBackup = try OnboardMacroBackupStore.loadLatestBackup(in: dir)
            #expect(loadedBackup.backup.originalBytes == originalMacro)
        }
    }

    @Test("OnboardMacroTransaction rolls back automatically on mismatch and blocks blind overwrite of unknown data")
    func macroTransactionRollbackAndUnknownGuard() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogo-macro-rb-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let target = try OnboardMacroCodec.encode(macros: [[.keyPress(0x04), .keyRelease(0x04)]])

        // 1. Mismatch triggers automatic rollback to original golden 46B macro block
        let rollbackSession = KeymapLayerMockSession(transport: .wireless)
        let original = rollbackSession.macroBlock
        rollbackSession.corruptMacroReadBack = true
        #expect(throws: OnboardMacroError.readBackMismatch) {
            try OnboardMacroTransaction.apply(
                session: rollbackSession,
                updatedBytes: target,
                backupDirectory: dir,
                maxVerifyPolls: 2,
                pollInterval: 0.0,
                sleepAction: { _ in }
            )
        }
        #expect(rollbackSession.macroBlock == original)

        // 2. Non-zero unrecognized existing 0x2C data rejects blind overwrite unless explicitly allowed
        let garbageSession = KeymapLayerMockSession(transport: .wired)
        garbageSession.macroBlock = [0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08]
        do {
            _ = try OnboardMacroTransaction.apply(
                session: garbageSession,
                updatedBytes: target,
                backupDirectory: dir,
                allowOverwriteUnrecognized: false,
                maxVerifyPolls: 1,
                pollInterval: 0.0,
                sleepAction: { _ in }
            )
            Issue.record("Expected unrecognizedExistingData error")
        } catch let error as OnboardMacroError {
            if case .unrecognizedExistingData = error {
                #expect(Bool(true))
            } else {
                Issue.record("Unexpected error: \(error)")
            }
        }
        #expect(garbageSession.macroWrites.isEmpty)

        // 3. Explicit allowOverwriteUnrecognized proceeds safely after backup
        let forced = try OnboardMacroTransaction.apply(
            session: garbageSession,
            updatedBytes: target,
            backupDirectory: dir,
            allowOverwriteUnrecognized: true,
            maxVerifyPolls: 1,
            pollInterval: 0.0,
            sleepAction: { _ in }
        )
        #expect(forced.library.macroCount == 1)
        #expect(Array(garbageSession.macroBlock.prefix(target.count)) == target)

        // 4. Restore recovers valid macro library cleanly
        let restored = try OnboardMacroTransaction.restore(
            session: garbageSession,
            originalBytes: original,
            maxVerifyPolls: 1,
            pollInterval: 0.0,
            sleepAction: { _ in }
        )
        #expect(restored.totalBytes == 46)
        #expect(Array(garbageSession.macroBlock.prefix(original.count)) == original)
    }
}
