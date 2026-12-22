import Foundation

public enum LightingLibraryError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedVersion(Int)
    case invalidName
    case duplicateID(UUID)
    case duplicateName(String)
    case itemNotFound(UUID)
    case libraryLimitExceeded(Int)
    case emptyImportPayload
    case invalidImportFormat(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version): "不支持的动画素材库版本：\(version)"
        case .invalidName: "动画名称不能为空"
        case .duplicateID(let id): "存在重复的动画标识：\(id.uuidString)"
        case .duplicateName(let name): "已存在同名动画作品：\(name)"
        case .itemNotFound(let id): "未找到指定的动画作品：\(id.uuidString)"
        case .libraryLimitExceeded(let limit): "动画素材库已达到上限（最多 \(limit) 项）"
        case .emptyImportPayload: "导入文件不包含任何动画作品"
        case .invalidImportFormat(let reason): "导入文件格式无效：\(reason)"
        }
    }
}

public enum LightingImportConflictPolicy: String, CaseIterable, Codable, Sendable {
    case reject
    case renameAndReassignID
    case overwriteExistingID

    public var label: String {
        switch self {
        case .reject: "拒绝冲突"
        case .renameAndReassignID: "自动重命名并分配新 ID"
        case .overwriteExistingID: "覆盖同 ID"
        }
    }
}

public struct LightingImportResult: Equatable, Sendable {
    public let importedItems: [SavedLightingAnimation]
    public let reassignedIDCount: Int
    public let renamedCount: Int
    public let overwrittenCount: Int

    public init(
        importedItems: [SavedLightingAnimation],
        reassignedIDCount: Int,
        renamedCount: Int,
        overwrittenCount: Int
    ) {
        self.importedItems = importedItems
        self.reassignedIDCount = reassignedIDCount
        self.renamedCount = renamedCount
        self.overwrittenCount = overwrittenCount
    }
}

public struct LightingLibraryExportEnvelope: Codable, Equatable, Sendable {
    public enum ExportKind: String, Codable, Equatable, Sendable {
        case singleItem
        case library
    }

    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let kind: ExportKind
    public let exportedAt: Date
    public let items: [SavedLightingAnimation]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case kind
        case exportedAt
        case items
    }

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        kind: ExportKind,
        exportedAt: Date = Date(),
        items: [SavedLightingAnimation]
    ) throws {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw LightingLibraryError.unsupportedVersion(schemaVersion)
        }
        guard !items.isEmpty else {
            throw LightingLibraryError.emptyImportPayload
        }
        if kind == .singleItem && items.count != 1 {
            throw LightingLibraryError.invalidImportFormat("单作品导出封包必须且只能包含 1 个作品")
        }
        self.schemaVersion = schemaVersion
        self.kind = kind
        self.exportedAt = exportedAt
        self.items = items
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .schemaVersion)
        guard version == Self.currentSchemaVersion else {
            throw LightingLibraryError.unsupportedVersion(version)
        }
        let kind = try container.decode(ExportKind.self, forKey: .kind)
        let exportedAt = try container.decode(Date.self, forKey: .exportedAt)
        let items = try container.decode([SavedLightingAnimation].self, forKey: .items)
        try self.init(schemaVersion: version, kind: kind, exportedAt: exportedAt, items: items)
    }
}

