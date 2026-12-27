import Foundation

/// Where a limit's present rate of use leads.
public enum Pace: Equatable {
    /// The limit is reached at this moment, before the window resets.
    case hits(at: Date)
    /// What is left outlasts the window.
    case lasts
}

/// A week of what the cache cost, added up from the days the app saw.
public struct Week: Equatable {
    public var coldStarts = 0
    public var coldTokens: Double = 0
    public var rebuilds = 0
    public var rebuildTokens: Double = 0
    /// Compactions, and what they took off the contexts they ran on, in tokens.
    public var compacts = 0
    public var compactSaved: Double = 0
    /// Points of the 5-hour limit used by the sessions on this Mac, and by anything else
    /// on the account (Duet, the web, other devices). The split is an estimate.
    public var limitHere: Double = 0
    public var limitElsewhere: Double = 0
    /// Points of the 5-hour limit by project, the largest first. An estimate.
    public var limitProjects: [(name: String, points: Double)] = []
    /// Cache misses inside the cache's lifetime that Claude Code gave no cause for, and what they rewrote.
    public var surprises = 0
    public var surpriseTokens: Double = 0
    /// `version|times` when the newest Claude Code version makes turns grow faster; nil otherwise.
    public var versionGrowth: String?
    /// Those misses as plain text, for the button that copies them.
    public var surpriseReport = ""
    /// The mean of the sessions' cache hit rates, 0 to 100; nil with none on record.
    public var hit: Int?
    /// Tokens written again on each of the seven days, oldest first, today last.
    public var daily: [Double] = Array(repeating: 0, count: 7)
    /// The projects that cost the most, at API list prices, dearest first.
    public var projects: [(name: String, usd: Double)] = []
    /// What all the week's sessions cost at API list prices, every project together.
    public var usd: Double = 0

    public init() {}

    public var isEmpty: Bool {
        coldStarts == 0 && rebuilds == 0 && compacts == 0 && hit == nil && projects.isEmpty
    }

    public static func == (left: Week, right: Week) -> Bool {
        left.coldStarts == right.coldStarts && left.coldTokens == right.coldTokens
            && left.rebuilds == right.rebuilds && left.rebuildTokens == right.rebuildTokens
            && left.compacts == right.compacts && left.compactSaved == right.compactSaved
            && left.limitHere == right.limitHere && left.limitElsewhere == right.limitElsewhere
            && left.hit == right.hit && left.daily == right.daily
            && left.surprises == right.surprises && left.versionGrowth == right.versionGrowth
            && left.limitProjects.map(\.name) == right.limitProjects.map(\.name)
            && left.limitProjects.map(\.points) == right.limitProjects.map(\.points)
            && left.projects.map(\.name) == right.projects.map(\.name)
            && left.projects.map(\.usd) == right.projects.map(\.usd)
    }
}

/// What the app keeps from one day to the next: readings of the limits, to tell the pace,
/// and each day's totals, for the weekly ledger. Sums and counts only; never what was said
/// in a session. It stays on this Mac, in `history.json`, for thirty days.
public struct History: Codable, Equatable {
    public struct Sample: Codable, Equatable {
        public var at: Double
        public var used: Double
        public var resetsAt: Double
    }

    public struct Day: Codable, Equatable {
        /// Times a session's cache was seen cold and then in use again, and what that rewrote.
        public var coldStarts = 0
        public var coldTokens: Double = 0
        /// Cache misses Claude Code counted, and what they wrote again.
        public var rebuilds = 0
        public var rebuildTokens: Double = 0
        /// Each session's average cache hit rate, as last seen that day.
        public var hits: [String: Int] = [:]
        /// Cost by project folder, in US dollars at API list prices.
        public var projects: [String: Double] = [:]
        /// Compactions seen, and the tokens they took off the context. Optional: a file
        /// written before these were kept has neither.
        public var compacts: Int? = nil
        public var compactSaved: Double? = nil
        /// Points of the 5-hour limit used here and elsewhere on the account; nil from before these were kept.
        public var limitHere: Double? = nil
        public var limitElsewhere: Double? = nil
        /// Points of the 5-hour limit by project folder; nil from before this was kept.
        public var limitProjects: [String: Double]? = nil
    }

