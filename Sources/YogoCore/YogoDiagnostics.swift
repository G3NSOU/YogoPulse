import Foundation
import OSLog

public enum YogoLogCategory: String, CaseIterable, Codable, Hashable, Sendable {
    case hid
    case lighting
    case actions
    case events
    case config
    case app
}

public enum YogoLogLevel: String, Codable, Hashable, Sendable {
    case debug
    case info
    case notice
    case error
}

public struct YogoLogEntry: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let category: YogoLogCategory
    public let level: YogoLogLevel
    public let message: String

    public init(timestamp: Date = Date(), category: YogoLogCategory, level: YogoLogLevel, message: String) {
        self.timestamp = timestamp
        self.category = category
        self.level = level
        self.message = message
    }
}

public struct DiagnosticSnapshot: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let operatingSystem: String
    public let availableTransports: [YogoTransport]
    public let hasPendingRecovery: Bool
    public let configFiles: [String]
    public let recentLogs: [YogoLogEntry]

    public init(
        generatedAt: Date = Date(),
        operatingSystem: String,
        availableTransports: [YogoTransport],
        hasPendingRecovery: Bool,
        configFiles: [String],
        recentLogs: [YogoLogEntry]
    ) {
        self.generatedAt = generatedAt
        self.operatingSystem = operatingSystem
        self.availableTransports = availableTransports
        self.hasPendingRecovery = hasPendingRecovery
        self.configFiles = configFiles
        self.recentLogs = recentLogs
    }
}

/// Structured logger backed by `os.Logger` with a bounded in-memory ring buffer
/// for exporting sanitized diagnostic bundles.
public actor YogoDiagnosticsLog {
    public static let shared = YogoDiagnosticsLog()
    public static let subsystem = "local.yogocontrol.dev"

    private let maxEntries: Int
    private var entries: [YogoLogEntry] = []

    public init(maxEntries: Int = 500) {
        self.maxEntries = max(1, maxEntries)
    }

    public func log(
        _ message: String,
        category: YogoLogCategory,
        level: YogoLogLevel = .info,
        timestamp: Date = Date()
    ) {
        let logger = Logger(subsystem: Self.subsystem, category: category.rawValue)
        switch level {
        case .debug: logger.debug("\(message, privacy: .public)")
        case .info: logger.info("\(message, privacy: .public)")
        case .notice: logger.notice("\(message, privacy: .public)")
        case .error: logger.error("\(message, privacy: .public)")
        }

        let entry = YogoLogEntry(timestamp: timestamp, category: category, level: level, message: message)
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    public func recentEntries() -> [YogoLogEntry] {
        entries
    }

    public func exportJSON(
        availableTransports: [YogoTransport],
        hasPendingRecovery: Bool,
        configFiles: [String],
        now: Date = Date()
    ) throws -> Data {
        let snapshot = DiagnosticSnapshot(
            generatedAt: now,
            operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            availableTransports: availableTransports,
            hasPendingRecovery: hasPendingRecovery,
            configFiles: configFiles.sorted(),
            recentLogs: entries
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(snapshot)
    }
}
