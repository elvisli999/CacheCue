import SwiftUI
import CacheCueCore

// MARK: - Where a turn's tokens went

/// One kind of token, drawn from its share of the count (top) to its share of the cost
/// (bottom): the two bars, or the band that joins them.
struct FlowBand: Shape {
    enum Piece { case bars, ribbon }

    /// Where the part starts and ends along each bar, 0 to 1.
    var top: ClosedRange<Double>
    var bottom: ClosedRange<Double>
    let piece: Piece
    var bar: CGFloat = 6

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { .init(.init(top.lowerBound, top.upperBound), .init(bottom.lowerBound, bottom.upperBound)) }
        set {
            top = Self.range(newValue.first.first, newValue.first.second)
            bottom = Self.range(newValue.second.first, newValue.second.second)
        }
    }

    /// A spring can overshoot past the other end for a frame.
    private static func range(_ a: Double, _ b: Double) -> ClosedRange<Double> { min(a, b)...max(a, b) }

    func path(in rect: CGRect) -> Path {
        // A hair between neighbours, unless the part is itself a hair.
        func edges(_ span: ClosedRange<Double>) -> (CGFloat, CGFloat) {
            let from = rect.width * CGFloat(span.lowerBound), to = rect.width * CGFloat(span.upperBound)
            let gap: CGFloat = to - from > 3 ? 0.75 : 0
            return (from + gap, to - gap)
        }
        let (a, b) = edges(top), (c, d) = edges(bottom)
        var path = Path()
        guard b > a || d > c else { return path }
        switch piece {
        case .bars:
            path.addRect(CGRect(x: a, y: 0, width: b - a, height: bar))
            path.addRect(CGRect(x: c, y: rect.height - bar, width: d - c, height: bar))
        case .ribbon:
            let upper = bar + 1, lower = rect.height - bar - 1, middle = (upper + lower) / 2
            path.move(to: CGPoint(x: a, y: upper))
            path.addLine(to: CGPoint(x: b, y: upper))
            path.addCurve(
                to: CGPoint(x: d, y: lower), control1: CGPoint(x: b, y: middle), control2: CGPoint(x: d, y: middle))
            path.addLine(to: CGPoint(x: c, y: lower))
            path.addCurve(
                to: CGPoint(x: a, y: upper), control1: CGPoint(x: c, y: middle), control2: CGPoint(x: a, y: middle))
        }
        return path
    }
}

/// The last turn's tokens on top and what they cost underneath, joined kind by kind: what
/// was read from the cache is most of the first and little of the second.
struct TurnFlowDiagram: View {
    let flow: TurnFlow
    let strings: Strings
    /// A turn is running: light runs down the bands.
    var isRunning = false

    private static let tints: [Color] = [.toneFill(.ok), .toneFill(.warn), .brandAccentFill]

    /// Each part's stretch of a bar, from the shares laid end to end.
    private static func spans(_ shares: [Double]) -> [ClosedRange<Double>] {
        var from = 0.0
        return TurnFlow.drawn(shares).map { share in
            defer { from += share }
            return from...(from + share)
        }
    }

    private var names: [String] { [strings.flowRead, strings.flowNew, strings.flowOutput] }

    var body: some View {
        let top = Self.spans(flow.tokenShares), bottom = Self.spans(flow.costShares)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(strings.flowTokens)
                    Spacer(minLength: 0)
                    Text(strings.flowCost)
                }
                .font(.rounded(9, .semibold)).foregroundColor(.secondaryText).lineLimit(1)
                Phase(period: 1.6, isOn: isRunning) { phase in
                    ZStack {
                        ForEach(TurnFlow.Part.allCases, id: \.rawValue) { part in
                            let index = part.rawValue
                            FlowBand(top: top[index], bottom: bottom[index], piece: .ribbon)
                                .fill(Self.tints[index].opacity(0.2))
                            if let phase {
                                FlowBand(top: top[index], bottom: bottom[index], piece: .ribbon)
                                    .fill(Self.light(Self.tints[index], at: phase))
                            }
                            FlowBand(top: top[index], bottom: bottom[index], piece: .bars).fill(Self.tints[index])
                        }
                    }
                    // A new turn's shares slide into place.
                    .animation(.spring(response: 0.7, dampingFraction: 0.85), value: flow)
                }
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                // Shapes do not mirror themselves; the rows' names beside them do.
                .flipsForRightToLeftLayoutDirection(true)
            }
            .frame(height: 38)
            .accessibilityHidden(true)
            // One text, so that a long language shrinks all three alike and none is cut short.
            TurnFlow.Part.allCases.map(legend).reduce(Text(""), +)
                .font(.rounded(10)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                // The drawing is not read out: its point, the shares of the cost, is said here.
                .accessibilityValue(costText)
        }
    }

    /// The cost row in words: each kind's share, such as "Cost: Cache read 22%, New 28%, Output 50%".
    private var costText: String {
        let shares = TurnFlow.Part.allCases.map { "\(names[$0.rawValue]) \(Int((flow.costShares[$0.rawValue] * 100).rounded()))%" }
        return strings.flowCost + ": " + shares.joined(separator: ", ")
    }

    /// One kind in the legend: its colour, its name, how many tokens.
    private func legend(_ part: TurnFlow.Part) -> Text {
        let index = part.rawValue
        return Text("●\u{2009}").foregroundColor(Self.tints[index])
            + Text(names[index] + " ").foregroundColor(.secondaryText)
            + Text(Format.tokens(flow.tokens[index])).fontWeight(.bold)
            + Text(part == .output ? "" : "\u{2003}")
    }

    /// A band of light on its way down, from the tokens to what they cost.
    private static func light(_ tint: Color, at phase: Double) -> LinearGradient {
        let head = phase * 1.3 - 0.15
        func stop(_ offset: Double) -> CGFloat { CGFloat(min(max(head + offset, 0), 1)) }
        return LinearGradient(
            stops: [
                .init(color: tint.opacity(0), location: stop(-0.3)),
                .init(color: tint.opacity(0.55), location: stop(0)),
                .init(color: tint.opacity(0), location: stop(0.08)),
            ],
            startPoint: .top, endPoint: .bottom)
    }
}
