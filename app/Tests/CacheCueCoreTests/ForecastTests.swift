import XCTest

@testable import CacheCueCore

final class ForecastTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_791_750_000)
    var at: Double { now.timeIntervalSince1970 }
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func snapshot(_ id: String = "a", tokens: Double, compactAt: Double? = 360_000) -> Snapshot {
        var context = Snapshot.Context(tokens: tokens, output: 0, window: 400_000, percent: nil)
        context.compactAt = compactAt
        return Snapshot(
            v: 1, source: "desktop", sessionID: id, cwd: "/Users/t/Code/\(id)-app",
            cache: .init(turnHit: 90, avgHit: 90, expiresAt: at + 3000, active: false, ttl: 3600),
            limits: [:], limitsAt: nil, context: context, costUSD: nil, updatedAt: at - 5)
    }

    func note(_ id: String = "a", turns: Int) -> SessionState {
        SessionState(sessionID: id, state: SessionState.idle, at: at - 5, turns: turns)
    }

    /// Looks at one session after each of its turns, the context at the sizes given.
    func history(after sizes: [Double], compactAt: Double? = 360_000) -> History {
        var history = History()
        for (turn, tokens) in sizes.enumerated() {
            history.record(
                snapshots: [snapshot(tokens: tokens, compactAt: compactAt)], states: ["a": note(turns: turn)],
                now: now.addingTimeInterval(Double(turn) * 60), calendar: calendar)
        }
        return history
    }

    // MARK: How many turns are left

    func testTheTurnsLeftComeFromWhatTheLatestTurnsAdded() {
        // 18k a turn, 110k to go → 6 turns.
        let steady = history(after: [196_000, 214_000, 232_000, 250_000])
        XCTAssertEqual(steady.turnsUntilCompaction(of: "a", tokens: 250_000, compactAt: 360_000), 6)
        // Nothing is said of a session not seen, or where automatic compaction has no known point.
        XCTAssertNil(steady.turnsUntilCompaction(of: "b", tokens: 250_000, compactAt: 360_000))
        XCTAssertNil(steady.turnsUntilCompaction(of: "a", tokens: 250_000, compactAt: nil))
        // Past the point there are none left, not fewer than none.
        XCTAssertEqual(steady.turnsUntilCompaction(of: "a", tokens: 400_000, compactAt: 360_000), 0)
    }

    func testTwoTurnsAreTooFewToGoBy() {
        let short = history(after: [196_000, 214_000, 232_000])
        XCTAssertNil(short.turnsUntilCompaction(of: "a", tokens: 232_000, compactAt: 360_000))
    }

    func testOneLargeReadDoesNotDecideIt() {
        // Three turns of 10k and one of 90k: the middle of them is 10k, not their average of 30k.
        let history = history(after: [100_000, 110_000, 120_000, 210_000, 220_000])
        XCTAssertEqual(history.turnsUntilCompaction(of: "a", tokens: 220_000, compactAt: 360_000), 14)
    }

    func testACompactionIsNotGrowthAndGrowthIsMeasuredFromTheNewSize() {
        var history = history(after: [196_000, 214_000, 232_000, 250_000])
        // Compacted to 30k, then a turn of 12k.
        history.record(
            snapshots: [snapshot(tokens: 30_000)], states: ["a": note(turns: 4)], now: now.addingTimeInterval(300),
            calendar: calendar)
        XCTAssertEqual(history.growth?["a"]?.added, [18_000, 18_000, 18_000])
        history.record(
            snapshots: [snapshot(tokens: 42_000)], states: ["a": note(turns: 5)], now: now.addingTimeInterval(360),
            calendar: calendar)
        XCTAssertEqual(history.growth?["a"]?.added, [18_000, 18_000, 18_000, 12_000])
    }

    func testTurnsSeenTogetherShareWhatTheyAddedAndOnlyTheLatestAreKept() {
        var history = History()
        history.record(snapshots: [snapshot(tokens: 100_000)], states: ["a": note(turns: 0)], now: now, calendar: calendar)
        // Two turns finished between two looks: 36k is 18k each.
        history.record(
            snapshots: [snapshot(tokens: 136_000)], states: ["a": note(turns: 2)], now: now.addingTimeInterval(60),
            calendar: calendar)
        XCTAssertEqual(history.growth?["a"]?.added, [18_000, 18_000])
        for turn in 3...14 {
            history.record(
                snapshots: [snapshot(tokens: 136_000 + Double(turn - 2) * 1000)], states: ["a": note(turns: turn)],
                now: now.addingTimeInterval(Double(turn) * 60), calendar: calendar)
        }
        XCTAssertEqual(history.growth?["a"]?.added.count, History.growthMemory)
        XCTAssertEqual(history.growth?["a"]?.added.first, 1000)
        // A session gone from the list takes its growth with it.
        history.record(snapshots: [], states: [:], now: now.addingTimeInterval(1000), calendar: calendar)
        XCTAssertNil(history.growth)
    }

    func testHistoryWrittenBeforeGrowthWasKeptStillReads() throws {
        let old = #"{"v":1,"samples":{},"since":1791700000,"days":{},"sessions":{}}"#
        let history = try JSONDecoder().decode(History.self, from: Data(old.utf8))
        XCTAssertNil(history.growth)
        XCTAssertNil(history.turnsUntilCompaction(of: "a", tokens: 1, compactAt: 2))
    }

    // MARK: What the card and the notification say

    func testTheCardSaysItOnlyOnceCompactionIsNear() {
        var view = Summary.view(of: snapshot(tokens: 250_000), at: at)
        XCTAssertNil(view.turnsToCompactLine(.of(.en)))
        view.turnsToCompact = 40
        XCTAssertNil(view.turnsToCompactLine(.of(.en)))
        view.turnsToCompact = 15
        XCTAssertEqual(view.turnsToCompactLine(.of(.en)), "Turns until auto-compact: about 15")
        XCTAssertFalse(view.isCompactionNear)
        view.turnsToCompact = 3
        XCTAssertEqual(view.turnsToCompactLine(.of(.zhHans)), "距自动压缩约还有 3 轮")
        XCTAssertTrue(view.isCompactionNear)

        var summary = Summary(snapshots: [snapshot(tokens: 250_000)], now: now)
        summary.setForecast(from: history(after: [196_000, 214_000, 232_000, 250_000]))
        XCTAssertEqual(summary.current?.turnsToCompact, 6)
    }

    func testCompactionComingNearIsAnnouncedOnceUntilItIsFarAgain() {
        var ledger = AlertLedger()
        func due(_ turns: Int?, cache: Bool = true) -> [Alert] {
            var view = Summary.view(of: snapshot(tokens: 250_000), at: at)
            view.turnsToCompact = turns
            return Alerts.due(
                sessions: [view], limits: [:], now: now, lead: 600, cache: cache, quota: true, ledger: &ledger)
        }
        XCTAssertEqual(due(8), [])
        let first = due(3)
        guard case .compactionNear(let id, _, let turns) = first.first else { return XCTFail("\(first)") }
        XCTAssertEqual(id, "a")
        XCTAssertEqual(turns, 3)
        XCTAssertEqual(first[0].sessionID, "a")
        XCTAssertEqual(first[0].body(.of(.en)), "Turns until auto-compact: about 3")
        XCTAssertTrue(first[0].title(.of(.en)).hasPrefix("a-app: "))
        // Still near, or unknown for a moment: not said again.
        XCTAssertEqual(due(2), [])
        XCTAssertEqual(due(nil), [])
        XCTAssertEqual(due(1), [])
        // Compacted, and near once more.
        XCTAssertEqual(due(30), [])
        XCTAssertEqual(due(3).count, 1)
        // With the cache alerts off nothing is said, and nothing is marked as said.
        ledger = AlertLedger()
        XCTAssertEqual(due(2, cache: false), [])
        XCTAssertNil(ledger.near)
    }

    func testALedgerWrittenBeforeThisStillReads() throws {
        let ledger = try JSONDecoder().decode(AlertLedger.self, from: Data(#"{"cache":{},"quota":{},"windows":{}}"#.utf8))
        XCTAssertNil(ledger.near)
    }

    // MARK: The context drawn as a way to go

    func testTheRunwayEndsWhereAutomaticCompactionHappens() throws {
        var view = try XCTUnwrap(Summary(snapshots: [snapshot(tokens: 90_000)], now: now).current)
        view.turnsToCompact = 6
        let runway = view.runway
        XCTAssertTrue(runway.endsAtCompaction)
        XCTAssertEqual(runway.end, 360_000)
        XCTAssertEqual(runway.fraction, 0.25, accuracy: 0.0001)
        // Six turns left: five marks between here and the end, the sixth being the end.
        XCTAssertEqual(runway.ticks.count, 5)
        XCTAssertEqual(runway.ticks[0], 0.375, accuracy: 0.0001)
        XCTAssertEqual(Strings.of(.en).autoCompactAt, "Auto-compact at %@")
    }

    func testTheRunwayEndsAtTheWindowWhereNoCompactionPointIsTold() throws {
        var view = try XCTUnwrap(Summary(snapshots: [snapshot(tokens: 100_000, compactAt: nil)], now: now).current)
        view.turnsToCompact = 6
        XCTAssertFalse(view.runway.endsAtCompaction)
        XCTAssertEqual(view.runway.end, 400_000)
        XCTAssertEqual(view.runway.fraction, 0.25, accuracy: 0.0001)
        XCTAssertTrue(view.runway.ticks.isEmpty)
    }
}
