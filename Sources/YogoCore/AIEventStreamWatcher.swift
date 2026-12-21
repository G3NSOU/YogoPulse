import Foundation

/// Incrementally tails `ai-events.ndjson` by byte offset, decoding canonical
/// `AIEvent` records with fractional-second ISO8601 timestamps and falling back
/// to source-aware hook adapters when needed.
public actor AIEventStreamWatcher {
    private struct Cursor {
        var offset: UInt64 = 0
        var partial = Data()
        var discarding = false
    }

    public let fileURL: URL
    private var cursor = Cursor()
    private let lineLimit = 256 * 1024
    private let readBudget = 4 * 1024 * 1024

    public init(fileURL: URL = HookEventIngestion.defaultOutputURL()) {
        self.fileURL = fileURL
    }

    public func reset() {
        cursor = Cursor()
    }

    public func poll(now: Date = Date()) -> [AIEvent] {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let fileType = attrs[.type] as? FileAttributeType,
              fileType == .typeRegular,
              let sizeNumber = attrs[.size] as? NSNumber else {
            cursor = Cursor()
            return []
        }

        let fileSize = sizeNumber.uint64Value
        if cursor.offset > fileSize {
            cursor = Cursor()
        }
        guard cursor.offset < fileSize else {
            return []
        }

        let remainingBytes = fileSize - cursor.offset
        let requested = Int(min(UInt64(readBudget), remainingBytes))
        guard requested > 0, let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return []
        }
        defer { try? handle.close() }

        do {
            try handle.seek(toOffset: cursor.offset)
            let bytes = try handle.read(upToCount: requested) ?? Data()
            cursor.offset += UInt64(bytes.count)
            let parsed = consume(bytes, fallbackTimestamp: now)
            return parsed.sorted { $0.occurredAt < $1.occurredAt }
        } catch {
            return []
        }
    }

    private func consume(_ bytes: Data, fallbackTimestamp: Date) -> [AIEvent] {
        var output: [AIEvent] = []
        let parts = bytes.split(separator: 0x0A, omittingEmptySubsequences: false)
        for part in parts.enumerated() {
            let isComplete = part.offset < parts.count - 1
            if cursor.discarding {
                if isComplete {
                    cursor.discarding = false
                }
                continue
            }
            if cursor.partial.count + part.element.count > lineLimit {
                cursor.partial.removeAll()
                cursor.discarding = !isComplete
                continue
            }
            cursor.partial.append(contentsOf: part.element)
            if isComplete {
                if let event = Self.decodeLine(cursor.partial, fallbackTimestamp: fallbackTimestamp) {
                    output.append(event)
                }
                cursor.partial.removeAll(keepingCapacity: true)
            }
        }
        return output
    }

    internal static func decodeLine(_ rawLine: Data, fallbackTimestamp: Date) -> AIEvent? {
        guard !rawLine.isEmpty,
              let text = String(data: rawLine, encoding: .utf8) else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let lineData = trimmed.data(using: .utf8) else {
            return nil
        }

        if let canonical = decodeCanonicalEvent(from: lineData) {
            return canonical
        }

        let detectedSource = HookEventIngestion.detectSource(
            stdinData: lineData,
            explicitSource: nil,
            eventName: nil
        )
        switch detectedSource {
        case .codex:
            return CodexEventAdapter.hookEvent(from: lineData, fallbackTimestamp: fallbackTimestamp)
        case .antigravity:
            return AntigravityEventAdapter.event(from: lineData, fallbackTimestamp: fallbackTimestamp)
        case .custom:
            return AntigravityEventAdapter.event(from: lineData, fallbackTimestamp: fallbackTimestamp)
                ?? CodexEventAdapter.hookEvent(from: lineData, fallbackTimestamp: fallbackTimestamp)
        }
    }

    private static func decodeCanonicalEvent(from data: Data) -> AIEvent? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = parseISO8601(text) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO8601 timestamp"
            )
        }
        guard let decoded = try? decoder.decode(AIEvent.self, from: data) else {
            return nil
        }
        let id = decoded.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = decoded.task.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty,
              !identifier.isEmpty,
              decoded.occurredAt.timeIntervalSinceReferenceDate.isFinite else {
            return nil
        }
        let trimmedTitle = decoded.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (trimmedTitle?.isEmpty == false) ? trimmedTitle : nil
        return AIEvent(
            id: id,
            task: AITaskID(source: decoded.task.source, identifier: identifier),
            state: decoded.state,
            occurredAt: decoded.occurredAt,
            title: title
        )
    }

    private static func parseISO8601(_ text: String) -> Date? {
        let fractionalStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        if let date = try? fractionalStyle.parse(text) {
            return date
        }
        let plainStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
        return try? plainStyle.parse(text)
    }
}
