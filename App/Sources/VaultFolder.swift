import Foundation
import IdeaCore

/// Where notes are kept: in the vault on the user's Mac, or in one on this phone.
enum NoteVault: Sendable {
    case onMac(MacVault), onPhone

    /// The names of the folders and notes that are already there.
    func contents() async throws -> VaultContents {
        switch self {
        case .onMac(let vault): try await vault.contents()
        case .onPhone: try await VaultFolder.contents()
        }
    }

    /// The ideas in the app's own folder, for answering questions about them.
    func ideaNotes() async throws -> [IdeaNote] {
        switch self {
        case .onMac(let vault): try await vault.ideaNotes()
        case .onPhone: try await VaultFolder.ideaNotes()
        }
    }

    /// Returns the path of the new note, relative to the vault.
    func write(_ note: Note) async throws -> String {
        switch self {
        case .onMac(let vault): try await vault.write(note)
        case .onPhone: try await VaultFolder.write(note)
        }
    }
}

/// The Obsidian vault the user picked. iOS gives access through a bookmark,
/// which keeps working after the app restarts.
struct VaultFolder: Sendable {
    enum Failure: LocalizedError {
        case notChosen, noAccess

        var errorDescription: String? {
            switch self {
            case .notChosen: "Choose your vault folder in Settings."
            case .noAccess: "The vault folder can't be opened. Choose it again in Settings."
            }
        }
    }

    private static let bookmarkKey = "vaultBookmark"
    private static let nameKey = "vaultName"

    static var name: String? { UserDefaults.standard.string(forKey: nameKey) }

    static func choose(_ url: URL) throws {
        guard url.startAccessingSecurityScopedResource() else { throw Failure.noAccess }
        defer { url.stopAccessingSecurityScopedResource() }
        try remember(url)
    }

    @concurrent
    static func write(_ note: Note) async throws -> String {
        try open { try VaultWriter(vault: $0).write(note) }
    }

    @concurrent
    static func contents() async throws -> VaultContents {
        try open { try VaultReader(vault: $0).contents() }
    }

    @concurrent
    static func ideaNotes() async throws -> [IdeaNote] {
        try open { try VaultReader(vault: $0).ideaNotes() }
    }

    /// Opens a note in Obsidian.
    static func link(to path: String, in vault: String?) -> URL? {
        guard let vault else { return nil }
        var link = URLComponents(string: "obsidian://open")
        link?.queryItems = [URLQueryItem(name: "vault", value: vault), URLQueryItem(name: "file", value: path)]
        return link?.url
    }

    private static func open<Result>(_ work: (URL) throws -> Result) throws -> Result {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { throw Failure.notChosen }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale),
              url.startAccessingSecurityScopedResource()
        else { throw Failure.noAccess }
        defer { url.stopAccessingSecurityScopedResource() }
        if isStale { try? remember(url) }
        return try work(url)
    }

    private static func remember(_ url: URL) throws {
        UserDefaults.standard.set(try url.bookmarkData(), forKey: bookmarkKey)
        UserDefaults.standard.set(url.lastPathComponent, forKey: nameKey)
    }
}
