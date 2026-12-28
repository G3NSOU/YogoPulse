import Foundation
import Testing
@testable import YogoCore

@Suite("v1.4.0 Onboard Keymap Models, Slot Catalog & Macro Codec Tests")
struct OnboardKeymapModelsTests {
    @Test("128-slot catalog has 84 unique LEDs, 5 hardware controls, 39 reserved slots and exact slot!=led mapping")
    func slotCatalogCompletenessAndMapping() {
        #expect(OnboardKeySlotCatalog.allSlots.count == 128)
        let ledSlots = OnboardKeySlotCatalog.allSlots.compactMap(\.ledIndex)
        #expect(ledSlots.count == 84)
        #expect(Set(ledSlots) == Set(0..<84))

        let controlSlots = OnboardKeySlotCatalog.allSlots.compactMap(\.control)
        #expect(controlSlots.count == 5)
        #expect(Set(controlSlots) == Set([.sideUpper, .sideLower, .rotaryCounterclockwise, .rotaryClockwise, .rotaryPress]))

        #expect(OnboardKeySlotCatalog.physicalSlots.count == 89)
        let reservedCount = OnboardKeySlotCatalog.allSlots.filter { !$0.isPhysicalSlot }.count
        #expect(reservedCount == 39)

        // Spot-check non-equal slot <-> LED mappings from REA-1.26 matrix.csv
        #expect(OnboardKeySlotCatalog.slot(forLEDIndex: 45) == 31) // End
        #expect(OnboardKeySlotCatalog.slot(forLEDIndex: 73) == 63) // PgDn
        #expect(OnboardKeySlotCatalog.slot(forLEDIndex: 77) == 85) // Space
        #expect(OnboardKeySlotCatalog.slot(forLEDIndex: 79) == 90) // Fn
        #expect(OnboardKeySlotCatalog.isProtectedFnSlot(90))
        #expect(OnboardKeySlotCatalog.slot(forControl: .sideUpper) == 46)
        #expect(OnboardKeySlotCatalog.slot(forControl: .sideLower) == 47)
        #expect(OnboardKeySlotCatalog.slot(forControl: .rotaryCounterclockwise) == 112)
        #expect(OnboardKeySlotCatalog.slot(forControl: .rotaryClockwise) == 113)
        #expect(OnboardKeySlotCatalog.slot(forControl: .rotaryPress) == 114)

        let baseBytes = OnboardKeySlotCatalog.defaultLayerBytes(for: .base)
        let fnBytes = OnboardKeySlotCatalog.defaultLayerBytes(for: .fn)
        #expect(baseBytes.count == 384)
        #expect(fnBytes.count == 384)
        #expect(OnboardKeySlotCatalog.keyCode(at: 90, in: baseBytes) == .vendor(code: 0x02, param: 0x00))
    }

    @Test("OnboardKeyCode round-trips all key types and unknown raw triples losslessly")
    func keyCodeRoundTrips() {
        let samples: [OnboardKeyCode] = [
            .standard(modifiers: [], usage: 0x29),
            .standard(modifiers: [.leftControl, .leftShift, .leftGUI], usage: 0x21), // ⌃⇧⌘4
            .standard(modifiers: [], usage: 0x00), // 10 00 00 empty slot
            .consumer(usage: 0x00E9),
            .consumer(usage: 0x01CB),
            .vendor(code: 0x02, param: 0x00),
            .vendor(code: 0x47, param: 0x00),
            .macro(index: 0, mode: 0),
            .macroRepeat(index: 2, count: 5),
            .fireKey(interval: 20, count: 0xFF),
            .disabled,
            .raw(0x72, 0x12, 0x34)
        ]

        for sample in samples {
            let encoded = sample.encodedBytes
            #expect(encoded.count == 3)
            let decoded = OnboardKeyCode(bytes: encoded)
            #expect(decoded == sample)
            #expect(decoded.encodedBytes == encoded)
        }

        let combo = OnboardKeyCode.standard(modifiers: [.leftControl, .leftShift, .leftGUI], usage: 0x21)
        #expect(combo.encodedBytes == [0x10, 0x0B, 0x21])
        #expect(combo.displayTitle == "⌃⇧⌘4")
        #expect(MacKeyCodeCatalog.hidUsage(forKeyCode: 57) == 0x39)
        #expect(MacKeyCodeCatalog.hidUsageLabel(for: 0x46) == "PrtSc")
        #expect(MacKeyCodeCatalog.hidUsageLabel(for: 0xE3) == "LCmd")
    }