    /// What a session's turns have taken of the 5-hour limit lately: percent, over turns.
    public struct Burn: Codable, Equatable {
        public var percent: Double = 0
        public var turns: Double = 0
    }

    /// How a session's context has been growing: its size as its last turn ended, and what
    /// each of the latest turns added.
    public struct Growth: Codable, Equatable {
        public var tokens: Double
        public var added: [Double] = []
    }

    /// A session's counters as last seen, to tell what a later look adds.
    public struct Seen: Codable, Equatable {
        public var misses: Int
        public var missTokens: Double
        public var cost: Double
        public var expiresAt: Double?
        public var coldTokens: Double
        public var wasCold: Bool
        /// When the session's last compaction counted was, and its turn count as last seen.
        public var compactAt: Double? = nil
        public var turns: Int? = nil
    }

    public static let retention: TimeInterval = 30 * 86400
    /// A reading is kept when it moved, or this long after the last one kept.
    public static let sampleEvery: TimeInterval = 300
    /// How far back the pace looks, by window.
    public static let lookback: [String: TimeInterval] = ["five_hour": 1800, "seven_day": 86400]
    /// Less than this much to go by says nothing about the pace.
    public static let minimumSpan: TimeInterval = 600
    /// A session first seen this long after it last did something is not counted from the start.
    static let freshness: TimeInterval = 300
    /// A turn's share of the 5-hour limit is said from this many turns on.
    public static let minimumTurns: Double = 3
    /// Past this many turns the tally is halved, so the figure follows the session as it grows.
    static let turnMemory: Double = 20

    public var v = 1
    public var samples: [String: [Sample]] = [:]
    public var days: [String: Day] = [:]
    public var sessions: [String: Seen] = [:]
    /// When the ledger began counting; nil until its first look at the sessions.
    public var since: Double?
    /// By session: what its turns have taken of the 5-hour limit.
    public var burn: [String: Burn]?
    /// The 5-hour reading as last looked at, to tell what was used since.
    public var lastFiveHour: Sample?
    /// When the sessions here last went quiet, and how long the quiet lasted before the one now at work began.
    public var quietSince: Double?
    public var quietGap: Double?
    /// Sessions quiet for this long: the limit's next jump may hold use from elsewhere.
    public static let quietSpell: TimeInterval = 600
    /// By session: its project and its cost over the last hour. See `History+Usage.swift` for these three.
    public var spend: [String: Spend]?
    public var surprises: [Surprise]?
    /// By Claude Code version: what its latest turns added to the context.
    public var versions: [String: [Double]]?
    /// By session: how its context has been growing, to tell how many turns automatic compaction is away.
    public var growth: [String: Growth]?
    /// How many turns' growth is remembered, and the fewest a forecast is made from.
    public static let growthMemory = 10
    public static let growthMinimum = 3

    public init() {}

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    // MARK: Pace

    /// Takes in the limits as they read now. Readings of a window that has since reset go.
    public mutating func sample(limits: [String: LimitView], now: Date) {
        let at = now.timeIntervalSince1970
        for (kind, limit) in limits {
            guard let resetsAt = limit.resetsAt else { continue }
            var kept = (samples[kind] ?? []).filter { abs($0.resetsAt - resetsAt) < 120 }
            if let last = kept.last, last.used == limit.used, at - last.at < History.sampleEvery {
                samples[kind] = kept
                continue
            }
            kept.append(Sample(at: at, used: limit.used, resetsAt: resetsAt))
            samples[kind] = Array(kept.suffix(600))
        }
    }

