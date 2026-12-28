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

        let name = note.fileName(timeZone: timeZone)
        let picture = try note.picture.map { try add($0, to: "\(Note.home)/\(Note.attachments)", as: name, type: "jpg") }
        do {
            let markdown = note.markdown(timeZone: timeZone, pictureName: picture.map { ($0 as NSString).lastPathComponent })
            let place = note.topic == Note.noTopic ? Note.home : "\(Note.home)/\(FileName.clean(note.topic))"
            return try add(Data(markdown.utf8), to: place, as: name, type: "md")
        } catch {
            // The next try brings its own copy.
            if let picture { try? FileManager.default.removeItem(at: vault.appendingPathComponent(picture)) }
            throw error
        }
    }

    /// Adds a file under the first name that is free, and returns its path relative to the vault.
    private func add(_ data: Data, to place: String, as base: String, type: String) throws -> String {
        let folder = vault.appendingPathComponent(place, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var attempt = 1
        while true {
            let name = attempt == 1 ? "\(base).\(type)" : "\(base) \(attempt).\(type)"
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
