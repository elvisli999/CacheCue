import Foundation

/// A second copy of the saved conversations and the notes, in a folder the person chose: one
/// that iCloud Drive or Google Drive carries to their account, or any other. The app only puts
/// files there; carrying them is the work of Apple's or Google's own program.
///
/// Conversations are only ever added. A file under its final name was compared with its source
/// when it was put there and is not read again: reading one that has moved to the cloud would
/// bring it back down.
public enum Backup {
    public static let folderName = "CacheCue Backup"
    /// A file no index lists is taken to be whole after this long; before, it may still be being written.
    static let settledAfter: TimeInterval = 24 * 3600
    /// Folders round the time of a file; only a source clearly newer than its copy is taken again.
    private static let clockSlack: TimeInterval = 2
    private static let partialEnding = ".partial"

    public enum Failure: Error, Equatable {
        /// The chosen folder is not there: a drive not connected, its program not running, a folder moved.
        case folderMissing
        /// What was put in the folder does not read back the same.
        case differs
        /// The backup's own index is there and cannot be read now; tried again next time.
        case indexUnreadable
    }

    public struct Restored: Equatable {
        public var files = 0
        /// Still in the cloud: the system was asked to bring them.
        public var waiting = 0

        public init(files: Int = 0, waiting: Int = 0) {
            self.files = files
            self.waiting = waiting
        }
    }

