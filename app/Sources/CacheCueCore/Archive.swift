import Foundation
import zlib

/// The conversations the plugin keeps before a compaction, where the person turned that on:
/// where they are, the word that lets the plugin keep them, how much there is, and the
/// housekeeping. The app goes by names, sizes and dates only: it never reads what a file says.
public enum Archive {
    /// What the app leaves for the plugin in `archive.json`. With no such file, or `on` not
    /// true, the plugin keeps nothing.
    public struct Settings: Codable, Equatable {
        public var v = 1
        public var on: Bool
        /// Whether what looks like a credential is masked before it is written.
        public var redact: Bool

        public init(on: Bool, redact: Bool) {
            self.on = on
            self.redact = redact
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
        let stem = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
        guard stem.count > 21, stem[stem.index(stem.startIndex, offsetBy: 20)] == "-" else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss'Z'"
        guard let at = formatter.date(from: String(stem.prefix(20))) else { return nil }
        return Kept(at: at, trigger: String(stem.dropFirst(21)))
    }

    public static let settingsFile = "archive.json"
    /// A word-for-word copy older than this is compressed; the readable one stays as it is.
    public static let compressAfter: TimeInterval = 7 * 86400
    /// From this size the person is told once: nothing is ever removed for them.
    public static let largeBytes: Int64 = 5 * 1024 * 1024 * 1024
    /// The ages, in days, the person may move to the Trash by.
    public static let ages = [30, 90]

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
            if file.pathExtension == "md", !file.lastPathComponent.contains(".part") {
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
            let newest = kept.filter { $0.pathExtension == "md" }.compactMap(modified).max()
                ?? kept.compactMap(modified).max()
            return newest.map { $0 < cutoff } ?? false
        }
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

    /// Compresses the word-for-word copies that are old enough (`x.jsonl` → `x.jsonl.gz`,
    /// which keeps the original's date) and answers how many it did.
    @discardableResult
    public static func compress(in directory: URL, now: Date) -> Int {
        var done = 0
        for file in sessions(in: directory).flatMap(files) where file.pathExtension == "jsonl" {
            guard let date = modified(file), now.timeIntervalSince(date) >= compressAfter else { continue }
            if (try? gzip(file, dated: date)) != nil { done += 1 }
        }
        return done
    }

    struct Failure: Error {}

    /// Writes `file` compressed beside itself, then removes it; on any failure the original stays.
    static func gzip(_ file: URL, dated date: Date) throws {
        let target = file.appendingPathExtension("gz")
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
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: target.path)
        try FileManager.default.removeItem(at: file)
    }

    /// `412 MB`, `5.2 GB`: a size as Finder would say it.
    public static func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
