import Foundation

public protocol RecentTranscriptStoring: Sendable {
    func load() -> [RecentTranscript]
    func save(_ transcripts: [RecentTranscript]) throws
    func clear() throws
}

public struct NoOpRecentTranscriptStore: RecentTranscriptStoring, Sendable {
    public init() {}

    public func load() -> [RecentTranscript] {
        []
    }

    public func save(_ transcripts: [RecentTranscript]) throws {
        _ = transcripts
    }

    public func clear() throws {}
}

public struct JSONRecentTranscriptStore: RecentTranscriptStoring, Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = DictateStoragePaths.applicationSupportDirectory
                .appendingPathComponent("recent-transcripts.json", isDirectory: false)
        }
    }

    public func load() -> [RecentTranscript] {
        guard let data = try? Data(contentsOf: fileURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([RecentTranscript].self, from: data) else {
            return []
        }
        return Array(decoded.prefix(RecentTranscript.maxHistoryCount))
    }

    public func save(_ transcripts: [RecentTranscript]) throws {
        let clamped = Array(transcripts.prefix(RecentTranscript.maxHistoryCount))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(clamped)
        try PrivateFileWriter.writeAtomically(data, to: fileURL)
    }

    public func clear() throws {
        let path = fileURL.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else {
            return
        }
        try FileManager.default.removeItem(at: fileURL)
    }
}
