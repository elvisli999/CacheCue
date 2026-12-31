import XCTest

@testable import CacheCueCore

final class BackupTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_791_750_000)
    let first = "2026-10-01T12-00-00Z-auto", second = "2026-10-11T12-00-00Z-manual"
    var home: URL!
    var archive: URL { Archive.directory(home: home) }
    var memory: URL { Memory.directory(home: home) }
    var chosen: URL { home.appendingPathComponent("Drive") }
    var kept: URL { chosen.appendingPathComponent("\(Backup.folderName)/archive/app/s1") }
    let files = FileManager.default

    override func setUpWithError() throws {
        home = files.temporaryDirectory.appendingPathComponent("cachecue-backup-\(UUID().uuidString)")
        try files.createDirectory(at: chosen, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? files.removeItem(at: home) }

    /// A compaction of session `s1` on this Mac, listed in its index unless told otherwise.
    func keep(_ stem: String, text: String? = nil, daysAgo: Double = 0, isListed: Bool = true) throws {
        let folder = archive.appendingPathComponent("app/s1")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for ending in ["md", "jsonl"] {
            let file = folder.appendingPathComponent("\(stem).\(ending)")
            try Data((text ?? "\(stem) \(ending)\n").utf8).write(to: file)
            try files.setAttributes([.modificationDate: now.addingTimeInterval(-daysAgo * 86400)], ofItemAtPath: file.path)
        }
        if isListed { try list(listed(archive.appendingPathComponent("app/s1")) + [stem], in: folder) }
    }

    func list(_ stems: [String], in folder: URL) throws {
        try JSONSerialization.data(withJSONObject: ["v": 1, "compactions": stems.map { ["md": "\($0).md", "messages": 3] }])
            .write(to: folder.appendingPathComponent("index.json"))
    }

    func listed(_ folder: URL) -> [String] {
        let data = (try? Data(contentsOf: folder.appendingPathComponent("index.json"))) ?? Data()
        let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (said?["compactions"] as? [[String: Any]] ?? []).compactMap { $0["md"] as? String }.map(Archive.stem(of:))
    }

    func names(_ folder: URL) -> [String] { ((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    @discardableResult
    func backUp(mac: String = "mac1") throws -> Int {
        try Backup.run(archive: archive, memory: memory, to: chosen, mac: mac, now: now)
    }

    func testCopiesArePutThereOnceCompressedAndSayTheSame() throws {
        try keep(first, daysAgo: 10)
        try keep(second)
        Archive.compress(in: archive, now: now)
        XCTAssertEqual(try backUp(), 4)
        XCTAssertEqual(names(kept), ["\(first).jsonl.gz", "\(first).md.gz", "\(second).jsonl.gz", "\(second).md.gz", "index.json"])
        XCTAssertTrue(Archive.unpacks(
            kept.appendingPathComponent("\(second).md.gz"), to: archive.appendingPathComponent("app/s1/\(second).md")))
        XCTAssertEqual(try backUp(), 0)
        // Compressed here a week later: the backup has it already.
        Archive.compress(in: archive, now: now.addingTimeInterval(8 * 86400))
        XCTAssertEqual(try backUp(), 0)
    }

    func testACopyStillBeingWrittenWaitsAndOneWrittenAgainIsTakenAgain() throws {
        try keep(first, isListed: false)
        XCTAssertEqual(try backUp(), 0)
        try keep(first, daysAgo: 2, isListed: false)
        XCTAssertEqual(try backUp(), 2)
        // An older plugin may write more into a copy it made before.
        try keep(first, text: "more", daysAgo: 1)
        XCTAssertEqual(try backUp(), 2)
        XCTAssertTrue(Archive.unpacks(
            kept.appendingPathComponent("\(first).md.gz"), to: archive.appendingPathComponent("app/s1/\(first).md")))
    }

    func testWhatIsDeletedHereStaysInTheBackupAndInItsIndex() throws {
        try keep(first)
        try backUp()
        try files.removeItem(at: archive.appendingPathComponent("app/s1"))
        try keep(second)
        try backUp()
        XCTAssertEqual(names(kept).count, 5)
        XCTAssertEqual(listed(kept), [first, second])
    }

    func testAnIndexThatCannotBeReadNowIsLeftAloneAndCaughtUpLater() throws {
        try keep(first)
        try backUp()
        try files.removeItem(at: archive)
        try keep(second)
        let index = kept.appendingPathComponent("index.json")
        // Unreadable, then only in iCloud: both fail and neither loses what it lists.
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: index.path)
        XCTAssertThrowsError(try backUp()) { XCTAssertEqual($0 as? Backup.Failure, .indexUnreadable) }
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: index.path)
        let placeholder = kept.appendingPathComponent(".index.json.icloud")
        try files.moveItem(at: index, to: placeholder)
        XCTAssertThrowsError(try backUp())
        try files.moveItem(at: placeholder, to: index)
        XCTAssertEqual(try backUp(), 2)
        XCTAssertEqual(listed(kept), [first, second])
    }

    func testAMissingFolderIsSaidAndNotMade() throws {
        try keep(first)
        try files.removeItem(at: chosen)
        XCTAssertThrowsError(try backUp()) { XCTAssertEqual($0 as? Backup.Failure, .folderMissing) }
        XCTAssertFalse(files.fileExists(atPath: chosen.path))
    }

    func testAFolderThatCannotBeWrittenFailsAndLeavesNothingHalfDone() throws {
        try keep(first)
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: chosen.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: chosen.path) }
        XCTAssertThrowsError(try backUp())
        XCTAssertEqual(names(chosen), [])
    }

    func testAPlaceholderInICloudCountsAsBackedUpAndWaitsWhenRestoring() throws {
        try keep(first)
        try backUp()
        let name = "\(first).md.gz"
        try files.moveItem(at: kept.appendingPathComponent(name), to: kept.appendingPathComponent(".\(name).icloud"))
        XCTAssertEqual(try backUp(), 0)
        try files.removeItem(at: archive)
        let back = try Backup.restore(from: chosen, archive: archive, memory: memory, now: now)
        XCTAssertEqual(back, Backup.Restored(files: 1, waiting: 1))
    }

    func testRestoringBringsBackWhatIsMissingAndOverwritesNothing() throws {
        try keep(first)
        try keep(second)
        try backUp()
        let here = archive.appendingPathComponent("app/s1")
        for ending in ["md", "jsonl"] { try files.removeItem(at: here.appendingPathComponent("\(first).\(ending)")) }
        try list([second], in: here)
        try Data("mine".utf8).write(to: here.appendingPathComponent("\(second).md"))

        XCTAssertEqual(try Backup.restore(from: chosen, archive: archive, memory: memory, now: now).files, 2)
        XCTAssertEqual(try String(contentsOf: here.appendingPathComponent("\(second).md"), encoding: .utf8), "mine")
        XCTAssertEqual(listed(here), [first, second])
        XCTAssertFalse(names(here).contains("\(second).md.gz"))
        XCTAssertEqual(try Backup.restore(from: chosen, archive: archive, memory: memory, now: now).files, 0)
    }

    func testNotesAreKeptAsTheyStandAndADeletedOneNeitherStaysNorReturns() throws {
        let empty = try XCTUnwrap(Memory.projects(in: memory, also: ["/Users/t/app"]).first)
        try Memory.apply(.add("One", .fact), to: empty, now: now)
        try Memory.apply(.add("Two", .fact), to: empty, now: now.addingTimeInterval(1))
        XCTAssertEqual(try backUp(), 1)
        XCTAssertEqual(try backUp(), 0)
        let folder = chosen.appendingPathComponent("\(Backup.folderName)/memory/\(empty.folder.lastPathComponent)")
        let one = try XCTUnwrap(Memory.projects(in: memory).first?.notes.first)
        try Memory.apply(.remove(id: one.id), to: empty, now: now.addingTimeInterval(2))
        try backUp()
        XCTAssertFalse(try String(contentsOf: folder.appendingPathComponent("mac1.json"), encoding: .utf8).contains("One"))

        // Another Mac's older list sits beside this one's; the newer is what a new Mac gets.
        try files.copyItem(at: folder.appendingPathComponent("mac1.json"), to: folder.appendingPathComponent("mac2.json"))
        XCTAssertEqual(try Backup.restore(from: chosen, archive: archive, memory: memory, now: now).files, 0)
        try files.removeItem(at: memory)
        XCTAssertEqual(try Backup.restore(from: chosen, archive: archive, memory: memory, now: now).files, 1)
        XCTAssertEqual(Memory.projects(in: memory).first?.notes.map(\.text), ["Two"])
    }
}
