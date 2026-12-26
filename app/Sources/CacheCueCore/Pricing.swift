import Foundation

/// What Anthropic charges for cached tokens, relative to a model's base input price
/// (platform.claude.com/docs/en/about-claude/pricing, read 2026-12-26). The one copy of
/// these figures: the advice card and the guide both quote from here.
public enum Pricing {
    public struct Rate: Equatable {
        /// US dollars per million input tokens; nil for a model not in the table.
        public var base: Double?
        /// A cache read, as a multiple of the base price.
        public var read: Double
        /// The table has this model's family but not its version: the nearest version's
        /// figures stand in.
        public var isInherited = false
    }

    /// Writing to a one-hour cache costs twice the base price; to a five-minute cache, 1.25 times.
    public static func writeMultiplier(lifetime: TimeInterval) -> Double {
        lifetime >= 3600 ? 2 : 1.25
    }

    /// A cache read is a tenth of the base price on every model the table does not single out.
    public static let standardRead = 0.1

    /// Output costs five times the base input price on every model in the table.
    public static let outputMultiplier = 5.0

    /// A model as its API name spells it: `claude-opus-5-6` is opus 5.6.
    struct Version: Equatable, Comparable {
        var family: String
        var major: Int
        var minor: Int

        static func < (a: Version, b: Version) -> Bool { (a.major, a.minor) < (b.major, b.minor) }
    }

    private static let families = ["fable", "mythos", "opus", "sonnet", "haiku"]

    private static let table: [(family: String, major: Int, minor: Int, base: Double, read: Double)] = [
        ("fable", 5, 2, 8, 0.025), ("fable", 5, 1, 10, 0.025), ("fable", 5, 0, 10, 0.1),
        ("mythos", 5, 2, 8, 0.025), ("mythos", 5, 1, 10, 0.025), ("mythos", 5, 0, 10, 0.1),
        ("opus", 5, 6, 4, 0.05), ("opus", 5, 5, 4, 0.05), ("opus", 5, 0, 5, 0.1),
        ("opus", 4, 8, 5, 0.1), ("opus", 4, 7, 5, 0.1), ("opus", 4, 6, 5, 0.1), ("opus", 4, 5, 5, 0.1),
        ("opus", 4, 1, 15, 0.1), ("opus", 4, 0, 15, 0.1),
        ("sonnet", 5, 6, 2, 0.05), ("sonnet", 5, 5, 2, 0.05), ("sonnet", 5, 0, 2, 0.1),
        ("sonnet", 4, 6, 3, 0.1), ("sonnet", 4, 5, 3, 0.1), ("sonnet", 4, 0, 3, 0.1),
        // Haiku 5.5's base price depends on the prompt's size: see `rate`.
        ("haiku", 5, 5, 0.1, 0.1), ("haiku", 4, 5, 1, 0.1), ("haiku", 3, 5, 0.8, 0.1),
    ]

    /// Reads the family and version out of an API name, however a provider wraps it:
    /// `us.anthropic.claude-opus-5-5-v1:0`, `claude-opus-4.8`, `claude-opus-4-20250514`
    /// (a date is not a version), `claude-3-5-haiku-20241022`. Nil without a family.
    static func version(of modelID: String) -> Version? {
        let id = modelID.lowercased()
        guard let family = families.first(where: { id.contains($0) }), let found = id.range(of: family) else { return nil }
        // Up to two numbers of one or two digits, each after one separator.
        func numbers(_ text: Substring) -> [Int] {
            var numbers: [Int] = []
            var rest = text
            while numbers.count < 2, let separator = rest.first, "-._".contains(separator) {
                let digits = rest.dropFirst().prefix(while: \.isNumber)
                guard (1...2).contains(digits.count), let number = Int(digits) else { break }
                numbers.append(number)
                rest = rest.dropFirst(1 + digits.count)
            }
            return numbers
        }
        var versions = numbers(id[found.upperBound...])
        if versions.isEmpty {
            // The older spelling puts the version first: `claude-3-5-haiku`.
            versions = id[..<found.lowerBound].split(separator: "-").compactMap { $0.count <= 2 ? Int($0) : nil }.suffix(2)
        }
        guard let major = versions.first else { return nil }
        return Version(family: family, major: major, minor: versions.count > 1 ? versions[1] : 0)
    }

