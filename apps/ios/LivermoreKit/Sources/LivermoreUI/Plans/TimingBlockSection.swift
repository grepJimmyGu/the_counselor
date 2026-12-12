import LivermoreKit
import SwiftUI

// Timing, drawn (revamp I3, R80–R84). Open; the whole record, its own dates;
// loads on its own after the record (R54). Each chart has its numbers as
// text beside it, one spoken summary, and marks that are not colour alone.

struct TimingBlockSection: View {
    let state: TradingTimingState
    /// Set by a tap; the page's list opens it (one destination per kind,
    /// so each row opens its own screen inside one List row).
    @Binding var openPosition: TimingBlock.PositionLine?
    @Binding var openTest: String?
    let retry: () -> Void
    @State private var allPositions = false

    var body: some View {
        Section {
            switch state {
            case .loading:
                // The block's height, so nothing jumps when it arrives.
                VStack(alignment: .leading, spacing: 12) {
                    SkeletonBlock(height: 12, width: 240)
                    SkeletonBlock(height: 220)
                    SkeletonBlock(height: 150)
                    SkeletonBlock(height: 180)
                }
                .padding(.vertical, 6)
                .accessibilityElement()
                .accessibilityLabel("Reading your timing")
                .accessibilityIdentifier("timing-loading")
            case .loaded(let timing):
                loaded(timing)
            case .nothingMeasured(let timing):
                VStack(alignment: .leading, spacing: 8) {
                    Text(TimingText.dates(timing)).font(.footnote).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(state.line ?? "").foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
                    Text(TimingText.coverage(timing)).font(.footnote).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
                .accessibilityIdentifier("timing-nothing")
            case .brokerUnreadable, .tooManyReads, .failed:
                VStack(alignment: .leading, spacing: 8) {
                    Text(state.line ?? "").foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
                    if state.canRetry { Button("Try again", action: retry).frame(minHeight: 44).buttonStyle(.borderless) }
                }
                .padding(.vertical, 6)
                .accessibilityIdentifier("timing-failed")
            }
        } header: { Text("Timing").sectionByline() }
        .id("timing")
        .accessibilityIdentifier("timing")
    }

    /// Each card is its own List row: as one row the block outgrew the
    /// height a row can draw at the largest text size and came out blank.
    @ViewBuilder private func loaded(_ timing: TradingTimingView) -> some View {
        Group {
            // The two notes together, one row: apart they read as two
            // unrelated blocks (I4).
            VStack(alignment: .leading, spacing: 6) {
                Text(TimingText.dates(timing))
                    .accessibilityIdentifier("timing-dates")
                Text(TimingText.notAdditive)
            }
            .font(.footnote).foregroundStyle(.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
            if let positions = TimingBlock.positions(timing) {
                PositionsCard(positions: positions, showAll: $allPositions, open: { openPosition = $0 })
            }
            ProfilesCard(buy: TimingBlock.afterBuy(timing), sell: TimingBlock.afterSell(timing))
            if let rows = TimingBlock.outcomes(timing) {
                OutcomesCard(rows: rows, counted: TimingBlock.outcomesCounted(timing), leaks: timing.leaks ?? [], open: { openTest = $0 })
            }
            if TimingBlock.kept(timing) != nil || TimingText.againstYou(timing) != nil {
                ExcursionCard(kept: TimingBlock.kept(timing), against: TimingText.againstYou(timing),
                              workedMae: timing.excursions?.winnerMae, didntMae: timing.excursions?.loserMae)
            }
            if let setups = TimingBlock.setups(timing) {
                SetupsCard(rows: setups)
            }
            Text(TimingText.coverage(timing)).font(.footnote).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("timing-coverage")
        }
        .padding(.vertical, 4)
        .listRowSeparator(.hidden)
    }
}

// MARK: - A card

private struct TimingCard<Content: View>: View {
    let title: String
    let id: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.well, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
        .accessibilityIdentifier(id)
    }
}

private func note(_ text: String) -> some View {
    Text(text).font(.footnote).foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
}

// MARK: - Every closed position (R80)

private struct PositionsCard: View {
    let positions: TimingBlock.Positions
    @Binding var showAll: Bool
    let open: (TimingBlock.PositionLine) -> Void