/// Multi-animation library supporting stable UUIDs, CRUD with strict uniqueness,
/// conflict-aware JSON import/export with transactional rollback, and safe
/// synchronization with `YogoConfiguration`.
public struct LightingLibrary: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let defaultMaxItems = 128

    public let version: Int
    public private(set) var items: [SavedLightingAnimation]

    private enum CodingKeys: String, CodingKey {
        case version
        case items
    }

    public init(items: [SavedLightingAnimation] = [], maxItems: Int = Self.defaultMaxItems) throws {
        guard items.count <= maxItems else {
            throw LightingLibraryError.libraryLimitExceeded(maxItems)
        }
        var seenIDs = Set<UUID>()
        var seenNames = Set<String>()
        var normalizedItems: [SavedLightingAnimation] = []
        normalizedItems.reserveCapacity(items.count)

        for item in items {
            let trimmedName = try Self.validatedName(item.animation.name)
            guard seenIDs.insert(item.id).inserted else {
                throw LightingLibraryError.duplicateID(item.id)
            }
            let nameKey = Self.normalizedNameKey(trimmedName)
            guard seenNames.insert(nameKey).inserted else {
                throw LightingLibraryError.duplicateName(trimmedName)
            }
            let rebuilt = try Self.rebuilding(item.animation, name: trimmedName)
            normalizedItems.append(SavedLightingAnimation(id: item.id, animation: rebuilt, updatedAt: item.updatedAt))
        }

        self.version = Self.currentVersion
        self.items = normalizedItems
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        guard version == Self.currentVersion else {
            throw LightingLibraryError.unsupportedVersion(version)
        }
        let items = try container.decode([SavedLightingAnimation].self, forKey: .items)
        try self.init(items: items)
    }

    public init(configuration: YogoConfiguration) throws {
        try self.init(items: configuration.animations)
    }

    // MARK: - CRUD

    public func item(id: UUID) -> SavedLightingAnimation? {
        items.first { $0.id == id }
    }

    @discardableResult
    public mutating func create(
        animation: LightingAnimation,
        id: UUID = UUID(),
        now: Date = Date(),
        maxItems: Int = Self.defaultMaxItems
    ) throws -> SavedLightingAnimation {
        guard items.count < maxItems else {
            throw LightingLibraryError.libraryLimitExceeded(maxItems)
        }
        let trimmedName = try Self.validatedName(animation.name)
        guard !items.contains(where: { $0.id == id }) else {
            throw LightingLibraryError.duplicateID(id)
        }
        let nameKey = Self.normalizedNameKey(trimmedName)
        guard !items.contains(where: { Self.normalizedNameKey($0.animation.name) == nameKey }) else {
            throw LightingLibraryError.duplicateName(trimmedName)
        }
        let rebuilt = try Self.rebuilding(animation, name: trimmedName)
        let saved = SavedLightingAnimation(id: id, animation: rebuilt, updatedAt: now)
        items.append(saved)
        return saved
    }

    @discardableResult
    public mutating func update(
        id: UUID,
        animation: LightingAnimation,
        now: Date = Date()
    ) throws -> SavedLightingAnimation {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            throw LightingLibraryError.itemNotFound(id)
        }
        let trimmedName = try Self.validatedName(animation.name)
        let nameKey = Self.normalizedNameKey(trimmedName)
        guard !items.contains(where: { $0.id != id && Self.normalizedNameKey($0.animation.name) == nameKey }) else {
            throw LightingLibraryError.duplicateName(trimmedName)
        }
        let rebuilt = try Self.rebuilding(animation, name: trimmedName)
        let updated = SavedLightingAnimation(id: id, animation: rebuilt, updatedAt: now)
        items[index] = updated
        return updated
    }

    @discardableResult
    public mutating func rename(
        id: UUID,
        to newName: String,
        now: Date = Date()
    ) throws -> SavedLightingAnimation {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            throw LightingLibraryError.itemNotFound(id)
        }
        let trimmedName = try Self.validatedName(newName)
        let nameKey = Self.normalizedNameKey(trimmedName)
        guard !items.contains(where: { $0.id != id && Self.normalizedNameKey($0.animation.name) == nameKey }) else {
            throw LightingLibraryError.duplicateName(trimmedName)
        }
        let rebuilt = try Self.rebuilding(items[index].animation, name: trimmedName)
        let updated = SavedLightingAnimation(id: id, animation: rebuilt, updatedAt: now)
        items[index] = updated
        return updated
    }

    @discardableResult
    public mutating func duplicate(
        id: UUID,
        newName: String? = nil,
        newID: UUID = UUID(),
        now: Date = Date(),
        maxItems: Int = Self.defaultMaxItems
    ) throws -> SavedLightingAnimation {
        guard let source = item(id: id) else {
            throw LightingLibraryError.itemNotFound(id)
        }
        guard items.count < maxItems else {
            throw LightingLibraryError.libraryLimitExceeded(maxItems)
        }
        guard !items.contains(where: { $0.id == newID }) else {
            throw LightingLibraryError.duplicateID(newID)
        }

        let targetName: String
        if let newName {
            let trimmed = try Self.validatedName(newName)
            let nameKey = Self.normalizedNameKey(trimmed)
            guard !items.contains(where: { Self.normalizedNameKey($0.animation.name) == nameKey }) else {
                throw LightingLibraryError.duplicateName(trimmed)
            }
            targetName = trimmed
        } else {
            targetName = uniqueCopyName(basedOn: source.animation.name, suffix: "副本")
        }

        let cloned = try Self.rebuildingWithFreshKeyframeIDs(source.animation, name: targetName)
        let saved = SavedLightingAnimation(id: newID, animation: cloned, updatedAt: now)
        items.append(saved)
        return saved
    }

    @discardableResult
    public mutating func delete(id: UUID) throws -> SavedLightingAnimation {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            throw LightingLibraryError.itemNotFound(id)
        }
        return items.remove(at: index)
    }

    // MARK: - Configuration Sync

    public func applying(
        to configuration: YogoConfiguration,
        clearDanglingSceneReferences: Bool = false
    ) throws -> YogoConfiguration {
        let validIDs = Set(items.map(\.id))
        let adjustedScenes: [SceneProfile] = configuration.scenes.map { scene in
            guard clearDanglingSceneReferences,
                  let refID = scene.ambientAnimationID,
                  !validIDs.contains(refID) else {
                return scene
            }
            var copy = scene
            copy.ambientAnimationID = nil
            return copy
        }
        var adjustedPreferences = configuration.preferences
        if clearDanglingSceneReferences {
            adjustedPreferences.aiLightingStyle.pruneDanglingCustomAnimations(validIDs: validIDs)
        }
        return try YogoConfiguration(
            preferences: adjustedPreferences,
            triggers: configuration.triggers,
            animations: items,
            scenes: adjustedScenes,
            defaultSceneID: configuration.defaultSceneID
        )
    }

    public static func deleteAnimation(
        id: UUID,
        from configuration: YogoConfiguration
    ) throws -> (configuration: YogoConfiguration, clearedSceneIDs: [String]) {
        guard configuration.animations.contains(where: { $0.id == id }) else {
            throw LightingLibraryError.itemNotFound(id)
        }
        let remainingAnimations = configuration.animations.filter { $0.id != id }
        var clearedSceneIDs: [String] = []
        let updatedScenes: [SceneProfile] = configuration.scenes.map { scene in
            guard scene.ambientAnimationID == id else { return scene }
            clearedSceneIDs.append(scene.id)
            var copy = scene
            copy.ambientAnimationID = nil
            return copy
        }
        var updatedPreferences = configuration.preferences
        updatedPreferences.aiLightingStyle.clearCustomAnimationReference(id)
        let validated = try YogoConfiguration(
            preferences: updatedPreferences,
            triggers: configuration.triggers,
            animations: remainingAnimations,
            scenes: updatedScenes,
            defaultSceneID: configuration.defaultSceneID
        )
        return (validated, clearedSceneIDs)
    }

    // MARK: - Import / Export

    public func exportItemJSON(id: UUID, now: Date = Date()) throws -> Data {
        guard let saved = item(id: id) else {
            throw LightingLibraryError.itemNotFound(id)
        }
        let envelope = try LightingLibraryExportEnvelope(kind: .singleItem, exportedAt: now, items: [saved])
        return try Self.makeEncoder().encode(envelope)
    }

    public func exportLibraryJSON(now: Date = Date()) throws -> Data {
        let envelope = try LightingLibraryExportEnvelope(kind: .library, exportedAt: now, items: items)
        return try Self.makeEncoder().encode(envelope)
    }

    @discardableResult
    public mutating func importJSON(
        _ data: Data,
        conflictPolicy: LightingImportConflictPolicy = .reject,
        now: Date = Date(),
        maxItems: Int = Self.defaultMaxItems
    ) throws -> LightingImportResult {
        let candidates = try Self.decodeImportCandidates(from: data, now: now)
        guard !candidates.isEmpty else {
            throw LightingLibraryError.emptyImportPayload
        }

        // Work on a copy so any error leaves `self` untouched.
        var working = self
        var importedItems: [SavedLightingAnimation] = []
        var reassignedIDCount = 0
        var renamedCount = 0
        var overwrittenCount = 0

        for candidate in candidates {
            let trimmedName = try Self.validatedName(candidate.animation.name)
            let nameKey = Self.normalizedNameKey(trimmedName)
            let existingIDIndex = working.items.firstIndex { $0.id == candidate.id }

            switch conflictPolicy {
            case .reject:
                if existingIDIndex != nil {
                    throw LightingLibraryError.duplicateID(candidate.id)
                }
                if working.items.contains(where: { Self.normalizedNameKey($0.animation.name) == nameKey }) {
                    throw LightingLibraryError.duplicateName(trimmedName)
                }
                guard working.items.count < maxItems else {
                    throw LightingLibraryError.libraryLimitExceeded(maxItems)
                }
                let rebuilt = try Self.rebuilding(candidate.animation, name: trimmedName)
                let saved = SavedLightingAnimation(id: candidate.id, animation: rebuilt, updatedAt: candidate.updatedAt)
                working.items.append(saved)
                importedItems.append(saved)

            case .renameAndReassignID:
                var targetID = candidate.id
                var needsFreshKeyframes = false
                if existingIDIndex != nil {
                    targetID = UUID()
                    while working.items.contains(where: { $0.id == targetID }) {
                        targetID = UUID()
                    }
                    reassignedIDCount += 1
                    needsFreshKeyframes = true
                }

                let targetName: String
                if working.items.contains(where: { Self.normalizedNameKey($0.animation.name) == nameKey }) {
                    targetName = working.uniqueCopyName(basedOn: trimmedName, suffix: "(导入)", parenthesized: true)
                    renamedCount += 1
                } else {
                    targetName = trimmedName
                }

                guard working.items.count < maxItems else {
                    throw LightingLibraryError.libraryLimitExceeded(maxItems)
                }
                let rebuilt = needsFreshKeyframes
                    ? try Self.rebuildingWithFreshKeyframeIDs(candidate.animation, name: targetName)
                    : try Self.rebuilding(candidate.animation, name: targetName)
                let saved = SavedLightingAnimation(id: targetID, animation: rebuilt, updatedAt: candidate.updatedAt)
                working.items.append(saved)
                importedItems.append(saved)

            case .overwriteExistingID:
                if let index = existingIDIndex {
                    if working.items.contains(where: { $0.id != candidate.id && Self.normalizedNameKey($0.animation.name) == nameKey }) {
                        throw LightingLibraryError.duplicateName(trimmedName)
                    }
                    let rebuilt = try Self.rebuilding(candidate.animation, name: trimmedName)
                    let saved = SavedLightingAnimation(id: candidate.id, animation: rebuilt, updatedAt: candidate.updatedAt)
                    working.items[index] = saved
                    importedItems.append(saved)
                    overwrittenCount += 1
                } else {
                    if working.items.contains(where: { Self.normalizedNameKey($0.animation.name) == nameKey }) {
                        throw LightingLibraryError.duplicateName(trimmedName)
                    }
                    guard working.items.count < maxItems else {
                        throw LightingLibraryError.libraryLimitExceeded(maxItems)
                    }
                    let rebuilt = try Self.rebuilding(candidate.animation, name: trimmedName)
                    let saved = SavedLightingAnimation(id: candidate.id, animation: rebuilt, updatedAt: candidate.updatedAt)
                    working.items.append(saved)
                    importedItems.append(saved)
                }
            }
        }

        self = working
        return LightingImportResult(
            importedItems: importedItems,
            reassignedIDCount: reassignedIDCount,
            renamedCount: renamedCount,
            overwrittenCount: overwrittenCount
        )
    }

    // MARK: - Private Helpers

    private func uniqueCopyName(basedOn rawName: String, suffix: String, parenthesized: Bool = false) -> String {
        let base = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let existingKeys = Set(items.map { Self.normalizedNameKey($0.animation.name) })
        let first = parenthesized ? "\(base) \(suffix)" : "\(base) \(suffix)"
        if !existingKeys.contains(Self.normalizedNameKey(first)) {
            return first
        }
        var number = 2
        while true {
            let candidate = parenthesized
                ? "\(base) (导入 \(number))"
                : "\(base) \(suffix) \(number)"
            if !existingKeys.contains(Self.normalizedNameKey(candidate)) {
                return candidate
            }
            number += 1
        }
    }

    private static func validatedName(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LightingLibraryError.invalidName
        }
        return trimmed
    }

    private static func normalizedNameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func rebuilding(_ animation: LightingAnimation, name: String) throws -> LightingAnimation {
        try LightingAnimation(
            name: name,
            duration: animation.duration,
            loops: animation.loops,
            interpolation: animation.interpolation,
            keyframes: animation.keyframes
        )
    }

    private static func rebuildingWithFreshKeyframeIDs(_ animation: LightingAnimation, name: String) throws -> LightingAnimation {
        let clonedKeyframes = animation.keyframes.map { keyframe in
            LightingKeyframe(id: UUID(), time: keyframe.time, frame: keyframe.frame)
        }
        return try LightingAnimation(
            name: name,
            duration: animation.duration,
            loops: animation.loops,
            interpolation: animation.interpolation,
            keyframes: clonedKeyframes
        )
    }

    private static func decodeImportCandidates(from data: Data, now: Date) throws -> [SavedLightingAnimation] {
        guard !data.isEmpty else {
            throw LightingLibraryError.emptyImportPayload
        }
        let jsonObject = try JSONSerialization.jsonObject(with: data)
        guard let dictionary = jsonObject as? [String: Any] else {
            throw LightingLibraryError.invalidImportFormat("JSON 顶层必须是对象")
        }
        let decoder = makeDecoder()

        if dictionary["schemaVersion"] != nil {
            let envelope = try decoder.decode(LightingLibraryExportEnvelope.self, from: data)
            return envelope.items
        }
        if dictionary["version"] != nil && dictionary["items"] != nil {
            let library = try decoder.decode(LightingLibrary.self, from: data)
            return library.items
        }
        if dictionary["id"] != nil && dictionary["animation"] != nil {
            let single = try decoder.decode(SavedLightingAnimation.self, from: data)
            return [single]
        }
        if dictionary["name"] != nil && dictionary["duration"] != nil && dictionary["keyframes"] != nil {
            let legacy = try decoder.decode(LightingAnimation.self, from: data)
            return [SavedLightingAnimation(id: UUID(), animation: legacy, updatedAt: now)]
        }
        throw LightingLibraryError.invalidImportFormat("无法识别的动画 JSON 结构")
    }

    fileprivate static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    fileprivate static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Path-injected persistent store for `LightingLibrary` with atomic writes,
