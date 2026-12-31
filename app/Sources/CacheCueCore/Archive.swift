import Foundation
import zlib

/// The conversations the plugin keeps before a compaction, where the person turned that on:
/// where they are, the word that lets the plugin keep them, how much there is, and the
/// housekeeping. The app goes by names, sizes and dates, and by which copies an index says others
/// point to: it never reads what a conversation says.
public enum Archive {
    /// What the app leaves for the plugin in `archive.json`. With no such file, or `on` not
    /// true, the plugin keeps nothing.
    public struct Settings: Codable, Equatable {
        public var v = 1
        public var on: Bool
        /// Whether what looks like a credential is masked before it is written.
        public var redact: Bool
        /// Whether the plugin also picks notes out of each summary for the project's next sessions.
        public var notes: Bool

        public init(on: Bool, redact: Bool, notes: Bool = false) {
            self.on = on
            self.redact = redact
            self.notes = notes
        }
    }

    public struct Usage: Equatable {
        /// Compactions kept: one readable copy each.
        public var compactions = 0
        public var bytes: Int64 = 0
        /// The latest compactions kept, oldest first, at most `Archive.recentShown`.
        public var recent: [Kept] = []

        public init(compactions: Int = 0, bytes: Int64 = 0, recent: [Kept] = []) {
            self.compactions = compactions
            self.bytes = bytes
            self.recent = recent
        }

        public var isLarge: Bool { bytes >= Archive.largeBytes }
    }

    /// One kept compaction, as its file's name says it: when, and who asked (`manual`, `auto`, `plugin`).
    public struct Kept: Equatable {
        public var at: Date
        public var trigger: String

        public init(at: Date, trigger: String) {
            self.at = at
            self.trigger = trigger
        }
    }

    /// How many of the latest compactions the first page draws a dot for.
    public static let recentShown = 12

    /// Reads a readable copy's name, `2026-12-26T21-01-51Z-manual.md`; nil for any other name.
    public static func kept(named name: String) -> Kept? {
        let stem = Archive.stem(of: name)
        guard stem.count > 21, stem[stem.index(stem.startIndex, offsetBy: 20)] == "-" else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss'Z'"
        guard let at = formatter.date(from: String(stem.prefix(20))) else { return nil }
        return Kept(at: at, trigger: String(stem.dropFirst(21)))
    }

    /// A file's name without its part and endings: `x.part2.md.gz` → `x`. The names have no dots of their own.
    static func stem(of name: String) -> String { name.firstIndex(of: ".").map { String(name[..<$0]) } ?? name }

    /// Whether this is a compaction's readable copy, its first part: there is one for each.
    static func isReadable(_ file: URL) -> Bool {
        let name = file.lastPathComponent
        return (name.hasSuffix(".md") || name.hasSuffix(".md.gz")) && !name.contains(".part")
    }

    public static let settingsFile = "archive.json"
    /// Copies older than this are compressed.
    public static let compressAfter: TimeInterval = 7 * 86400
    /// From this size the person is told once: nothing is ever removed for them.
    public static let largeBytes: Int64 = 5 * 1024 * 1024 * 1024
    /// The ages, in days, the person may move to the Trash by.
    public static let ages = [30, 90]
    /// How long, in days, the person may have copies kept for; 0 is for good.
    public static let keepChoices = [0, 365, 90, 30]

    public static func directory(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/CacheCue/archive", isDirectory: true)
    }

    /// Leaves the word for the plugin. Turning keeping on makes the folder, readable by its
    /// owner alone; turning it off where nothing was ever kept makes nothing.
    public static func write(_ settings: Settings, to directory: URL) throws {
        let files = FileManager.default
        if settings.on {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        } else if !files.fileExists(atPath: directory.path) {
            return
        }
        try JSONEncoder().encode(settings).write(to: directory.appendingPathComponent(settingsFile), options: .atomic)
    }