    /// Where the rate of use over the window's recent past leads; nil with too little to
    /// go by, or when nothing was used in that time.
    public func pace(_ kind: String, limit: LimitView, now: Date) -> Pace? {
        let at = now.timeIntervalSince1970
        guard let resetsAt = limit.resetsAt, let lookback = History.lookback[kind] else { return nil }
        let window = (samples[kind] ?? []).filter { abs($0.resetsAt - resetsAt) < 120 && at - $0.at <= lookback }
        guard let first = window.first, at - first.at >= History.minimumSpan else { return nil }
        let rate = (limit.used - first.used) / (at - first.at)
        guard rate > 0 else { return nil }
        let reachesAt = at + (100 - limit.used) / rate
        return reachesAt < resetsAt ? .hits(at: Date(timeIntervalSince1970: reachesAt)) : .lasts
    }

    // MARK: Ledger

    /// Adds what the sessions did since the last look to today's totals.
    ///
    /// `states` are the plugin's notes: they say when a session was compacted and how many
    /// turns it has finished. `fiveHour` is the 5-hour limit as it reads now; what it grew by
    /// since the last look goes to the one session that was at work in between, and to none
    /// when more than one was.
    public mutating func record(
        snapshots: [Snapshot], states: [String: SessionState] = [:], fiveHour: LimitView? = nil, now: Date,
        calendar: Calendar = .current
    ) {
        let at = now.timeIntervalSince1970
        let key = History.dayKey(now, calendar: calendar)
        var day = days[key] ?? Day()
        // On the first look every session was running before the count began.
        let isFirstRecord = since == nil
        since = since ?? at
        // What the 5-hour limit grew by since the last look, within one window.
        var used: Double = 0
        if let fiveHour, let resetsAt = fiveHour.resetsAt {
            if let last = lastFiveHour, abs(last.resetsAt - resetsAt) < 120 { used = max(0, fiveHour.used - last.used) }
            lastFiveHour = Sample(at: at, used: fiveHour.used, resetsAt: resetsAt)
        }
        var atWork: [String] = []
        var finishedBy: [String: Int] = [:]
        var burn = self.burn ?? [:]
        var growth = self.growth ?? [:]
        var spent: [String: Double] = [:]
        var folders: [String: String] = [:]

        for snapshot in snapshots {
            let id = snapshot.sessionID
            let state = states[id]
            let misses = snapshot.cache.misses ?? 0
            let missTokens = snapshot.cache.missRecacheTokens ?? 0
            let cost = snapshot.costUSD ?? 0
            let coldTokens = snapshot.cache.recacheTokens ?? snapshot.context.tokens
            // A read that kept the cache warm moved its end: the plugin says so, the snapshot does not.
            let expires = snapshot.expiry(with: state)
            let isCold = !snapshot.cache.active && (expires.map { $0 <= at } ?? false)
            let folder = snapshot.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""

            // A session met for the first time long after it went quiet is history already
            // made: it is counted from here on, not from its start.
            let isFresh = !isFirstRecord && at - snapshot.updatedAt <= History.freshness
            let before = sessions[id] ?? Seen(
                misses: isFresh ? 0 : misses, missTokens: isFresh ? 0 : missTokens, cost: isFresh ? 0 : cost,
                expiresAt: expires, coldTokens: coldTokens, wasCold: isCold,
                // A compaction from before the session was first seen is history already made.
                compactAt: state?.compact.flatMap { isFirstRecord || at - $0.at > History.freshness ? $0.at : nil },
                turns: state?.turns)

            // Counted once its size afterwards is known; until then it waits.
            var compactAt = before.compactAt
            if let compact = state?.compact, compact.at != before.compactAt, let after = compact.after {
                day.compacts = (day.compacts ?? 0) + 1
                day.compactSaved = (day.compactSaved ?? 0) + max(0, (compact.before ?? after) - after)
                compactAt = compact.at
            }
            // A count that went down is a plugin that loaded again: it starts over, uncounted.
            let finished = max(0, (state?.turns ?? 0) - (before.turns ?? state?.turns ?? 0))
            if finished > 0 { burn[id, default: Burn()].turns += Double(finished) }
            finishedBy[id] = finished
            if finished > 0 || growth[id] == nil {
                noteGrowth(on: snapshot.claudeCode, from: growth[id], to: snapshot.context.tokens, over: finished)
                growth[id] = History.grown(growth[id], to: snapshot.context.tokens, over: finished)
            }
            folders[id] = folder
            spent[id] = max(0, cost - before.cost)
            mark(id, folder: folder, cost: cost, at: at)
            let isRunning = state?.state == SessionState.running
                && at - max(snapshot.updatedAt, state?.at ?? 0) <= Summary.runningGrace
            if isRunning || snapshot.cache.active && isFresh || finished > 0 || cost > before.cost { atWork.append(id) }

            if misses > before.misses {
                day.rebuilds += misses - before.misses
                day.rebuildTokens += max(0, missTokens - before.missTokens)
                noteSurprise(snapshot, before: before, folder: folder, at: at)
            }
            if cost > before.cost, !folder.isEmpty {
                day.projects[folder, default: 0] += cost - before.cost
            }
            // Cold when last looked at, and running on a later expiry now: it was started cold.
            if before.wasCold, let expiresAt = expires, expiresAt > (before.expiresAt ?? 0), expiresAt > at {
                day.coldStarts += 1
                day.coldTokens += before.coldTokens
            }
            if let hit = snapshot.cache.avgHit, at - snapshot.updatedAt <= 86400 {
                day.hits[id] = hit
            }
            sessions[id] = Seen(
                misses: misses, missTokens: missTokens, cost: cost, expiresAt: expires,
                coldTokens: coldTokens, wasCold: isCold, compactAt: compactAt, turns: state?.turns)
        }
        // Where the limit's growth came from. A reading only arrives with a response to a
        // session here, so what Duet, the web or another device used shows up in the first
        // reading after a quiet spell: what that one exceeds the session's usual turn by is
        // taken to be theirs. With no usual turn to go by, it all counts as this Mac's.
        if atWork.isEmpty {
            quietSince = quietSince ?? at
        } else if let began = quietSince {
            quietGap = at - began
            quietSince = nil
        }
        if used > 0, !isFirstRecord {
            var elsewhere: Double = 0
            if atWork.isEmpty {
                elsewhere = used
            } else if atWork.count == 1, let gap = quietGap, gap >= History.quietSpell, let share = turnShare(of: atWork[0]) {
                elsewhere = max(0, used - share * Double(max(1, finishedBy[atWork[0]] ?? 1)))
            }
            day.limitHere = (day.limitHere ?? 0) + used - elsewhere
            day.limitElsewhere = (day.limitElsewhere ?? 0) + elsewhere
            History.attribute(used - elsewhere, among: atWork, spent: spent, folders: folders, to: &day)
            quietGap = nil
        }
        if day != Day() { days[key] = day }

        if used > 0, atWork.count == 1, !isFirstRecord { burn[atWork[0], default: Burn()].percent += used }
        for (id, tally) in burn where tally.turns >= History.turnMemory {
            burn[id] = Burn(percent: tally.percent / 2, turns: tally.turns / 2)
        }

        // Sessions whose snapshot is gone, and days past keeping.
        let listed = Set(snapshots.map(\.sessionID))
        sessions = sessions.filter { listed.contains($0.key) }
        burn = burn.filter { listed.contains($0.key) }
        self.burn = burn.isEmpty ? nil : burn
        growth = growth.filter { listed.contains($0.key) }
        self.growth = growth.isEmpty ? nil : growth
        tidyUsage(listed: listed, at: at)
        let oldest = History.dayKey(now.addingTimeInterval(-History.retention), calendar: calendar)
        days = days.filter { $0.key >= oldest }
    }