/// corrupt-file backup, and lossless migration from legacy `lighting-animation.json`.
public struct LightingLibraryStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() throws -> LightingLibrary? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let data = try Data(contentsOf: fileURL)
        return try LightingLibrary.makeDecoder().decode(LightingLibrary.self, from: data)
    }

    public func save(_ library: LightingLibrary) throws {
        // Re-validate invariants before touching disk.
        let validated = try LightingLibrary(items: library.items)
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try LightingLibrary.makeEncoder().encode(validated)
        try data.write(to: fileURL, options: .atomic)
    }

    @discardableResult
    public func mutateAndSave<T>(_ body: (inout LightingLibrary) throws -> T) throws -> T {
        var working = try load() ?? LightingLibrary()
        let result = try body(&working)
        try save(working)
        return result
    }

    public func loadOrMigrate(
        legacyAnimationURL: URL? = nil,
        now: Date = Date()
    ) throws -> (library: LightingLibrary, migratedLegacyItem: SavedLightingAnimation?, backedUpCorruptFile: URL?) {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                if let loaded = try load() {
                    return (loaded, nil, nil)
                }
            } catch {
                let backupURL = try backupCorruptFile(now: now)
                let fallback = try LightingLibrary()
                try save(fallback)
                return (fallback, nil, backupURL)
            }
        }

        if let legacyAnimationURL, FileManager.default.fileExists(atPath: legacyAnimationURL.path) {
            let legacyData = try Data(contentsOf: legacyAnimationURL)
            let legacyAnimation = try LightingLibrary.makeDecoder().decode(LightingAnimation.self, from: legacyData)
            let normalizedName = legacyAnimation.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "旧版导入动画"
                : legacyAnimation.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let rebuilt = try LightingAnimation(
                name: normalizedName,
                duration: legacyAnimation.duration,
                loops: legacyAnimation.loops,
                interpolation: legacyAnimation.interpolation,
                keyframes: legacyAnimation.keyframes
            )
            var library = try LightingLibrary()
            let migratedItem = try library.create(animation: rebuilt, id: UUID(), now: now)
            try save(library)
            return (library, migratedItem, nil)
        }

        let empty = try LightingLibrary()
        return (empty, nil, nil)
    }

    private func backupCorruptFile(now: Date) throws -> URL {
        let stamp = Int64(now.timeIntervalSince1970)
        let baseName = fileURL.deletingPathExtension().lastPathComponent
        let ext = fileURL.pathExtension.isEmpty ? "json" : fileURL.pathExtension
        let directory = fileURL.deletingLastPathComponent()
        var candidate = directory.appendingPathComponent("\(baseName).corrupt-\(stamp).\(ext)")
        var suffix = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName).corrupt-\(stamp)-\(suffix).\(ext)")
            suffix += 1
        }
        try FileManager.default.moveItem(at: fileURL, to: candidate)
        return candidate
    }
}

