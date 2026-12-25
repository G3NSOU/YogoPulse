import Foundation

public enum HookInstallState: Equatable, Sendable {
    case notInstalled
    case probeInstalled
    case enabled
    case disabled
    case missingConfigFile
}

public enum CodexHookInstallState: Equatable, Sendable {
    case notInstalled
    case enabled
    case pendingTrust(trustedCount: Int, installedCount: Int)
    case partial(installedCount: Int, expectedCount: Int)
    case missingConfigFile
}

public struct AGYHookStatus: Equatable, Sendable {
    public let state: HookInstallState
    public let hasBackup: Bool
    public let orcaUntouched: Bool

    public init(state: HookInstallState, hasBackup: Bool, orcaUntouched: Bool) {
        self.state = state
        self.hasBackup = hasBackup
        self.orcaUntouched = orcaUntouched
    }
}

public struct CodexHookStatus: Equatable, Sendable {
    public let state: CodexHookInstallState
    public let hasBackup: Bool
    public let existingEntryCount: Int
    public let trustedEntryCount: Int

    public init(
        state: CodexHookInstallState,
        hasBackup: Bool,
        existingEntryCount: Int,
        trustedEntryCount: Int = 0
    ) {
        self.state = state
        self.hasBackup = hasBackup
        self.existingEntryCount = existingEntryCount
        self.trustedEntryCount = trustedEntryCount
    }
}

public struct DualHookStatus: Equatable, Sendable {
    public let agy: AGYHookStatus
    public let codex: CodexHookStatus

    public init(agy: AGYHookStatus, codex: CodexHookStatus) {
        self.agy = agy
        self.codex = codex
    }
}

public enum HookConfigManagerError: Error, LocalizedError, Equatable, Sendable {
    case invalidJSONRoot(URL)
    case invalidCodexHooksStructure(URL)
    case preservationCheckFailed(String)
    case serializationFailed

    public var errorDescription: String? {
        switch self {
        case .invalidJSONRoot(let url):
            return "Hook 配置文件不是合法 JSON 对象：\(url.path)"
        case .invalidCodexHooksStructure(let url):
            return "Codex Hook 配置缺少合法的 hooks 对象：\(url.path)"
        case .preservationCheckFailed(let detail):
            return "Hook 安全保护校验失败，已中止写入：\(detail)"
        case .serializationFailed:
            return "Hook 配置 JSON 序列化失败"
        }
    }
}

public struct HookConfigManager: Sendable {
    public static let agyNamespace = "yogo-pulse"
    public static let legacyAGYNamespace = "yogo-control"
    public static let defaultYogoctlPath = "/Applications/YogoPulse.app/Contents/MacOS/yogopulse-cli"

    public static let agyEvents: [String] = [
        "SessionStart",
        "PreInvocation",
        "PostInvocation",
        "Stop",
        "PreToolUse",
        "PostToolUse"
    ]

    public static let codexEvents: [String] = [
        "UserPromptSubmit",
        "PreToolUse",
        "PostToolUse",
        "PermissionRequest",
        "Interrupt",
        "Stop",
        "SessionStart",
        "SessionEnd",
        "SubagentStart",
        "SubagentStop"
    ]

    public let agyHooksURL: URL
    public let codexHooksURL: URL
    public let codexConfigURL: URL
    public let backupDirectoryURL: URL
    public let yogoctlPath: String

    public static func resolveDefaultYogoctlPath(
        bundleURL: URL = Bundle.main.bundleURL,
        executableURL: URL? = Bundle.main.executableURL,
        fileManager: FileManager = .default
    ) -> String {
        let bundledCandidate = bundleURL
            .appendingPathComponent("Contents/MacOS/yogopulse-cli")
            .path
        if fileManager.isExecutableFile(atPath: bundledCandidate) {
            return bundledCandidate
        }
        if let executableURL {
            let siblingCandidate = executableURL
                .deletingLastPathComponent()
                .appendingPathComponent("yogopulse-cli")
                .path
            if fileManager.isExecutableFile(atPath: siblingCandidate) {
                return siblingCandidate
            }
        }
        return defaultYogoctlPath
    }

