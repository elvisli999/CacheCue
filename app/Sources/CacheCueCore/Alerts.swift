import Foundation

/// Something worth a notification: a cache about to go cold, automatic compaction a few
/// turns away, a limit filling up, a window starting over.
public enum Alert: Equatable {
    case cacheExpiring(sessionID: String, name: String, left: TimeInterval, cold: ColdCost)
    /// Automatic compaction is a few turns away: the moment to compact is still the person's to pick.
    case compactionNear(sessionID: String, name: String, turns: Int)
    /// `kind` is `five_hour`, `seven_day` or `spend_limit`.
    case quota(kind: String, percent: Int, resetsIn: TimeInterval?)
    case windowReset(kind: String)
    /// The weekly limit rose by `percent` points within an hour; `project` spent the most of it.
    case burning(percent: Int, project: String?)
    /// One turn of a session started this many subagents.
    case manyAgents(sessionID: String, name: String, count: Int)
}

/// What has been announced already, so nothing is announced twice.
public struct AlertLedger: Codable, Equatable {
    /// By session: the expiry the person was last warned of.
    public var cache: [String: Double] = [:]
    /// By `kind|threshold`: the reset time of the window it was announced for.
    public var quota: [String: Double] = [:]
    /// By kind: the reset time of the window last seen, to tell when it starts over.
    public var windows: [String: Double] = [:]
    /// The sessions told that automatic compaction is near, until it is far again.
    public var near: [String]? = nil
    /// The weekly limit's fast rise has been said, until it calms down.
    public var burning: Bool? = nil
    /// By session: the number of subagents in a turn last announced.
    public var agents: [String: Int]? = nil

    public init() {}
}

public enum Alerts {
    /// A limit is announced as it passes each of these, in percent.
    public static let thresholds: [Double] = [80, 95]
    /// The lead times the person may pick for a one-hour cache, in seconds.
    public static let leads: [TimeInterval] = [300, 600, 900]
    public static let defaultLead: TimeInterval = 600
    /// With this many turns left again, a session told that compaction was near may be told anew.
    public static let farAgain = 6

    /// How long before a cache runs out to say so: the person's choice for a one-hour
    /// cache; for a shorter one, the same window the advice goes by.
    public static func lead(chosen: TimeInterval, lifetime: TimeInterval) -> TimeInterval {
        lifetime >= 3600 ? chosen : CacheState.warnWindow(lifetime: lifetime)
    }

    /// What is due now. Each cache is announced once per expiry: a session that carries on
    /// gets a new expiry, and so a new warning when that one nears. A context too small to
    /// be worth compacting is left alone, and so is a session with a turn running.
    public static func due(
        sessions: [SessionView], limits: [String: LimitView], now: Date, lead: TimeInterval,
        cache isCacheOn: Bool, quota isQuotaOn: Bool, ledger: inout AlertLedger
    ) -> [Alert] {
        let at = now.timeIntervalSince1970
        var alerts: [Alert] = []

        if isCacheOn {
            for session in sessions {
                guard case .expires(let left) = session.cache, let expiresAt = session.expiresAt,
                      session.contextTokens >= CompactAdvice.smallContext,
                      left <= Alerts.lead(chosen: lead, lifetime: session.lifetime),
                      ledger.cache[session.id] != expiresAt
                else { continue }
                ledger.cache[session.id] = expiresAt
                alerts.append(.cacheExpiring(sessionID: session.id, name: session.name, left: left, cold: session.coldCost))
            }
        }
        // Said once as automatic compaction comes near, and again only after the context has
        // been far from it in between (compacted or cleared). Example: 3 turns left → said;
        // still 2 → not again; 40 after a compaction, then 3 → said.
        var near = Set(ledger.near ?? [])
        for session in sessions {
            guard let turns = session.turnsToCompact else { continue }
            if turns >= Alerts.farAgain {
                near.remove(session.id)
            } else if isCacheOn, session.isCompactionNear, !near.contains(session.id) {
                near.insert(session.id)
                alerts.append(.compactionNear(sessionID: session.id, name: session.name, turns: turns))
            }
        }
        let listed = Set(sessions.map(\.id))
        ledger.cache = ledger.cache.filter { listed.contains($0.key) }
        near.formIntersection(listed)
        ledger.near = near.isEmpty ? nil : near.sorted()

        if isQuotaOn {
            // A window seen before whose reset time has come has started over.
            for (kind, resetsAt) in ledger.windows where resetsAt <= at {
                ledger.windows[kind] = nil
                alerts.append(.windowReset(kind: kind))
            }
            for (kind, limit) in limits.sorted(by: { $0.key < $1.key }) {
                guard let resetsAt = limit.resetsAt else { continue }
                // Two sessions' readings of one window can differ by seconds: within two minutes
                // it is the same window, and what was said of it stays said.
                func isSame(_ other: Double?) -> Bool { other.map { abs($0 - resetsAt) < 120 } ?? false }
                if !isSame(ledger.windows[kind]) || (ledger.windows[kind] ?? 0) < resetsAt { ledger.windows[kind] = resetsAt }
                // Only the highest mark passed is said; the lower ones are taken as said.
                let passed = thresholds.filter { limit.used >= $0 }
                let unsaid = passed.filter { !isSame(ledger.quota["\(kind)|\(Int($0))"]) }
                for threshold in passed { ledger.quota["\(kind)|\(Int(threshold))"] = resetsAt }
                if unsaid.max() != nil {
                    alerts.append(.quota(kind: kind, percent: limit.percent, resetsIn: limit.resetsIn))
                }
            }
        } else {
            ledger.windows = [:]
        }
        return alerts
    }
}