    @Test("Conflict detection catches Fn edits, macro overwrites, and active host triggers")
    func conflictDetection() throws {
        var original = OnboardKeySlotCatalog.defaultLayerBytes(for: .base)
        // Simulate user's live M1/M2/PrtSc setup
        original = try OnboardKeySlotCatalog.setting(slot: 13, keyCode: .macro(index: 0, mode: 0), in: original)
        original = try OnboardKeySlotCatalog.setting(slot: 46, keyCode: .standard(modifiers: [], usage: 0x62), in: original)

        var draft = original
        draft = try OnboardKeySlotCatalog.setting(slot: 90, keyCode: .disabled, in: draft)
        draft = try OnboardKeySlotCatalog.setting(slot: 13, keyCode: .standard(modifiers: [], usage: 0x46), in: draft)
        draft = try OnboardKeySlotCatalog.setting(slot: 46, keyCode: .consumer(usage: 0x00E9), in: draft)

        let triggers = [ControlTrigger(control: .sideUpper, trigger: try ActionTrigger(usage: 0x62))]
        // When auto-sync is disabled, modifying a bound control emits a warning.
        let manualConflicts = OnboardKeySlotCatalog.detectConflicts(
            originalBytes: original,
            draftBytes: draft,
            layer: .base,
            triggers: triggers,
            autoSyncHostTriggers: false
        )

        #expect(manualConflicts.contains { $0.kind == .protectedFnChanged && $0.slot == 90 && $0.isWarning })
        #expect(manualConflicts.contains { $0.kind == .macroBindingOverwritten && $0.slot == 13 && $0.isWarning })
        #expect(manualConflicts.contains { $0.kind == .hostTriggerChanged && $0.slot == 46 && $0.isWarning })
    }

