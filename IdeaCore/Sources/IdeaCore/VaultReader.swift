import Foundation

/// The names a new idea can be filed under and linked to.
public struct VaultContents: Hashable, Sendable {
    /// Folders inside the app's own folder.
    public var topics: [String]
    /// Notes anywhere in the vault, without ".md".
    public var notes: [String]

    public init(topics: [String] = [], notes: [String] = []) {
        self.topics = topics
        self.notes = notes
    }
}

/// Lists what is already in the vault. It only looks at names, never inside a note.
public struct VaultReader: Sendable {
    private let vault: URL
    private let topicLimit: Int
    private let noteLimit: Int
    private let scanLimit: Int

    /// The limits keep requests small and fast in a large vault. The newest notes are kept,
    /// and after `scanLimit` files the reader stops looking.
    public init(vault: URL, topicLimit: Int = 200, noteLimit: Int = 500, scanLimit: Int = 20_000) {
        self.vault = vault
        self.topicLimit = topicLimit
        self.noteLimit = noteLimit
        self.scanLimit = scanLimit
    }

    /// Hidden folders such as .obsidian, .git and .trash are left out.
    public func contents() throws -> VaultContents {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: vault.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw VaultWriter.Failure.vaultMissing
        }
        return VaultContents(topics: try topics(), notes: notes())
    }

    private func topics() throws -> [String] {
        let home = vault.appendingPathComponent(Note.home, isDirectory: true)
        // It only exists once the first note is written.
        guard FileManager.default.fileExists(atPath: home.path) else { return [] }
        let names = try FileManager.default
            .contentsOfDirectory(at: home, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .map(\.lastPathComponent)
            // The writer would put a note for any other name into a new folder next to it.
            .filter { FileName.clean($0) == $0 }
            .sorted()
        return Array(names.prefix(topicLimit))
    }

    private func notes() -> [String] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
        guard let files = FileManager.default.enumerator(
            at: vault,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var found: [(name: String, changed: Date)] = []
        var scanned = 0
        while scanned < scanLimit, let file = files.nextObject() as? URL {
            scanned += 1
            guard file.pathExtension.lowercased() == "md",
                  let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true
            else { continue }
            let name = file.deletingPathExtension().lastPathComponent
            // Obsidian can't link to names with these characters.
            if name.contains(where: { "#^[]|".contains($0) }) { continue }
            found.append((name, values.contentModificationDate ?? .distantPast))
        }

        var seen: Set<String> = []
        let newestFirst = found.sorted { $0.changed > $1.changed }.map(\.name).filter { seen.insert($0).inserted }
        return Array(newestFirst.prefix(noteLimit))
    }
}
