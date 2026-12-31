import AppKit
import CacheCueCore

/// What was kept of conversations before compaction, and the notes taken from them: how much
/// there is, the lists the person manages them from, and every change made to either. What a
/// conversation says is never opened; the notes are, for the person to read.
@MainActor
final class MemoryModel: ObservableObject {
    @Published private(set) var archive: Archive.Usage
    @Published private(set) var sessions: [Archive.Session]
    @Published private(set) var projects: [Memory.Project]
    /// Why the last change to a note did not go through; nil once one did.
    @Published private(set) var error: String?

    /// When the backup was last brought up to date, and why it could not be since; nil when it could.
    @Published private(set) var backupAt: Date?
    @Published private(set) var backupError: String?
    /// What the last restoring brought back; nil before one.
    @Published private(set) var restored: Backup.Restored?

    /// Nil in the off-screen render, where nothing on the disk is read or changed.
    private let archiveDirectory: URL?
    private let memoryDirectory: URL?
    /// One thing at a time and off the main thread: a year of compactions is thousands of
    /// files, and compressing must not meet a file on its way to the Trash.
    private let queue = DispatchQueue(label: "CacheCue.memory", qos: .utility)

    init(
        home: URL?, archive: Archive.Usage = Archive.Usage(), sessions: [Archive.Session] = [],
        projects: [Memory.Project] = []
    ) {
        archiveDirectory = home.map(Archive.directory(home:))
        memoryDirectory = home.map(Memory.directory(home:))
        self.archive = archive
        self.sessions = sessions
        self.projects = projects
        let at = UserDefaults.standard.double(forKey: Preferences.backupAtKey)
        backupAt = home != nil && at > 0 ? Date(timeIntervalSince1970: at) : nil
    }

    /// At launch: the word for the plugin is written again, as its folder may have been moved or
    /// emptied, and the day's housekeeping is done.
    func start() {
        tell()
        count(tidying: true)
    }

    /// Tells the plugin what the person chose, then counts again.
    func sync() {
        tell()
        count(tidying: false)
    }

    private func tell() {
        guard let archiveDirectory, let memoryDirectory else { return }
        let settings = Preferences.archiveSettings
        // The folder is made here so that only its owner can read it, before the plugin writes there.
        if settings.on, settings.notes { try? Memory.prepare(memoryDirectory) }
        try? Archive.write(settings, to: archiveDirectory)
    }

    /// Counts what is kept; `tidying` first moves what is past its time to the Trash, where the
    /// person chose one, compresses old copies and drops old versions of the notes.
    func count(tidying: Bool) {
        guard let archiveDirectory, let memoryDirectory else { return }
        let cutoff = Preferences.archiveCutoff(now: Date())
        queue.async { [weak self] in
            if tidying {
                if let cutoff { Archive.trash(in: archiveDirectory, keptBefore: cutoff) }
                Archive.compress(in: archiveDirectory, now: Date())
                Memory.prune(in: memoryDirectory)
            }
            let usage = Archive.usage(in: archiveDirectory)
            Task { @MainActor in self?.archive = usage }
        }
        backUp()
    }

    /// Changes where the second copy goes, and makes one there; nil stops and leaves what is there.
    func chooseBackup(_ folder: URL?) {
        UserDefaults.standard.set(folder?.path ?? "", forKey: Preferences.backupFolderKey)
        UserDefaults.standard.removeObject(forKey: Preferences.backupAtKey)
        backupAt = nil
        backupError = nil
        restored = nil
        backUp()
    }

