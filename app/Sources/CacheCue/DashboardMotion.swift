import SwiftUI
import CacheCueCore

// MARK: - Motion

/// Hands its content how far through a repeating cycle the clock is, 0 to 1, about thirty
/// times a second; nil where nothing should move: the off-screen render, a view told to
/// stand still, and anyone who asked the system for less motion.
struct Phase<Content: View>: View {
    let period: Double
    var isOn = true
    @ViewBuilder var content: (Double?) -> Content
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.standsStill) private var standsStill

    var body: some View {
        // One view whether it moves or not: a value that changes as the motion stops (a turn
        // ending) still glides to its place.
        let moves = isOn && !reducesMotion && !standsStill
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves)) { timeline in
            content(moves ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period : nil)
        }
    }
}

extension EnvironmentValues {
    /// Set by the off-screen render: a picture has no clock.
    var standsStill: Bool {
        get { self[StandsStillKey.self] }
        set { self[StandsStillKey.self] = newValue }
    }
}

private struct StandsStillKey: EnvironmentKey {
    static let defaultValue = false
}

/// A soft highlight that runs along a bar's filled part while the session is at work.
struct Stream: View {
    /// How much of the width is filled, 0 to 1.
    let fraction: Double
    let phase: Double
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { geometry in
            let filled = geometry.size.width * CGFloat(fraction)
            let length = min(28, filled)
            Capsule().fill(Color.white.opacity(0.55))
                .frame(width: length, height: height)
                .offset(x: (filled - length) * CGFloat(phase))
                // Fades in at the start and out at the head, so it never pops.
                .opacity(sin(phase * .pi))
                .frame(maxHeight: .infinity, alignment: .center)
        }
        .allowsHitTesting(false)
    }
}

/// Dashes that walk along a line: something is set to travel this way.
struct MarchingLine: View {
    let phase: Double?
    var tint: Color = .secondaryText

    var body: some View {
        GeometryReader { geometry in
            Path { path in
                path.move(to: CGPoint(x: 0, y: geometry.size.height / 2))
                path.addLine(to: CGPoint(x: geometry.size.width, y: geometry.size.height / 2))
            }
            .stroke(
                tint.opacity(0.55),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 6], dashPhase: -CGFloat(phase ?? 0) * 8))
        }
        // A path does not mirror itself: right to left, the dashes still walk toward the Mac.
        .flipsForRightToLeftLayoutDirection(true)
    }
}

/// A small cache ring for a row: the same reading as the big one, at a glance.
struct MiniRing: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        ZStack {
            Circle().stroke(Color.segmentBg, lineWidth: 2.5)
            Circle().trim(from: 0, to: CGFloat(min(max(fraction, 0), 1)))
                .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.7, dampingFraction: 0.8), value: fraction)
        }
        .frame(width: 12, height: 12)
        .accessibilityHidden(true)
    }
}