    var body: some View {
        TimingCard(title: "Every closed position, from your buy", id: "timing-positions") {
            Legend()
            note(TimingBlock.positionsMeasured)
            let shown = showAll ? positions.lines : Array(positions.lines.prefix(TimingBlock.positionsShown))
            ScaleAxis(low: positions.low, high: positions.high)
            VStack(spacing: 0) {
                ForEach(shown) { line in
                    Button { open(line) } label: {
                        PositionRow(line: line, low: positions.low, high: positions.high)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("timing-position-\(line.symbol)")
                }
            }
            if positions.lines.count > TimingBlock.positionsShown {
                Button(showAll ? "Show the newest \(TimingBlock.positionsShown)" : "Show all \(positions.lines.count)") {
                    showAll.toggle()
                }
                .font(.subheadline).frame(minHeight: 44)
                .accessibilityIdentifier("timing-positions-all")
                // Borderless: inside a List row a default button takes a tap
                // anywhere in the row (it toggled when a position was opened).
                .buttonStyle(.borderless)
            }
            if !positions.sameDay.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Same-day positions").font(.footnote.weight(.semibold))
                    note(TimingBlock.sameDayWhy)
                    ForEach(positions.sameDay) { row in
                        // The date drops under the ticker when the line does
                        // not fit, so a ticker is never broken across lines.
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text(row.symbol).font(.footnote.weight(.semibold).monospaced()).fixedSize()
                                Text(row.day).font(.footnote).foregroundStyle(.inkSecondary).fixedSize()
                                Spacer()
                                Text(row.result).font(.footnote.monospacedDigit()).fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(row.symbol).font(.footnote.weight(.semibold).monospaced()).fixedSize()
                                    Spacer(minLength: 6)
                                    Text(row.result).font(.footnote.monospacedDigit()).fixedSize()
                                }
                                Text(row.day).font(.footnote).foregroundStyle(.inkSecondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .accessibilityIdentifier("timing-same-day")
            }
            if let held = positions.stillHeld { note(held) }
            if let capped = positions.capped { note(capped) }
            if positions.undrawn > 0 {
                note("\(positions.undrawn) more \(positions.undrawn == 1 ? "position has" : "positions have") no daily prices for the days held, so \(positions.undrawn == 1 ? "it isn't" : "they aren't") drawn.")
            }
        }
    }
}

private func x(_ v: Double, low: Double, high: Double, width: CGFloat) -> CGFloat {
    high > low ? CGFloat((v - low) / (high - low)) * width : width / 2
}

private struct ScaleAxis: View {
    let low: Double
    let high: Double
    /// Grows with the text size up to the first accessibility size, so the
    /// labels stay readable without crowding the scale (each line's spoken
    /// label carries its numbers at any size).
    @ScaledMetric(relativeTo: .caption2) private var height: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = min(height, 30)
            // Half of "Your buy" at this size, so it never runs off an edge.
            let half = h * 2.1
            ZStack {
                Text(PercentText.signed(low, decimals: 0)).fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(PercentText.signed(high, decimals: 0)).fixedSize()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Text("Your buy").fixedSize()
                    .position(x: min(max(x(0, low: low, high: high, width: w), half), w - half), y: h / 2)
            }
            .frame(width: w, height: h)
            .font(.caption2).foregroundStyle(.inkSecondary)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .frame(height: min(height, 30))
        .accessibilityHidden(true)
    }
}

/// The chart's four marks, each drawn as it is on the lines, with its words,
/// one under another in the order a position happens.
private struct Legend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(TimingBlock.LegendMark.allCases, id: \.self) { item($0) }
        }
        .font(.caption).foregroundStyle(.inkSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TimingBlock.positionsKey)
        .accessibilityIdentifier("timing-legend")
    }

    private func item(_ mark: TimingBlock.LegendMark) -> some View {
        HStack(spacing: 6) {
            LegendMarkView(mark: mark).frame(width: 22, height: 16)
            Text(TimingBlock.legendLabel(mark)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct LegendMarkView: View {
    let mark: TimingBlock.LegendMark
    var body: some View {
        switch mark {
        case .buy: Rectangle().fill(Color.primary).frame(width: 1.5, height: 16)
        case .held: Capsule().fill(Color.brand.opacity(0.28)).frame(width: 22, height: 6)
        case .sold: Circle().fill(Color.brand).frame(width: 9, height: 9)
        case .after: Circle().strokeBorder(Color.primary, lineWidth: 1.5).frame(width: 10, height: 10)
        }
    }
}

private struct PositionRow: View {
    let line: TimingBlock.PositionLine
    let low: Double
    let high: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Dates beside the ticker when they fit; under it when not.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(line.symbol).font(.footnote.weight(.semibold).monospaced()).fixedSize()
                    Text(line.dates).font(.caption).foregroundStyle(.inkSecondary).fixedSize()
                    Spacer(minLength: 6)
                    result
                }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(line.symbol).font(.footnote.weight(.semibold).monospaced()).fixedSize()
                        Spacer(minLength: 6)
                        result
                    }
                    Text(line.dates).font(.caption).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            GeometryReader { geo in
                let w = geo.size.width
                let lo = x(line.low, low: low, high: high, width: w)
                let hi = x(line.high, low: low, high: high, width: w)
                ZStack(alignment: .topLeading) {
                    Capsule().fill(Color.brand.opacity(0.28))
                        .frame(width: max(hi - lo, 2), height: 6).position(x: (lo + hi) / 2, y: 8)
                    // Entry: the tick at 0.
                    Rectangle().fill(Color.primary).frame(width: 1.5, height: 16)
                        .position(x: x(0, low: low, high: high, width: w), y: 8)
                    // Sold: a filled dot.
                    Circle().fill(Color.brand).frame(width: 9, height: 9)
                        .position(x: x(line.sold, low: low, high: high, width: w), y: 8)
                    // 20 trading days after the sale: a ring.
                    if let ring = line.ring {
                        Circle().strokeBorder(Color.primary, lineWidth: 1.5).frame(width: 10, height: 10)
                            .position(x: x(ring, low: low, high: high, width: w), y: 8)
                    }
                }
            }
            .frame(height: 16)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.spoken)
        .accessibilityHint("Opens the position's figures")
    }

    private var result: some View {
        HStack(spacing: 4) {
            Text(line.result).font(.footnote.monospacedDigit()).fixedSize()
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.inkSecondary)
        }
    }
}

