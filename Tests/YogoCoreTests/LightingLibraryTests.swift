import Foundation
import Testing
import YogoCore

@Test func lightingLibraryCRUDAndDuplicateIsolation() throws {
    let baseTime = Date(timeIntervalSince1970: 1_798_000_000)
    let red = RGBColor(red: 220, green: 30, blue: 30)
    let blue = RGBColor(red: 20, green: 90, blue: 240)
    let kf1 = LightingKeyframe(id: UUID(), time: 0.0, frame: try LightingFrame(pixels: Array(repeating: red, count: 36)))
    let kf2 = LightingKeyframe(id: UUID(), time: 1.0, frame: try LightingFrame(pixels: Array(repeating: blue, count: 36)))
    let anim = try LightingAnimation(name: "  Pulse One  ", duration: 1.0, loops: true, keyframes: [kf1, kf2])

    var library = try LightingLibrary()
    let createdID = UUID()
    let created = try library.create(animation: anim, id: createdID, now: baseTime)
    #expect(created.id == createdID)
    #expect(created.animation.name == "Pulse One")
    #expect(library.items.count == 1)

    // Duplicate creates brand-new animation ID, brand-new keyframe IDs, and unique copy name.
    let copy1 = try library.duplicate(id: createdID, now: baseTime.addingTimeInterval(5))
    #expect(copy1.id != createdID)
    #expect(copy1.animation.name == "Pulse One 副本")
    let origKeyframeIDs = Set(created.animation.keyframes.map(\.id))
    let copyKeyframeIDs = Set(copy1.animation.keyframes.map(\.id))
    #expect(origKeyframeIDs.isDisjoint(with: copyKeyframeIDs))

    let copy2 = try library.duplicate(id: createdID, now: baseTime.addingTimeInterval(10))
    #expect(copy2.animation.name == "Pulse One 副本 2")
    #expect(copy2.id != copy1.id && copy2.id != createdID)

    // Mutating the duplicate must not alter the original.
    let green = RGBColor(red: 0, green: 210, blue: 100)
    let replacement = try LightingAnimation(
        name: "Renamed Copy",
        duration: 2.0,
        loops: false,
        interpolation: .step,
        keyframes: [LightingKeyframe(time: 0.0, frame: try LightingFrame(pixels: Array(repeating: green, count: 36)))]
    )
    let updatedCopy = try library.update(id: copy1.id, animation: replacement, now: baseTime.addingTimeInterval(15))
    #expect(updatedCopy.animation.name == "Renamed Copy")
    #expect(library.item(id: createdID)?.animation.name == "Pulse One")
    #expect(library.item(id: createdID)?.animation.duration == 1.0)

    // Rename validation & round-trip.
    let renamed = try library.rename(id: copy2.id, to: "Calm Glow", now: baseTime.addingTimeInterval(20))
    #expect(renamed.animation.name == "Calm Glow")

    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("yogo-lib-crud-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let store = LightingLibraryStore(fileURL: tempDir.appendingPathComponent("library.json"))
    try store.save(library)
    let reloaded = try store.load()
    #expect(reloaded == library)

    // Delete works cleanly.
    let removed = try library.delete(id: copy2.id)
    #expect(removed.id == copy2.id)
    #expect(library.item(id: copy2.id) == nil)
    #expect(throws: LightingLibraryError.itemNotFound(copy2.id)) {
        try library.delete(id: copy2.id)
    }
}

