import Foundation

// What the popover says in words about a session's cache, a limit's pace and a
// notification: decided here, drawn by the views.

extension Format {
    /// A moment as the pace line names it: `14:32` today, `10-16 09:05` on another day.
    public static func clock(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        return String(format: "%02d-%02d ", parts.month ?? 0, parts.day ?? 0) + time
    }

    /// Time left on a cache, as a notification says it: `08:12` inside five minutes, `9m` beyond.
    public static func left(_ interval: TimeInterval) -> String {
        interval < 300 ? countdown(interval) : reset(interval)
    }
}

extension SessionView {
    /// The advice card's line on what letting the cache go cold costs; nil where there is
    /// no advice to weigh it against.
    public func coldLine(_ strings: Strings) -> String? {
        let kind = advice.kind
        guard kind != .running, kind != .notNeeded else { return nil }
        let cost = coldCost
        // A cache already cold is not "going" anywhere: taking the session up again is what rewrites.
        return String(format: cache == .expired ? strings.resumeRewrites : strings.coldRewrite, cost.tokensText) + " · "
            + String(format: strings.coldRatio, cost.ratioText)
    }

    /// Under a session whose cache has gone cold with enough context to matter: what taking
    /// it up again rewrites.
    public func resumeLine(_ strings: Strings) -> String? {
        guard cache == .expired, contextTokens >= CompactAdvice.smallContext else { return nil }
        return String(format: strings.resumeRewrites, coldCost.tokensText)
    }

    /// What a turn of this session has been taking of the 5-hour limit: `0.8` below ten
    /// percent, whole numbers from there.
    public func turnShareLine(_ strings: Strings) -> String? {
        guard let turnShare, turnShare > 0 else { return nil }
        let figure = turnShare < 10 ? String(format: "%.1f", turnShare) : String(format: "%.0f", turnShare)
        return String(format: strings.turnShare, figure)
    }

    /// Automatic compaction said only when it is this close, and marked from this close.
    public static let forecastShown = 15
    public static let forecastNear = 3

    /// How many turns away automatic compaction is, once it is near enough to plan around.
    public func turnsToCompactLine(_ strings: Strings) -> String? {
        guard let turnsToCompact, turnsToCompact <= SessionView.forecastShown else { return nil }
        return String(format: strings.turnsToCompact, turnsToCompact)
    }

    /// The context drawn as a way to go: how far along, to where, and a mark per turn left.
    public struct Runway: Equatable {
        /// 0 to 1 of the way to `end`.
        public var fraction: Double
        /// Tokens at the end: where automatic compaction happens, or the window where that is not told.
        public var end: Double
        public var endsAtCompaction: Bool
        /// Where each turn still expected would land, 0 to 1; the last one is the end itself and is left out.
        public var ticks: [Double]
    }

    public var runway: Runway {
        let endsAtCompaction = (compactAt ?? 0) > 0
        let end = endsAtCompaction ? compactAt ?? 0 : contextWindow
        let fraction = end > 0 ? min(max(contextTokens / end, 0), 1) : 0
        var ticks: [Double] = []
        // E.g. 34% of the way with 6 turns left: 5 marks, spread evenly from 34% to the end.
        if endsAtCompaction, let turns = turnsToCompact, turns > 1, turns <= SessionView.forecastShown {
            ticks = (1..<turns).map { fraction + (1 - fraction) * Double($0) / Double(turns) }
        }
        return Runway(fraction: fraction, end: end, endsAtCompaction: endsAtCompaction, ticks: ticks)
    }

    public var isCompactionNear: Bool {
        turnsToCompact.map { $0 <= SessionView.forecastNear } ?? false
    }

    /// The same in dollars, for an account the dollars are a bill for.
    public func coldPriceLine(_ strings: Strings, isSubscription: Bool) -> String? {
        guard !isSubscription, coldLine(strings) != nil, let cold = coldCost.coldUSD, let warm = coldCost.warmUSD
        else { return nil }
        return String(format: strings.coldPrice, ColdCost.dollars(cold), ColdCost.dollars(warm))
    }

    /// Cache misses Claude Code counted for this session; nil when it counted none.
    public func missLine(_ strings: Strings) -> String? {
        misses > 0 ? String(format: strings.missSummary, misses, Format.tokens(missTokens)) : nil
    }