/// One position's own figures, each from the backend.
struct PositionEvidenceView: View {
    @Environment(AppSession.self) private var session
    let line: TimingBlock.PositionLine

    var body: some View {
        let e = line.episode
        List {
            Group {
                if session.isDemo { SampleDataNotice() }
                Section {
                    row("Held", line.dates)
                    if let units = e.units { row("Shares", "\(Int(units.rounded()))") }
                    if let buy = e.entryPrice { row("Average buy", MoneyText.plain(buy)) }
                    if let exit = e.exitPrice { row("Average sale", MoneyText.plain(exit)) }
                    row("Result", line.result)
                } header: { Text(line.symbol).sectionByline() }
                Section {
                    row("Deepest fall while held", PercentText.signed(line.low, decimals: 1))
                    row("Best point while held", PercentText.signed(line.high, decimals: 1))
                    if let ring = line.ring { row("20 trading days after the sale", PercentText.signed(ring, decimals: 1)) }
                } header: { Text("From your average buy").sectionByline() } footer: {
                    Text("Measured on daily prices: the lowest low and the highest high of the days you held.").foregroundStyle(.inkSecondary)
                }
                Section {
                    if let five = e.afterExit5d { row("5 trading days later", PercentText.signed(five, decimals: 1)) }
                    if let twenty = e.afterExit20d { row("20 trading days later", PercentText.signed(twenty, decimals: 1)) }
                } header: { Text("The stock after the sale, from the sale price").sectionByline() }
                Section {
                    row("Test it met", TimingBlock.outcomeTitles[e.outcome ?? "none"] ?? (e.outcome ?? ""))
                    row("At the buy", TimingBlock.setupTests[e.setup ?? "unclassified"] ?? (e.setup ?? ""))
                }
                Section {
                    NavigationLink { CompanyView(symbol: line.symbol) } label: { Text("\(line.symbol)'s page") }
                }
            }
            .listRowBackground(Color.surface)
        }
        .screenBackground()
        .navigationTitle("The position's figures")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func row(_ label: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(.inkSecondary)
                Spacer(minLength: 12)
                Text(value).monospacedDigit().multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label).foregroundStyle(.inkSecondary)
                Text(value).monospacedDigit()
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - After you buy, and after you sell (R81)

private struct ProfilesCard: View {
    let buy: TimingBlock.Profile?
    let sell: TimingBlock.Profile?

    var body: some View {
        if buy != nil || sell != nil {
            TimingCard(title: "The stock after you buy, and after you sell", id: "timing-profiles") {
                note("1, 3, 5, 10 and 20 trading days on. The band is the middle half of the moves, the line their middle value.")
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) { charts }
                    VStack(alignment: .leading, spacing: 14) { charts }
                }
            }
        }
    }

    @ViewBuilder private var charts: some View {
        if let buy { ProfileChart(profile: buy).frame(minWidth: 150) }
        if let sell { ProfileChart(profile: sell).frame(minWidth: 150) }
    }
}