    /// Brings the backup up to date, where the person chose a place for one.
    func backUp() {
        guard let archiveDirectory, let memoryDirectory, let folder = Preferences.backupFolder else { return }
        let mac = Preferences.backupMac
        queue.async { [weak self] in
            let now = Date()
            let failure: String?
            do {
                try Backup.run(archive: archiveDirectory, memory: memoryDirectory, to: folder, mac: mac, now: now)
                failure = nil
            } catch { failure = error.localizedDescription }
            Task { @MainActor in
                // Chosen anew meanwhile: this says nothing about the new place.
                guard let self, Preferences.backupFolder == folder else { return }
                self.backupError = failure
                guard failure == nil else { return }
                self.backupAt = now
                UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Preferences.backupAtKey)
            }
        }
    }

    /// Brings back from the backup what this Mac does not have.
    func restore(openProjects cwds: [String]) {
        guard let archiveDirectory, let memoryDirectory, let folder = Preferences.backupFolder else { return }
        queue.async { [weak self] in
            let result = Result { try Backup.restore(from: folder, archive: archiveDirectory, memory: memoryDirectory, now: Date()) }
            let usage = Archive.usage(in: archiveDirectory)
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let restored): self.restored = restored
                case .failure(let error): self.backupError = error.localizedDescription
                }
                self.archive = usage
                self.refresh(openProjects: cwds)
            }
        }
    }

    /// Moves what was kept to the Trash: all of it, or what is older than `days`.
    func trash(olderThan days: Int?) {
        guard let archiveDirectory else { return }
        let cutoff = days.map { Date().addingTimeInterval(-Double($0) * 86400) }
        change {
            if let cutoff {
                Archive.trash(in: archiveDirectory, keptBefore: cutoff)
            } else {
                Archive.trash(Archive.sessions(in: archiveDirectory, keptBefore: nil))
            }
        }
    }

    /// Moves one session's copies to the Trash; they point to each other and to no one else's.
    func trash(_ session: Archive.Session) {
        change { Archive.trash([session.folder]) }
    }

    /// Changes the archive, then counts and lists it again.
    private func change(_ work: @escaping @Sendable () -> Void) {
        guard let archiveDirectory else { return }
        queue.async { [weak self] in
            work()
            let usage = Archive.usage(in: archiveDirectory)
            let sessions = Archive.list(in: archiveDirectory)
            Task { @MainActor in
                self?.archive = usage
                self?.sessions = sessions
            }
        }
    }

    /// Reads both lists again; `cwds` are the projects open now, which may have no notes yet.
    func refresh(openProjects cwds: [String]) {
        guard let archiveDirectory, let memoryDirectory else { return }
        queue.async { [weak self] in
            let projects = Memory.projects(in: memoryDirectory, also: cwds)
            let sessions = Archive.list(in: archiveDirectory)
            Task { @MainActor in
                self?.projects = projects
                self?.sessions = sessions
            }
        }
    }

    /// Makes a change to a project's notes and reads them again. Answers whether it went through.
    @discardableResult
    func apply(_ change: Memory.Change, to project: Memory.Project, openProjects cwds: [String]) -> Bool {
        guard let memoryDirectory else { return false }
        do {
            try Memory.prepare(memoryDirectory)
            try Memory.apply(change, to: project)
            error = nil
            backUp()
        } catch {
            self.error = error.localizedDescription
        }
        projects = Memory.projects(in: memoryDirectory, also: cwds)
        return error == nil
    }

    func reveal() {
        if let archiveDirectory { NSWorkspace.shared.open(archiveDirectory) }
    }

    /// Asks before something that takes more than a click to undo. Answers whether to go on.
    static func confirms(_ title: String, detail: String, action: String, cancel: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: cancel)
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}

extension MemoryModel {
    /// Sample content for the off-screen render.
    static func sample() -> MemoryModel {
        let folder = URL(fileURLWithPath: "/tmp/cachecue-sample")
        let notes: [(Memory.Kind, String)] = [
            (.decision, "Exports go through the queue, so a slow report no longer holds up the page."),
            (.preference, "Commit messages in English, one line, no trailer."),
            (.pitfall, "The staging database is a day behind: check dates before trusting a count."),
            (.fact, "Tests need Node 22; the lockfile breaks with 20."),
        ]
        return MemoryModel(
            home: nil,
            archive: Archive.Usage(
                compactions: 37, bytes: 412_000_000,
                recent: (0..<Archive.recentShown).map {
                    Archive.Kept(at: Date().addingTimeInterval(Double($0 - Archive.recentShown) * 21_600), trigger: "auto")
                }),
            sessions: [("my-app", 28, 341_000_000, 1.0), ("website", 9, 71_000_000, 50.0)].map { name, count, bytes, hours in
                Archive.Session(
                    folder: folder.appendingPathComponent(name).appendingPathComponent("s"), project: name,
                    compactions: count, bytes: bytes, latest: Date().addingTimeInterval(-hours * 3600))
            },
            projects: [
                Memory.Project(
                    folder: folder.appendingPathComponent("notes"), cwd: "/Users/t/my-app",
                    notes: notes.enumerated().map { index, note in
                        Memory.Note(id: "\(index)", kind: note.0, text: note.1, at: "", by: index == 1 ? "person" : nil)
                    }),
            ])
    }
}