    /// iCloud Drive's own folder; nil where this Mac has none.
    public static func iCloudDrive(home: URL) -> URL? {
        folder(home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true))
    }

    /// Where Google Drive's program shows an account's files, to begin choosing from; nil without it.
    public static func googleDrive(home: URL) -> URL? {
        let storage = home.appendingPathComponent("Library/CloudStorage", isDirectory: true)
        return contents(of: storage).filter { $0.lastPathComponent.hasPrefix("GoogleDrive-") }
            .sorted { $0.path < $1.path }.lazy.compactMap(folder).first
    }

    private static func folder(_ url: URL) -> URL? {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue ? url : nil
    }

    private static func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    }

    // MARK: Putting copies there

    /// Brings the backup in `chosen` up to date and answers how many files it wrote. `mac` tells
    /// this Mac's notes from another's in the same folder.
    @discardableResult
    public static func run(archive: URL, memory: URL, to chosen: URL, mac: String, now: Date) throws -> Int {
        guard folder(chosen) != nil else { throw Failure.folderMissing }
        let root = chosen.appendingPathComponent(folderName, isDirectory: true)
        var written = 0
        for session in Archive.sessions(in: archive, keptBefore: nil) {
            written += try copy(session, into: place(of: session, under: root.appendingPathComponent("archive")), now: now)
        }
        for project in contents(of: memory) {
            guard let version = Memory.newest(in: project) else { continue }
            let target = root.appendingPathComponent("memory/\(project.lastPathComponent)", isDirectory: true)
            if try write(Memory.encoded(version), to: target.appendingPathComponent("\(mac).json")) { written += 1 }
        }
        return written
    }

    /// A session's folder in another tree: `<project>/<session>`.
    private static func place(of session: URL, under tree: URL) -> URL {
        tree.appendingPathComponent(session.deletingLastPathComponent().lastPathComponent, isDirectory: true)
            .appendingPathComponent(session.lastPathComponent, isDirectory: true)
    }

    private static func copy(_ session: URL, into target: URL, now: Date) throws -> Int {
        let index = session.appendingPathComponent("index.json")
        // The plugin lists a copy once it has read it back: before that it may be half written.
        let listed = Set(entries(of: index).compactMap { $0["md"] as? String }.map(Archive.stem(of:)))
        var there: [String: Date?] = [:]
        for file in contents(of: target) { there[plainName(file.lastPathComponent)] = Archive.modified(file) }
        var due: [(file: URL, name: String, date: Date)] = []
        for file in Archive.files(in: session) where isCopy(file.lastPathComponent) {
            let date = Archive.modified(file) ?? now
            guard listed.contains(Archive.stem(of: file.lastPathComponent)) || now.timeIntervalSince(date) >= settledAfter
            else { continue }
            let name = file.pathExtension == "gz" ? file.lastPathComponent : file.lastPathComponent + ".gz"
            if let copied = there[name], copied.map({ date.timeIntervalSince($0) <= clockSlack }) ?? true { continue }
            due.append((file, name, date))
        }
        // The index goes first: were it to fail after the copies, nothing would be due next time to bring it.
        if FileManager.default.fileExists(atPath: index.path), !due.isEmpty || there["index.json"] == nil {
            try mergeIndex(index, into: target.appendingPathComponent("index.json"))
        }
        for copy in due { try put(copy.file, as: target.appendingPathComponent(copy.name), dated: copy.date) }
        return due.count
    }

    private static func isCopy(_ name: String) -> Bool {
        [".md", ".jsonl", ".md.gz", ".jsonl.gz"].contains { name.hasSuffix($0) } && !name.hasPrefix(".")
    }

    /// A file's name, also where macOS 13 shows one that is only in iCloud as `.name.icloud`.
    private static func plainName(_ name: String) -> String {
        isPlaceholder(name) ? String(name.dropFirst().dropLast(".icloud".count)) : name
    }

    private static func isPlaceholder(_ name: String) -> Bool { name.hasPrefix(".") && name.hasSuffix(".icloud") }

    /// Puts `file` at `target`, compressed: packed and checked outside the folder, then placed.
    private static func put(_ file: URL, as target: URL, dated date: Date) throws {
        guard file.pathExtension != "gz" else { return try place(file, at: target, dated: date) }
        let packed = FileManager.default.temporaryDirectory.appendingPathComponent("cachecue-\(UUID().uuidString).gz")
        defer { try? FileManager.default.removeItem(at: packed) }
        try Archive.pack(file, to: packed, dated: date)
        try place(packed, at: target, dated: date)
    }

    /// Copies `file` to `target` under a passing name, compares the two, and only then gives it its own.
    private static func place(_ file: URL, at target: URL, dated date: Date) throws {
        let files = FileManager.default
        try files.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let partial = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent)\(partialEnding)")
        try? files.removeItem(at: partial)
        do {
            try files.copyItem(at: file, to: partial)
            guard files.contentsEqual(atPath: file.path, andPath: partial.path) else { throw Failure.differs }
            try files.setAttributes([.modificationDate: date], ofItemAtPath: partial.path)
            if files.fileExists(atPath: target.path) {
                _ = try files.replaceItemAt(target, withItemAt: partial)
            } else {
                try files.moveItem(at: partial, to: target)
            }
        } catch {
            try? files.removeItem(at: partial)
            throw error
        }
    }

    /// Writes `data` unless the file says the same already. Answers whether it wrote.
    private static func write(_ data: Data, to file: URL) throws -> Bool {
        if let there = try? Data(contentsOf: file), there == data { return false }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return true
    }

    // MARK: The index of a session

    private static func entries(of index: URL) -> [[String: Any]] {
        guard let data = try? Data(contentsOf: index),
              let said = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return said["compactions"] as? [[String: Any]] ?? []
    }

    /// Adds what `source` lists to what `target` does: copies gone from this Mac stay listed in
    /// the backup, and the other way round when restoring. Where both list one, this Mac's counts.
    private static func mergeIndex(_ source: URL, into target: URL, isRestoring: Bool = false) throws {
        guard let data = try? Data(contentsOf: source),
              var merged = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        // One that is there but cannot be read, offline for one, must not be taken for an empty one.
        let placeholder = target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent).icloud")
        if FileManager.default.fileExists(atPath: placeholder.path) {
            try? FileManager.default.startDownloadingUbiquitousItem(at: target)
            throw Failure.indexUnreadable
        }
        if FileManager.default.fileExists(atPath: target.path), (try? Data(contentsOf: target)) == nil {
            throw Failure.indexUnreadable
        }
        let (theirs, ours) = isRestoring ? (source, target) : (target, source)
        var byName: [String: [String: Any]] = [:]
        for entry in entries(of: theirs) + entries(of: ours) {
            if let name = entry["md"] as? String { byName[name] = entry }
        }
        // The names begin with their time, so their order is the order they were kept in.
        merged["compactions"] = byName.sorted { $0.key < $1.key }.map(\.value)
        _ = try write(
            JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
            to: target)
    }

    // MARK: Bringing copies back

    /// Whether `chosen` has a backup to restore from.
    public static func exists(in chosen: URL) -> Bool { folder(chosen.appendingPathComponent(folderName)) != nil }

    /// Brings back what this Mac does not have. Nothing here is overwritten, and notes come back
    /// only for a project that has none: a note deleted here must not return.
    public static func restore(from chosen: URL, archive: URL, memory: URL, now: Date) throws -> Restored {
        guard folder(chosen) != nil else { throw Failure.folderMissing }
        let root = chosen.appendingPathComponent(folderName, isDirectory: true)
        var restored = Restored()
        for session in Archive.sessions(in: root.appendingPathComponent("archive"), keptBefore: nil) {
            try restore(session, into: place(of: session, under: archive), counting: &restored)
        }
        for project in contents(of: root.appendingPathComponent("memory")) {
            let target = memory.appendingPathComponent(project.lastPathComponent, isDirectory: true)
            guard Memory.newest(in: target) == nil else { continue }
            let files = contents(of: project).filter { !isWaiting($0, counting: &restored) }
            guard let version = files.compactMap(Memory.read).max(by: { $0.at < $1.at }) else { continue }
            try Memory.prepare(memory)
            if try write(Memory.encoded(version), to: target.appendingPathComponent(Memory.fileName(at: Memory.stamp(now)))) {
                restored.files += 1
            }
        }
        return restored
    }

    /// A file macOS 13 shows as a placeholder is asked for and counted; later systems bring it when it is read.
    private static func isWaiting(_ file: URL, counting restored: inout Restored) -> Bool {
        guard isPlaceholder(file.lastPathComponent) else { return false }
        let real = file.deletingLastPathComponent().appendingPathComponent(plainName(file.lastPathComponent))
        try? FileManager.default.startDownloadingUbiquitousItem(at: real)
        restored.waiting += 1
        return true
    }

    private static func restore(_ session: URL, into target: URL, counting restored: inout Restored) throws {
        let here = Set(Archive.files(in: target).map(\.lastPathComponent))
        for file in Archive.files(in: session) {
            let name = plainName(file.lastPathComponent)
            guard isCopy(name), !here.contains(name), !here.contains(String(name.dropLast(".gz".count))),
                  !isWaiting(file, counting: &restored) else { continue }
            try place(file, at: target.appendingPathComponent(name), dated: Archive.modified(file) ?? Date())
            restored.files += 1
        }
        if FileManager.default.fileExists(atPath: target.path) {
            try mergeIndex(
                session.appendingPathComponent("index.json"), into: target.appendingPathComponent("index.json"), isRestoring: true)
        }
    }
}