private struct ProfileChart: View {
    let profile: TimingBlock.Profile

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(profile.title).font(.footnote.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Text(profile.subtitle).font(.caption2).foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
            chart.frame(height: 96)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(profile.spoken)
            HStack {
                ForEach(profile.points) { p in
                    // Never broken mid-label ("10" over "d"): one line,
                    // grown only to a size five fit across.
                    Text("\(p.horizon)d").lineLimit(1).fixedSize().frame(maxWidth: .infinity)
                }
            }
            .font(.caption2).foregroundStyle(.inkSecondary)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            if !profile.consistent {
                Text(TimingBlock.noPattern).font(.caption).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("timing-no-pattern")
            }
            // The numbers, as a headed table; worded out when it does not
            // fit across.
            ViewThatFits(in: .horizontal) {
                table
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(measured) { p in
                        Text(TimingBlock.profileLine(p, consistent: profile.consistent))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.caption2.monospacedDigit()).foregroundStyle(.inkSecondary)
            .padding(.top, 4)
            .accessibilityHidden(true)
        }
    }

    private var measured: [TimingBlock.ProfilePoint] { profile.points.filter { $0.n > 0 } }

    private static let twoLines = ["Trading days after": "Trading\ndays after", "Middle value": "Middle\nvalue", "Middle half": "Middle\nhalf"]