    /// A session's growth with the turns just finished counted in. A context that shrank was
    /// compacted or cleared: nothing is added for that, and growth is measured from the new size.
    /// Example: 200k → 236k over 2 turns adds 18k twice.
    static func grown(_ before: Growth?, to tokens: Double, over finished: Int) -> Growth {
        guard var growth = before, finished > 0 else { return Growth(tokens: tokens, added: before?.added ?? []) }
        let each = (tokens - growth.tokens) / Double(finished)
        if each > 0 {
            growth.added.append(contentsOf: Array(repeating: each, count: min(finished, History.growthMemory)))
            growth.added = Array(growth.added.suffix(History.growthMemory))
        }
        growth.tokens = tokens
        return growth
    }

    /// About how many more turns fit before automatic compaction starts, going by what the
    /// session's latest turns added (their median, so one large read does not decide it).
    /// Nil without a known starting point or with too few turns to go by.
    /// Example: 250k now, compaction at 360k, turns adding about 18k → 6.
    public func turnsUntilCompaction(of sessionID: String, tokens: Double, compactAt: Double?) -> Int? {
        guard let compactAt, compactAt > 0, let added = growth?[sessionID]?.added.sorted(),
              added.count >= History.growthMinimum
        else { return nil }
        let middle = added.count / 2
        let median = added.count % 2 == 1 ? added[middle] : (added[middle - 1] + added[middle]) / 2
        guard median > 0 else { return nil }
        return max(0, Format.whole(((compactAt - tokens) / median).rounded(.down)))
    }

