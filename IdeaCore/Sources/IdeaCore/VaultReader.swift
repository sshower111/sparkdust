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

/// One note from the app's own folder, with what it says.
public struct IdeaNote: Hashable, Sendable {
    /// Without ".md", so it starts with the date.
    public let name: String
    /// Empty for a note without a topic.
    public let topic: String
    /// Relative to the vault.
    public let path: String
    /// Without the properties at the top.
    public let text: String

    public init(name: String, topic: String, path: String, text: String) {
        self.name = name
        self.topic = topic
        self.path = path
        self.text = text
    }

    /// `path` starts with the app's own folder.
    init(path: String, markdown: String) {
        let inside = path.split(separator: "/").dropFirst()
        self.init(
            name: ((inside.last.map(String.init) ?? "") as NSString).deletingPathExtension,
            topic: inside.count > 1 ? String(inside.first!) : Note.noTopic,
            path: path,
            text: VaultReader.withoutProperties(markdown)
        )
    }

    /// The name without its date.
    public var title: String { dated.map { String($0.title) } ?? name }

    /// Noon on the day in the name, so it is the same day everywhere. Nil if the user renamed the note.
    public var day: Date? { dated?.day }

    private var dated: (day: Date, title: Substring)? {
        guard let match = name.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})\s+(\S.*)/) else { return nil }
        let parts = DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3), hour: 12)
        let calendar = Calendar(identifier: .gregorian)
        guard parts.isValidDate(in: calendar), let day = calendar.date(from: parts) else { return nil }
        return (day, match.4)
    }
}

/// Lists what is already in the vault. For tidying it only looks at names, never inside a note.
/// Chat reads the notes in the app's own folder, and nothing outside it.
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

    /// The ideas in the app's own folder, newest first by name, which starts with the date.
    public func ideaNotes(limit: Int = 2_000) throws -> [IdeaNote] {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: vault.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw VaultWriter.Failure.vaultMissing
        }
        let home = vault.appendingPathComponent(Note.home, isDirectory: true)
        guard let files = FileManager.default.enumerator(
            at: home, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var found: [URL] = []
        while found.count < scanLimit, let file = files.nextObject() as? URL {
            let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            // Links out of the folder aren't regular files, so they are left out too. Nobody speaks a megabyte.
            guard file.pathExtension.lowercased() == "md", values?.isRegularFile == true, (values?.fileSize ?? 0) < 1_000_000 else { continue }
            found.append(file)
        }
        return found.sorted { $0.lastPathComponent > $1.lastPathComponent }.prefix(limit).compactMap { file in
            guard let markdown = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let inside = file.resolvingSymlinksInPath().pathComponents.dropFirst(home.resolvingSymlinksInPath().pathComponents.count)
            return IdeaNote(path: ([Note.home] + inside).joined(separator: "/"), markdown: markdown)
        }
    }

    fileprivate static func withoutProperties(_ markdown: String) -> String {
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return markdown }
        return lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func topics() throws -> [String] {
        let home = vault.appendingPathComponent(Note.home, isDirectory: true)
        // It only exists once the first note is written.
        guard FileManager.default.fileExists(atPath: home.path) else { return [] }
        let names = try FileManager.default
            .contentsOfDirectory(at: home, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .map(\.lastPathComponent)
        return Self.topics(among: names, limit: topicLimit)
    }

    static func topics(among folders: [String], limit: Int = 200) -> [String] {
        // The writer would put a note for any other name into a new folder next to it.
        Array(folders.filter { FileName.clean($0) == $0 && $0 != Note.attachments }.sorted().prefix(limit))
    }

    /// Newest first, as they come. Obsidian can't link to names with these characters.
    static func linkable(_ names: [String], limit: Int = 500) -> [String] {
        var seen: Set<String> = []
        return Array(names.filter { !$0.contains { "#^[]|".contains($0) } && seen.insert($0).inserted }.prefix(limit))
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
            found.append((file.deletingPathExtension().lastPathComponent, values.contentModificationDate ?? .distantPast))
        }
        return Self.linkable(found.sorted { $0.changed > $1.changed }.map(\.name), limit: noteLimit)
    }
}