    public init(
        agyHooksURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/config/hooks.json"),
        codexHooksURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/hooks.json"),
        codexConfigURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/config.toml"),
        backupDirectoryURL: URL = HookEventIngestion.defaultSupportDirectoryURL()
            .appendingPathComponent("backups", isDirectory: true),
        yogoctlPath: String = HookConfigManager.resolveDefaultYogoctlPath()
    ) {
        self.agyHooksURL = agyHooksURL
        self.codexHooksURL = codexHooksURL
        self.codexConfigURL = codexConfigURL
        self.backupDirectoryURL = backupDirectoryURL
        self.yogoctlPath = yogoctlPath
    }

    public var agyBackupURL: URL {
        backupDirectoryURL.appendingPathComponent("gemini-hooks.pre-yogo.json")
    }

    public var codexBackupURL: URL {
        backupDirectoryURL.appendingPathComponent("codex-hooks.pre-yogo.json")
    }

    // MARK: - Status

    public func status() -> DualHookStatus {
        DualHookStatus(agy: agyStatus(), codex: codexStatus())
    }

    private func agyStatus() -> AGYHookStatus {
        let hasBackup = FileManager.default.fileExists(atPath: agyBackupURL.path)
        guard FileManager.default.fileExists(atPath: agyHooksURL.path) else {
            return AGYHookStatus(state: .missingConfigFile, hasBackup: hasBackup, orcaUntouched: true)
        }
        guard let root = try? readJSONObject(at: agyHooksURL) else {
            return AGYHookStatus(state: .notInstalled, hasBackup: hasBackup, orcaUntouched: false)
        }

        let orcaUntouched = isOrcaAGYUntouched(in: root)
        guard let yogo = (root[Self.agyNamespace] as? [String: Any])
                ?? (root[Self.legacyAGYNamespace] as? [String: Any]) else {
            return AGYHookStatus(state: .notInstalled, hasBackup: hasBackup, orcaUntouched: orcaUntouched)
        }

        if let enabled = yogo["enabled"] as? Bool, enabled == false {
            return AGYHookStatus(state: .disabled, hasBackup: hasBackup, orcaUntouched: orcaUntouched)
        }

        let commands = extractAGYCommands(from: yogo)
        if commands.contains(where: { $0.contains("hook-probe") }) {
            return AGYHookStatus(state: .probeInstalled, hasBackup: hasBackup, orcaUntouched: orcaUntouched)
        }

        let hasAllEvents = Self.agyEvents.allSatisfy { event in
            let eventCommands = extractAGYCommands(from: yogo[event])
            return eventCommands.contains {
                ($0.contains("yogopulse-cli event") || $0.contains("yogoctl event"))
                    && $0.contains("--event \(event)")
            }
        }
        let state: HookInstallState = hasAllEvents ? .enabled : (commands.isEmpty ? .notInstalled : .disabled)
        return AGYHookStatus(state: state, hasBackup: hasBackup, orcaUntouched: orcaUntouched)
    }