    private var table: some View {
        let columns = TimingBlock.profileColumns(consistent: profile.consistent)
        return Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
            GridRow(alignment: .bottom) {
                ForEach(columns, id: \.self) { c in
                    // Headers on two lines, so the table fits across a phone.
                    Text(Self.twoLines[c] ?? c).font(.caption2.weight(.semibold)).fixedSize()
                        .multilineTextAlignment(c == columns.first ? .leading : .trailing)
                        .gridColumnAlignment(c == columns.first ? .leading : .trailing)
                }
            }
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(measured) { p in
                GridRow {
                    ForEach(Array(TimingBlock.profileCells(p, consistent: profile.consistent).enumerated()), id: \.offset) { _, cell in
                        Text(cell).fixedSize()
                    }
                }
            }
        }
    }

    private var chart: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let pts = profile.points
            let vals: [Double] = pts.flatMap { p -> [Double] in [p.q1, p.q3, p.median].compactMap { $0 } } + [0]
            let lo = vals.min() ?? 0, hi = vals.max() ?? 0
            let span = max(hi - lo, 0.001)
            let step = pts.count > 1 ? w / CGFloat(pts.count) : w
            let xAt = { (i: Int) in step * (CGFloat(i) + 0.5) }
            let yAt = { (v: Double) in h - CGFloat((v - lo) / span) * h }
            ZStack {
                // Zero, dashed.
                Path { p in p.move(to: CGPoint(x: 0, y: yAt(0))); p.addLine(to: CGPoint(x: w, y: yAt(0))) }
                    .stroke(Color.inkSecondary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                // The middle half, as a band.
                Path { p in
                    let measured = pts.enumerated().filter { $0.element.q1 != nil && $0.element.q3 != nil && $0.element.n > 0 }
                    guard let first = measured.first else { return }
                    p.move(to: CGPoint(x: xAt(first.offset), y: yAt(first.element.q3!)))
                    for m in measured.dropFirst() { p.addLine(to: CGPoint(x: xAt(m.offset), y: yAt(m.element.q3!))) }
                    for m in measured.reversed() { p.addLine(to: CGPoint(x: xAt(m.offset), y: yAt(m.element.q1!))) }
                    p.closeSubpath()
                }
                .fill(Color.brand.opacity(0.18))
                if profile.consistent {
                    Path { p in
                        let measured = pts.enumerated().filter { $0.element.median != nil && $0.element.n > 0 }
                        guard let first = measured.first else { return }
                        p.move(to: CGPoint(x: xAt(first.offset), y: yAt(first.element.median!)))
                        for m in measured.dropFirst() { p.addLine(to: CGPoint(x: xAt(m.offset), y: yAt(m.element.median!))) }
                    }
                    .stroke(Color.brand, lineWidth: 2)
                    ForEach(Array(pts.enumerated()), id: \.offset) { i, p in
                        if let m = p.median, p.n > 0 {
                            Circle().fill(Color.brand).frame(width: 6, height: 6).position(x: xAt(i), y: yAt(m))
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Which test each position met (R82)

private struct OutcomesCard: View {
    let rows: [TimingBlock.OutcomeRow]
    let counted: String?
    let leaks: [TimingHabit]
    let open: (String) -> Void

    var body: some View {
        TimingCard(title: TimingBlock.outcomesTitle, id: "timing-outcomes") {
            note(TimingBlock.outcomesNote)
            ForEach(rows) { row in
                let leak = leaks.first { $0.key == row.key && !($0.trades ?? []).isEmpty }
                if row.costly, leak != nil {
                    Button { open(row.key) } label: { OutcomeLine(row: row, opens: true) }
                        .buttonStyle(.plain)
                } else {
                    OutcomeLine(row: row, opens: false)
                }
            }
            if let counted { note(counted) }
        }
    }
}

private struct OutcomeLine: View {
    let row: TimingBlock.OutcomeRow
    let opens: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.title).font(.footnote).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text(row.countText).font(.footnote.weight(.semibold).monospacedDigit()).fixedSize()
                if opens { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.inkSecondary) }
            }
            if row.count > 0 { Squares(count: row.count, filled: row.costly) }
            if let whatIf = row.whatIf {
                Text(whatIf).font(.caption).foregroundStyle(.inkSecondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timing-outcome-\(row.key)")
    }
}

/// One square per position: filled for the costly tests, outlined for the
/// rest, so the difference is not colour alone.
private struct Squares: View {
    let count: Int
    let filled: Bool
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 10, maximum: 10), spacing: 3)], alignment: .leading, spacing: 3) {
            ForEach(0..<count, id: \.self) { _ in
                if filled {
                    RoundedRectangle(cornerRadius: 2).fill(Color.caution).frame(width: 10, height: 10)
                } else {
                    RoundedRectangle(cornerRadius: 2).strokeBorder(Color.inkSecondary, lineWidth: 1.2).frame(width: 10, height: 10)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Kept of the best gain; how far it went against you (R83)

private struct ExcursionCard: View {
    let kept: TimingBlock.Kept?
    let against: TimingText.AgainstYou?
    let workedMae: Double?
    let didntMae: Double?

    var body: some View {
        TimingCard(title: "Kept of the best gain, and how far it went against you", id: "timing-excursions") {
            if let kept {
                VStack(alignment: .leading, spacing: 4) {
                    Bar(share: kept.share, label: kept.value, color: .gain)
                    note(kept.line)
                }
                .accessibilityElement(children: .combine)
            }
            if let against {
                let worked = workedMae, didnt = didntMae
                let deepest = max(abs(worked ?? 0), abs(didnt ?? 0), 0.001)
                VStack(alignment: .leading, spacing: 6) {
                    Text("The deepest fall while you held").font(.footnote.weight(.semibold))
                    if let w = against.worked {
                        Text("Trades that worked, \(w.count)").font(.caption).foregroundStyle(.inkSecondary)
                        Bar(share: abs(worked ?? 0) / deepest, label: w.value, color: .inkSecondary)
                    }
                    if let d = against.didnt {
                        Text("Trades that didn't, \(d.count)").font(.caption).foregroundStyle(.inkSecondary)
                        Bar(share: abs(didnt ?? 0) / deepest, label: d.value, color: .loss)
                    }
                    note(against.note)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("timing-against-you")
            }
        }
    }
}

private struct Bar: View {
    let share: Double
    let label: String
    let color: Color
    var body: some View {
        HStack(spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.hairline)
                    Capsule().fill(color).frame(width: max(geo.size.width * CGFloat(min(max(share, 0), 1)), 4))
                }
            }
            .frame(height: 10)
            Text(label).font(.footnote.weight(.semibold).monospacedDigit()).fixedSize()
        }
    }
}

// MARK: - By setup (R84)

private struct SetupsCard: View {
    let rows: [TimingBlock.SetupRow]

    var body: some View {
        TimingCard(title: "What the chart looked like when you bought", id: "timing-setups") {
            note(TimingBlock.setupsNote)
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 6) {
                    Text(row.test).font(.footnote.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), alignment: .leading)], alignment: .leading, spacing: 4) {
                        cell(TimingBlock.setupColumns[0], row.positions)
                        if let withResult = row.withResult { cell(TimingBlock.setupColumns[1], withResult) }
                        cell(TimingBlock.setupColumns[2], row.wins)
                        cell(TimingBlock.setupColumns[3], row.result)
                        cell(TimingBlock.setupColumns[4], row.deepest)
                        cell(TimingBlock.setupColumns[5], row.kept)
                    }
                }
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.hairline).frame(height: 0.5) }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("timing-setup-\(row.key)")
            }
        }
    }

    private func cell(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.caption2).foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
            Text(value).font(.footnote.weight(.semibold).monospacedDigit())
        }
    }
}
