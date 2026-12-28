import Foundation

/// Writes notes into the vault folder. It only ever adds files: an existing note is never replaced.
public struct VaultWriter: Sendable {
    public enum Failure: LocalizedError, Equatable {
        case vaultMissing

        public var errorDescription: String? {
            "The vault folder can't be found. Choose it again in Settings."
        }
    }

    private let vault: URL
    private let timeZone: TimeZone

    public init(vault: URL, timeZone: TimeZone = .current) {
        self.vault = vault
        self.timeZone = timeZone
    }

    /// Returns the path of the new note, relative to the vault.
    public func write(_ note: Note) throws -> String {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: vault.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw Failure.vaultMissing
        }

        let place = note.topic == Note.noTopic ? Note.home : "\(Note.home)/\(FileName.clean(note.topic))"
        let folder = vault.appendingPathComponent(place, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let data = Data(note.markdown(timeZone: timeZone).utf8)
        let base = note.fileName(timeZone: timeZone)
        var attempt = 1
        while true {
            let name = attempt == 1 ? "\(base).md" : "\(base) \(attempt).md"
            do {
                try coordinatedWrite(data, to: folder.appendingPathComponent(name))
                return "\(place)/\(name)"
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                attempt += 1
            }
        }
    }

    /// Goes through the file coordinator so Obsidian and GitSync never see a half-written note.
    private func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var writeError: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { target in
            do {
                try data.write(to: target, options: .withoutOverwriting)
            } catch {
                writeError = error
            }
        }
        if let error = writeError ?? coordinationError { throw error }
    }
}