    private func codexStatus() -> CodexHookStatus {
        let hasBackup = FileManager.default.fileExists(atPath: codexBackupURL.path)
        guard FileManager.default.fileExists(atPath: codexHooksURL.path) else {
            return CodexHookStatus(
                state: .missingConfigFile,
                hasBackup: hasBackup,
                existingEntryCount: 0,
                trustedEntryCount: 0
            )
        }
        guard let root = try? readJSONObject(at: codexHooksURL),
              let hooks = root["hooks"] as? [String: Any] else {
            return CodexHookStatus(
                state: .notInstalled,
                hasBackup: hasBackup,
                existingEntryCount: 0,
                trustedEntryCount: 0
            )
        }

        var existingCount = 0
        for value in hooks.values {
            if let entries = value as? [[String: Any]] {
                existingCount += entries.filter { !isYogoCodexGroup($0) }.count
            }
        }

        let hasConfigToml = FileManager.default.fileExists(atPath: codexConfigURL.path)
        let trustEntries = hasConfigToml ? Self.parseCodexHookTrustEntries(at: codexConfigURL) : [:]
        let candidatePaths = Array(Set([
            codexHooksURL.path,
            codexHooksURL.standardizedFileURL.path,
            codexHooksURL.standardizedFileURL.resolvingSymlinksInPath().path
        ]))

        var installedCount = 0
        var trustedCount = 0
        for event in Self.codexEvents {
            guard let entries = hooks[event] as? [[String: Any]] else { continue }
            var matchedLocation: (groupIndex: Int, handlerIndex: Int)?
            for (groupIndex, entry) in entries.enumerated() {
                if let handlers = entry["hooks"] as? [[String: Any]],
                   let handlerIndex = handlers.firstIndex(where: { isYogoCodexHandler($0) }) {
                    matchedLocation = (groupIndex, handlerIndex)
                    break
                }
            }
            guard let location = matchedLocation else { continue }
            installedCount += 1

            if hasConfigToml {
                let snakeEvent = Self.codexSnakeCaseEventName(event)
                let isTrusted = candidatePaths.contains { path in
                    let key = "\(path):\(snakeEvent):\(location.groupIndex):\(location.handlerIndex)"
                    guard let entry = trustEntries[key] else { return false }
                    return entry.enabled && entry.hasTrustedHash
                }
                if isTrusted {
                    trustedCount += 1
                }
            }
        }

        let effectiveTrustedCount = hasConfigToml ? trustedCount : installedCount
        let state: CodexHookInstallState
        if installedCount == 0 {
            state = .notInstalled
        } else if installedCount < Self.codexEvents.count {
            state = .partial(installedCount: installedCount, expectedCount: Self.codexEvents.count)
        } else if hasConfigToml && trustedCount < installedCount {
            state = .pendingTrust(trustedCount: trustedCount, installedCount: installedCount)
        } else {
            state = .enabled
        }
        return CodexHookStatus(
            state: state,
            hasBackup: hasBackup,
            existingEntryCount: existingCount,
            trustedEntryCount: effectiveTrustedCount
        )
    }