    /// The rate for a model by its API name. A version the table does not have takes the
    /// nearest one below it in its family, or the family's lowest: a newer model is then
    /// not priced as the family's oldest.
    public static func rate(modelID: String?, promptTokens: Double) -> Rate {
        guard let modelID, let version = version(of: modelID) else { return Rate(base: nil, read: standardRead) }
        let rows = table.filter { $0.family == version.family }
            .sorted { ($0.major, $0.minor) < ($1.major, $1.minor) }
        guard let lowest = rows.first else { return Rate(base: nil, read: standardRead) }
        let row = rows.last { ($0.major, $0.minor) <= (version.major, version.minor) } ?? lowest
        let isExact = (row.major, row.minor) == (version.major, version.minor)
        // Haiku 5.5 has two prices, by the size of the prompt.
        let base = row.family == "haiku" && (row.major, row.minor) == (5, 5) && promptTokens > 100_000 ? 0.5 : row.base
        return Rate(base: base, read: row.read, isInherited: !isExact)
    }
}

/// What it costs a session to let its cache go cold: the next request writes the whole
/// prompt again where it would have read it.
public struct ColdCost: Equatable {
    public var tokens: Double
    /// The size is the context's, not Claude Code's own count of what would be rewritten.
    public var isEstimate: Bool
    /// The cold write's price over the warm read's.
    public var ratio: Double
    /// The model is not in the table, so the ratio is the least it can be.
    public var isFloor: Bool
    /// The model's version is not in the table: the figures are a nearby version's.
    public var isInherited: Bool
    /// At list prices; nil for a model without a known price.
    public var coldUSD: Double?
    public var warmUSD: Double?

    public init(tokens: Double, isEstimate: Bool, modelID: String?, lifetime: TimeInterval) {
        let rate = Pricing.rate(modelID: modelID, promptTokens: tokens)
        let write = Pricing.writeMultiplier(lifetime: lifetime)
        self.tokens = tokens
        self.isEstimate = isEstimate
        ratio = write / rate.read
        isFloor = rate.base == nil
        isInherited = rate.isInherited
        coldUSD = rate.base.map { tokens * $0 * write / 1_000_000 }
        warmUSD = rate.base.map { tokens * $0 * rate.read / 1_000_000 }
    }

    /// `310.2k`, or `~310.2k` for an estimate.
    public var tokensText: String { (isEstimate ? "~" : "") + Format.tokens(tokens) }

    /// `40`, `12.5`, `≥20` for a model whose read price is not known to be lower, or `~40`
    /// where a nearby version's price stands in.
    public var ratioText: String {
        let number = ratio == ratio.rounded() ? String(Int(ratio)) : String(format: "%.1f", ratio)
        return (isFloor ? "≥" : isInherited ? "~" : "") + number
    }

    public static func dollars(_ value: Double) -> String {
        String(format: value < 10 ? "$%.2f" : "$%.1f", value)
    }
}

/// What each way of meeting a cache's expiry costs at list prices: coming back to it cold,
/// compacting it first, or keeping it warm another lifetime.
public struct ExpiryCosts: Equatable {
    /// What a compaction's summary is taken to run to, in tokens: the compaction figure is an
    /// estimate, the other two are not.
    public static let summaryTokens = 15_000.0

    /// The next request writes the whole prompt again.
    public var coldUSD: Double
    /// The summarising request reads the prompt and writes the summary; coming back writes the
    /// summary into the cache.
    public var compactUSD: Double
    /// One read of the prompt from the cache.
    public var warmUSD: Double

    /// Nil for a model without a known price.
    public init?(tokens: Double, modelID: String?, lifetime: TimeInterval) {
        let rate = Pricing.rate(modelID: modelID, promptTokens: tokens)
        guard let base = rate.base else { return nil }
        let perToken = base / 1_000_000
        let write = Pricing.writeMultiplier(lifetime: lifetime)
        let summary = min(ExpiryCosts.summaryTokens, tokens)
        coldUSD = tokens * perToken * write
        warmUSD = tokens * perToken * rate.read
        compactUSD = warmUSD + summary * perToken * (Pricing.outputMultiplier + write)
    }
}