@Test func lightingLibraryRejectsNameIDConflictsAndCapacityOverflow() throws {
    let green = RGBColor(red: 0, green: 180, blue: 90)
    let frame = try LightingFrame(pixels: Array(repeating: green, count: 36))
    let animA = try LightingAnimation(name: "Aurora", duration: 1.0, keyframes: [LightingKeyframe(time: 0, frame: frame)])
    let animACase = try LightingAnimation(name: "  aurora ", duration: 1.0, keyframes: [LightingKeyframe(time: 0, frame: frame)])
    let animBlank = try LightingAnimation(name: "   ", duration: 1.0, keyframes: [LightingKeyframe(time: 0, frame: frame)])

    var library = try LightingLibrary()
    let idA = UUID()
    try library.create(animation: animA, id: idA)

    #expect(throws: LightingLibraryError.invalidName) {
        try library.create(animation: animBlank)
    }
    #expect(throws: LightingLibraryError.duplicateID(idA)) {
        try library.create(animation: try LightingAnimation(name: "Other", duration: 1.0, keyframes: [LightingKeyframe(time: 0, frame: frame)]), id: idA)
    }
    #expect(throws: LightingLibraryError.duplicateName("aurora")) {
        try library.create(animation: animACase)
    }

    let animB = try LightingAnimation(name: "Second", duration: 1.0, keyframes: [LightingKeyframe(time: 0, frame: frame)])
    #expect(throws: LightingLibraryError.libraryLimitExceeded(1)) {
        try library.create(animation: animB, maxItems: 1)
    }
    #expect(library.items.count == 1)
}

@Test func deleteAnimationSafelyClearsSceneAmbientReferences() throws {
    let green = RGBColor(red: 0, green: 200, blue: 90)
    let anim = try LightingAnimation(
        name: "Desk Ambient",
        duration: 1.0,
        keyframes: [LightingKeyframe(time: 0, frame: try LightingFrame(pixels: Array(repeating: green, count: 36)))]
    )
    let saved = SavedLightingAnimation(id: UUID(), animation: anim, updatedAt: Date(timeIntervalSince1970: 1_798_000_000))
    let defaultScene = SceneProfile(id: "default", name: "默认场景", ambientAnimationID: saved.id)
    let codingScene = SceneProfile(id: "coding", name: "编码场景", appBundleIdentifiers: ["com.openai.codex"], ambientAnimationID: saved.id)
    let config = try YogoConfiguration(animations: [saved], scenes: [defaultScene, codingScene])

    let outcome = try LightingLibrary.deleteAnimation(id: saved.id, from: config)
    #expect(outcome.clearedSceneIDs == ["default", "coding"])
    #expect(outcome.configuration.animations.isEmpty)
    #expect(outcome.configuration.scenes.allSatisfy { $0.ambientAnimationID == nil })

    // Re-encoding and decoding confirms zero dangling references.
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(YogoConfiguration.self, from: encoder.encode(outcome.configuration))
    #expect(decoded == outcome.configuration)
}

