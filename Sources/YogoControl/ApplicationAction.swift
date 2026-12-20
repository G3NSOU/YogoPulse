import AppKit
import YogoCore

@MainActor
enum ApplicationAction {
    static func isInstalled(_ bundleIdentifier: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) != nil
    }

    static func launch(_ bundleIdentifier: String) async throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}

enum ActionConfigurationStore {
    private static func url() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
            .appendingPathComponent("YogoControl", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("actions.json")
    }

    static func load() throws -> ActionConfiguration {
        let path = try url()
        if FileManager.default.fileExists(atPath: path.path) {
            return try JSONDecoder().decode(ActionConfiguration.self, from: Data(contentsOf: path))
        }
        return try ActionConfiguration(mapping: ActionMapping(rules: []), triggers: [])
    }

    static func save(_ configuration: ActionConfiguration) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(configuration).write(to: url(), options: .atomic)
    }
}