/// Deterministic built-in presets ready for preview or saving into the user library.
public enum LightingBuiltInPresets {
    public struct BuiltInPreset: Equatable, Identifiable, Sendable {
        public let id: String
        public let title: String
        public let summary: String
        public let includesBacklight: Bool
        public let recommendedFPS: Double
        public let aiSlot: AIAnimationSlot?
        public let animation: LightingAnimation

        public init(
            id: String,
            title: String,
            summary: String,
            includesBacklight: Bool,
            recommendedFPS: Double,
            aiSlot: AIAnimationSlot? = nil,
            animation: LightingAnimation
        ) {
            self.id = id
            self.title = title
            self.summary = summary
            self.includesBacklight = includesBacklight
            self.recommendedFPS = recommendedFPS
            self.aiSlot = aiSlot
            self.animation = animation
        }
    }

    private static let black = RGBColor(red: 0, green: 0, blue: 0)
    private static let pixelCount = 36
    private static let keyCount = 84

    public static let all: [BuiltInPreset] = {
        do {
            return try [
                cyberPulsePixels(),
                oceanWaveBoth(),
                warmDeskAmbient(),
                emberDriftKeys()
            ]
        } catch {
            preconditionFailure("Built-in lighting presets must always be valid: \(error)")
        }
    }()

