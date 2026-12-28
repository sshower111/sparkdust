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
        for file in [url(for: id), Self.screenshot(of: id, in: folder), recordingFile(for: id)] where FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    public func saveScreenshot(_ picture: Data, for id: UUID) throws {
        try picture.write(to: Self.screenshot(of: id, in: folder), options: .atomic)
    }

    public func screenshot(for id: UUID) -> Data? {
        try? Data(contentsOf: Self.screenshot(of: id, in: folder))
    }

    private static func screenshot(of id: UUID, in folder: URL) -> URL {
        folder.appendingPathComponent(id.uuidString).appendingPathExtension("jpg")
    }

    /// Where the voice is kept until the Mac has written it up.
    public nonisolated func recordingFile(for id: UUID) -> URL {
        folder.appendingPathComponent(id.uuidString).appendingPathExtension(Self.sound)
    }

    public func recording(for id: UUID) -> Data? {
        try? Data(contentsOf: recordingFile(for: id), options: .mappedIfSafe)
    }

    public func deleteRecording(for id: UUID) {
        try? FileManager.default.removeItem(at: recordingFile(for: id))
    }

    private static let sound = "pcm"

    /// Newest first. Files that can't be read are skipped, never deleted.
    public func all() throws -> [Idea] {
        try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(Idea.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Turns recordings that were cut off into ideas waiting to be saved,
    /// and clears out the ones that are empty.
    public func recoverInterrupted() throws {
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where file.pathExtension == Self.sound && !FileManager.default.fileExists(atPath: file.deletingPathExtension().appendingPathExtension("json").path) {
            try FileManager.default.removeItem(at: file)
        }
        for var idea in try all() where idea.status == .recording {
            if idea.isWorthKeeping {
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