    /// Each session's folder: `archive/<project>/<session>/`.
    static func sessions(in directory: URL) -> [URL] {
        let files = FileManager.default
        func folders(_ url: URL) -> [URL] {
            ((try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        }
        return folders(directory).flatMap(folders)
    }

    static func files(in session: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: session, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []
    }

    static func modified(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    public static func usage(in directory: URL) -> Usage {
        var usage = Usage()
        for file in sessions(in: directory).flatMap(files) {
            usage.bytes += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            // A conversation too long for one file has more: `x.md`, `x.part2.md`. One compaction.
            if isReadable(file) {
                usage.compactions += 1
                if let kept = kept(named: file.lastPathComponent) { usage.recent.append(kept) }
            }
        }
        usage.recent = Array(usage.recent.sorted { $0.at < $1.at }.suffix(recentShown))
        return usage
    }

    /// The sessions whose latest compaction was kept before `cutoff`; every session when nil.
    /// A session is told by its newest readable copy, which nothing touches once written;
    /// one without a readable copy by its newest file of any kind, and an empty one stays.
    public static func sessions(in directory: URL, keptBefore cutoff: Date?) -> [URL] {
        sessions(in: directory).filter { session in
            guard let cutoff else { return true }
            let kept = files(in: session)
            let newest = kept.filter(isReadable).compactMap(modified).max()
                ?? kept.compactMap(modified).max()
            return newest.map { $0 < cutoff } ?? false
        }
    }

    /// One session's copies, for the list the person manages them from.
    public struct Session: Identifiable, Equatable {
        public let folder: URL
        public var project: String
        public var compactions: Int
        public var bytes: Int64
        public var latest: Date?

        public var id: String { folder.path }

        public init(folder: URL, project: String, compactions: Int, bytes: Int64, latest: Date?) {
            self.folder = folder
            self.project = project
            self.compactions = compactions
            self.bytes = bytes
            self.latest = latest
        }
    }

    /// Every session with something kept, the latest first.
    public static func list(in directory: URL) -> [Session] {
        sessions(in: directory).map { folder in
            let kept = files(in: folder)
            let readable = kept.filter(isReadable)
            return Session(
                folder: folder, project: folder.deletingLastPathComponent().lastPathComponent,
                compactions: readable.count,
                bytes: kept.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) },
                latest: readable.compactMap { Archive.kept(named: $0.lastPathComponent)?.at }.max())
        }
        .filter { $0.compactions > 0 }
        .sorted { ($0.latest ?? .distantPast) > ($1.latest ?? .distantPast) }
    }

    /// What the app reads of a session's `index.json`: the copies there are, and which others each points to.
    private struct Index: Decodable {
        struct Entry: Decodable {
            var md: String
            var uses: [String]?
        }
        var compactions: [Entry]
    }

    /// The files of a session still in use that are older than `cutoff`, less those a newer
    /// copy still points to. None where the index cannot say what points where.
    static func expired(in session: URL, before cutoff: Date) -> [URL] {
        let all = files(in: session)
        func isOld(_ stem: String) -> Bool { kept(named: stem).map { $0.at < cutoff } ?? false }
        guard let data = try? Data(contentsOf: session.appendingPathComponent("index.json")),
              let index = try? JSONDecoder().decode(Index.self, from: data) else { return [] }
        let uses = Dictionary(index.compactions.map { (stem(of: $0.md), $0.uses ?? []) }, uniquingKeysWith: +)
        let staying = Set(all.filter { kept(named: $0.lastPathComponent) != nil }.map { stem(of: $0.lastPathComponent) })
            .filter { !isOld($0) }
        // A newer copy the index does not list could point anywhere.
        guard staying.allSatisfy({ uses[$0] != nil }) else { return [] }
        let needed = Set(staying.flatMap { uses[$0] ?? [] })
        return all.filter { file in
            let name = stem(of: file.lastPathComponent)
            return isOld(name) && !needed.contains(name)
        }
    }

    /// Moves what was kept before `cutoff` to the Trash: whole sessions where nothing newer
    /// was kept, single copies out of a session that goes on. Answers whether anything went.
    @discardableResult
    public static func trash(in directory: URL, keptBefore cutoff: Date) -> Bool {
        let whole = sessions(in: directory, keptBefore: cutoff)
        let gone = Set(whole.map(\.path))
        let single = sessions(in: directory).filter { !gone.contains($0.path) }.flatMap { expired(in: $0, before: cutoff) }
        var hasMoved = trash(whole) > 0
        for file in single where (try? FileManager.default.trashItem(at: file, resultingItemURL: nil)) != nil { hasMoved = true }
        return hasMoved
    }

    /// Moves those sessions' folders to the Trash, where they can be put back from, and
    /// answers how many went. A project's folder left empty goes too.
    @discardableResult
    public static func trash(_ sessions: [URL]) -> Int {
        let files = FileManager.default
        var moved = 0
        for session in sessions where (try? files.trashItem(at: session, resultingItemURL: nil)) != nil {
            moved += 1
            let project = session.deletingLastPathComponent()
            // Only a folder that was read and found empty: one that could not be read stays.
            if let left = try? files.contentsOfDirectory(atPath: project.path), left.isEmpty {
                try? files.removeItem(at: project)
            }
        }
        return moved
    }

    /// Compresses the copies that are old enough (`x.md` → `x.md.gz`, which keeps the
    /// original's date) and answers how many it did.
    @discardableResult
    public static func compress(in directory: URL, now: Date) -> Int {
        var done = 0
        for file in sessions(in: directory).flatMap(files) where ["jsonl", "md"].contains(file.pathExtension) {
            guard let date = modified(file), now.timeIntervalSince(date) >= compressAfter else { continue }
            if (try? gzip(file, dated: date)) != nil { done += 1 }
        }
        return done
    }

    struct Failure: Error {}

    /// Whether `packed` unpacks to exactly what `file` holds.
    static func unpacks(_ packed: URL, to file: URL) -> Bool {
        guard let original = try? FileHandle(forReadingFrom: file), let input = gzopen(packed.path, "rb") else { return false }
        defer {
            try? original.close()
            gzclose(input)
        }
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            let count = gzread(input, &buffer, UInt32(buffer.count))
            guard count >= 0, let expected = try? original.read(upToCount: Int(count) + (count == 0 ? 1 : 0)) ?? Data(),
                  expected.elementsEqual(buffer[..<Int(count)]) else { return false }
            if count == 0 { return true }
        }
    }

    /// Writes `file` compressed beside itself and removes it once the compressed one is seen
    /// to unpack to the very same; on any failure the original stays.
    static func gzip(_ file: URL, dated date: Date) throws {
        try pack(file, to: file.appendingPathExtension("gz"), dated: date)
        try FileManager.default.removeItem(at: file)
    }

    /// Writes `file` compressed as `target`, checked to unpack to the very same; on any failure nothing is left there.
    static func pack(_ file: URL, to target: URL, dated date: Date) throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        guard let output = gzopen(target.path, "wb") else { throw Failure() }
        var isWritten = true
        // A megabyte at a time: a copy can be many megabytes and none of it needs to be held.
        while isWritten, let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            isWritten = chunk.withUnsafeBytes { gzwrite(output, $0.baseAddress, UInt32(chunk.count)) } == Int32(chunk.count)
        }
        guard gzclose(output) == Z_OK, isWritten else {
            try? FileManager.default.removeItem(at: target)
            throw Failure()
        }
        guard unpacks(target, to: file) else {
            try? FileManager.default.removeItem(at: target)
            throw Failure()
        }
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: target.path)
    }

    /// `412 MB`, `5.2 GB`: a size as Finder would say it.
    public static func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
