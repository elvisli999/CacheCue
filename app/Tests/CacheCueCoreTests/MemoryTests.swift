import XCTest

@testable import CacheCueCore

final class MemoryTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_791_750_000)
    let cwd = "/Users/t/project"
    var home: URL!
    var directory: URL { Memory.directory(home: home) }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("cachecue-memory-\(UUID().uuidString)")
        try Memory.prepare(directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    /// A version as the plugin writes it.
    func leave(_ name: String, _ notes: String) throws {
        let folder = directory.appendingPathComponent(Memory.folderName(for: cwd))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"v\":1,\"cwd\":\"\(cwd)\",\"at\":\"2026-10-11T12:00:00.000Z\",\"notes\":[\(notes)]}".utf8)
            .write(to: folder.appendingPathComponent(name))
    }

    func note(_ id: String, _ text: String, kind: String = "decision") -> String {
        "{\"id\":\"\(id)\",\"kind\":\"\(kind)\",\"text\":\"\(text)\",\"at\":\"2026-10-11T12:00:00.000Z\"}"
    }

    func project() throws -> Memory.Project { try XCTUnwrap(Memory.projects(in: directory).first) }

    func testAProjectsFolderIsNamedAsThePluginNamesIt() {
        // The right-hand sides are what the plugin's `memoryFolder` answers.
        XCTAssertEqual(Memory.folderName(for: "/Users/t/project"), "project-8245dd37")
        XCTAssertEqual(Memory.folderName(for: "/Users/t/我的项目"), "我的项目-aee54f71")
        XCTAssertEqual(Memory.folderName(for: "/Users/t/My App (v2) 😀"), "My-App-v2--99de714f")
        XCTAssertEqual(Memory.folderName(for: "/"), "session-2a0c975e")
    }

    func testTheNewestVersionThatReadsCountsAndAnUnknownKindIsAFact() throws {
        try leave("2026-10-11T12-00-00-000Z-aaaa.json", note("1", "Old"))
        try leave("2026-10-11T13-00-00-000Z-aaaa.json", note("1", "New") + "," + note("2", "Odd", kind: "omen"))
        let folder = directory.appendingPathComponent(Memory.folderName(for: cwd))
        try Data("{\"v\":1,\"no".utf8).write(to: folder.appendingPathComponent("2026-10-11T14-00-00-000Z-aaaa.json"))
        XCTAssertEqual(try project().notes.map(\.text), ["New", "Odd"])
        XCTAssertEqual(try project().notes.map(\.kind), [.decision, .fact])
        XCTAssertEqual(try project().name, "project")
    }

    func testANoteRemovedOrRewrittenIsGoneFromEveryVersion() throws {
        try leave("2026-10-11T12-00-00-000Z-aaaa.json", note("1", "secret one") + "," + note("2", "keep"))
        try leave("2026-10-11T13-00-00-000Z-aaaa.json", note("1", "secret one") + "," + note("2", "keep"))
        try Memory.apply(.remove(id: "1"), to: project(), now: now)
        try Memory.apply(.rewrite(id: "2", "kept, in my words"), to: project(), now: now)
        let after = try project()
        XCTAssertEqual(after.notes.map(\.text), ["kept, in my words"])
        XCTAssertEqual(after.notes.first?.by, "person")
        for file in try FileManager.default.contentsOfDirectory(at: after.folder, includingPropertiesForKeys: nil) {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains("secret"), file.lastPathComponent)
            XCTAssertFalse(text.contains("\"keep\""), file.lastPathComponent)
        }
    }

    func testAChangeIsMadeOnWhatIsOnTheDiskNowAndCountsEvenWithTheClockBehind() throws {
        try leave("2026-10-11T12-00-00-000Z-aaaa.json", note("1", "One"))
        let shown = try project()
        // The plugin learned something while the page was open; its clock runs ahead of ours.
        try leave("2030-01-01T00-00-00-000Z-bbbb.json", note("1", "One") + "," + note("2", "Two"))
        try Memory.apply(.add("Three", .preference), to: shown, now: now)
        try Memory.apply(.add("Four", .pitfall), to: shown, now: now)
        XCTAssertEqual(try project().notes.map(\.text), ["One", "Two", "Three", "Four"])
    }

    func testAProjectOpenNowCanBeGivenItsFirstNote() throws {
        let open = try XCTUnwrap(Memory.projects(in: directory, also: [cwd, cwd, ""]).first)
        XCTAssertEqual(open.notes, [])
        try Memory.apply(.add("First", .fact), to: open, now: now)
        XCTAssertEqual(Memory.projects(in: directory, also: [cwd]).map(\.notes.count), [1])
    }

    func testOnlyTheLatestVersionsAreKept() throws {
        for index in 10..<40 { try leave("2026-10-11T12-\(index)-00-000Z-aaaa.json", note("\(index)", "n\(index)")) }
        Memory.prune(in: directory)
        let folder = try project().folder
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, Memory.versionsKept)
        XCTAssertEqual(try project().notes.map(\.text), ["n39"])
    }

    func testANotesSourceIsFoundCompressedOrNot() throws {
        let file = home.appendingPathComponent("a.md")
        let note = Memory.Note(id: "1", kind: .fact, text: "x", at: "", source: file.path)
        XCTAssertNil(Memory.source(of: note))
        try Data().write(to: file.appendingPathExtension("gz"))
        XCTAssertEqual(Memory.source(of: note)?.lastPathComponent, "a.md.gz")
    }
}
