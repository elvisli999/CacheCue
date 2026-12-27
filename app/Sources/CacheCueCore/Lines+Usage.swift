import Foundation

/// What the popover says about where the limits went, in the person's language.
extension Week {
    /// Each project's share of the week's 5-hour usage on this Mac, the largest first; nil
    /// when there is too little to split. Example: `api 61% · site 27% · notes 12%`.
    public var limitProjectsLine: String? {
        let total = limitProjects.reduce(0) { $0 + $1.points }
        guard total >= 5 else { return nil }
        return limitProjects.map { "\($0.name) \(Int(($0.points * 100 / total).rounded()))%" }.joined(separator: " · ")
    }

    public func surpriseLine(_ strings: Strings) -> String? {
        surprises > 0 ? String(format: strings.ledgerSurprises, surprises, Format.tokens(surpriseTokens)) : nil
    }

    /// `Since 2.1.360 each turn adds 2.4× more context`, when the newest version does.
    public func versionGrowthLine(_ strings: Strings) -> String? {
        guard let parts = versionGrowth?.split(separator: "|"), parts.count == 2, let times = Double(parts[1]) else { return nil }
        return String(format: strings.ledgerVersionGrowth, String(parts[0]), String(format: "%.1f", times))
    }
}

extension SessionView {
    /// Subagents are said on the card from this many in one turn, and announced from this many.
    public static let agentsShown = 5
    public static let agentsAnnounced = 10

    public func agentsLine(_ strings: Strings) -> String? {
        guard let agentsThisTurn, agentsThisTurn >= SessionView.agentsShown else { return nil }
        return String(format: strings.agentsThisTurn, agentsThisTurn)
    }
}

extension Alerts {
    /// What the limits' own pace calls for: the weekly limit going fast, and a turn that
    /// started many subagents. Both are the quota switch's, and each is said once.
    /// `rise` is the weekly limit's growth over the last hour, `spender` the project behind most of it.
    public static func usageDue(
        rise: Double?, spender: String?, sessions: [SessionView], quota isQuotaOn: Bool, ledger: inout AlertLedger
    ) -> [Alert] {
        var alerts: [Alert] = []
        // Said as the hour's rise passes the mark, and again only after it has calmed down.
        // Example: 6 points → said; 7 → not again; 1, then 5 → said.
        if let rise {
            if rise < History.burnCalm {
                ledger.burning = nil
            } else if isQuotaOn, rise >= History.burnAlert, ledger.burning != true {
                ledger.burning = true
                alerts.append(.burning(percent: Int(rise.rounded()), project: spender))
            }
        }
        // Once per turn from ten subagents, and again in the same turn only at twice as many.
        var told = ledger.agents ?? [:]
        for session in sessions {
            let count = session.agentsThisTurn ?? 0
            let before = told[session.id] ?? 0
            if count < before { told[session.id] = nil }
            guard isQuotaOn, count >= SessionView.agentsAnnounced, count < before || count >= max(1, before) * 2 || before == 0
            else { continue }
            told[session.id] = count
            alerts.append(.manyAgents(sessionID: session.id, name: session.name, count: count))
        }
        let listed = Set(sessions.map(\.id))
        told = told.filter { listed.contains($0.key) }
        ledger.agents = told.isEmpty ? nil : told
        return alerts
    }
}