@Test func lightingLibraryImportExportPoliciesAndRollback() throws {
    let cyan = RGBColor(red: 0, green: 210, blue: 235)
    let amber = RGBColor(red: 255, green: 140, blue: 0)
    let frameCyan = try LightingFrame(pixels: Array(repeating: cyan, count: 36))
    let frameAmber = try LightingFrame(pixels: Array(repeating: amber, count: 36))

    var sourceLibrary = try LightingLibrary()
    let id1 = UUID()
    let id2 = UUID()
    try sourceLibrary.create(animation: try LightingAnimation(name: "Wave", duration: 1.0, keyframes: [LightingKeyframe(time: 0, frame: frameCyan)]), id: id1)
    try sourceLibrary.create(animation: try LightingAnimation(name: "Glow", duration: 1.0, keyframes: [LightingKeyframe(time: 0, frame: frameAmber)]), id: id2)

    let singleData = try sourceLibrary.exportItemJSON(id: id1)
    let fullData = try sourceLibrary.exportLibraryJSON()

    // Fresh library imports full envelope cleanly.
    var target = try LightingLibrary()
    let initialImport = try target.importJSON(fullData, conflictPolicy: .reject)
    #expect(initialImport.importedItems.count == 2)
    #expect(target.items.count == 2)

    // .reject throws and keeps target completely intact.
    let beforeReject = target
    #expect(throws: LightingLibraryError.duplicateID(id1)) {
        try target.importJSON(singleData, conflictPolicy: .reject)
    }
    #expect(target == beforeReject)

    // .renameAndReassignID assigns fresh IDs and unique "(导入)" name.
    let renamedResult = try target.importJSON(singleData, conflictPolicy: .renameAndReassignID)
    #expect(renamedResult.reassignedIDCount == 1)
    #expect(renamedResult.renamedCount == 1)
    #expect(renamedResult.importedItems.first?.id != id1)
    #expect(renamedResult.importedItems.first?.animation.name == "Wave (导入)")
    #expect(target.items.count == 3)

    // .overwriteExistingID replaces matching ID entry cleanly without duplicating.
    let updatedAnim = try LightingAnimation(name: "Wave", duration: 2.0, keyframes: [LightingKeyframe(time: 0, frame: frameAmber)])
    let updatedEnvelope = try LightingLibraryExportEnvelope(
        kind: .singleItem,
        exportedAt: Date(timeIntervalSince1970: 1_798_000_100),
        items: [SavedLightingAnimation(id: id1, animation: updatedAnim, updatedAt: Date(timeIntervalSince1970: 1_798_000_100))]
    )
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let overwriteData = try encoder.encode(updatedEnvelope)
    let overwriteResult = try target.importJSON(overwriteData, conflictPolicy: .overwriteExistingID)
    #expect(overwriteResult.overwrittenCount == 1)
    #expect(target.items.count == 3)
    #expect(target.item(id: id1)?.animation.duration == 2.0)

    // Corrupt / bad-schema / invalid-geometry / non-monotonic / mixed-channel payloads roll back cleanly.
    let snapshot = target
    let badPayloads: [Data] = [
        Data("{bad-json".utf8),
        Data(#"{"schemaVersion":99,"kind":"library","exportedAt":"2026-12-21T00:00:00Z","items":[]}"#.utf8),
        Data(#"{"name":"BadPixels","duration":1,"loops":true,"interpolation":"linear","keyframes":[{"id":"00000000-0000-0000-0000-000000000001","time":0,"frame":{"pixels":[{"red":1,"green":2,"blue":3}]}}]}"#.utf8),
        Data(#"{"name":"BadKeys","duration":1,"loops":true,"interpolation":"linear","keyframes":[{"id":"00000000-0000-0000-0000-000000000001","time":0,"frame":{"keys":[{"red":1,"green":2,"blue":3}]}}]}"#.utf8),
        Data(#"{"name":"NonMono","duration":2,"loops":true,"interpolation":"linear","keyframes":[{"id":"00000000-0000-0000-0000-000000000001","time":0,"frame":{"pixels":[\#(Array(repeating: "{\"red\":0,\"green\":0,\"blue\":0}", count: 36).joined(separator: ","))]}},{"id":"00000000-0000-0000-0000-000000000002","time":0,"frame":{"pixels":[\#(Array(repeating: "{\"red\":0,\"green\":0,\"blue\":0}", count: 36).joined(separator: ","))]}}]}"#.utf8),
        Data(#"{"name":"MixedChan","duration":2,"loops":true,"interpolation":"linear","keyframes":[{"id":"00000000-0000-0000-0000-000000000001","time":0,"frame":{"pixels":[\#(Array(repeating: "{\"red\":0,\"green\":0,\"blue\":0}", count: 36).joined(separator: ","))]}},{"id":"00000000-0000-0000-0000-000000000002","time":1,"frame":{"keys":[\#(Array(repeating: "{\"red\":0,\"green\":0,\"blue\":0}", count: 84).joined(separator: ","))]}}]}"#.utf8)
    ]

    for payload in badPayloads {
        #expect(throws: (any Error).self) {
            try target.importJSON(payload, conflictPolicy: .renameAndReassignID)
        }
        #expect(target == snapshot)
    }
}

@Test func storeMigratesLegacyAnimationFileAndBacksUpCorruptLibrary() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("yogo-lib-store-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    let legacyURL = tempDir.appendingPathComponent("lighting-animation.json")
    let libraryURL = tempDir.appendingPathComponent("library.json")
    let purple = RGBColor(red: 160, green: 30, blue: 240)
    let legacyAnim = try LightingAnimation(
        name: "   ",
        duration: 1.5,
        keyframes: [LightingKeyframe(time: 0, frame: try LightingFrame(pixels: Array(repeating: purple, count: 36)))]
    )
    let legacyData = try JSONEncoder().encode(legacyAnim)
    try legacyData.write(to: legacyURL)

    let store = LightingLibraryStore(fileURL: libraryURL)
    let migrated = try store.loadOrMigrate(legacyAnimationURL: legacyURL, now: Date(timeIntervalSince1970: 1_798_000_200))
    #expect(migrated.backedUpCorruptFile == nil)
    let item = try #require(migrated.migratedLegacyItem)
    #expect(item.animation.name == "旧版导入动画")
    #expect(item.animation.duration == 1.5)
    // Legacy file must never be deleted.
    #expect(FileManager.default.fileExists(atPath: legacyURL.path))

    // Failed mutateAndSave must leave disk file intact.
    let savedBytes = try Data(contentsOf: libraryURL)
    #expect(throws: LightingLibraryError.invalidName) {
        try store.mutateAndSave { lib in
            try lib.rename(id: item.id, to: "  ")
        }
    }
    #expect(try Data(contentsOf: libraryURL) == savedBytes)

    // Corrupt library gets backed up before returning an empty fallback.
    try Data("{corrupt-lib".utf8).write(to: libraryURL)
    let recovered = try store.loadOrMigrate(now: Date(timeIntervalSince1970: 1_798_000_300))
    let backupURL = try #require(recovered.backedUpCorruptFile)
    #expect(FileManager.default.fileExists(atPath: backupURL.path))
    #expect(recovered.library.items.isEmpty)
}

@Test func builtInPresetsAreValidAndLoopingOnesCloseSeamlessly() throws {
    let presets = LightingBuiltInPresets.all
    #expect(presets.count == 4)

    for preset in presets {
        let anim = preset.animation
        #expect(anim.duration > 0)
        #expect(!anim.keyframes.isEmpty)
        let first = try anim.frame(at: 0.0)
        if anim.loops {
            let lastKeyframe = try #require(anim.keyframes.last)
            #expect(lastKeyframe.time == anim.duration)
            #expect(lastKeyframe.frame == first)
        }
        // Sample midpoint to guarantee valid frame generation.
        _ = try anim.frame(at: anim.duration / 2.0)
    }

    let starterPixels = try LightingBuiltInPresets.makeStarterTemplate(name: "My Pixels", includeBacklight: false)
    #expect(starterPixels.keyframes.first?.frame.pixels?.count == 36)
    #expect(starterPixels.keyframes.first?.frame.keys == nil)
    let starterBoth = try LightingBuiltInPresets.makeStarterTemplate(name: "My Both", includeBacklight: true)
    #expect(starterBoth.keyframes.first?.frame.keys?.count == 84)

    let aiTemplates = LightingBuiltInPresets.aiTemplates
    #expect(aiTemplates.count == 4)
    #expect(Set(aiTemplates.compactMap(\.aiSlot)) == Set(AIAnimationSlot.allCases))
    for template in aiTemplates {
        let anim = template.animation
        #expect(anim.duration > 0)
        #expect(!anim.keyframes.isEmpty)
        let first = try anim.frame(at: 0.0)
        if anim.loops {
            let lastKeyframe = try #require(anim.keyframes.last)
            #expect(lastKeyframe.time == anim.duration)
            #expect(lastKeyframe.frame == first)
        }
        _ = try anim.frame(at: anim.duration / 2.0)
    }

    var style = AILightingStyleConfig.default
    let customID = UUID()
    style.setCustomAnimationID(customID, for: .working)
    style.setCustomAnimationID(customID, for: .failed)
    #expect(style.boundSlots(for: customID) == [.working, .failed])
    style.clearCustomAnimationReference(customID)
    #expect(style.boundSlots(for: customID).isEmpty)
}
