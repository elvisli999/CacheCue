import XCTest

@testable import CacheCueCore

final class ArchiveTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_791_750_000)
    var home: URL!
    var directory: URL { Archive.directory(home: home) }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("cachecue-archive-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    /// One kept compaction of `session`, its two copies dated `daysAgo`.
    @discardableResult
    func keep(_ session: String, project: String = "app", stem: String, daysAgo: Double, bytes: Int = 4000) throws -> URL {
        let folder = directory.appendingPathComponent(project).appendingPathComponent(session)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let date = now.addingTimeInterval(-daysAgo * 86400)
        for (ending, size) in [("jsonl", bytes), ("md", bytes / 2)] {
            let file = folder.appendingPathComponent("\(stem).\(ending)")
            try Data(String(repeating: "line of a conversation\n", count: size / 23).utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        try Data("{}".utf8).write(to: folder.appendingPathComponent("index.json"))
        return folder
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: The word for the plugin

    func testTurningKeepingOnLeavesTheWordInAFolderOnlyItsOwnerCanRead() throws {
        try Archive.write(.init(on: true, redact: true), to: directory)
        let file = directory.appendingPathComponent(Archive.settingsFile)
        let said = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        XCTAssertEqual(said?["v"] as? Int, 1)
        XCTAssertEqual(said?["on"] as? Bool, true)
        XCTAssertEqual(said?["redact"] as? Bool, true)
        let mode = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o700)

        // Off again: the word changes, what was kept stays.
        try keep("s1", stem: "2026-10-11T12-00-00Z-manual", daysAgo: 1)
        try Archive.write(.init(on: false, redact: true), to: directory)
        let after = try JSONDecoder().decode(Archive.Settings.self, from: Data(contentsOf: file))
        XCTAssertEqual(after, Archive.Settings(on: false, redact: true))
        XCTAssertEqual(Archive.usage(in: directory).compactions, 1)
    }

    func testKeepingNeverTurnedOnMakesNothing() throws {
        try Archive.write(.init(on: false, redact: true), to: directory)
        XCTAssertFalse(exists(directory))
        XCTAssertEqual(Archive.usage(in: directory), Archive.Usage())
    }

    // MARK: How much is kept

    func testWhatIsKeptIsCountedByItsReadableCopiesAndSizedByEveryFile() throws {
        try keep("s1", stem: "2026-10-11T12-00-00Z-manual", daysAgo: 1)
        try keep("s1", stem: "2026-10-11T15-00-00Z-auto", daysAgo: 1)
        try keep("s2", project: "site", stem: "2026-10-10T09-00-00Z-auto", daysAgo: 2)
        let usage = Archive.usage(in: directory)
        XCTAssertEqual(usage.compactions, 3)
        XCTAssertGreaterThan(usage.bytes, 15_000)
        XCTAssertFalse(usage.isLarge)
        XCTAssertTrue(Archive.Usage(compactions: 1, bytes: Archive.largeBytes).isLarge)
    }

    // MARK: Housekeeping

    func testOldWordForWordCopiesAreCompressedAndStillSayTheSame() throws {
        let old = try keep("s1", stem: "2026-10-01T12-00-00Z-auto", daysAgo: 10, bytes: 46_000)
        let fresh = try keep("s2", stem: "2026-10-11T12-00-00Z-auto", daysAgo: 2)
        let original = try Data(contentsOf: old.appendingPathComponent("2026-10-01T12-00-00Z-auto.jsonl"))
        let before = Archive.usage(in: directory)

        XCTAssertEqual(Archive.compress(in: directory, now: now), 1)
        let packed = old.appendingPathComponent("2026-10-01T12-00-00Z-auto.jsonl.gz")
        XCTAssertTrue(exists(packed))
        XCTAssertFalse(exists(old.appendingPathComponent("2026-10-01T12-00-00Z-auto.jsonl")))
        // The readable copy and the newer session are left as they were.
        XCTAssertTrue(exists(old.appendingPathComponent("2026-10-01T12-00-00Z-auto.md")))
        XCTAssertTrue(exists(fresh.appendingPathComponent("2026-10-11T12-00-00Z-auto.jsonl")))
        let after = Archive.usage(in: directory)
        XCTAssertEqual(after.compactions, before.compactions)
        XCTAssertLessThan(after.bytes, before.bytes)

        // gunzip gives back exactly what was kept.
        let gunzip = Process()
        gunzip.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        gunzip.arguments = ["-c", packed.path]
        let pipe = Pipe()
        gunzip.standardOutput = pipe
        try gunzip.run()
        let unpacked = pipe.fileHandleForReading.readDataToEndOfFile()
        gunzip.waitUntilExit()
        XCTAssertEqual(unpacked, original)

        // A second round finds nothing left to do.
        XCTAssertEqual(Archive.compress(in: directory, now: now), 0)
    }

    func testSessionsAreChosenByTheirLatestCompactionNotTheirFirst() throws {
        let stale = try keep("s1", stem: "2026-08-01T12-00-00Z-auto", daysAgo: 60)
        let live = try keep("s2", stem: "2026-08-01T12-00-00Z-auto", daysAgo: 60)
        try keep("s2", stem: "2026-10-10T12-00-00Z-auto", daysAgo: 3)
        // Compressing old copies does not make a session look new.
        Archive.compress(in: directory, now: now)

        let cutoff = now.addingTimeInterval(-30 * 86400)
        XCTAssertEqual(Archive.sessions(in: directory, keptBefore: cutoff).map(\.lastPathComponent), ["s1"])
        XCTAssertEqual(Set(Archive.sessions(in: directory, keptBefore: nil).map(\.lastPathComponent)), ["s1", "s2"])
        XCTAssertTrue(exists(stale))
        XCTAssertTrue(exists(live))
    }

    func testASessionWithoutAReadableCopyYetIsNotTakenForAnOldOne() throws {
        // Only the word-for-word copy made it to disk, minutes ago.
        let fresh = directory.appendingPathComponent("app").appendingPathComponent("s3")
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: fresh.appendingPathComponent("2026-10-10T12-00-00Z-auto.jsonl"))
        let cutoff = Date().addingTimeInterval(-30 * 86400)
        XCTAssertEqual(Archive.sessions(in: directory, keptBefore: cutoff), [])
        XCTAssertEqual(Archive.sessions(in: directory, keptBefore: nil).map(\.lastPathComponent), ["s3"])
    }

    func testAConversationKeptInPartsIsOneCompaction() throws {
        let folder = try keep("s1", stem: "2026-10-10T12-00-00Z-auto", daysAgo: 1)
        try Data(repeating: 65, count: 1000).write(to: folder.appendingPathComponent("2026-10-10T12-00-00Z-auto.part2.md"))
        try Data(repeating: 65, count: 1000).write(to: folder.appendingPathComponent("2026-10-10T12-00-00Z-auto.part2.jsonl"))
        let usage = Archive.usage(in: directory)
        XCTAssertEqual(usage.compactions, 1)
        XCTAssertEqual(usage.recent.count, 1)
        // Its size is every file's.
        XCTAssertGreaterThan(usage.bytes, 7000)
    }

    func testSizesReadAsFinderSaysThem() {
        XCTAssertTrue(Archive.sizeText(412 * 1000 * 1000).contains("412"))
    }

    // MARK: What the first page draws

    func testACopysNameSaysWhenItWasKeptAndWhoAsked() {
        let kept = Archive.kept(named: "2026-12-26T21-01-51Z-manual.md")
        XCTAssertEqual(kept?.trigger, "manual")
        XCTAssertEqual(kept?.at.timeIntervalSince1970, 1_798_318_911)
        XCTAssertNil(Archive.kept(named: "index.json"))
        XCTAssertNil(Archive.kept(named: "notes.md"))
    }

    func testUsageListsTheLatestCompactionsOldestFirst() throws {
        for day in 1...14 {
            try keep("s\(day)", stem: String(format: "2026-12-%02dT10-00-00Z-auto", day), daysAgo: Double(15 - day))
        }
        let usage = Archive.usage(in: directory)
        XCTAssertEqual(usage.compactions, 14)
        XCTAssertEqual(usage.recent.count, Archive.recentShown)
        XCTAssertEqual(usage.recent.last, Archive.kept(named: "2026-12-14T10-00-00Z-auto.md"))
        XCTAssertEqual(usage.recent.first, Archive.kept(named: "2026-12-03T10-00-00Z-auto.md"))
    }
}