    public func missCauseLine(_ strings: Strings) -> String? {
        guard misses > 0, !lastMissCauses.isEmpty else { return nil }
        return String(format: strings.missCause, lastMissCauses.map(strings.missCause(named:)).joined(separator: ", "))
    }

    /// Said under a five-minute cache on a subscription, where an hour is the rule.
    public func shortCacheLine(_ strings: Strings, isSubscription: Bool) -> String? {
        isSubscription && lifetime < 3600 ? strings.shortCacheNote : nil
    }
}

extension LimitView {
    public func paceLine(_ strings: Strings, now: Date, calendar: Calendar = .current) -> String? {
        switch pace {
        case .hits(let at): return String(format: strings.paceHits, Format.clock(at, now: now, calendar: calendar))
        case .lasts: return strings.paceLasts
        case nil: return nil
        }
    }

    /// Past this the reading's age is said: the limits are also used where this app cannot see.
    public static let staleAfter: TimeInterval = 600

    /// `Reading from 25m ago`, for a reading that no session here has refreshed lately.
    public func readAgoLine(_ strings: Strings, now: Date) -> String? {
        guard let readAt else { return nil }
        let age = now.timeIntervalSince1970 - readAt
        return age > LimitView.staleAfter ? String(format: strings.limitReadAgo, Format.reset(age)) : nil
    }

    /// `$314 / $500`, where a gateway's spend limit says both.
    public var dollarsText: String? {
        guard let usedUSD, let limitUSD else { return nil }
        return String(format: "$%.0f / $%.0f", usedUSD, limitUSD)
    }
}

extension Summary {
    /// The limits that have a reading, by kind.
    public var limits: [String: LimitView] {
        var limits: [String: LimitView] = [:]
        limits["five_hour"] = fiveHour
        limits["seven_day"] = sevenDay
        limits["spend_limit"] = spendLimit
        return limits
    }

    /// Every session listed, the one in view first.
    public var sessions: [SessionView] { (current.map { [$0] } ?? []) + others }

    /// Every session still alive, listed or not: what a notification or a compaction goes by.
    public var every: [SessionView] { sessions + unlisted }

    /// An account with a gateway's spend limit and neither of a subscription's windows.
    public var showsSpendLimit: Bool { fiveHour == nil && sevenDay == nil && spendLimit != nil }

    /// Gives each session what a turn of it has been taking of the 5-hour limit.
    public mutating func setTurnShares(from history: History) {
        if let id = current?.id { current?.turnShare = history.turnShare(of: id) }
        for index in others.indices {
            others[index].turnShare = history.turnShare(of: others[index].id)
        }
    }

    /// How many turns each session has before automatic compaction, from how it has been growing.
    public mutating func setForecast(from history: History) {
        func turns(_ session: SessionView) -> Int? {
            history.turnsUntilCompaction(of: session.id, tokens: session.contextTokens, compactAt: session.compactAt)
        }
        if let session = current { current?.turnsToCompact = turns(session) }
        for index in others.indices {
            others[index].turnsToCompact = turns(others[index])
        }
        // Not drawn, but a notification about one of these goes by the same figure.
        for index in unlisted.indices {
            unlisted[index].turnsToCompact = turns(unlisted[index])
        }
    }

    /// Works out where each window's rate of use leads, from the readings kept so far.
    /// A reading older than this says too little about now to project a pace from.
    public static let paceFreshness: TimeInterval = 1800

    public mutating func setPace(from history: History, now: Date) {
        func isFresh(_ limit: LimitView) -> Bool {
            limit.readAt.map { now.timeIntervalSince1970 - $0 <= Summary.paceFreshness } ?? true
        }
        if let limit = fiveHour, isFresh(limit) { fiveHour?.pace = history.pace("five_hour", limit: limit, now: now) }
        if let limit = sevenDay, isFresh(limit) { sevenDay?.pace = history.pace("seven_day", limit: limit, now: now) }
    }
}

extension Alert {
    public func title(_ strings: Strings) -> String {
        switch self {
        case .cacheExpiring(_, let name, let left, _):
            return String(format: strings.notifyCacheTitle, name, Format.left(left))
        case .compactionNear(_, let name, _):
            return "\(name): \(strings.adviceNearFull)"
        case .quota(let kind, let percent, _):
            return String(format: strings.notifyQuotaTitle, strings.limitTitle(kind), percent)
        case .burning(let percent, _): return String(format: strings.notifyBurnTitle, percent)
        case .manyAgents(_, let name, _): return name
        case .windowReset(let kind):
            return String(format: strings.notifyResetTitle, strings.limitTitle(kind))
        }
    }

