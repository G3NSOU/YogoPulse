import Foundation

public actor CodexSessionWatcher {
    private struct Cursor {
        var offset: UInt64 = 0
        var partial = Data()
        var discarding = false
        var activeTurnID: String?
        var awaitingCallIDs: Set<String> = []
        var asyncAwaitingCallIDs: Set<String> = []
        var awaitingCallTimestamps: [String: Date] = [:]
    }

    private let root: URL
    private var cursors: [URL: Cursor] = [:]
    private let lineLimit = 1024 * 1024
    private let readBudget = 4 * 1024 * 1024

    public init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")) {
        self.root = root
    }

    public func poll(now: Date = Date()) -> [AIEvent] {
        let cutoff = now.addingTimeInterval(-24 * 60 * 60)
        guard let enumerator = FileManager.default.enumerator(at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var candidates: [(URL, Int, Date)] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl",
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                  values.isRegularFile == true, let date = values.contentModificationDate,
                  date >= cutoff, let size = values.fileSize else { continue }
            candidates.append((url, size, date))
        }
        let activeURLs = Set(candidates.map(\.0))
        cursors = cursors.filter { activeURLs.contains($0.key) }
        var events: [AIEvent] = []
        var remaining = readBudget
        for (url, size, _) in candidates.sorted(by: { $0.2 > $1.2 }) where remaining > 0 {
            var cursor = cursors[url] ?? Cursor()
            if cursor.offset > UInt64(size) { cursor = Cursor() }
            guard cursor.offset < UInt64(size) else { continue }
            let requested = min(remaining, size - Int(cursor.offset))
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            do {
                try handle.seek(toOffset: cursor.offset)
                let bytes = try handle.read(upToCount: requested) ?? Data()
                cursor.offset += UInt64(bytes.count)
                remaining -= bytes.count
                events += consume(bytes, cursor: &cursor, session: url.lastPathComponent)
                cursors[url] = cursor
            } catch { continue }
        }
        return events.sorted { $0.occurredAt < $1.occurredAt }
    }

    private func consume(_ bytes: Data, cursor: inout Cursor, session: String) -> [AIEvent] {
        var output: [AIEvent] = []
        let parts = bytes.split(separator: 0x0A, omittingEmptySubsequences: false)
        for part in parts.enumerated() {
            let isComplete = part.offset < parts.count - 1
            if cursor.discarding {
                if isComplete { cursor.discarding = false }
                continue
            }
            if cursor.partial.count + part.element.count > lineLimit {
                cursor.partial.removeAll()
                cursor.discarding = !isComplete
                continue
            }
            cursor.partial.append(contentsOf: part.element)
            if isComplete {
                if let parsed = CodexEventAdapter.parseJSONLLine(
                    cursor.partial,
                    sessionIdentifier: session,
                    activeTurnID: cursor.activeTurnID,
                    awaitingCallIDs: cursor.awaitingCallIDs,
                    asyncAwaitingCallIDs: cursor.asyncAwaitingCallIDs,
                    awaitingCallTimestamps: cursor.awaitingCallTimestamps
                ) {
                    if let started = parsed.startedTurnID {
                        if cursor.activeTurnID != started {
                            cursor.awaitingCallIDs.removeAll()
                            cursor.asyncAwaitingCallIDs.removeAll()
                            cursor.awaitingCallTimestamps.removeAll()
                        }
                        cursor.activeTurnID = started
                    }
                    if let awaiting = parsed.awaitingCallID {
                        cursor.awaitingCallIDs.insert(awaiting)
                        if parsed.awaitingCallIsAsync {
                            cursor.asyncAwaitingCallIDs.insert(awaiting)
                        }
                        if let occurredAt = parsed.event?.occurredAt {
                            cursor.awaitingCallTimestamps[awaiting] = occurredAt
                        }
                    }
                    if let resolved = parsed.resolvedCallID {
                        cursor.awaitingCallIDs.remove(resolved)
                        cursor.asyncAwaitingCallIDs.remove(resolved)
                        cursor.awaitingCallTimestamps.removeValue(forKey: resolved)
                    }
                    if parsed.resolvesAllAsyncAwaiting {
                        let asyncIDs = cursor.asyncAwaitingCallIDs
                        cursor.awaitingCallIDs.subtract(asyncIDs)
                        for id in asyncIDs {
                            cursor.awaitingCallTimestamps.removeValue(forKey: id)
                        }
                        cursor.asyncAwaitingCallIDs.removeAll()
                    }
                    if let ended = parsed.endedTurnID {
                        if cursor.activeTurnID == ended || cursor.activeTurnID == nil {
                            cursor.activeTurnID = nil
                            cursor.awaitingCallIDs.removeAll()
                            cursor.asyncAwaitingCallIDs.removeAll()
                            cursor.awaitingCallTimestamps.removeAll()
                        }
                    }
                    if let event = parsed.event {
                        output.append(event)
                    }
                }
                cursor.partial.removeAll(keepingCapacity: true)
            }
        }
        return output
    }
}