    /// The seven days ending today.
    public func week(now: Date, calendar: Calendar = .current) -> Week {
        var week = Week()
        var hits: [Int] = []
        var projects: [String: Double] = [:]
        for back in 0..<7 {
            let date = calendar.date(byAdding: .day, value: -back, to: now) ?? now
            guard let day = days[History.dayKey(date, calendar: calendar)] else { continue }
            week.coldStarts += day.coldStarts
            week.coldTokens += day.coldTokens
            week.rebuilds += day.rebuilds
            week.rebuildTokens += day.rebuildTokens
            week.compacts += day.compacts ?? 0
            week.compactSaved += day.compactSaved ?? 0
            week.limitHere += day.limitHere ?? 0
            week.limitElsewhere += day.limitElsewhere ?? 0
            week.daily[6 - back] = day.coldTokens + day.rebuildTokens
            hits += day.hits.values
            for (name, usd) in day.projects { projects[name, default: 0] += usd }
        }
        week.hit = hits.isEmpty ? nil : Int((Double(hits.reduce(0, +)) / Double(hits.count)).rounded())
        week.usd = projects.values.reduce(0, +)
        week.projects = projects.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(3).map { (name: $0.key, usd: $0.value) }
        addUsage(to: &week, now: now, calendar: calendar)
        return week
    }
}

extension History {
    /// What a turn of this session has been taking of the 5-hour limit, in percent; nil
    /// until enough turns have been seen, or when none of the limit's growth was its own.
    public func turnShare(of sessionID: String) -> Double? {
        guard let tally = burn?[sessionID], tally.turns >= History.minimumTurns, tally.percent > 0 else { return nil }
        return tally.percent / tally.turns
    }
}

public enum HistoryStore {
    public static var defaultURL: URL {
        if let override = ProcessInfo.processInfo.environment["CACHECUE_HISTORY"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/CacheCue/history.json")
    }

    /// The history on disk; an empty one when there is none, or it does not read.
    public static func load(from url: URL) -> History {
        guard let data = try? Data(contentsOf: url), let history = try? JSONDecoder().decode(History.self, from: data),
              history.v == 1
        else { return History() }
        return history
    }

    public static func save(_ history: History, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(history).write(to: url, options: .atomic)
    }
}
