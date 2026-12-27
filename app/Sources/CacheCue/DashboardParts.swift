import SwiftUI
import CacheCueCore

// MARK: - The first page's drawings

/// The context as a way to go: a dot where the session stands, a mark for each turn still
/// expected, and a line where automatic compaction happens.
struct RunwayBar: View {
    let session: SessionView
    let strings: Strings
    /// A turn is running: the filled part shows it.
    var isRunning = false

    private var runway: SessionView.Runway { session.runway }
    private var level: Level {
        session.isCompactionNear ? .warn : Format.level(runway.fraction * 100, warn: 60, crit: 85)
    }
    private var endText: String {
        runway.endsAtCompaction
            ? String(format: strings.autoCompactAt, Format.tokens(runway.end)) : Format.tokens(runway.end)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Moves while a turn runs, and beats once automatic compaction is a few turns away.
            Phase(period: 1.8, isOn: isRunning || session.isCompactionNear) { phase in
                GeometryReader { geometry in
                    let width = geometry.size.width
                    let middle = geometry.size.height / 2
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.segmentBg).frame(height: 5)
                        Capsule().fill(Color.toneFill(level)).frame(width: width * CGFloat(runway.fraction), height: 5)
                        if let phase, isRunning {
                            Stream(fraction: runway.fraction, phase: phase)
                        }
                        ForEach(Array(runway.ticks.enumerated()), id: \.offset) { index, tick in
                            Circle().fill(Color.secondaryText).frame(width: 3, height: 3)
                                .opacity(tickOpacity(index, phase))
                                .position(x: width * CGFloat(tick), y: middle)
                        }
                        if runway.endsAtCompaction {
                            Capsule().fill(Color.toneFill(.warn)).frame(width: 2, height: 14)
                                .position(x: width - 1, y: middle)
                        }
                        Circle().fill(Color.toneFill(level)).frame(width: 11, height: 11)
                            .overlay(Circle().stroke(Color.cardBg, lineWidth: 2))
                            .scaleEffect(beat(phase))
                            .position(x: min(max(width * CGFloat(runway.fraction), 5), width - 5), y: middle)
                    }
                    // A turn's growth glides in; a compaction is seen falling back.
                    .animation(.spring(response: 0.7, dampingFraction: 0.82), value: runway.fraction)
                }
            }
            .frame(height: 14)
            .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    LevelMark(level: level)
                    Text(Format.tokens(session.contextTokens)).font(.rounded(10, .bold)).foregroundColor(.tone(level))
                }
                Spacer()
                Text(endText).font(.rounded(10, .semibold))
                    .foregroundColor(runway.endsAtCompaction ? .tone(.warn) : .secondaryText)
            }
            .monospacedDigit()
            .accessibilityElement(children: .combine)
        }
    }

    /// The marks light up one after another, toward the end: the way the session is heading.
    private func tickOpacity(_ index: Int, _ phase: Double?) -> Double {
        guard let phase, !runway.ticks.isEmpty else { return 0.7 }
        let lit = Int(phase * Double(runway.ticks.count + 2))
        return index == lit ? 1 : 0.45
    }

    /// The dot beats only once automatic compaction is a few turns away.
    private func beat(_ phase: Double?) -> CGFloat {
        guard let phase, session.isCompactionNear else { return 1 }
        return 1 + 0.3 * CGFloat(sin(phase * 2 * .pi) * 0.5 + 0.5)
    }
}

/// The cache's lifetime as a ring that empties. A highlight goes round while a turn runs,
/// and the ring breathes once the cache is close to going cold.
struct CacheRing: View {
    let fraction: Double
    let tint: Color
    var isRunning = false
    var isClosing = false

    var body: some View {
        Phase(period: isRunning ? 2.4 : 1.6, isOn: isRunning || isClosing) { phase in
            ZStack {
                Circle().stroke(Color.segmentBg, lineWidth: 4)
                Circle().trim(from: 0, to: CGFloat(min(max(fraction, 0), 1)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    // A new turn is seen filling the ring again.
                    .animation(.spring(response: 0.8, dampingFraction: 0.75), value: fraction)
                if let phase, isRunning {
                    Circle().trim(from: 0, to: 0.12)
                        .stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90 + 360 * phase))
                }
            }
            .scaleEffect(phase.map { isClosing ? 1 + 0.06 * CGFloat(sin($0 * 2 * .pi)) : 1 } ?? 1)
        }
        .frame(width: 34, height: 34)
        // The countdown beside it says the same in figures.
        .accessibilityHidden(true)
    }
}

/// What has been kept before compactions: how much, a dot for each of the latest, and when
/// the last one was. Told by the files' names alone; nothing kept is opened.
struct MemoryCard: View {
    let archive: Archive.Usage
    let strings: Strings
    let language: Language
    var reveal: () -> Void = {}
    var now = Date()

    /// A compaction kept this recently is shown arriving.
    static let freshFor: TimeInterval = 120

    private var latest: Archive.Kept? { archive.recent.last }
    private var isFresh: Bool { latest.map { now.timeIntervalSince($0.at) < MemoryCard.freshFor } ?? false }