    /// Editable AI-event animation samples showcased in Lighting Studio's "自制 AI 动效" section.
    public static let aiTemplates: [BuiltInPreset] = {
        do {
            return try [
                aiWorkingOrbit(),
                aiAwaitingPulse(),
                aiFailedAlert(),
                aiCompletedRipple()
            ]
        } catch {
            preconditionFailure("Built-in AI animation templates must always be valid: \(error)")
        }
    }()

    public static func makeStarterTemplate(name: String, includeBacklight: Bool) throws -> LightingAnimation {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LightingLibraryError.invalidName
        }
        let accent = RGBColor(red: 0, green: 195, blue: 235)
        let soft = scaled(accent, by: 0.25)
        let border: Set<Int> = [0, 1, 2, 3, 4, 5, 6, 11, 12, 17, 18, 23, 24, 29, 30, 31, 32, 33, 34, 35]
        let brightPixels = (0..<pixelCount).map { border.contains($0) ? accent : soft }
        let dimPixels = (0..<pixelCount).map { border.contains($0) ? scaled(accent, by: 0.45) : black }

        let keysBright: [RGBColor]? = includeBacklight ? Array(repeating: scaled(accent, by: 0.36), count: keyCount) : nil
        let keysBlack: [RGBColor]? = includeBacklight ? Array(repeating: black, count: keyCount) : nil

