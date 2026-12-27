import Foundation

/// Where the last turn's tokens went, and what each kind weighs on the bill: tokens read
/// from the cache are most of the count and little of the cost.
public struct TurnFlow: Equatable {
    /// The three kinds the drawing tells apart, in the order they are drawn.
    public enum Part: Int, CaseIterable {
        /// Read from the cache.
        case read
        /// Sent new: written to the cache, or plain input.
        case fresh
        case output
    }

    /// Tokens of each part, in `Part` order.
    public var tokens: [Double]
    /// Each part's share of the turn's tokens, 0 to 1.
    public var tokenShares: [Double]
    /// Each part's share of the turn's cost at list prices, 0 to 1.
    public var costShares: [Double]

    /// Nil for a turn with no tokens to show.
    public init?(turn: Snapshot.Cache.Turn, modelID: String?, lifetime: TimeInterval) {
        // A count below nought is a writer's mistake, and must not reach the drawing.
        let turn = Snapshot.Cache.Turn(
            read: max(turn.read, 0), write: max(turn.write, 0), input: max(turn.input, 0), output: max(turn.output, 0))
        let prompt = turn.read + turn.write + turn.input
        tokens = [turn.read, turn.write + turn.input, turn.output]
        let total = tokens.reduce(0, +)
        guard total > 0 else { return nil }
        // Weighed in multiples of the base input price, so a model without a known price
        // still has shares. Example on a one-hour cache with reads at 0.1: 90k read, 5k
        // written, 1k plain and 4k output weigh 9k, 10k + 1k and 20k: 22%, 28% and 50%.
        let rate = Pricing.rate(modelID: modelID, promptTokens: prompt)
        let weights = [
            turn.read * rate.read,
            turn.write * Pricing.writeMultiplier(lifetime: lifetime) + turn.input,
            turn.output * Pricing.outputMultiplier,
        ]
        let weight = weights.reduce(0, +)
        tokenShares = tokens.map { $0 / total }
        costShares = weight > 0 ? weights.map { $0 / weight } : tokenShares
    }

    /// Shares as drawn: a part that is there but small still gets `floor` of the width, taken
    /// from the others in proportion. Example: [0.985, 0.005, 0.01] with a floor of 0.03
    /// becomes [0.94, 0.03, 0.03].
    public static func drawn(_ shares: [Double], floor: Double = 0.03) -> [Double] {
        let small = shares.map { $0 > 0 && $0 < floor }
        let raised = Double(small.filter { $0 }.count) * floor
        let rest = zip(shares, small).filter { !$0.1 }.map(\.0).reduce(0, +)
        guard rest > 0, raised < 1 else { return shares }
        return zip(shares, small).map { $0.1 ? floor : $0.0 / rest * (1 - raised) }
    }
}

extension SessionView {
    /// The last turn's tokens as a drawing; nil when the session's writer gave no counts.
    public var turnFlow: TurnFlow? {
        turnTokens.flatMap { TurnFlow(turn: $0, modelID: modelID, lifetime: lifetime) }
    }
}