    @Test("hostTriggerCandidate, auto-sync conflict hints, and OnboardHostTriggerSyncPlan handle upgrade, bind, unbind, duplicate, and Fn no-op")
    func hostTriggerAutoSyncPlanner() throws {
        // hostTriggerCandidate rejects modifiers, consumer keys, macros, and ordinary typing keys.
        #expect(OnboardKeyCode.standard(modifiers: [], usage: 0x6B).hostTriggerCandidate?.label == "F16")
        #expect(OnboardKeyCode.standard(modifiers: [.leftGUI], usage: 0x6B).hostTriggerCandidate == nil)
        #expect(OnboardKeyCode.standard(modifiers: [], usage: 0x04).hostTriggerCandidate == nil)
        #expect(OnboardKeyCode.consumer(usage: 0x00E9).hostTriggerCandidate == nil)
        #expect(OnboardKeyCode.macro(index: 0, mode: 0).hostTriggerCandidate == nil)

        var original = OnboardKeySlotCatalog.defaultLayerBytes(for: .base)
        original = try OnboardKeySlotCatalog.setting(slot: 46, keyCode: .standard(modifiers: [], usage: 0x62), in: original) // Num 0
        original = try OnboardKeySlotCatalog.setting(slot: 47, keyCode: .standard(modifiers: [], usage: 0x59), in: original) // Num 1
        original = try OnboardKeySlotCatalog.setting(slot: 112, keyCode: .standard(modifiers: [], usage: 0x5C), in: original) // Num 4

        let currentTriggers = [
            ControlTrigger(control: .sideUpper, trigger: try ActionTrigger(usage: 0x62)),
            ControlTrigger(control: .sideLower, trigger: try ActionTrigger(usage: 0x59)),
            ControlTrigger(control: .rotaryCounterclockwise, trigger: try ActionTrigger(usage: 0x5C))
        ]

        // 1. Upgrade slot 46 Num 0 -> F16, change slot 47 Num 1 -> consumer (unbind), bind slot 114 -> F19, duplicate slot 112 -> F16
        var draft = original
        draft = try OnboardKeySlotCatalog.setting(slot: 46, keyCode: .standard(modifiers: [], usage: 0x6B), in: draft)
        draft = try OnboardKeySlotCatalog.setting(slot: 47, keyCode: .consumer(usage: 0x00E9), in: draft)
        draft = try OnboardKeySlotCatalog.setting(slot: 114, keyCode: .standard(modifiers: [], usage: 0x6E), in: draft)
        draft = try OnboardKeySlotCatalog.setting(slot: 112, keyCode: .standard(modifiers: [], usage: 0x6B), in: draft) // dup with 46

        let conflicts = OnboardKeySlotCatalog.detectConflicts(
            originalBytes: original,
            draftBytes: draft,
            layer: .base,
            triggers: currentTriggers,
            autoSyncHostTriggers: true
        )
        #expect(conflicts.contains { $0.slot == 46 && $0.kind == .hostTriggerDuplicate && $0.isWarning })
        #expect(conflicts.contains { $0.slot == 112 && $0.kind == .hostTriggerDuplicate && $0.isWarning })
        #expect(conflicts.contains { $0.slot == 47 && $0.kind == .hostTriggerChanged && $0.isWarning })
        #expect(conflicts.contains { $0.slot == 114 && $0.kind == .hostTriggerWillAutoSync && !$0.isWarning })

        // 2. Clean non-duplicate plan: upgrade 46 Num 0 -> F16, unbind 47 -> consumer, bind 114 -> F19
        var cleanDraft = original
        cleanDraft = try OnboardKeySlotCatalog.setting(slot: 46, keyCode: .standard(modifiers: [], usage: 0x6B), in: cleanDraft)
        cleanDraft = try OnboardKeySlotCatalog.setting(slot: 47, keyCode: .consumer(usage: 0x00E9), in: cleanDraft)
        cleanDraft = try OnboardKeySlotCatalog.setting(slot: 114, keyCode: .standard(modifiers: [], usage: 0x6E), in: cleanDraft)

        let cleanConflicts = OnboardKeySlotCatalog.detectConflicts(
            originalBytes: original,
            draftBytes: cleanDraft,
            layer: .base,
            triggers: currentTriggers,
            autoSyncHostTriggers: true
        )
        #expect(cleanConflicts.contains { $0.slot == 46 && $0.kind == .hostTriggerWillAutoSync && !$0.isWarning })
        #expect(cleanConflicts.contains { $0.slot == 114 && $0.kind == .hostTriggerWillAutoSync && !$0.isWarning })
        #expect(cleanConflicts.contains { $0.slot == 47 && $0.kind == .hostTriggerChanged && $0.isWarning })

        let plan = OnboardHostTriggerSyncPlan.compute(
            layer: .base,
            originalBytes: original,
            appliedBytes: cleanDraft,
            currentTriggers: currentTriggers
        )
        let synced = plan.applying(to: currentTriggers)
        let syncedByControl = Dictionary(uniqueKeysWithValues: synced.map { ($0.control, $0.trigger.usage) })
        #expect(syncedByControl[.sideUpper] == 0x6B)
        #expect(syncedByControl[.sideLower] == nil)
        #expect(syncedByControl[.rotaryCounterclockwise] == 0x5C)
        #expect(syncedByControl[.rotaryPress] == 0x6E)

        // 3. Swap 46 <-> 47 (F16 <-> F17) succeeds cleanly without duplicate warnings
        let swapOrig = try OnboardKeySlotCatalog.setting(
            slot: 47,
            keyCode: .standard(modifiers: [], usage: 0x6C),
            in: try OnboardKeySlotCatalog.setting(slot: 46, keyCode: .standard(modifiers: [], usage: 0x6B), in: OnboardKeySlotCatalog.defaultLayerBytes(for: .base))
        )
        let swapDraft = try OnboardKeySlotCatalog.setting(
            slot: 47,
            keyCode: .standard(modifiers: [], usage: 0x6B),
            in: try OnboardKeySlotCatalog.setting(slot: 46, keyCode: .standard(modifiers: [], usage: 0x6C), in: swapOrig)
        )
        let swapTriggers = [
            ControlTrigger(control: .sideUpper, trigger: try ActionTrigger(usage: 0x6B)),
            ControlTrigger(control: .sideLower, trigger: try ActionTrigger(usage: 0x6C))
        ]
        let swapConflicts = OnboardKeySlotCatalog.detectConflicts(
            originalBytes: swapOrig,
            draftBytes: swapDraft,
            layer: .base,
            triggers: swapTriggers,
            autoSyncHostTriggers: true
        )
        #expect(swapConflicts.allSatisfy { !$0.isWarning })
        let swapResult = OnboardHostTriggerSyncPlan.compute(
            layer: .base,
            originalBytes: swapOrig,
            appliedBytes: swapDraft,
            currentTriggers: swapTriggers
        ).applying(to: swapTriggers)
        let swapMap = Dictionary(uniqueKeysWithValues: swapResult.map { ($0.control, $0.trigger.usage) })
        #expect(swapMap[.sideUpper] == 0x6C)
        #expect(swapMap[.sideLower] == 0x6B)

        // 4. Fn layer is always a no-op
        let fnPlan = OnboardHostTriggerSyncPlan.compute(
            layer: .fn,
            originalBytes: original,
            appliedBytes: cleanDraft,
            currentTriggers: currentTriggers
        )
        #expect(fnPlan.changes.isEmpty)
    }

    @Test("OnboardMacroCodec decodes real FW 1.26 46B M1 golden sample with bit7=1 press polarity")
    func macroCodecGoldenSample() throws {
        let hex = "aa552e00010000000a00080000001400088214000182140002821900218114002101140002021400010214000802"
        var bytes: [UInt8] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            bytes.append(UInt8(hex[idx..<next], radix: 16)!)
            idx = next
        }
        #expect(bytes.count == 46)

        let lib = try OnboardMacroCodec.decode(bytes)
        #expect(lib.totalBytes == 46)
        #expect(lib.macroCount == 1)
        #expect(lib.macros.count == 1)
        let actions = lib.macros[0].actions
        #expect(actions.count == 8)

