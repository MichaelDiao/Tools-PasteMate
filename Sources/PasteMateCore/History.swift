import Foundation

public struct Representation: Codable, Equatable {
    public var type: String
    public var data: Data
    public init(type: String, data: Data) { self.type = type; self.data = data }
}

public struct ClipboardItem: Codable, Equatable {
    public var representations: [Representation]
    public init(representations: [Representation]) {
        self.representations = representations.sorted { $0.type < $1.type }
    }
}

public struct HistoryEntry: Codable, Identifiable, Equatable {
    public var id: UUID
    public var date: Date
    public var items: [ClipboardItem]
    public var title: String
    public var searchText: String
    public var kind: String

    public init(id: UUID = UUID(), date: Date = Date(), items: [ClipboardItem], title: String, searchText: String, kind: String) {
        self.id = id; self.date = date; self.items = items; self.title = title
        self.searchText = searchText; self.kind = kind
    }
    public var byteCount: Int { items.reduce(0) { $0 + $1.representations.reduce(0) { $0 + $1.data.count } } }
    public func matches(_ query: String) -> Bool {
        let terms = query.split(whereSeparator: { $0.isWhitespace })
        return terms.allSatisfy { searchText.localizedCaseInsensitiveContains(String($0)) }
    }
}

public struct History {
    public static let maxEntries = 100
    public static let maxEntryBytes = 8 * 1024 * 1024
    public static let maxTotalBytes = 40 * 1024 * 1024
    public private(set) var entries: [HistoryEntry]

    public init(entries: [HistoryEntry] = []) {
        self.entries = entries
        trim()
    }
    @discardableResult public mutating func add(_ entry: HistoryEntry) -> Bool {
        guard !entry.items.isEmpty, entry.byteCount > 0, entry.byteCount <= Self.maxEntryBytes else { return false }
        // Equal snapshots are moved to the front, keeping their stable identity.
        var updated = entry
        if let index = entries.firstIndex(where: { $0.items == entry.items }) {
            updated.id = entries[index].id
            entries.remove(at: index)
        }
        entries.insert(updated, at: 0)
        trim()
        return true
    }
    public mutating func delete(id: UUID) { entries.removeAll { $0.id == id } }
    private mutating func trim() {
        var bytes = 0
        entries = Array(entries.prefix(Self.maxEntries).prefix { entry in
            bytes += entry.byteCount
            return bytes <= Self.maxTotalBytes
        })
    }
}

public final class HistoryStore {
    public let url: URL
    public init(url: URL) { self.url = url }
    public func load() throws -> [HistoryEntry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try PropertyListDecoder().decode([HistoryEntry].self, from: Data(contentsOf: url))
    }
    public func save(_ entries: [HistoryEntry]) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(entries)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
