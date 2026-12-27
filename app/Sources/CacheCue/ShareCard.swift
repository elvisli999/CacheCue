import AppKit
import SwiftUI
import CacheCueCore

/// The week as a picture to post: the hit rate, what going cold rewrote, what compacting took
/// off, and the week's value at API prices. It carries no project name, nothing that says
/// what the work was.
struct ShareCard: View {
    let week: Week
    let strings: Strings

    static let size = CGSize(width: 600, height: 315)
    private static let ink = Color(white: 0.96)
    private static let faint = Color(white: 0.62)
    private static let moon = Color(nsColor: Palette.terracottaLight)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BrandMark(size: 28)
                Text(strings.shareTitle).font(.rounded(17, .bold)).foregroundColor(Self.ink)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 28) {
                if let hit = week.hit {
                    figure("\(hit)%", strings.avgHit)
                }
                if week.usd >= 1 {
                    figure(week.usd >= 100 ? String(format: "$%.0f", week.usd) : ColdCost.dollars(week.usd), strings.costEquivalent)
                }
                Spacer(minLength: 0)
                bars
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 5) {
                line("snowflake", week.coldLine(strings))
                if let compacts = week.compactLine(strings) {
                    line("arrow.down.right.and.arrow.up.left", compacts)
                }
            }
            Spacer(minLength: 0)
            Text("CacheCue · github.com/elvisli999/CacheCue").font(.rounded(10, .semibold)).foregroundColor(Self.faint)
        }
        .padding(28)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Color(white: 0.08))
        .environment(\.colorScheme, .dark)
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.rounded(54, .bold)).monospacedDigit().foregroundColor(Self.moon)
            Text(label).font(.rounded(12, .semibold)).foregroundColor(Self.faint)
        }
        .fixedSize()
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundColor(Self.faint).frame(width: 14)
            Text(text).font(.rounded(13, .semibold)).monospacedDigit().foregroundColor(Self.ink)
        }
    }

    /// Seven days of tokens written again, today last.
    private var bars: some View {
        let peak = max(week.daily.max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(week.daily.enumerated()), id: \.offset) { _, tokens in
                RoundedRectangle(cornerRadius: 3)
                    .fill(tokens > 0 ? Self.moon.opacity(0.85) : Color(white: 0.2))
                    .frame(width: 12, height: max(4, 64 * CGFloat(tokens / peak)))
            }
        }
        .frame(height: 64, alignment: .bottom)
    }

    /// The card as a picture, at twice its points.
    @MainActor
    static func image(week: Week, strings: Strings) -> NSImage? {
        let renderer = ImageRenderer(content: ShareCard(week: week, strings: strings))
        renderer.scale = 2
        return renderer.nsImage
    }

    /// Puts the picture on the clipboard; false when it could not be drawn.
    @MainActor
    static func copy(week: Week, strings: Strings) -> Bool {
        guard let image = image(week: week, strings: strings) else { return false }
        let board = NSPasteboard.general
        board.clearContents()
        return board.writeObjects([image])
    }
}
