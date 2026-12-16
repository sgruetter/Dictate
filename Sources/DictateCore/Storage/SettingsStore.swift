import Foundation

public protocol SettingsStoring: Sendable {
    func load() -> DictationSettings
    func save(_ settings: DictationSettings) throws
}

public struct JSONSettingsStore: SettingsStoring, Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = DictateStoragePaths.applicationSupportDirectory
                .appendingPathComponent("settings.json", isDirectory: false)
        }
    }

    public func load() -> DictationSettings {
        guard let data = try? Data(contentsOf: fileURL) else {
            return .default
        }
        let decoder = JSONDecoder()
        return (try? decoder.decode(DictationSettings.self, from: data)) ?? .default
    }

    public func save(_ settings: DictationSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try PrivateFileWriter.writeAtomically(data, to: fileURL)
    }
}