    public func body(_ strings: Strings) -> String {
        switch self {
        case .cacheExpiring(_, _, _, let cold): return String(format: strings.notifyCacheBody, cold.tokensText)
        case .compactionNear(_, _, let turns): return String(format: strings.turnsToCompact, turns)
        case .quota(_, _, let resetsIn): return resetsIn.map { strings.reset(in: $0) } ?? ""
        case .windowReset: return ""
        case .burning(_, let project): return project.map { String(format: strings.notifyBurnBody, $0) } ?? ""
        case .manyAgents(_, _, let count): return String(format: strings.agentsThisTurn, count)
        }
    }

    /// The session a press on the notification should bring into view.
    public var sessionID: String? {
        switch self {
        case .cacheExpiring(let id, _, _, _), .compactionNear(let id, _, _): return id
        case .manyAgents(let id, _, _): return id
        case .quota, .windowReset, .burning: return nil
        }
    }
}

extension Week {
    public func coldLine(_ strings: Strings) -> String {
        "\(strings.ledgerColdStarts) \(coldStarts) · " + String(format: strings.ledgerRewritten, Format.tokens(coldTokens))
    }

    public func rebuildLine(_ strings: Strings) -> String {
        "\(strings.ledgerRebuilds) \(rebuilds) · " + String(format: strings.ledgerRewritten, Format.tokens(rebuildTokens))
    }

    /// Nil in a week with no compaction on record.
    public func compactLine(_ strings: Strings) -> String? {
        compacts > 0
            ? "\(strings.ledgerCompacts) \(compacts) · " + String(format: strings.ledgerTrimmed, Format.tokens(compactSaved))
            : nil
    }

    /// What share of the week's 5-hour usage came from outside the sessions on this Mac; nil
    /// when it is too little to be worth a line. An estimate.
    public func elsewhereLine(_ strings: Strings) -> String? {
        let total = limitHere + limitElsewhere
        guard total >= 5, limitElsewhere / total >= 0.05 else { return nil }
        return String(format: strings.ledgerElsewhere, Int((limitElsewhere * 100 / total).rounded()))
    }

    public var projectsLine: String {
        projects.map { "\($0.name) \(ColdCost.dollars($0.usd))" }.joined(separator: " · ")
    }
}

extension Summary {
    /// The figures for a script, as `CacheCue status --json` prints them. Times are seconds
    /// from now; what has no reading is left out.
    public func json(now: Date) -> Data {
        func limit(_ limit: LimitView) -> [String: Any] {
            var object: [String: Any] = ["used_percent": limit.used]
            object["resets_in"] = limit.resetsIn.map(Format.whole)
            object["used_usd"] = limit.usedUSD
            object["limit_usd"] = limit.limitUSD
            if case .hits(let at) = limit.pace { object["runs_out_in"] = Format.whole(at.timeIntervalSince(now)) }
            if limit.pace == .lasts { object["lasts_until_reset"] = true }
            return object
        }
        func session(_ session: SessionView) -> [String: Any] {
            let advice = session.advice
            var object: [String: Any] = [
                "id": session.id, "name": session.name, "source": session.source,
                "context_tokens": session.contextTokens, "cache_lifetime": Format.whole(session.lifetime),
                "cold_tokens": session.coldCost.tokens, "cold_ratio": session.coldCost.ratio,
                "advice": String(describing: advice.kind), "actionable": advice.isActionable,
                "waiting": session.isWaiting,
            ]
            switch session.cache {
            case .unknown: object["cache"] = "unknown"
            case .active: object["cache"] = "active"
            case .expired: object["cache"] = "expired"
            case .expires(let left):
                object["cache"] = "warm"
                object["expires_in"] = Format.whole(left)
            }
            object["context_percent"] = session.contextPercent
            object["cost_usd"] = session.costUSD
            object["model"] = session.modelID
            return object
        }
        var object: [String: Any] = ["limits": limits.mapValues(limit), "others": others.map(session)]
        object["current"] = current.map(session)
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}