        // First 4 are PRESS (bit7 == 1): LGUI, LCtrl, LShift, '4'
        #expect(actions[0].isKeyDown && actions[0].kind == 2 && actions[0].keyCode == 0x08 && actions[0].delayMs == 20)
        #expect(actions[1].isKeyDown && actions[1].kind == 2 && actions[1].keyCode == 0x01 && actions[1].delayMs == 20)
        #expect(actions[2].isKeyDown && actions[2].kind == 2 && actions[2].keyCode == 0x02 && actions[2].delayMs == 20)
        #expect(actions[3].isKeyDown && actions[3].kind == 1 && actions[3].keyCode == 0x21 && actions[3].delayMs == 25)
        // Last 4 are RELEASE (bit7 == 0): '4', LShift, LCtrl, LGUI
        #expect(!actions[4].isKeyDown && actions[4].kind == 1 && actions[4].keyCode == 0x21 && actions[4].delayMs == 20)
        #expect(!actions[5].isKeyDown && actions[5].kind == 2 && actions[5].keyCode == 0x02 && actions[5].delayMs == 20)
        #expect(!actions[6].isKeyDown && actions[6].kind == 2 && actions[6].keyCode == 0x01 && actions[6].delayMs == 20)
        #expect(!actions[7].isKeyDown && actions[7].kind == 2 && actions[7].keyCode == 0x08 && actions[7].delayMs == 20)
        #expect(actions[0].displayTitle == "LCmd ↓")
        #expect(actions[3].displayTitle == "4 ↓")
        #expect(actions[4].displayTitle == "4 ↑")
        #expect(actions[7].displayTitle == "LCmd ↑")
    }

    @Test("OnboardMacroCodec strictly rejects bad magic, >1024B overflow, and truncated/out-of-bounds blocks")
    func macroCodecRejectsMalformedData() {
        #expect(throws: OnboardMacroError.emptyBlock) {
            try OnboardMacroCodec.decode([])
        }
        #expect(throws: OnboardMacroError.badMagic) {
            try OnboardMacroCodec.decode([0x00, 0x00, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00])
        }
        // totalBytes = 1025 (> 1024)
        #expect(throws: OnboardMacroError.exceedsMaxCapacity(actual: 1025, max: 1024)) {
            try OnboardMacroCodec.decode([0xAA, 0x55, 0x01, 0x04, 0x00, 0x00, 0x00, 0x00])
        }
        // macroCount = 1, offset points past totalBytes
        #expect(throws: OnboardMacroError.invalidOffset(macroIndex: 0, offset: 40, totalBytes: 14)) {
            try OnboardMacroCodec.decode([
                0xAA, 0x55, 0x0E, 0x00, 0x01, 0x00, 0x00, 0x00,
                0x28, 0x00, 0x00, 0x00, 0x00, 0x00
            ])
        }
        // actionCount overflows totalBytes
        #expect(throws: OnboardMacroError.macroBodyOutOfBounds(macroIndex: 0, endOffset: 22, totalBytes: 14)) {
            try OnboardMacroCodec.decode([
                0xAA, 0x55, 0x0E, 0x00, 0x01, 0x00, 0x00, 0x00,
                0x0A, 0x00, 0x02, 0x00, 0x00, 0x00
            ])
        }
    }

    @Test("OnboardNormalLayerCodec rotates per-layer backups keeping latest 30 timestamped files")
    func layerBackupRotation() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yogo-keymap-backup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fnBytes = OnboardKeySlotCatalog.defaultLayerBytes(for: .fn)
        let baseDate = Date(timeIntervalSince1970: 1_790_000_000)
        for i in 0..<35 {
            let backup = try OnboardKeymapBackup(
                createdAt: baseDate.addingTimeInterval(Double(i)),
                transport: .wired,
                firmwareVersion: "1.26",
                layerCommand: OnboardKeyLayer.fn.readCommand,
                originalBytes: fnBytes,
                reason: "test-\(i)"
            )
            _ = try OnboardNormalLayerCodec.saveBackup(
                backup,
                in: dir,
                prefix: OnboardKeyLayer.fn.backupPrefix,
                latestFileName: OnboardKeyLayer.fn.latestBackupFileName
            )
        }

        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let timestamped = files.filter {
            $0.hasPrefix("onboard-fn-layer-") && $0.hasSuffix(".json") && $0 != OnboardKeyLayer.fn.latestBackupFileName
        }
        #expect(timestamped.count == 30)
        let loaded = try OnboardNormalLayerCodec.loadLatestBackup(
            from: dir,
            latestFileName: OnboardKeyLayer.fn.latestBackupFileName
        )
        #expect(loaded.backup.layerCommand == 0x1C)
        #expect(loaded.backup.originalBytes == fnBytes)
    }
}