    private var latestText: String? {
        guard let latest else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language.rawValue)
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: latest.at)
    }

    private func symbol(for trigger: String) -> String {
        switch trigger {
        case "manual": return "hand.tap"
        case "auto": return "gearshape"
        default: return "clock.arrow.circlepath"
        }
    }

    /// How much is kept, and the way to it in Finder: by name where there is room, else a folder.
    private func header(namesFinder: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Glyph(symbol: "archivebox.fill", size: 10).foregroundColor(.brandAccent)
            Text(String(format: strings.archiveUsage, archive.compactions, Archive.sizeText(archive.bytes)))
                .font(.rounded(11, .semibold)).monospacedDigit()
                .foregroundColor(archive.isLarge ? .tone(.warn) : .primary)
                .lineLimit(1).minimumScaleFactor(namesFinder ? 1 : 0.7)
                .fixedSize(horizontal: namesFinder, vertical: false)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Button(action: reveal) {
                if namesFinder {
                    Text(strings.archiveReveal).font(.rounded(10, .semibold)).lineLimit(1).fixedSize()
                } else {
                    Glyph(symbol: "folder", size: 11)
                }
            }
            .buttonStyle(.plain).foregroundColor(.brandAccent)
            .accessibilityLabel(strings.archiveReveal)
            .help(strings.archiveReveal)
        }
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 9) {
                // In a long language the count keeps its room and the way to Finder becomes a folder.
                ViewThatFits(in: .horizontal) {
                    header(namesFinder: true)
                    header(namesFinder: false)
                }
                // The conversation, on its way to this Mac.
                HStack(spacing: 8) {
                    Glyph(symbol: "bubble.left.and.bubble.right", size: 11).foregroundColor(.secondaryText)
                    // Dashes walk toward the Mac while keeping is on; a dot crosses when a copy was just kept.
                    Phase(period: isFresh ? 1.6 : 2.4) { phase in
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                MarchingLine(phase: phase)
                                if let phase, isFresh {
                                    Circle().fill(Color.brandAccentFill).frame(width: 8, height: 8)
                                        .offset(x: (geometry.size.width - 8) * CGFloat(phase))
                                        .opacity(sin(phase * .pi) * 0.6 + 0.4)
                                }
                            }
                        }
                    }
                    .frame(height: 8)
                    Glyph(symbol: "laptopcomputer", size: 11).foregroundColor(.brandAccent)
                }
                .accessibilityHidden(true)
                if let latest, let latestText {
                    HStack(spacing: 4) {
                        ForEach(Array(archive.recent.enumerated()), id: \.offset) { index, _ in
                            let isLast = index == archive.recent.count - 1
                            Circle().fill(isLast ? Color.brandAccentFill : Color.brandAccentFill.opacity(0.35))
                                .frame(width: isLast ? 8 : 6, height: isLast ? 8 : 6)
                                .transition(.scale.combined(with: .opacity))
                        }
                        Spacer(minLength: 6)
                        Glyph(symbol: symbol(for: latest.trigger), size: 9).foregroundColor(.secondaryText)
                        Text(latestText).font(.rounded(10)).monospacedDigit().foregroundColor(.secondaryText)
                    }
                    // A copy just kept: its dot springs in.
                    .animation(.spring(response: 0.5, dampingFraction: 0.6), value: archive.compactions)
                }
            }
        }
    }
}

/// The 5-hour and 7-day limits as two thin rows on one card.
struct LimitsCard: View {
    struct Row: Identifiable {
        let id: String
        let title: String
        let limit: LimitView?
        var paceLine: String?
        var readLine: String?
        var mark: Double?
    }

    let rows: [Row]
    let strings: Strings
    /// A session is reporting, yet no limit came with it: the account is not told one.
    var isNotReported = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(rows) { row in
                    self.row(row)
                }
            }
        }
    }

    private func row(_ row: Row) -> some View {
        let limit = row.limit
        let level = limit?.level ?? .plain
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.title).font(.rounded(11, .bold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Text(limit?.resetsIn.map { strings.reset(in: $0) }
                    ?? (limit == nil && isNotReported ? strings.limitNotReported : strings.noReading))
                    .font(.rounded(10)).foregroundColor(.secondaryText).lineLimit(1).minimumScaleFactor(0.7)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    LevelMark(level: level)
                    Text(limit.map { "\($0.percent)%" } ?? "--").font(.rounded(12, .bold))
                        .foregroundColor(.tone(level))
                }
                .frame(minWidth: 34, alignment: .trailing)
            }
            .monospacedDigit()
            SegmentedProgressBar(
                value: (limit?.used ?? 0) / 100, tint: .toneFill(level, default: .secondaryText), mark: row.mark)
            if let dollars = limit?.dollarsText {
                Text(dollars).font(.rounded(10, .semibold)).monospacedDigit().foregroundColor(.secondaryText)
            }
            if let readLine = row.readLine {
                Text(readLine).font(.rounded(10)).monospacedDigit().foregroundColor(.secondaryText)
            }
            // Said only when the limit runs out before it resets: the bar already says the rest.
            if let paceLine = row.paceLine, limit?.pace != .lasts {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Glyph(symbol: "speedometer", size: 8)
                    Text(paceLine).font(.rounded(10, .medium)).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundColor(.tone(.warn))
            }
        }
        // One window, one sentence: its name, when it resets, how much is used.
        .accessibilityElement(children: .combine)
    }
}