        let duration: TimeInterval = 2.0
        return try LightingAnimation(
            name: trimmed,
            duration: duration,
            loops: true,
            interpolation: .linear,
            keyframes: [
                LightingKeyframe(id: UUID(), time: 0.0, frame: try LightingFrame(pixels: dimPixels, keys: keysBlack)),
                LightingKeyframe(id: UUID(), time: 1.0, frame: try LightingFrame(pixels: brightPixels, keys: keysBright)),
                LightingKeyframe(id: UUID(), time: duration, frame: try LightingFrame(pixels: dimPixels, keys: keysBlack))
            ]
        )
    }

    private static func cyberPulsePixels() throws -> BuiltInPreset {
        let duration: TimeInterval = 2.0
        let stepCount = 32
        let cyan = RGBColor(red: 0, green: 225, blue: 255)
        let violet = RGBColor(red: 155, green: 40, blue: 255)
        let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
            let progress = Double(step) / Double(stepCount)
            let time = step == stepCount ? duration : progress * duration
            let phaseAngle = (step == 0 || step == stepCount) ? 0.0 : (progress * 2.0 * .pi)
            let waveCenter = 1.8 + 1.4 * sin(phaseAngle)
            let pixels = (0..<pixelCount).map { idx -> RGBColor in
                let row = Double(idx / 6) - 2.5
                let col = Double(idx % 6) - 2.5
                let dist = hypot(row, col)
                let ring = exp(-pow(dist - waveCenter, 2.0) / 0.75)
                let mix = 0.5 + 0.5 * cos(phaseAngle + dist * 0.8)
                return scaled(blend(cyan, violet, t: mix), by: 0.12 + 0.88 * ring)
            }
            return LightingKeyframe(
                id: presetKeyframeID(preset: 0x01, index: step),
                time: time,
                frame: try LightingFrame(pixels: pixels, keys: nil)
            )
        }
        let animation = try LightingAnimation(
            name: "赛博波纹（纯点阵）",
            duration: duration,
            loops: true,
            interpolation: .linear,
            keyframes: keyframes
        )
        return BuiltInPreset(
            id: "builtin.cyberPulsePixels",
            title: animation.name,
            summary: "6×6 环形渐进青紫波纹，2.0s 闭合循环（有线 24 FPS / 2.4G 自动限幅 6 FPS）",
            includesBacklight: false,
            recommendedFPS: 24.0,
            animation: animation
        )
    }

    private static func oceanWaveBoth() throws -> BuiltInPreset {
        let duration: TimeInterval = 2.4
        let stepCount = 24
        let deepBlue = RGBColor(red: 0, green: 65, blue: 210)
        let aqua = RGBColor(red: 0, green: 230, blue: 195)
        let positions = YogoKeyLayout.positions
        let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
            let progress = Double(step) / Double(stepCount)
            let time = step == stepCount ? duration : progress * duration
            let phase = (step == 0 || step == stepCount) ? 0.0 : (progress * 2.0 * .pi)
            let pixels = (0..<pixelCount).map { idx -> RGBColor in
                let x = Double(idx % 6) / 5.0
                let y = Double(idx / 6) / 5.0
                let wave = 0.5 + 0.5 * sin(x * 2.0 * .pi - phase + y * 0.8)
                return scaled(blend(deepBlue, aqua, t: wave), by: 0.25 + 0.75 * wave)
            }
            let keyEnvelope = (step == 0 || step == stepCount) ? 0.0 : pow(sin(progress * .pi), 0.72)
            let keys: [RGBColor] = (step == 0 || step == stepCount)
                ? Array(repeating: black, count: keyCount)
                : positions.map { pos -> RGBColor in
                    let wave = 0.5 + 0.5 * sin(pos.x * 2.0 * .pi - phase + pos.y * 0.65)
                    return scaled(blend(deepBlue, aqua, t: wave), by: (0.16 + 0.64 * pow(wave, 1.3)) * keyEnvelope)
                }
            return LightingKeyframe(
                id: presetKeyframeID(preset: 0x02, index: step),
                time: time,
                frame: try LightingFrame(pixels: pixels, keys: keys)
            )
        }
        let animation = try LightingAnimation(
            name: "极光海浪（点阵 + 全键背光）",
            duration: duration,
            loops: true,
            interpolation: .linear,
            keyframes: keyframes
        )
        return BuiltInPreset(
            id: "builtin.oceanWaveBoth",
            title: animation.name,
            summary: "基于固件 1.26 真实坐标的 84 键青蓝海浪，2.4s 闭合循环（有线 20 FPS / 2.4G 3 FPS）",
            includesBacklight: true,
            recommendedFPS: 20.0,
            animation: animation
        )
    }

    private static func warmDeskAmbient() throws -> BuiltInPreset {
        let warmCorner = RGBColor(red: 255, green: 145, blue: 62)
        let softRim = RGBColor(red: 95, green: 42, blue: 14)
        let corners: Set<Int> = [0, 5, 30, 35]
        let rim: Set<Int> = [1, 4, 6, 11, 24, 29, 31, 34]
        let pixels = (0..<pixelCount).map { idx -> RGBColor in
            if corners.contains(idx) { return warmCorner }
            if rim.contains(idx) { return softRim }
            return black
        }
        let animation = try LightingAnimation(
            name: "暖光护眼角灯（静态纯点阵）",
            duration: 1.0,
            loops: false,
            interpolation: .step,
            keyframes: [
                LightingKeyframe(
                    id: presetKeyframeID(preset: 0x03, index: 0),
                    time: 0.0,
                    frame: try LightingFrame(pixels: pixels, keys: nil)
                )
            ]
        )
        return BuiltInPreset(
            id: "builtin.warmDeskAmbient",
            title: animation.name,
            summary: "单帧静态四角暖光点缀，零动画刷帧流量，适合长期场景常驻",
            includesBacklight: false,
            recommendedFPS: 1.0,
            animation: animation
        )
    }

    private static func emberDriftKeys() throws -> BuiltInPreset {
        let duration: TimeInterval = 2.4
        let stepCount = 24
        // Reuses the blue-translucent switch compensated amber calibrated in M3.
        let amber = AIMultiTaskMatrixRenderer.backlightAmber
        let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
            let progress = Double(step) / Double(stepCount)
            let time = step == stepCount ? duration : progress * duration
            let breath = (step == 0 || step == stepCount)
                ? 0.0
                : pow(0.5 - 0.5 * cos(progress * 2.0 * .pi), 1.45)
            let keys: [RGBColor] = (step == 0 || step == stepCount)
                ? Array(repeating: black, count: keyCount)
                : Array(repeating: scaled(amber, by: 0.56 * breath), count: keyCount)
            return LightingKeyframe(
                id: presetKeyframeID(preset: 0x04, index: step),
                time: time,
                frame: try LightingFrame(pixels: nil, keys: keys)
            )
        }
        let animation = try LightingAnimation(
            name: "琥珀余烬（全键背光）",
            duration: duration,
            loops: true,
            interpolation: .linear,
            keyframes: keyframes
        )
        return BuiltInPreset(
            id: "builtin.emberDriftKeys",
            title: animation.name,
            summary: "使用 M3 校准的暖琥珀 RGB(255, 52, 0) 低亮平滑呼吸，2.4s 闭合循环",
            includesBacklight: true,
            recommendedFPS: 20.0,
            animation: animation
        )
    }

    // MARK: - AI Event Editable Samples

    private static func aiWorkingOrbit() throws -> BuiltInPreset {
        let duration: TimeInterval = 1.6
        let ring: [(Int, Int)] = [
            (0, 0), (0, 1), (0, 2), (0, 3), (0, 4), (0, 5),
            (1, 5), (2, 5), (3, 5), (4, 5), (5, 5),
            (5, 4), (5, 3), (5, 2), (5, 1), (5, 0),
            (4, 0), (3, 0), (2, 0), (1, 0)
        ]
        let agyBlue = RGBColor(red: 0, green: 145, blue: 255)
        let codexPurple = RGBColor(red: 190, green: 30, blue: 255)
        let stepCount = 16
        let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
            let progress = Double(step) / Double(stepCount)
            let time = step == stepCount ? duration : progress * duration
            let head = (step == stepCount ? 0 : (step * ring.count) / stepCount) % ring.count
            var pixels = Array(repeating: black, count: pixelCount)
            for trail in 0..<6 {
                let idx = (head - trail + ring.count) % ring.count
                let (r, c) = ring[idx]
                let fade = pow(1.0 - Double(trail) / 6.0, 1.35)
                let color = blend(agyBlue, codexPurple, t: Double(trail) / 5.0)
                pixels[r * 6 + c] = scaled(color, by: 0.25 + 0.75 * fade)
            }
            // Soft inner core heartbeat
            let corePulse = 0.20 + 0.35 * (0.5 + 0.5 * sin(progress * 2.0 * .pi))
            for r in 2...3 {
                for c in 2...3 {
                    pixels[r * 6 + c] = scaled(agyBlue, by: corePulse)
                }
            }
            return LightingKeyframe(
                id: presetKeyframeID(preset: 0x11, index: step),
                time: time,
                frame: try LightingFrame(pixels: pixels, keys: nil)
            )
        }
        let animation = try LightingAnimation(
            name: "AI 样本 · 进行中星轨",
            duration: duration,
            loops: true,
            interpolation: .linear,
            keyframes: keyframes
        )
        return BuiltInPreset(
            id: "builtin.ai.working",
            title: animation.name,
            summary: "6×6 外环蓝紫流星扫光 + 中心柔和呼吸，可直接改色后绑定「进行中」",
            includesBacklight: false,
            recommendedFPS: 10.0,
            aiSlot: .working,
            animation: animation
        )
    }

    private static func aiAwaitingPulse() throws -> BuiltInPreset {
        let duration: TimeInterval = 1.2
        let stepCount = 12
        let amberPixel = RGBColor(red: 255, green: 168, blue: 0)
        let amberBacklight = AIMultiTaskMatrixRenderer.backlightAmber
        let exclamation: Set<Int> = [2, 3, 8, 9, 14, 15, 20, 21, 32, 33]
        let border: Set<Int> = [0, 1, 4, 5, 6, 11, 12, 17, 18, 23, 24, 29, 30, 31, 34, 35]
        let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
            let progress = Double(step) / Double(stepCount)
            let time = step == stepCount ? duration : progress * duration
            let wave = (step == 0 || step == stepCount) ? 0.0 : (0.5 - 0.5 * cos(progress * 2.0 * .pi))
            let pixels = (0..<pixelCount).map { idx -> RGBColor in
                if exclamation.contains(idx) {
                    return scaled(amberPixel, by: 0.45 + 0.55 * wave)
                }
                if border.contains(idx) {
                    return scaled(amberPixel, by: 0.08 + 0.35 * (1.0 - wave))
                }
                return black
            }
            let keys: [RGBColor] = (step == 0 || step == stepCount)
                ? Array(repeating: black, count: keyCount)
                : Array(repeating: scaled(amberBacklight, by: 0.84 * pow(wave, 1.45)), count: keyCount)
            return LightingKeyframe(
                id: presetKeyframeID(preset: 0x12, index: step),
                time: time,
                frame: try LightingFrame(pixels: pixels, keys: keys)
            )
        }
        let animation = try LightingAnimation(
            name: "AI 样本 · 等待确认急警",
            duration: duration,
            loops: true,
            interpolation: .linear,
            keyframes: keyframes
        )
        return BuiltInPreset(
            id: "builtin.ai.awaiting",
            title: animation.name,
            summary: "6×6 琥珀感叹号脉冲 + 全键琥珀急警呼吸，适合绑定「等待确认」",
            includesBacklight: true,
            recommendedFPS: 20.0,
            aiSlot: .awaitingUser,
            animation: animation
        )
    }

    private static func aiFailedAlert() throws -> BuiltInPreset {
        let duration: TimeInterval = 1.0
        let stepCount = 10
        let crimson = RGBColor(red: 255, green: 24, blue: 24)
        let cross: Set<Int> = [0, 5, 7, 10, 14, 15, 20, 21, 25, 28, 30, 35]
        let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
            let progress = Double(step) / Double(stepCount)
            let time = step == stepCount ? duration : progress * duration
            let pulse = (step == 0 || step == stepCount) ? 0.0 : (0.5 - 0.5 * cos(progress * 2.0 * .pi))
            let pixels = (0..<pixelCount).map { idx -> RGBColor in
                if cross.contains(idx) {
                    return scaled(crimson, by: 0.35 + 0.65 * pulse)
                }
                return scaled(crimson, by: 0.04 + 0.08 * pulse)
            }
            let keys: [RGBColor] = (step == 0 || step == stepCount)
                ? Array(repeating: black, count: keyCount)
                : Array(repeating: scaled(crimson, by: 0.90 * pow(pulse, 1.65)), count: keyCount)
            return LightingKeyframe(
                id: presetKeyframeID(preset: 0x13, index: step),
                time: time,
                frame: try LightingFrame(pixels: pixels, keys: keys)
            )
        }
        let animation = try LightingAnimation(
            name: "AI 样本 · 失败/限额告警",
            duration: duration,
            loops: true,
            interpolation: .linear,
            keyframes: keyframes
        )
        return BuiltInPreset(
            id: "builtin.ai.failed",
            title: animation.name,
            summary: "6×6 鲜红 X 警徽 + 全键猩红快闪，适合绑定「失败 / 限额告警」",
            includesBacklight: true,
            recommendedFPS: 20.0,
            aiSlot: .failed,
            animation: animation
        )
    }

    private static func aiCompletedRipple() throws -> BuiltInPreset {
        let duration: TimeInterval = 1.1
        let stepCount = 16
        let mint = RGBColor(red: 0, green: 235, blue: 155)
        let positions = YogoKeyLayout.positions
        let checkMarks: Set<Int> = [18, 25, 32, 27, 22, 17]
        let keyframes: [LightingKeyframe] = try (0...stepCount).map { step in
            let progress = Double(step) / Double(stepCount)
            let time = step == stepCount ? duration : progress * duration
            let envelope = sin(progress * .pi)
            let pixels = (0..<pixelCount).map { idx -> RGBColor in
                if checkMarks.contains(idx) {
                    return scaled(mint, by: 0.30 + 0.70 * envelope)
                }
                let row = Double(idx / 6) - 2.5
                let col = Double(idx % 6) - 2.5
                let radius = hypot(row, col)
                let wave = exp(-pow(radius - progress * 4.2, 2.0) / 0.65)
                return scaled(mint, by: 0.65 * wave * envelope)
            }
            let waveCenterX = 1.12 - progress * 1.24
            let keys: [RGBColor] = (step == 0 || step == stepCount)
                ? Array(repeating: black, count: keyCount)
                : positions.map { pos -> RGBColor in
                    let dist = abs(pos.x - waveCenterX)
                    let glow = exp(-(dist * dist) / (2.0 * 0.14 * 0.14))
                    return scaled(mint, by: 0.85 * glow * envelope)
                }
            return LightingKeyframe(
                id: presetKeyframeID(preset: 0x14, index: step),
                time: time,
                frame: try LightingFrame(pixels: pixels, keys: keys)
            )
        }
        let animation = try LightingAnimation(
            name: "AI 样本 · 完成青绿波纹",
            duration: duration,
            loops: false,
            interpolation: .linear,
            keyframes: keyframes
        )
        return BuiltInPreset(
            id: "builtin.ai.completed",
            title: animation.name,
            summary: "6×6 翡翠对勾扩散 + 全键右→左青绿扫光，适合绑定「任务完成」",
            includesBacklight: true,
            recommendedFPS: 24.0,
            aiSlot: .completed,
            animation: animation
        )
    }

    private static func scaled(_ color: RGBColor, by factor: Double) -> RGBColor {
        let clamped = min(1.0, max(0.0, factor))
        return RGBColor(
            red: UInt8((Double(color.red) * clamped).rounded()),
            green: UInt8((Double(color.green) * clamped).rounded()),
            blue: UInt8((Double(color.blue) * clamped).rounded())
        )
    }

    private static func blend(_ a: RGBColor, _ b: RGBColor, t: Double) -> RGBColor {
        let clamped = min(1.0, max(0.0, t))
        func mix(_ left: UInt8, _ right: UInt8) -> UInt8 {
            UInt8((Double(left) + (Double(right) - Double(left)) * clamped).rounded())
        }
        return RGBColor(red: mix(a.red, b.red), green: mix(a.green, b.green), blue: mix(a.blue, b.blue))
    }

    private static func presetKeyframeID(preset: UInt8, index: Int) -> UUID {
        UUID(uuid: (
            0x59, 0x4F, 0x47, 0x4F, 0x4C, 0x42, 0x00, 0x01,
            preset, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, UInt8(truncatingIfNeeded: index)
        ))
    }
}
