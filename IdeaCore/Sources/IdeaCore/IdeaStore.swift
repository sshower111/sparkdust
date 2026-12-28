import Foundation

/// The queue of ideas on the phone, one JSON file per idea.
/// Separate files mean one damaged file can never take the others with it.
public actor IdeaStore {
    private let folder: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        decoder = JSONDecoder()
    }

    public func save(_ idea: Idea) throws {
        try encoder.encode(idea).write(to: url(for: idea.id), options: .atomic)
    }

    public func delete(_ id: UUID) throws {
        let file = url(for: id)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }

    /// Newest first. Files that can't be read are skipped, never deleted.
    public func all() throws -> [Idea] {
        try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(Idea.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Turns recordings that were cut off into ideas waiting to be saved,
    /// and clears out the ones where nothing was said.
    public func recoverInterrupted() throws {
        for var idea in try all() where idea.status == .recording {
            if idea.hasWords {
                idea.status = .waiting
                try save(idea)
            } else {
                try delete(idea.id)
            }
        }
    }

    private func url(for id: UUID) -> URL {
        folder.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }
}
