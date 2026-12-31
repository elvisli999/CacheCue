import Foundation

/// The notes a project's sessions leave each other: picked out of summaries by the plugin,
/// read, changed and added to by the person here. Each file in a project's folder is the whole
/// list as it stood; the newest one that reads counts, so a write cut short loses a version
/// and not the list.
public enum Memory {
    public enum Kind: String, Codable, CaseIterable {
        case decision, preference, pitfall, fact

        public init(from decoder: Decoder) throws {
            // A kind a newer plugin may bring is shown as a plain fact, not dropped with the list.
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .fact
        }
    }

    public struct Note: Codable, Equatable, Identifiable {
        public var id: String
        public var kind: Kind
        public var text: String
        /// ISO 8601, as the plugin writes it.
        public var at: String
        /// The saved conversation it came from.
        public var source: String?
        /// `person` for one written or changed here: the plugin never replaces it.
        public var by: String?

        public init(id: String, kind: Kind, text: String, at: String, source: String? = nil, by: String? = nil) {
            self.id = id
            self.kind = kind
            self.text = text
            self.at = at
            self.source = source
            self.by = by
        }
    }

    struct Version: Codable {
        var v = 1
        var cwd: String
        var at: String
        var notes: [Note]
    }

    public struct Project: Identifiable, Equatable {
        public let folder: URL
        public var cwd: String
        public var notes: [Note]

        public var id: String { folder.path }
        public var name: String { (cwd as NSString).lastPathComponent }

        public init(folder: URL, cwd: String, notes: [Note]) {
            self.folder = folder
            self.cwd = cwd
            self.notes = notes
        }
    }

    /// What the person does to a list.
    public enum Change {
        case add(String, Kind)
        case rewrite(id: String, String)
        case remove(id: String)
    }

    /// How many versions of a list are kept, the newest first.
    static let versionsKept = 20
    /// The longest a note may be, as the plugin cuts its own.
    public static let noteMax = 300

    public static func directory(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/CacheCue/memory", isDirectory: true)
    }

    /// Makes the folder, readable by its owner alone, before the plugin first writes there.
    public static func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    /// A project's folder: its name and its path's fingerprint, exactly as the plugin's `memoryFolder` makes it.
    static func folderName(for cwd: String) -> String {
        let last = cwd.split(separator: "/").last.map(String.init) ?? ""
        var name = last.replacingOccurrences(of: "[^\\p{L}\\p{N}._-]+", with: "-", options: .regularExpression)
        if name.range(of: "^[.-]*$", options: .regularExpression) != nil { name = "session" }
        var hash: UInt32 = 0x811c_9dc5
        for byte in cwd.utf8 { hash = (hash ^ UInt32(byte)) &* 0x0100_0193 }
        return name + String(format: "-%08x", hash)
    }

    /// Every project with notes, and those in `also` (sessions open now) that have none yet; by name.
    public static func projects(in directory: URL, also: [String] = []) -> [Project] {
        let files = FileManager.default
        let folders = ((try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        var found = folders.compactMap { folder in
            newest(in: folder).map { Project(folder: directory.appendingPathComponent(folder.lastPathComponent), cwd: $0.cwd, notes: $0.notes) }
        }
        for cwd in Set(also) where !cwd.isEmpty {
            let folder = directory.appendingPathComponent(folderName(for: cwd))
            if !found.contains(where: { $0.folder.lastPathComponent == folder.lastPathComponent }) {
                found.append(Project(folder: folder, cwd: cwd, notes: []))
            }
        }
        return found.sorted { ($0.name.lowercased(), $0.cwd) < ($1.name.lowercased(), $1.cwd) }
    }

    /// The list's files, oldest first: their names begin with when they were written.
    private static func versions(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func read(_ file: URL) -> Version? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Version.self, from: $0) }
    }

    static func newest(in folder: URL) -> Version? {
        versions(in: folder).reversed().lazy.compactMap(read).first
    }

    private static func applying(_ change: Change, to notes: [Note], at: String) -> [Note] {
        switch change {
        case .add(let text, let kind):
            return notes + [Note(id: "app-\(UUID().uuidString.prefix(8))", kind: kind, text: text, at: at, by: "person")]
        case .rewrite(let id, let text):
            return notes.map { note in
                guard note.id == id else { return note }
                var changed = note
                changed.text = text
                changed.by = "person"
                return changed
            }
        case .remove(let id):
            return notes.filter { $0.id != id }
        }
    }

    /// Makes a change on the newest list as it is on the disk now, as a new version. What is
    /// removed or rewritten goes from the older versions too: gone here is gone.
    public static func apply(_ change: Change, to project: Project, now: Date = Date()) throws {
        try FileManager.default.createDirectory(at: project.folder, withIntermediateDirectories: true)
        let older = versions(in: project.folder)
        let at = stamp(now)
        var name = fileName(at: at)
        // Behind a version already there (a clock set back, two changes in one moment), it would not count.
        if let last = older.last?.lastPathComponent, name <= last { name = String(last.dropLast(5)) + "_app.json" }
        let base = newest(in: project.folder)?.notes ?? project.notes
        try write(
            Version(cwd: project.cwd, at: at, notes: applying(change, to: base, at: at)),
            to: project.folder.appendingPathComponent(name))
        if case .add = change { return }
        for file in older {
            guard var version = read(file) else { continue }
            let changed = applying(change, to: version.notes, at: at)
            if changed != version.notes {
                version.notes = changed
                try write(version, to: file)
            }
        }
    }

    /// Drops the versions past the newest `versionsKept` of every project.
    public static func prune(in directory: URL) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            let whole = versions(in: folder).filter { read($0) != nil }
            for file in whole.dropLast(versionsKept) { try? FileManager.default.removeItem(at: file) }
        }
    }

    private static func write(_ version: Version, to file: URL) throws {
        try encoded(version).write(to: file, options: .atomic)
    }

    /// The same list is always the same bytes, so that a copy can be told to be current.
    static func encoded(_ version: Version) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(version)
    }

    /// The name of a version the app writes: its moment, then `app`.
    static func fileName(at stamp: String) -> String {
        stamp.replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: ".", with: "-") + "-app.json"
    }

    static func stamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// The saved conversation a note came from, compressed since or not; nil once it is gone.
    public static func source(of note: Note) -> URL? {
        guard let path = note.source else { return nil }
        return [path, path + ".gz"].first { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }
}
