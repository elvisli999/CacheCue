import Foundation

/// Where the limits went and what broke the cache: the parts of the ledger that say which
/// project used the 5-hour limit, how fast the weekly one is going, which cache misses
/// nothing explains, and whether a Claude Code version made turns grow faster.
extension History {
    /// A session's cost at a moment, to tell what it spent in the hour since.
    public struct Mark: Codable, Equatable {
        public var at: Double
        public var cost: Double
    }

    /// A session's project and its cost over the last hour or so.
    public struct Spend: Codable, Equatable {
        public var folder: String
        public var marks: [Mark] = []
    }

    /// A cache miss inside the cache's lifetime that Claude Code gave no cause for.
    public struct Surprise: Codable, Equatable {
        public var at: Double
        public var project: String
        /// Tokens the miss wrote again.
        public var tokens: Double
        /// The Claude Code version it happened on.
        public var version: String
    }

    /// Points of the weekly limit in an hour from which that is worth a notification, and
    /// below which a later rise is news again.
    public static let burnAlert: Double = 5
    public static let burnCalm: Double = 2
    /// A mark is kept this often, and for this long.
    static let markEvery: TimeInterval = 300
    static let markKept: TimeInterval = 3900
    public static let surprisesKept = 40
    /// Claude Code says why a cache miss happened from this version on.
    static let causesSince = "2.1.260"
    /// Turns remembered per Claude Code version, versions remembered, and what a comparison needs.
    static let versionMemory = 60
    static let versionsKept = 3
    public static let versionMinimum = 30
    public static let versionRise = 1.5

    // MARK: Which project used the limit

    /// Shares `points` of the 5-hour limit among the sessions at work, by what each spent
    /// since the last look; equally when no cost moved. Example: 6 points, `a` spent $3 and
    /// `b` $1 → 4.5 to a's project, 1.5 to b's.
    static func attribute(_ points: Double, among atWork: [String], spent: [String: Double], folders: [String: String], to day: inout Day) {
        let working = atWork.filter { !(folders[$0] ?? "").isEmpty }
        guard points > 0, !working.isEmpty else { return }
        let total = working.reduce(0) { $0 + (spent[$1] ?? 0) }
        var projects = day.limitProjects ?? [:]
        for id in working {
            let share = total > 0 ? (spent[id] ?? 0) / total : 1 / Double(working.count)
            if share > 0 { projects[folders[id] ?? "", default: 0] += points * share }
        }
        day.limitProjects = projects
    }

    // MARK: How fast the weekly limit is going

    /// Keeps a session's cost as it stands, at most once every few minutes.
    mutating func mark(_ sessionID: String, folder: String, cost: Double, at: Double) {
        var all = spend ?? [:]
        var kept = all[sessionID] ?? Spend(folder: folder)
        kept.folder = folder
        kept.marks.removeAll { at - $0.at > History.markKept }
        if kept.marks.last.map({ at - $0.at >= History.markEvery }) ?? true {
            kept.marks.append(Mark(at: at, cost: cost))
        }
        all[sessionID] = kept
        spend = all
    }

    /// Points the weekly limit rose by in the last hour, within one window; nil with no
    /// reading that old to compare.
    public func weeklyRise(now: Date) -> Double? {
        let at = now.timeIntervalSince1970
        guard let readings = samples["seven_day"], let last = readings.last, at - last.at <= 3600 else { return nil }
        let hour = readings.filter { abs($0.resetsAt - last.resetsAt) < 120 && at - $0.at <= 3600 }
        guard let first = hour.first, first.at < last.at else { return nil }
        return max(0, last.used - first.used)
    }

    /// The project whose sessions spent the most in the last hour; nil when none spent anything.
    public func topSpender(sessions: [Snapshot], now: Date) -> String? {
        let at = now.timeIntervalSince1970
        var byProject: [String: Double] = [:]
        for snapshot in sessions {
            guard let kept = spend?[snapshot.sessionID], !kept.folder.isEmpty,
                  let first = kept.marks.first(where: { at - $0.at <= 3600 })
            else { continue }
            byProject[kept.folder, default: 0] += max(0, (snapshot.costUSD ?? 0) - first.cost)
        }
        return byProject.filter { $0.value > 0 }.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key
    }

    // MARK: Cache misses nothing explains

