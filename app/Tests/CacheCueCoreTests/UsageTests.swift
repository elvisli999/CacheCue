import XCTest

@testable import CacheCueCore

final class UsageTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_791_750_000)
    var at: Double { now.timeIntervalSince1970 }
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func snapshot(
        _ id: String, cost: Double, tokens: Double = 100_000, misses: Int? = nil, missTokens: Double? = nil,
        causes: [String]? = nil, expiresIn: Double = 3000, version: String? = "2.1.358", at moment: Date? = nil
    ) -> Snapshot {
        let time = (moment ?? now).timeIntervalSince1970
        var snapshot = Snapshot(
            v: 1, source: "terminal", sessionID: id, cwd: "/Users/t/Code/\(id)-app",
            cache: .init(
                turnHit: 90, avgHit: 90, expiresAt: time + expiresIn, active: false, ttl: 3600, misses: misses,
                missRecacheTokens: missTokens, lastMissCauses: causes),
            limits: [:], limitsAt: nil,
            context: .init(tokens: tokens, output: 0, window: 1_000_000, percent: nil),
            costUSD: cost, updatedAt: time - 2)
        snapshot.claudeCode = version
        return snapshot
    }

    func limit(_ used: Double, label: String = "5h", resetsIn: Double = 7200) -> LimitView {
        LimitView(label: label, percent: Int(used.rounded()), used: used, bar: "", reset: nil, resetsIn: resetsIn, level: .ok, resetsAt: at + resetsIn)
    }

    func note(_ id: String, turns: Int, agents: Int? = nil) -> SessionState {
        var state = SessionState(sessionID: id, state: SessionState.idle, at: at - 5, turns: turns)
        state.agents = agents
        return state
    }

    // MARK: Which project used the limit

    func testWhatTheLimitGrewByIsSharedByWhatEachSessionSpent() {
        var history = History()
        history.record(snapshots: [snapshot("a", cost: 1), snapshot("b", cost: 1)], fiveHour: limit(10), now: now, calendar: calendar)
        // 8 points while `a` spent $3 and `b` $1.
        let later = now.addingTimeInterval(60)
        history.record(
            snapshots: [snapshot("a", cost: 4, at: later), snapshot("b", cost: 2, at: later)], fiveHour: limit(18), now: later,
            calendar: calendar)
        let week = history.week(now: later, calendar: calendar)
        XCTAssertEqual(week.limitProjects.map(\.name), ["a-app", "b-app"])
        XCTAssertEqual(week.limitProjects[0].points, 6, accuracy: 0.001)
        XCTAssertEqual(week.limitProjects[1].points, 2, accuracy: 0.001)
        XCTAssertEqual(week.limitProjectsLine, "a-app 75% · b-app 25%")
        // Growth with nobody at work was used elsewhere, and goes to no project.
        let quiet = later.addingTimeInterval(900)
        history.record(
            snapshots: [snapshot("a", cost: 4, at: later), snapshot("b", cost: 2, at: later)], fiveHour: limit(30), now: quiet,
            calendar: calendar)
        XCTAssertEqual(history.week(now: quiet, calendar: calendar).limitProjects.map(\.points).reduce(0, +), 8, accuracy: 0.001)
    }

    func testTooLittleUsageIsNotSplit() {
        var week = Week()
        week.limitProjects = [(name: "a-app", points: 3)]
        XCTAssertNil(week.limitProjectsLine)
    }

    // MARK: The weekly limit going fast

    func testTheHoursRiseComesFromReadingsOfOneWindow() {
        var history = History()
        func read(_ used: Double, minutesAgo: Double, resetsIn: Double = 400_000) {
            let moment = now.addingTimeInterval(-minutesAgo * 60)
            var weekly = limit(used, label: "7d")
            weekly.resetsAt = at + resetsIn
            history.sample(limits: ["seven_day": weekly], now: moment)
        }
        XCTAssertNil(history.weeklyRise(now: now))
        read(40, minutesAgo: 120)
        read(41, minutesAgo: 50)
        read(47, minutesAgo: 1)
        // The reading two hours old is outside the hour.
        XCTAssertEqual(history.weeklyRise(now: now), 6)
        // A new window starts from its own first reading.
        read(2, minutesAgo: 0.5, resetsIn: 600_000)
        XCTAssertNil(history.weeklyRise(now: now))
    }

    func testTheProjectThatSpentMostInTheHourIsNamed() {
        var history = History()
        let before = now.addingTimeInterval(-1800)
        history.record(snapshots: [snapshot("a", cost: 10, at: before), snapshot("b", cost: 1, at: before)], now: before, calendar: calendar)
        history.record(snapshots: [snapshot("a", cost: 11), snapshot("b", cost: 9)], now: now, calendar: calendar)
        XCTAssertEqual(history.topSpender(sessions: [snapshot("a", cost: 11), snapshot("b", cost: 9)], now: now), "b-app")
        XCTAssertNil(History().topSpender(sessions: [snapshot("a", cost: 11)], now: now))
    }

    func testAFastWeekAndABusyTurnAreAnnouncedOnce() {
        var ledger = AlertLedger()
        func due(_ rise: Double?, agents: Int? = nil, quota: Bool = true) -> [Alert] {
            var view = Summary.view(of: snapshot("a", cost: 1), at: at, state: note("a", turns: 1, agents: agents))
            view.agentsThisTurn = agents
            return Alerts.usageDue(rise: rise, spender: "a-app", sessions: [view], quota: quota, ledger: &ledger)
        }
        XCTAssertEqual(due(4), [])
        let first = due(6)
        XCTAssertEqual(first, [.burning(percent: 6, project: "a-app")])
        XCTAssertEqual(first[0].title(.of(.en)), "Weekly limit: 6% used in the last hour")
        XCTAssertEqual(first[0].body(.of(.en)), "Mostly a-app.")
        XCTAssertEqual(due(8), [])
        XCTAssertEqual(due(3), [])
        XCTAssertEqual(due(1), [])
        XCTAssertEqual(due(5).count, 1)

        // Subagents: said at ten, again at twice that, and anew in the next turn.
        XCTAssertEqual(due(nil, agents: 9), [])
        let busy = due(nil, agents: 10)
        XCTAssertEqual(busy, [.manyAgents(sessionID: "a", name: "a-app", count: 10)])
        XCTAssertEqual(busy[0].body(.of(.en)), "Subagents started this turn: 10")
        XCTAssertEqual(busy[0].sessionID, "a")
        XCTAssertEqual(due(nil, agents: 15), [])
        XCTAssertEqual(due(nil, agents: 20).count, 1)
        XCTAssertEqual(due(nil, agents: nil), [])
        XCTAssertEqual(due(nil, agents: 12).count, 1)
        // With the switch off nothing is said or marked.
        ledger = AlertLedger()
        XCTAssertEqual(due(9, agents: 30, quota: false), [])
        XCTAssertNil(ledger.burning)
        XCTAssertNil(ledger.agents)
    }

    func testTheCardSaysABusyTurn() {
        var view = Summary.view(of: snapshot("a", cost: 1), at: at, state: note("a", turns: 1, agents: 4))
        XCTAssertEqual(view.agentsThisTurn, 4)
        XCTAssertNil(view.agentsLine(.of(.en)))
        view.agentsThisTurn = 7
        XCTAssertEqual(view.agentsLine(.of(.zhHans)), "这一轮启动的子代理:7")
    }

    // MARK: Misses nothing explains

    func testAMissInsideTheLifetimeWithNoCauseIsASurprise() {
        var history = History()
        func look(_ misses: Int, tokens: Double, causes: [String]? = nil, expiresIn: Double = 3000, version: String? = "2.1.358", after: Double) {
            let moment = now.addingTimeInterval(after)
            history.record(
                snapshots: [snapshot("a", cost: 1, misses: misses, missTokens: tokens, causes: causes, expiresIn: expiresIn, version: version, at: moment)],
                now: moment, calendar: calendar)
        }
        look(0, tokens: 0, after: 0)
        look(1, tokens: 180_000, after: 60)
        XCTAssertEqual(history.surprises?.count, 1)
        XCTAssertEqual(history.surprises?[0].tokens, 180_000)
        XCTAssertEqual(history.surprises?[0].project, "a-app")
        XCTAssertEqual(history.surprises?[0].version, "2.1.358")
        // One with a cause is explained.
        look(2, tokens: 200_000, causes: ["tools_changed"], after: 120)
        XCTAssertEqual(history.surprises?.count, 1)
        // One after the cache had run out is the cache running out.
        look(2, tokens: 200_000, expiresIn: 30, after: 180)
        look(3, tokens: 400_000, after: 400)
        XCTAssertEqual(history.surprises?.count, 1)
        // A version that gives no causes, or none known, says nothing either way.
        look(4, tokens: 500_000, version: "2.1.250", after: 460)
        look(5, tokens: 600_000, version: nil, after: 520)
        XCTAssertEqual(history.surprises?.count, 1)

        let week = history.week(now: now.addingTimeInterval(600), calendar: calendar)
        XCTAssertEqual(week.surprises, 1)
        XCTAssertEqual(week.surpriseLine(.of(.en)), "Unexplained cache breaks: 1 · 180.0k tokens rewritten")
        XCTAssertTrue(week.surpriseReport.contains("Claude Code 2.1.358  rewrote 180000 tokens  (project: a-app)"))
        XCTAssertNil(Week().surpriseLine(.of(.en)))
    }

    // MARK: A version that makes turns grow faster

    func testVersionsCompareNumberByNumber() {
        XCTAssertTrue(History.isVersion("2.1.300", atLeast: "2.1.260"))
        XCTAssertFalse(History.isVersion("2.1.99", atLeast: "2.1.260"))
        XCTAssertTrue(History.isVersion("2.2", atLeast: "2.1.999"))
        XCTAssertTrue(History.isVersion("2.1.260", atLeast: "2.1.260"))
    }

    func testANewerVersionWhoseTurnsAddHalfAgainAsMuchIsSaid() {
        var history = History()
        history.versions = ["2.1.350": Array(repeating: 10_000, count: 30), "2.1.360": Array(repeating: 24_000, count: 29)]
        XCTAssertNil(history.versionGrowth)
        history.versions?["2.1.360"]?.append(24_000)
        XCTAssertEqual(history.versionGrowth?.version, "2.1.360")
        XCTAssertEqual(history.versionGrowth?.times ?? 0, 2.4, accuracy: 0.001)
        XCTAssertEqual(history.week(now: now, calendar: calendar).versionGrowthLine(.of(.en)), "Since 2.1.360, each turn adds 2.4× more context")
        history.versions?["2.1.360"] = Array(repeating: 12_000, count: 30)
        XCTAssertNil(history.versionGrowth)
    }

    func testTurnsAreRememberedUnderTheVersionTheyRanOn() {
        var history = History()
        for (turn, version) in ["2.1.350", "2.1.350", "2.1.360", "2.1.360", "2.1.361", "2.1.362"].enumerated() {
            let moment = now.addingTimeInterval(Double(turn) * 60)
            history.record(
                snapshots: [snapshot("a", cost: 1, tokens: 100_000 + Double(turn) * 5000, version: version, at: moment)],
                states: ["a": note("a", turns: turn)], now: moment, calendar: calendar)
        }
        // Only the three newest versions are kept.
        XCTAssertEqual(Set((history.versions ?? [:]).keys), ["2.1.360", "2.1.361", "2.1.362"])
        XCTAssertEqual(history.versions?["2.1.360"], [5000, 5000])
    }

    func testOlderFilesStillRead() throws {
        let state = try JSONDecoder().decode(
            SessionState.self, from: Data(#"{"session_id":"a","state":"idle","at":5,"seen":9,"agents":3}"#.utf8))
        XCTAssertEqual(state.seen, 9)
        XCTAssertEqual(state.agents, 3)
        let history = try JSONDecoder().decode(History.self, from: Data(#"{"v":1,"samples":{},"days":{},"sessions":{}}"#.utf8))
        XCTAssertNil(history.spend)
        XCTAssertNil(history.surprises)
        XCTAssertNil(history.versions)
    }
}
