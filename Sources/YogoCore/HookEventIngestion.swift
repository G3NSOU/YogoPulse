import Darwin
import Foundation

public struct HookEventCLIOptions: Equatable, Sendable {
    public let source: AIEventSource?
    public let eventName: String?
    public let taskID: String?
    public let title: String?
    public let outputURL: URL?
    public let stateURL: URL?

    public init(
        source: AIEventSource? = nil,
        eventName: String? = nil,
        taskID: String? = nil,
        title: String? = nil,
        outputURL: URL? = nil,
        stateURL: URL? = nil
    ) {
        self.source = source
        self.eventName = eventName
        self.taskID = taskID
        self.title = title
        self.outputURL = outputURL
        self.stateURL = stateURL
    }
}

public struct TurnRunState: Codable, Equatable, Sendable {
    public var runIndex: Int
    public var hasInvocation: Bool
    public var isTurnTerminal: Bool
    public var activeTurnID: String?
    public var transcriptFilename: String?
    public var pendingUserFeedback: Bool?
    public var isEphemeral: Bool?
    public var updatedAt: Date

    public init(
        runIndex: Int,
        hasInvocation: Bool,
        isTurnTerminal: Bool,
        activeTurnID: String? = nil,
        transcriptFilename: String? = nil,
        pendingUserFeedback: Bool? = nil,
        isEphemeral: Bool? = nil,
        updatedAt: Date
    ) {
        self.runIndex = runIndex
        self.hasInvocation = hasInvocation
        self.isTurnTerminal = isTurnTerminal
        self.activeTurnID = activeTurnID
        self.transcriptFilename = transcriptFilename
        self.pendingUserFeedback = pendingUserFeedback
        self.isEphemeral = isEphemeral
        self.updatedAt = updatedAt
    }
}

public struct HookEventIngestionResult: Equatable, Sendable {
    public let source: AIEventSource
    public let eventName: String?
    public let stdoutResponse: String
    public let emittedEvent: AIEvent?

    public init(
        source: AIEventSource,
        eventName: String?,
        stdoutResponse: String,
        emittedEvent: AIEvent?
    ) {
        self.source = source
        self.eventName = eventName
        self.stdoutResponse = stdoutResponse
        self.emittedEvent = emittedEvent
    }
}

/// Fail-open local ingestion entry point (`yogopulse-cli event`) for Antigravity,
/// Codex, and custom AI lifecycle hooks.
public enum HookEventIngestion {
    public static let maxStdinBytes = 1_048_576
    public static let defaultMaxNDJSONBytes: UInt64 = 2 * 1024 * 1024
    private static let stateRetentionSeconds: TimeInterval = 24 * 60 * 60

    public static func rotatedOutputURL(for outputURL: URL) -> URL {
        outputURL.appendingPathExtension("1")
    }

    private static let agyMarkerKeys: Set<String> = [
        "conversationId",
        "rootConversationId",
        "invocationNum",
        "initialNumSteps",
        "executionNum",
        "terminationReason",
        "fullyIdle",
        "continuationActive",
        "toolCall"
    ]

    private static let agyExclusiveEventNames: Set<String> = [
        "PreInvocation",
        "PostInvocation"
    ]

    private static let codexMarkerKeys: Set<String> = [
        "thread_id",
        "threadId",
        "session_id",
        "turn_id",
        "turnId",
        "permission_mode"
    ]

    private static let codexExclusiveEventNames: Set<String> = [
        "UserPromptSubmit",
        "PermissionRequest",
        "Interrupt",
        "SubagentStart",
        "SubagentStop",
        "PostCompact"
    ]