    /// Counts a new miss as a surprise when the cache had not run out as last seen and
    /// Claude Code, on a version that gives causes, gave none.
    mutating func noteSurprise(_ snapshot: Snapshot, before: Seen, folder: String, at: Double) {
        guard let version = snapshot.claudeCode, History.isVersion(version, atLeast: History.causesSince),
              (snapshot.cache.lastMissCauses ?? []).isEmpty, let expiresAt = before.expiresAt, expiresAt > at
        else { return }
        let tokens = max(0, (snapshot.cache.missRecacheTokens ?? 0) - before.missTokens)
        var kept = surprises ?? []
        kept.append(Surprise(at: at, project: folder, tokens: tokens, version: version))
        surprises = Array(kept.suffix(History.surprisesKept))
    }

    /// The surprises on record as plain text, to paste into a bug report. English on purpose:
    /// it is written for the Claude Code issue tracker.
    public func surpriseReport(now: Date) -> String {
        let kept = surprises ?? []
        let format = ISO8601DateFormatter()
        var lines = [
            "Cache misses inside the cache's lifetime with no cause given by Claude Code",
            "Recorded by CacheCue from the status line data (cache.misses, cache.expires_at, cache.last_miss_cause).",
            "\(kept.count) in the last 30 days, as of \(format.string(from: now)):", "",
        ]
        for surprise in kept {
            lines.append(
                "- \(format.string(from: Date(timeIntervalSince1970: surprise.at)))  Claude Code \(surprise.version)  "
                    + "rewrote \(Int(surprise.tokens)) tokens  (project: \(surprise.project))")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Whether a version made turns grow faster

    /// Remembers what the turns just finished added to the context, under the Claude Code
    /// version they ran on.
    mutating func noteGrowth(on version: String?, from before: Growth?, to tokens: Double, over finished: Int) {
        guard let version, let before, finished > 0 else { return }
        let each = (tokens - before.tokens) / Double(finished)
        guard each > 0 else { return }
        var all = versions ?? [:]
        all[version] = Array(((all[version] ?? []) + Array(repeating: each, count: min(finished, 10))).suffix(History.versionMemory))
        let newest = all.keys.sorted { History.isVersion($0, atLeast: $1) }.prefix(History.versionsKept)
        versions = all.filter { newest.contains($0.key) }
    }

    /// The newest version and how many times more its turns add than the one before, when
    /// both have enough turns on record and the newer adds at least half again as much.
    public var versionGrowth: (version: String, times: Double)? {
        let known = (versions ?? [:]).keys.sorted { History.isVersion($0, atLeast: $1) }
        guard known.count >= 2, let newer = versions?[known[0]], let older = versions?[known[1]],
              newer.count >= History.versionMinimum, older.count >= History.versionMinimum
        else { return nil }
        let was = History.median(older)
        guard was > 0 else { return nil }
        let times = History.median(newer) / was
        return times >= History.versionRise ? (known[0], times) : nil
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// Compares dotted versions number by number. Example: 2.1.300 is at least 2.1.260; 2.1.99 is not.
    static func isVersion(_ version: String, atLeast other: String) -> Bool {
        let left = version.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let right = other.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        for index in 0..<max(left.count, right.count) {
            let (mine, theirs) = (index < left.count ? left[index] : 0, index < right.count ? right[index] : 0)
            if mine != theirs { return mine > theirs }
        }
        return true
    }

    // MARK: The week

    /// Adds to the week what this file keeps: the limit by project, and the surprises.
    func addUsage(to week: inout Week, now: Date, calendar: Calendar) {
        var projects: [String: Double] = [:]
        for back in 0..<7 {
            let date = calendar.date(byAdding: .day, value: -back, to: now) ?? now
            for (name, points) in days[History.dayKey(date, calendar: calendar)]?.limitProjects ?? [:] {
                projects[name, default: 0] += points
            }
        }
        week.limitProjects = projects.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(4).map { (name: $0.key, points: $0.value) }
        let since = now.timeIntervalSince1970 - 7 * 86400
        let recent = (surprises ?? []).filter { $0.at >= since }
        week.surprises = recent.count
        week.surpriseTokens = recent.reduce(0) { $0 + $1.tokens }
        week.surpriseReport = recent.isEmpty ? "" : surpriseReport(now: now)
        week.versionGrowth = versionGrowth.map { "\($0.version)|\($0.times)" }
    }

    /// Drops what belongs to sessions no longer listed and surprises past keeping.
    mutating func tidyUsage(listed: Set<String>, at: Double) {
        let kept = (spend ?? [:]).filter { listed.contains($0.key) }
        spend = kept.isEmpty ? nil : kept
        let recent = (surprises ?? []).filter { at - $0.at <= History.retention }
        surprises = recent.isEmpty ? nil : recent
    }
}