    public static func parseCodexHookTrustEntries(
        at configURL: URL
    ) -> [String: (enabled: Bool, hasTrustedHash: Bool)] {
        guard let content = try? String(contentsOf: configURL, encoding: .utf8) else {
            return [:]
        }
        var results: [String: (enabled: Bool, hasTrustedHash: Bool)] = [:]
        var currentKey: String?
        var currentEnabled = true
        var currentHasTrustedHash = false

        func flushCurrent() {
            if let key = currentKey {
                results[key] = (enabled: currentEnabled, hasTrustedHash: currentHasTrustedHash)
            }
            currentKey = nil
            currentEnabled = true
            currentHasTrustedHash = false
        }

        for rawLine in content.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }
            if trimmed.hasPrefix("[") {
                flushCurrent()
                if let key = extractHooksStateKey(fromSectionHeader: trimmed) {
                    currentKey = key
                    currentEnabled = true
                    currentHasTrustedHash = false
                }
                continue
            }
            guard currentKey != nil else { continue }
            guard let equalsIndex = trimmed.firstIndex(of: "=") else { continue }
            let field = trimmed[..<equalsIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            let rawValue = stripInlineTOMLComment(from: String(trimmed[trimmed.index(after: equalsIndex)...]))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            switch field {
            case "enabled":
                if rawValue == "true" {
                    currentEnabled = true
                } else if rawValue == "false" {
                    currentEnabled = false
                }
            case "trusted_hash":
                if let unquoted = unquoteTOMLString(rawValue),
                   unquoted.hasPrefix("sha256:"),
                   unquoted.count >= 15 {
                    currentHasTrustedHash = true
                } else {
                    currentHasTrustedHash = false
                }
            default:
                break
            }
        }
        flushCurrent()
        return results
    }

    private static func codexSnakeCaseEventName(_ event: String) -> String {
        switch event {
        case "UserPromptSubmit": "user_prompt_submit"
        case "PreToolUse": "pre_tool_use"
        case "PostToolUse": "post_tool_use"
        case "PermissionRequest": "permission_request"
        case "Interrupt": "interrupt"
        case "Stop": "stop"
        case "SessionStart": "session_start"
        case "SessionEnd": "session_end"
        case "SubagentStart": "subagent_start"
        case "SubagentStop": "subagent_stop"
        default: event.lowercased()
        }
    }

    private static func extractHooksStateKey(fromSectionHeader line: String) -> String? {
        guard line.hasPrefix("[hooks.state.") else { return nil }
        guard let closeBracket = line.lastIndex(of: "]") else { return nil }
        let trailing = line[line.index(after: closeBracket)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard trailing.isEmpty || trailing.hasPrefix("#") else { return nil }
        let start = line.index(line.startIndex, offsetBy: "[hooks.state.".count)
        let inner = line[start..<closeBracket].trimmingCharacters(in: .whitespacesAndNewlines)
        return unquoteTOMLString(inner)
    }

    private static func unquoteTOMLString(_ raw: String) -> String? {
        if raw.count >= 2, raw.first == "\"", raw.last == "\"" {
            let body = raw.dropFirst().dropLast()
            var result = ""
            var escaped = false
            for ch in body {
                if escaped {
                    switch ch {
                    case "\"": result.append("\"")
                    case "\\": result.append("\\")
                    case "n": result.append("\n")
                    case "r": result.append("\r")
                    case "t": result.append("\t")
                    default: result.append(ch)
                    }
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else {
                    result.append(ch)
                }
            }
            return escaped ? nil : result
        }
        if raw.count >= 2, raw.first == "'", raw.last == "'" {
            return String(raw.dropFirst().dropLast())
        }
        return nil
    }

    private static func stripInlineTOMLComment(from value: String) -> String {
        var inDouble = false
        var inSingle = false
        var escaped = false
        for (idx, ch) in value.enumerated() {
            if escaped {
                escaped = false
                continue
            }
            if inDouble && ch == "\\" {
                escaped = true
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
            } else if ch == "'" && !inDouble {
                inSingle.toggle()
            } else if ch == "#" && !inDouble && !inSingle {
                return String(value.prefix(idx))
            }
        }
        return value
    }

    // MARK: - AGY Enable / Disable / Uninstall

    public func enableAGY() throws {
        let fileExists = FileManager.default.fileExists(atPath: agyHooksURL.path)
        var root: [String: Any]
        if fileExists {
            root = try readJSONObject(at: agyHooksURL)
            try backupIfNeeded(sourceURL: agyHooksURL, backupURL: agyBackupURL)
        } else {
            root = [:]
        }

        let originalOrca = root["orca-status"]
        root.removeValue(forKey: Self.legacyAGYNamespace)
        root[Self.agyNamespace] = buildAGYYogoNamespace(enabled: true)

        try verifyAGYOrcaPreserved(originalOrca: originalOrca, updatedRoot: root)
        try writeJSONObject(root, to: agyHooksURL)
    }

    public func disableAGY() throws {
        guard FileManager.default.fileExists(atPath: agyHooksURL.path) else { return }
        var root = try readJSONObject(at: agyHooksURL)
        try backupIfNeeded(sourceURL: agyHooksURL, backupURL: agyBackupURL)

        let originalOrca = root["orca-status"]
        let key = (root[Self.agyNamespace] != nil) ? Self.agyNamespace : Self.legacyAGYNamespace
        guard var yogo = root[key] as? [String: Any] else { return }
        yogo["enabled"] = false
        root[key] = yogo

        try verifyAGYOrcaPreserved(originalOrca: originalOrca, updatedRoot: root)
        try writeJSONObject(root, to: agyHooksURL)
    }

    public func uninstallAGY() throws {
        guard FileManager.default.fileExists(atPath: agyHooksURL.path) else { return }
        var root = try readJSONObject(at: agyHooksURL)
        try backupIfNeeded(sourceURL: agyHooksURL, backupURL: agyBackupURL)

        let originalOrca = root["orca-status"]
        guard root[Self.agyNamespace] != nil || root[Self.legacyAGYNamespace] != nil else { return }
        root.removeValue(forKey: Self.agyNamespace)
        root.removeValue(forKey: Self.legacyAGYNamespace)

        try verifyAGYOrcaPreserved(originalOrca: originalOrca, updatedRoot: root)
        try writeJSONObject(root, to: agyHooksURL)
    }

    // MARK: - Codex Enable / Disable / Uninstall

    public func enableCodex() throws {
        let fileExists = FileManager.default.fileExists(atPath: codexHooksURL.path)
        var root: [String: Any]
        if fileExists {
            root = try readJSONObject(at: codexHooksURL)
            try backupIfNeeded(sourceURL: codexHooksURL, backupURL: codexBackupURL)
        } else {
            root = ["hooks": [String: Any]()]
        }

        let originalHooks: [String: Any]
        if let existing = root["hooks"] {
            guard let typed = existing as? [String: Any] else {
                throw HookConfigManagerError.invalidCodexHooksStructure(codexHooksURL)
            }
            originalHooks = typed
        } else {
            originalHooks = [:]
        }

        var updatedHooks = originalHooks
        for event in Self.codexEvents {
            let existingEntries = (updatedHooks[event] as? [[String: Any]]) ?? []
            let yogoGroup = buildCodexYogoGroup(forEvent: event)
            var nextEntries: [[String: Any]] = []
            var replaced = false
            for entry in existingEntries {
                if isYogoCodexGroup(entry) {
                    if !replaced {
                        nextEntries.append(yogoGroup)
                        replaced = true
                    }
                } else {
                    nextEntries.append(entry)
                }
            }
            if !replaced {
                nextEntries.append(yogoGroup)
            }
            updatedHooks[event] = nextEntries
        }

        try verifyCodexPreserved(originalHooks: originalHooks, updatedHooks: updatedHooks)
        root["hooks"] = updatedHooks
        try writeJSONObject(root, to: codexHooksURL)
    }

    public func disableCodex() throws {
        try uninstallCodex()
    }

    public func uninstallCodex() throws {
        guard FileManager.default.fileExists(atPath: codexHooksURL.path) else { return }
        var root = try readJSONObject(at: codexHooksURL)
        try backupIfNeeded(sourceURL: codexHooksURL, backupURL: codexBackupURL)

        guard let originalHooks = root["hooks"] as? [String: Any] else {
            if root["hooks"] == nil { return }
            throw HookConfigManagerError.invalidCodexHooksStructure(codexHooksURL)
        }

        var updatedHooks = originalHooks
        var changed = false
        for (event, rawEntries) in originalHooks {
            guard let entries = rawEntries as? [[String: Any]] else { continue }
            let filtered = entries.filter { !isYogoCodexGroup($0) }
            if filtered.count != entries.count {
                changed = true
                if filtered.isEmpty {
                    updatedHooks.removeValue(forKey: event)
                } else {
                    updatedHooks[event] = filtered
                }
            }
        }

        guard changed else { return }
        try verifyCodexPreserved(originalHooks: originalHooks, updatedHooks: updatedHooks)
        root["hooks"] = updatedHooks
        try writeJSONObject(root, to: codexHooksURL)
    }

    // MARK: - Builders

    private func buildAGYYogoNamespace(enabled: Bool) -> [String: Any] {
        var namespace: [String: Any] = ["enabled": enabled]
        for event in Self.agyEvents {
            let handler: [String: Any] = [
                "type": "command",
                "command": "\(yogoctlPath) event --source antigravity --event \(event)",
                "timeout": 5
            ]
            if event == "PreToolUse" || event == "PostToolUse" {
                namespace[event] = [
                    [
                        "matcher": "*",
                        "hooks": [handler]
                    ] as [String: Any]
                ]
            } else {
                namespace[event] = [handler]
            }
        }
        return namespace
    }

    private func buildCodexYogoGroup(forEvent event: String) -> [String: Any] {
        [
            "hooks": [
                [
                    "type": "command",
                    "command": "\(yogoctlPath) event --source codex --event \(event)",
                    "timeout": 5,
                    "statusMessage": "Reporting status to YogoPulse"
                ] as [String: Any]
            ]
        ]
    }

    // MARK: - Detection & Verification

    private func isYogoCodexHandler(_ handler: [String: Any]) -> Bool {
        guard let command = handler["command"] as? String else { return false }
        return command.contains("yogopulse-cli event")
            || command.contains("yogoctl event")
            || command.contains("--source codex --event")
    }

    private func isYogoCodexGroup(_ group: [String: Any]) -> Bool {
        guard let handlers = group["hooks"] as? [[String: Any]] else { return false }
        return handlers.contains { isYogoCodexHandler($0) }
    }

    private func isOrcaAGYUntouched(in root: [String: Any]) -> Bool {
        guard let orcaRaw = root["orca-status"] else { return true }
        guard let orcaDict = orcaRaw as? [String: Any] else { return false }
        let commands = extractAGYCommands(from: orcaDict)
        return !commands.contains(where: { $0.contains("yogopulse-cli") || $0.contains("yogoctl") })
    }

    private func extractAGYCommands(from value: Any?) -> [String] {
        guard let value else { return [] }
        if let dict = value as? [String: Any] {
            var commands: [String] = []
            if let command = dict["command"] as? String {
                commands.append(command)
            }
            for child in dict.values {
                commands.append(contentsOf: extractAGYCommands(from: child))
            }
            return commands
        }
        if let array = value as? [Any] {
            return array.flatMap { extractAGYCommands(from: $0) }
        }
        return []
    }

    private func verifyAGYOrcaPreserved(originalOrca: Any?, updatedRoot: [String: Any]) throws {
        let updatedOrca = updatedRoot["orca-status"]
        switch (originalOrca, updatedOrca) {
        case (nil, nil):
            return
        case (let orig as NSDictionary, let next as NSDictionary):
            guard orig.isEqual(next) else {
                throw HookConfigManagerError.preservationCheckFailed("AGY orca-status 命名空间发生变更")
            }
        default:
            throw HookConfigManagerError.preservationCheckFailed("AGY orca-status 命名空间缺失或类型异常")
        }
    }

    private func verifyCodexPreserved(originalHooks: [String: Any], updatedHooks: [String: Any]) throws {
        for (event, origRaw) in originalHooks {
            if let origEntries = origRaw as? [[String: Any]] {
                let origNonYogo = origEntries.filter { !isYogoCodexGroup($0) } as NSArray
                let nextEntries = (updatedHooks[event] as? [[String: Any]]) ?? []
                let nextNonYogo: [Any] = nextEntries.filter { !isYogoCodexGroup($0) }
                guard origNonYogo.isEqual(to: nextNonYogo) else {
                    throw HookConfigManagerError.preservationCheckFailed("Codex \(event) 非 Yogo 条目发生变更")
                }
            } else if let origObj = origRaw as? NSObject, let nextObj = updatedHooks[event] as? NSObject {
                guard origObj.isEqual(nextObj) else {
                    throw HookConfigManagerError.preservationCheckFailed("Codex \(event) 原始字段发生变更")
                }
            } else if updatedHooks[event] == nil {
                throw HookConfigManagerError.preservationCheckFailed("Codex \(event) 原始字段丢失")
            }
        }
    }

    // MARK: - File I/O & Backup

    private func backupIfNeeded(sourceURL: URL, backupURL: URL) throws {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else { return }
        guard !FileManager.default.fileExists(atPath: backupURL.path) else { return }
        try FileManager.default.createDirectory(at: backupDirectoryURL, withIntermediateDirectories: true)
        let originalData = try Data(contentsOf: sourceURL)
        try originalData.write(to: backupURL, options: .atomic)
    }

    private func readJSONObject(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw HookConfigManagerError.invalidJSONRoot(url)
        }
        return dict
    }

    private func writeJSONObject(_ object: [String: Any], to url: URL) throws {
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        var data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        data.append(0x0A)
        try data.write(to: url, options: .atomic)
    }
}