    public static func defaultSupportDirectoryURL() -> URL {
        if let appSupport = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) {
            return appSupport.appendingPathComponent("YogoPulse", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/YogoPulse", isDirectory: true)
    }

    public static func defaultOutputURL() -> URL {
        defaultSupportDirectoryURL().appendingPathComponent("ai-events.ndjson")
    }

    public static func defaultStateURL() -> URL {
        defaultSupportDirectoryURL().appendingPathComponent("hook-run-state.json")
    }

    public static func parseCLIArguments(_ arguments: [String]) -> HookEventCLIOptions {
        var source: AIEventSource?
        var eventName: String?
        var taskID: String?
        var title: String?
        var outputURL: URL?
        var stateURL: URL?

        var idx = 0
        while idx < arguments.count {
            let arg = arguments[idx]
            let next: String? = (idx + 1 < arguments.count) ? arguments[idx + 1] : nil
            switch arg {
            case "--source":
                if let next {
                    source = AIEventSource(rawValue: next.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                    idx += 2
                } else {
                    idx += 1
                }
            case "--event":
                if let next {
                    eventName = normalized(next)
                    idx += 2
                } else {
                    idx += 1
                }
            case "--task-id":
                if let next {
                    taskID = normalized(next)
                    idx += 2
                } else {
                    idx += 1
                }
            case "--title":
                if let next {
                    title = normalized(next)
                    idx += 2
                } else {
                    idx += 1
                }
            case "--out":
                if let next, let trimmed = normalized(next) {
                    outputURL = URL(fileURLWithPath: trimmed)
                    idx += 2
                } else {
                    idx += 1
                }
            case "--state":
                if let next, let trimmed = normalized(next) {
                    stateURL = URL(fileURLWithPath: trimmed)
                    idx += 2
                } else {
                    idx += 1
                }
            default:
                idx += 1
            }
        }

        return HookEventCLIOptions(
            source: source,
            eventName: eventName,
            taskID: taskID,
            title: title,
            outputURL: outputURL,
            stateURL: stateURL
        )
    }

    /// Reads standard input up to `maxBytes` in a loop until EOF so payloads
    /// larger than the 64 KB OS pipe buffer are never truncated.
    public static func readAllStdin(
        fileDescriptor: Int32 = STDIN_FILENO,
        maxBytes: Int = maxStdinBytes
    ) -> Data {
        var buffer = Data()
        let chunkSize = 65_536
        var rawChunk = [UInt8](repeating: 0, count: chunkSize)

        while true {
            let bytesRead = rawChunk.withUnsafeMutableBytes { ptr -> Int in
                guard let base = ptr.baseAddress else { return 0 }
                return Darwin.read(fileDescriptor, base, chunkSize)
            }
            if bytesRead > 0 {
                if buffer.count < maxBytes {
                    let remaining = maxBytes - buffer.count
                    buffer.append(rawChunk, count: min(bytesRead, remaining))
                }
                continue
            }
            if bytesRead == 0 {
                break
            }
            if errno == EINTR {
                continue
            }
            break
        }
        return buffer
    }

    /// Runs `yogopulse-cli event` end-to-end with mandatory stdin-before-stdout ordering
    /// and fail-open behavior (never throws or fails).
    @discardableResult
    public static func runCLI(
        arguments: [String],
        nowProvider: @Sendable () -> Date = { Date() }
    ) -> HookEventIngestionResult {
        let options = parseCLIArguments(arguments)
        let stdinData = readAllStdin()
        return process(
            stdinData: stdinData,
            options: options,
            stdoutWriter: { response in
                guard !response.isEmpty, let data = response.data(using: .utf8) else { return }
                writeAll(fileDescriptor: STDOUT_FILENO, data: data)
            },
            nowProvider: nowProvider
        )
    }

    /// Processes an already-read stdin payload: detects source/event, writes the
    /// compliant stdout response BEFORE state/NDJSON persistence, updates turn state
    /// under `flock`, and atomically appends a sanitized canonical `AIEvent`.
    @discardableResult
    public static func process(
        stdinData: Data,
        options: HookEventCLIOptions = HookEventCLIOptions(),
        maxNDJSONBytes: UInt64 = HookEventIngestion.defaultMaxNDJSONBytes,
        stdoutWriter: (String) -> Void = { _ in },
        nowProvider: @Sendable () -> Date = { Date() }
    ) -> HookEventIngestionResult {
        let rawDict = (!stdinData.isEmpty)
            ? ((try? JSONSerialization.jsonObject(with: stdinData)) as? [String: Any])
            : nil
        let canonicalEvent = decodeCanonicalEvent(from: stdinData)
        let extractedEventName = normalized(options.eventName) ?? extractEventName(from: rawDict)
        let source = detectSource(
            rawDict: rawDict,
            canonicalEvent: canonicalEvent,
            explicitSource: options.source,
            eventName: extractedEventName
        )

        let stdout = stdoutResponse(source: source, eventName: extractedEventName)
        stdoutWriter(stdout)

        let now = nowProvider()
        let outputURL = options.outputURL ?? defaultOutputURL()
        let stateURL = options.stateURL ?? defaultStateURL()

        let emittedEvent: AIEvent?
        switch source {
        case .antigravity:
            emittedEvent = ingestAntigravity(
                stdinData: stdinData,
                canonicalEvent: canonicalEvent,
                fallbackEventName: extractedEventName,
                stateURL: stateURL,
                now: now
            )
        case .codex:
            emittedEvent = ingestCodex(
                stdinData: stdinData,
                canonicalEvent: canonicalEvent,
                fallbackEventName: extractedEventName,
                stateURL: stateURL,
                now: now
            )
        case .custom:
            emittedEvent = ingestCustom(
                stdinData: stdinData,
                canonicalEvent: canonicalEvent,
                options: options,
                rawDict: rawDict,
                now: now
            )
        }

        if let emittedEvent {
            appendNDJSON(event: emittedEvent, to: outputURL, maxBytes: maxNDJSONBytes)
        }

        return HookEventIngestionResult(
            source: source,
            eventName: extractedEventName,
            stdoutResponse: stdout,
            emittedEvent: emittedEvent
        )
    }

    public static func stdoutResponse(source: AIEventSource, eventName: String?) -> String {
        switch source {
        case .antigravity:
            switch eventName {
            case "Stop":
                return "{\"decision\":\"\"}\n"
            case "PreToolUse":
                return ""
            default:
                return "{}\n"
            }
        case .codex, .custom:
            return ""
        }
    }

    public static func detectSource(
        stdinData: Data,
        explicitSource: AIEventSource?,
        eventName: String?
    ) -> AIEventSource {
        let rawDict = (!stdinData.isEmpty)
            ? ((try? JSONSerialization.jsonObject(with: stdinData)) as? [String: Any])
            : nil
        let canonical = decodeCanonicalEvent(from: stdinData)
        return detectSource(
            rawDict: rawDict,
            canonicalEvent: canonical,
            explicitSource: explicitSource,
            eventName: eventName
        )
    }

    private static func detectSource(
        rawDict: [String: Any]?,
        canonicalEvent: AIEvent?,
        explicitSource: AIEventSource?,
        eventName: String?
    ) -> AIEventSource {
        if let explicitSource {
            return explicitSource
        }
        if let canonicalEvent {
            return canonicalEvent.task.source
        }
        if let rawDict {
            let keys = Set(rawDict.keys)
            let hookName = extractEventName(from: rawDict)
            if !keys.isDisjoint(with: agyMarkerKeys) || (hookName.map { agyExclusiveEventNames.contains($0) } ?? false) {
                return .antigravity
            }
            if !keys.isDisjoint(with: codexMarkerKeys) || (hookName.map { codexExclusiveEventNames.contains($0) } ?? false) {
                return .codex
            }
        }
        if let eventName {
            if agyExclusiveEventNames.contains(eventName) {
                return .antigravity
            }
            if codexExclusiveEventNames.contains(eventName) {
                return .codex
            }
        }
        return .custom
    }

    // MARK: - Per-Source Ingestion

    private static func ingestAntigravity(
        stdinData: Data,
        canonicalEvent: AIEvent?,
        fallbackEventName: String?,
        stateURL: URL,
        now: Date
    ) -> AIEvent? {
        if let canonicalEvent, canonicalEvent.task.source == .antigravity {
            return stripTitle(canonicalEvent)
        }
        guard let metadata = AntigravityEventAdapter.extractHookMetadata(
            from: stdinData,
            fallbackEventName: fallbackEventName
        ) else {
            return nil
        }

        if metadata.hasExplicitRunID || metadata.conversationID == nil {
            guard let parsed = AntigravityEventAdapter.parseHookEvent(
                from: stdinData,
                fallbackTimestamp: now,
                fallbackRunID: nil,
                fallbackEventName: fallbackEventName
            ) else {
                return nil
            }
            return stripTitle(parsed.event)
        }

        guard let conversationID = metadata.conversationID else { return nil }
        let stateKey = "agy:\(conversationID)"
        var resolvedRunIndex = 1
        var shouldSuppressEvent = false
        var promoteStopToAwaiting = false

        mutateRunState(at: stateURL, now: now) { states in
            let prev = states[stateKey]
            var next = prev ?? TurnRunState(
                runIndex: 1,
                hasInvocation: false,
                isTurnTerminal: false,
                pendingUserFeedback: false,
                updatedAt: now
            )

            switch metadata.eventName {
            case "SessionStart":
                if prev == nil || prev?.isTurnTerminal == true {
                    next.runIndex = (prev?.runIndex ?? 0) + 1
                    next.hasInvocation = false
                    next.isTurnTerminal = false
                }
                next.pendingUserFeedback = false
            case "PreInvocation":
                if prev == nil {
                    next.runIndex = 1
                } else if next.isTurnTerminal || (metadata.invocationNum == 0 && next.hasInvocation) {
                    next.runIndex += 1
                }
                next.runIndex = max(1, next.runIndex)
                next.hasInvocation = true
                next.isTurnTerminal = false
                next.pendingUserFeedback = false
            case "PreToolUse":
                next.runIndex = max(1, next.runIndex)
                if metadata.requestsUserFeedbackOnStop {
                    next.pendingUserFeedback = true
                } else if metadata.clearsUserFeedbackOnStop {
                    next.pendingUserFeedback = false
                }
            case "PostToolUse":
                if next.isTurnTerminal {
                    shouldSuppressEvent = true
                } else {
                    next.runIndex = max(1, next.runIndex)
                }
            case "Stop":
                next.runIndex = max(1, next.runIndex)
                promoteStopToAwaiting = (next.pendingUserFeedback == true)
                next.pendingUserFeedback = false
                next.isTurnTerminal = true
            case "SessionEnd":
                next.runIndex = max(1, next.runIndex)
                next.pendingUserFeedback = false
                next.isTurnTerminal = true
            default:
                next.runIndex = max(1, next.runIndex)
            }

            if !shouldSuppressEvent {
                next.updatedAt = now
                states[stateKey] = next
            }
            resolvedRunIndex = next.runIndex
        }

        if shouldSuppressEvent {
            return nil
        }

        guard let parsed = AntigravityEventAdapter.parseHookEvent(
            from: stdinData,
            fallbackTimestamp: now,
            fallbackRunID: "run-\(resolvedRunIndex)",
            fallbackEventName: fallbackEventName
        ) else {
            return nil
        }
        let baseEvent = stripTitle(parsed.event)
        if promoteStopToAwaiting && metadata.eventName == "Stop" && baseEvent.state == .completed {
            return AIEvent(
                id: baseEvent.id,
                task: baseEvent.task,
                state: .awaitingUser,
                occurredAt: baseEvent.occurredAt,
                title: nil,
                awaitingApprovalAfter: baseEvent.awaitingApprovalAfter
            )
        }
        return baseEvent
    }

    private static func ingestCodex(
        stdinData: Data,
        canonicalEvent: AIEvent?,
        fallbackEventName: String?,
        stateURL: URL,
        now: Date
    ) -> AIEvent? {
        if let canonicalEvent, canonicalEvent.task.source == .codex {
            return stripTitle(canonicalEvent)
        }
        guard let metadata = CodexEventAdapter.extractHookMetadata(
            from: stdinData,
            fallbackEventName: fallbackEventName
        ) else {
            return nil
        }

        guard let stateSessionKey = metadata.rawSessionID ?? metadata.transcriptFilename else {
            return nil
        }
        let stateKey = "codex:\(stateSessionKey)"

        var resolvedSessionPrefix = metadata.transcriptFilename ?? stateSessionKey
        var resolvedTaskIdentifier: String?
        var shouldSuppressEvent = false

        mutateRunState(at: stateURL, now: now) { states in
            let prev = states[stateKey]
            var next = prev ?? TurnRunState(
                runIndex: 1,
                hasInvocation: false,
                isTurnTerminal: false,
                activeTurnID: nil,
                transcriptFilename: metadata.transcriptFilename,
                updatedAt: now
            )

            if let filename = metadata.transcriptFilename {
                next.transcriptFilename = filename
                next.isEphemeral = false
            } else if metadata.isExplicitlyEphemeral && next.transcriptFilename == nil {
                next.isEphemeral = true
            } else if metadata.eventName == "SessionStart" && next.transcriptFilename == nil {
                next.isEphemeral = true
            }

            if next.isEphemeral == true {
                shouldSuppressEvent = true
                if ["Stop", "Interrupt", "SessionEnd"].contains(metadata.eventName) {
                    next.isTurnTerminal = true
                    next.activeTurnID = nil
                }
                next.updatedAt = now
                states[stateKey] = next
                return
            }

            let prefix = next.transcriptFilename ?? stateSessionKey
            resolvedSessionPrefix = prefix

            switch metadata.eventName {
            case "SessionStart":
                next.isTurnTerminal = false
                next.hasInvocation = false
                next.activeTurnID = nil
                shouldSuppressEvent = true
            case "PostCompact":
                shouldSuppressEvent = true
            case "UserPromptSubmit":
                if prev == nil {
                    next.runIndex = 1
                } else if next.hasInvocation || next.isTurnTerminal {
                    next.runIndex += 1
                }
                next.runIndex = max(1, next.runIndex)
                next.activeTurnID = metadata.explicitTurnID
                next.hasInvocation = true
                next.isTurnTerminal = false
                if let turnID = next.activeTurnID {
                    resolvedTaskIdentifier = "\(prefix):\(turnID)"
                } else {
                    resolvedTaskIdentifier = "\(prefix)#hook-run-\(next.runIndex)"
                }
            case "PreToolUse", "PermissionRequest", "SubagentStart":
                next.runIndex = max(1, next.runIndex)
                next.hasInvocation = true
                next.isTurnTerminal = false
                if let explicitTurnID = metadata.explicitTurnID {
                    next.activeTurnID = explicitTurnID
                }
                if let turnID = next.activeTurnID {
                    resolvedTaskIdentifier = "\(prefix):\(turnID)"
                } else {
                    resolvedTaskIdentifier = "\(prefix)#hook-run-\(next.runIndex)"
                }
            case "PostToolUse", "SubagentStop":
                if !next.hasInvocation || next.isTurnTerminal {
                    shouldSuppressEvent = true
                } else {
                    next.runIndex = max(1, next.runIndex)
                    if let explicitTurnID = metadata.explicitTurnID {
                        next.activeTurnID = explicitTurnID
                    }
                    if let turnID = next.activeTurnID {
                        resolvedTaskIdentifier = "\(prefix):\(turnID)"
                    } else {
                        resolvedTaskIdentifier = "\(prefix)#hook-run-\(next.runIndex)"
                    }
                }
            case "Stop":
                next.runIndex = max(1, next.runIndex)
                let turnID = metadata.explicitTurnID ?? next.activeTurnID
                if let turnID {
                    resolvedTaskIdentifier = "\(prefix):\(turnID)"
                } else {
                    resolvedTaskIdentifier = "\(prefix)#hook-run-\(next.runIndex)"
                }
                if metadata.isAwaitingStop {
                    next.isTurnTerminal = false
                    next.hasInvocation = true
                    next.activeTurnID = turnID
                } else {
                    next.isTurnTerminal = true
                    next.activeTurnID = nil
                }
            case "Interrupt":
                let hadNonTerminalRun = next.hasInvocation && !next.isTurnTerminal
                let turnMismatch: Bool = {
                    if let explicit = metadata.explicitTurnID, let active = next.activeTurnID {
                        return explicit != active
                    }
                    return false
                }()
                next.runIndex = max(1, next.runIndex)
                if hadNonTerminalRun && !turnMismatch {
                    let turnID = metadata.explicitTurnID ?? next.activeTurnID
                    if let turnID {
                        resolvedTaskIdentifier = "\(prefix):\(turnID)"
                    } else {
                        resolvedTaskIdentifier = "\(prefix)#hook-run-\(next.runIndex)"
                    }
                } else {
                    shouldSuppressEvent = true
                }
                next.isTurnTerminal = true
                next.activeTurnID = nil
            case "SessionEnd":
                let hadNonTerminalRun = next.hasInvocation && !next.isTurnTerminal
                next.runIndex = max(1, next.runIndex)
                if hadNonTerminalRun {
                    let turnID = metadata.explicitTurnID ?? next.activeTurnID
                    if let turnID {
                        resolvedTaskIdentifier = "\(prefix):\(turnID)"
                    } else {
                        resolvedTaskIdentifier = "\(prefix)#hook-run-\(next.runIndex)"
                    }
                } else {
                    shouldSuppressEvent = true
                }
                next.isTurnTerminal = true
                next.activeTurnID = nil
            default:
                next.runIndex = max(1, next.runIndex)
                if let turnID = metadata.explicitTurnID ?? next.activeTurnID {
                    resolvedTaskIdentifier = "\(prefix):\(turnID)"
                } else {
                    resolvedTaskIdentifier = "\(prefix)#hook-run-\(next.runIndex)"
                }
            }

            next.updatedAt = now
            states[stateKey] = next
        }

        if shouldSuppressEvent {
            return nil
        }

        return CodexEventAdapter.hookEvent(
            from: stdinData,
            fallbackTimestamp: now,
            fallbackEventName: fallbackEventName,
            sessionKeyOverride: resolvedSessionPrefix,
            taskIdentifierOverride: resolvedTaskIdentifier
        )
    }

    private static func ingestCustom(
        stdinData: Data,
        canonicalEvent: AIEvent?,
        options: HookEventCLIOptions,
        rawDict: [String: Any]?,
        now: Date
    ) -> AIEvent? {
        if let canonicalEvent {
            return AIEvent(
                id: canonicalEvent.id,
                task: AITaskID(source: .custom, identifier: canonicalEvent.task.identifier),
                state: canonicalEvent.state,
                occurredAt: canonicalEvent.occurredAt,
                title: normalized(options.title) ?? canonicalEvent.title,
                awaitingApprovalAfter: canonicalEvent.awaitingApprovalAfter
            )
        }

        let rawStateName = normalized(options.eventName)
            ?? extractEventName(from: rawDict)
            ?? (rawDict?["state"] as? String).flatMap(normalized)
        guard let rawStateName, let state = parseCustomState(rawStateName) else {
            return nil
        }

        let dictTaskID = (rawDict?["taskId"] as? String).flatMap(normalized)
            ?? (rawDict?["task_id"] as? String).flatMap(normalized)
            ?? (rawDict?["id"] as? String).flatMap(normalized)
        let taskID = options.taskID ?? dictTaskID ?? "custom-task"
        let dictTitle = (rawDict?["title"] as? String).flatMap(normalized)
        let title = options.title ?? dictTitle
        guard let millis = Int64(exactly: (now.timeIntervalSince1970 * 1000).rounded()) else {
            return nil
        }

        return AIEvent(
            id: "custom:\(taskID):\(state.rawValue):\(millis)",
            task: AITaskID(source: .custom, identifier: taskID),
            state: state,
            occurredAt: now,
            title: title
        )
    }

    // MARK: - Locked State & Atomic NDJSON Persistence

    private static func mutateRunState(
        at stateURL: URL,
        now: Date,
        _ mutate: (inout [String: TurnRunState]) -> Void
    ) {
        let parentDir = stateURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let lockURL = lockFileURL(for: stateURL)
        let lockFd = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        if lockFd >= 0 {
            _ = flock(lockFd, LOCK_EX)
        }
        defer {
            if lockFd >= 0 {
                _ = flock(lockFd, LOCK_UN)
                close(lockFd)
            }
        }

        var states: [String: TurnRunState] = [:]
        if let existingData = try? Data(contentsOf: stateURL), !existingData.isEmpty {
            let decoder = makeISO8601Decoder()
            if let decoded = try? decoder.decode([String: TurnRunState].self, from: existingData) {
                states = decoded.filter { now.timeIntervalSince($0.value.updatedAt) <= stateRetentionSeconds }
            }
        }

        mutate(&states)

        let encoder = makeISO8601Encoder()
        if let encoded = try? encoder.encode(states) {
            try? encoded.write(to: stateURL, options: .atomic)
        }
    }

    private static func appendNDJSON(event: AIEvent, to outputURL: URL, maxBytes: UInt64) {
        let parentDir = outputURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let encoder = makeISO8601Encoder()
        guard var line = try? encoder.encode(event) else { return }
        line.append(0x0A)

        let lockURL = lockFileURL(for: outputURL)
        let lockFd = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        if lockFd >= 0 {
            _ = flock(lockFd, LOCK_EX)
        }
        defer {
            if lockFd >= 0 {
                _ = flock(lockFd, LOCK_UN)
                close(lockFd)
            }
        }

        if maxBytes > 0 {
            var st = stat()
            if stat(outputURL.path, &st) == 0, st.st_size > 0 {
                let currentSize = UInt64(st.st_size)
                if currentSize + UInt64(line.count) > maxBytes {
                    let rotatedURL = rotatedOutputURL(for: outputURL)
                    _ = Darwin.rename(outputURL.path, rotatedURL.path)
                }
            }
        }

        let fd = open(outputURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }

        writeAll(fileDescriptor: fd, data: line)
    }

    // MARK: - Helpers

    private static func lockFileURL(for url: URL) -> URL {
        let stem = url.deletingPathExtension().lastPathComponent
        return url.deletingLastPathComponent().appendingPathComponent(".\(stem).lock")
    }

    private static func writeAll(fileDescriptor: Int32, data: Data) {
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var written = 0
            while written < rawBuffer.count {
                let result = Darwin.write(fileDescriptor, base.advanced(by: written), rawBuffer.count - written)
                if result > 0 {
                    written += result
                } else if result < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
    }

    private static func makeISO8601Encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date))
        }
        return encoder
    }

    private static func makeISO8601Decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = parseISO8601(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 timestamp")
            }
            return date
        }
        return decoder
    }

    private static func decodeCanonicalEvent(from data: Data) -> AIEvent? {
        guard !data.isEmpty else { return nil }
        let decoder = makeISO8601Decoder()
        guard let decoded = try? decoder.decode(AIEvent.self, from: data),
              !decoded.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !decoded.task.identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              decoded.occurredAt.timeIntervalSinceReferenceDate.isFinite else {
            return nil
        }
        return AIEvent(
            id: decoded.id.trimmingCharacters(in: .whitespacesAndNewlines),
            task: AITaskID(
                source: decoded.task.source,
                identifier: decoded.task.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
            ),
            state: decoded.state,
            occurredAt: decoded.occurredAt,
            title: normalized(decoded.title),
            awaitingApprovalAfter: decoded.awaitingApprovalAfter
        )
    }

    private static func stripTitle(_ event: AIEvent) -> AIEvent {
        AIEvent(
            id: event.id,
            task: event.task,
            state: event.state,
            occurredAt: event.occurredAt,
            title: nil,
            awaitingApprovalAfter: event.awaitingApprovalAfter
        )
    }

    private static func extractEventName(from rawDict: [String: Any]?) -> String? {
        guard let rawDict else { return nil }
        for key in ["hookEventName", "hook_event_name", "event"] {
            if let text = rawDict[key] as? String, let trimmed = normalized(text) {
                return trimmed
            }
        }
        return nil
    }

    private static func parseCustomState(_ raw: String) -> AITaskState? {
        if let exact = AITaskState(rawValue: raw) {
            return exact
        }
        switch raw.lowercased() {
        case "working", "running":
            return .working
        case "awaitinguser", "awaiting_user", "waiting":
            return .awaitingUser
        case "completed", "done":
            return .completed
        case "failed", "error":
            return .failed
        case "cancelled", "canceled":
            return .cancelled
        default:
            return nil
        }
    }

    private static func parseISO8601(_ text: String) -> Date? {
        let fractionalStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        if let date = try? fractionalStyle.parse(text) {
            return date
        }
        let plainStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
        return try? plainStyle.parse(text)
    }

    private static func normalized(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
