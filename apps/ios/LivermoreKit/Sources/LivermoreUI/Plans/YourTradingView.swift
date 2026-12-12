import Charts
import LivermoreKit
import SwiftUI

/// Pushes "Your trading" on the Plans stack.
struct YourTradingRoute: Hashable {}

/// A figure's colour by its sign once shown to the cent: the app's one pair,
/// and the quiet ink for zero (R56).
private func moneyColor(_ value: Double) -> Color {
    let cents = (value * 100).rounded()
    return cents > 0 ? .gain : cents < 0 ? .loss : .inkSecondary
}

// MARK: - The row on Plans

/// One row at the top of Plans (revamp G1). Opening Plans reads nothing for
/// it (R54): it shows figures only once the screen has read them this visit.
/// Signed out, it opens sign-in; with no broker linked, the link screen.
struct YourTradingRow: View {
    @Environment(AppSession.self) private var session
    @State private var signingIn = false

    var body: some View {
        if !session.isSignedIn {
            Button { signingIn = true } label: {
                Label("Sign in to see how you've traded", systemImage: "chart.bar.doc.horizontal")
                    .labelStyle(AdaptiveLabelStyle())
            }
            .accessibilityIdentifier("your-trading-sign-in")
            .sheet(isPresented: $signingIn) { SignInView() }
            .onChange(of: session.isSignedIn) { _, signedIn in if signedIn { signingIn = false } }
        } else if let status = session.brokerageLink.status, status.configured, !status.isLinked {
            // Known from a read made elsewhere (Today); Plans asks for nothing.
            NavigationLink { BrokerageView() } label: {
                Label("Link a broker to see how you've traded", systemImage: "link")
                    .labelStyle(AdaptiveLabelStyle())
            }
            .accessibilityIdentifier("your-trading-link")
        } else {
            NavigationLink(value: YourTradingRoute()) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your trading").font(.body.weight(.semibold))
                    if let latest = session.tradingRecord.latest {
                        // Label and figure apart, so the sign never wraps away
                        // from its number at the largest text sizes.
                        AdaptiveRow(alignment: .firstTextBaseline, spacing: 6) {
                            Text("Realised").font(.subheadline).foregroundStyle(.inkSecondary)
                            Text(MoneyText.signed(latest.record.realisedPnl))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(moneyColor(latest.record.realisedPnl))
                        }
                        Text(TradingRecordText.rowDates(latest.record, asked: latest.asked))
                            .font(.footnote).foregroundStyle(.inkSecondary)
                    } else {
                        Text("Your record from your broker: what you closed, won and lost.")
                            .font(.footnote).foregroundStyle(.inkSecondary)
                    }
                }
            }
            .accessibilityIdentifier("your-trading-row")
        }
    }

}

// MARK: - The screen

/// "Your trading" (revamp G1): the user's own record, read from their broker
/// through `GET /api/snaptrade/behavior`, formatted and never recomputed
/// (R46). Between the record and what was left out: the broker's own
/// figures (G3b), then worth changing and timing (G2).
struct YourTradingView: View {
    @Environment(AppSession.self) private var session
    @State private var range: TradingRange = .year

    private var store: TradingRecordStore { session.tradingRecord }
    private var link: BrokerageLink { session.brokerageLink }

    /// Why there is no record to read, before asking for one.
    private enum Gate { case signedOut, readingLink, noBroker, linksOff, linkFailed(String), open }

    private var gate: Gate {
        guard session.isSignedIn else { return .signedOut }
        guard let status = link.status else {
            if let failure = link.failure, !link.isLoading { return .linkFailed(failure.message) }
            return .readingLink
        }
        if !status.configured { return .linksOff }
        return status.isLinked ? .open : .noBroker
    }

    var body: some View {
        ScrollViewReader { proxy in
            list
            #if DEBUG
            // `-demoTradingAt worth|timing|leftout`, `-demoTradingRange 1M|6M|1Y`:
            // open on a block or range, for screenshots.
            .task {
                let args = ProcessInfo.processInfo.arguments
                func value(_ flag: String) -> String? {
                    args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
                }
                if let picked = value("-demoTradingRange").flatMap(TradingRange.init(rawValue:)) { range = picked }
                if let target = value("-demoTradingAt") {
                    try? await Task.sleep(for: .seconds(2))
                    proxy.scrollTo(target, anchor: .top)
                }
            }
            #endif
        }
    }

    private var list: some View {
        List {
            Group {
                if session.isDemo { SampleDataNotice() }
                switch gate {
                case .signedOut:
                    line("Sign in to see how you've traded.", id: "your-trading-signed-out")
                case .readingLink:
                    loadingSection
                case .noBroker:
                    Section {
                        Text("Link a broker to see how you've traded. Livermore reads your trades; it never places one.")
                            .foregroundStyle(.inkSecondary)
                        NavigationLink { BrokerageView() } label: { Label("Link a broker", systemImage: "link") }
                    }
                    .accessibilityIdentifier("your-trading-no-broker")
                case .linksOff:
                    line("Brokerage links aren't available right now.", id: "your-trading-links-off")
                case .linkFailed(let message):
                    Section {
                        Text(message).foregroundStyle(.inkSecondary)
                        Button("Try again") { Task { await link.refresh() } }
                    }
                case .open:
                    Section {
                        RangePicker(
                            options: TradingRange.picker, label: \.rawValue, isSelected: { $0 == range },
                            identifier: { "range-\($0.rawValue)" }, pick: { range = $0 }
                        )
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                    content(store.state(range) ?? .loading)
                    // The broker's own figures: their own reads, apart from
                    // the range (G3b, R53, R54).
                    BrokerFiguresSection(
                        returns: store.returns ?? .loading, values: store.values ?? .loading,
                        refusals: store.refusals, names: store.accountNames,
                        retry: { Task { await store.loadFigures(force: true) } }
                    )
                    if let record = store.state(range)?.record {
                        WorthChangingSection(record: record, asked: ask)
                    }
                    // Its own read, period and failure (G2, R50, R54).
                    TimingSection(state: store.timing ?? .loading) {
                        Task { await store.loadTiming(force: true) }
                    }
                    if let record = store.state(range)?.record {
                        LeftOutSection(record: record, range: range)
                    }
                }
            }
            .listRowBackground(Color.surface)
        }
        .screenBackground()
        .navigationTitle("Your trading")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            if session.isSignedIn, link.status == nil, !link.isLoading { await link.refresh() }
        }
        .task(id: TaskKey(range: range, open: isOpen)) {
            if isOpen { await store.load(range) }
        }
        .task(id: isOpen) {
            guard isOpen else { return }
            // Timing and the broker's figures load side by side, each once
            // per visit; names come from the link when it has them. The
            // trade list is read only when opened (H2a).
            async let timing: Void = store.loadTiming()
            async let figures: Void = store.loadFigures()
            async let names: Void = store.nameAccounts(known: link.accounts)
            _ = await (timing, figures, names)
        }
        .refreshable {
            if isOpen { await store.load(range, force: true) } else { await link.refresh() }
        }
    }

    private var isOpen: Bool { if case .open = gate { true } else { false } }

    private struct TaskKey: Equatable { let range: TradingRange; let open: Bool }

    private func line(_ text: String, id: String) -> some View {
        Section { Text(text).foregroundStyle(.inkSecondary) }.accessibilityIdentifier(id)
    }

    // MARK: States (R55)

    @ViewBuilder
    private func content(_ state: TradingRecordState) -> some View {
        switch state {
        case .loading:
            loadingSection
        case .loaded(let record):
            RecordSections(record: record, asked: ask, range: range, names: store.accountNames)
        case .nothingClosed(let record), .earlierSalesOnly(let record):
            Section {
                Text(TradingRecordText.dates(record, asked: ask)).font(.footnote).foregroundStyle(.inkSecondary)
                Text(state.line ?? "").foregroundStyle(.inkSecondary)
                CoverageLines(coverage: record.coverage, range: range, names: store.accountNames)
            } header: { Text("The record").sectionByline() }
            .accessibilityIdentifier("your-trading-nothing-closed")
            EveryTradeSection(range: range)
        case .noTrades:
            Section {
                Text(TradingRecordText.asked(ask)).font(.footnote).foregroundStyle(.inkSecondary)
                Text(state.line ?? "").foregroundStyle(.inkSecondary)
            } header: { Text("The record").sectionByline() }
            .accessibilityIdentifier("your-trading-no-trades")
        case .brokerUnreadable, .tooManyReads, .failed:
            Section {
                Text(state.line ?? "").foregroundStyle(.inkSecondary)
                Button("Try again") { Task { await store.load(range, force: true) } }
            }
            .accessibilityIdentifier("your-trading-failed")
        }
    }

    /// The dates this range's answer was asked with (R50). An answer is
    /// always stored with its dates; the fallback is never printed in practice.
    private var ask: TradingAsk { store.asked[range] ?? range.asked() }

    /// The page's shape while the broker is read.
    private var loadingSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                SkeletonBlock(height: 12, width: 220)
                SkeletonBlock(height: 34, width: 160)
                HStack(spacing: 10) { SkeletonBlock(height: 58); SkeletonBlock(height: 58) }
                SkeletonBlock(height: 70)
            }
            .padding(.vertical, 6)
            .accessibilityElement()
            .accessibilityLabel("Reading your trades from your broker")
        } header: { Text("The record").sectionByline() }
    }
}

// MARK: - The record (R46–R48)

private struct RecordSections: View {
    let record: TradingBehavior
    let asked: TradingAsk
    let range: TradingRange
    let names: [String: String]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                // Dates above the headline (R50).
                Text(TradingRecordText.dates(record, asked: asked))
                    .font(.footnote).foregroundStyle(.inkSecondary)
                    .accessibilityIdentifier("your-trading-dates")

                VStack(alignment: .leading, spacing: 2) {
                    Text("Realised profit and loss").font(.subheadline).foregroundStyle(.inkSecondary)
                    Text(MoneyText.signed(record.realisedPnl))
                        .heroFont()
                        .foregroundStyle(moneyColor(record.realisedPnl))
                        .accessibilityIdentifier("your-trading-realised")
                }
                .accessibilityElement(children: .combine)

                let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top),
                                    count: typeSize.isAccessibilitySize ? 1 : 2)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                    StatTile(label: "Closed trades", value: "\(record.roundTrips)")
                    if let hold = TradingRecordText.hold(record) {
                        StatTile(label: hold.label, value: hold.value)
                    }
                }

                if let block = TradingRecordText.winRate(record) {
                    WinRateView(block: block)
                }
                // What the answer rests on, and when it was read (R61, R64).
                CoverageLines(coverage: record.coverage, range: range, names: names)
            }
            .padding(.vertical, 6)
        } header: { Text("The record").sectionByline() }
        .accessibilityIdentifier("your-trading-answer")

        EveryTradeSection(range: range)

        if let held = TradingRecordText.held(record) {
            Section {
                HeldView(held: held)
            } header: { Text("How long you held").sectionByline() }
        }

        if let most = record.topSymbolsByTrades, !most.isEmpty {
            Section {
                ForEach(most, id: \.symbol) { SymbolRow(symbol: $0) }
            } header: { Text("Traded most").sectionByline() }
        }
        let byResult = TradingRecordText.byResult(record)
        if !byResult.isEmpty {
            Section {
                ForEach(byResult, id: \.symbol) { SymbolRow(symbol: $0) }
            } header: { Text("Made and lost the most").sectionByline() }
        }
    }
}

/// The win rate, its tally and both averages in one block (R47).
private struct WinRateView: View {
    let block: TradingRecordText.WinRateBlock

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(alignment: .firstTextBaseline, spacing: 8) {
                Text("Win rate").font(.subheadline).foregroundStyle(.inkSecondary)
                Text(block.rate).font(.title3.weight(.semibold).monospacedDigit())
                Text(block.tally).font(.subheadline).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            FigureRow(label: "Average win", value: block.averageWin)
            FigureRow(label: "Average loss", value: block.averageLoss)
            if let comparison = block.comparison {
                Text(comparison).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("your-trading-comparison")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.well, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
        .accessibilityIdentifier("your-trading-win-rate")
    }

}

/// A label and its figure on one line, and the figure under its label at
/// the accessibility sizes, where side by side broke both mid-word.
private struct FigureRow: View {
    let label: String
    let value: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).foregroundStyle(.inkSecondary)
                    Text(value).fontWeight(.medium).monospacedDigit()
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(label).foregroundStyle(.inkSecondary)
                    Spacer(minLength: 12)
                    Text(value).fontWeight(.medium).monospacedDigit()
                }
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Winners held against losers held (R48).
private struct HeldView: View {
    let held: TradingRecordText.HeldBlock

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FigureRow(label: "Winners held", value: held.winners)
            FigureRow(label: "Losers held", value: held.losers)
            Text(held.sentence).font(.subheadline).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.well, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
        .accessibilityIdentifier("your-trading-held")
    }

}

/// One stock: what was done in it and what it realised.
private struct SymbolRow: View {
    let symbol: TradedSymbol
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        AdaptiveRow(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(TradeCoverageText.symbol(symbol)).font(.body.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.inkSecondary)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            Text(MoneyText.signed(symbol.realisedPnl))
                .font(.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(moneyColor(symbol.realisedPnl))
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var text = "\(symbol.buys) \(symbol.buys == 1 ? "buy" : "buys"), \(symbol.sells) \(symbol.sells == 1 ? "sale" : "sales")"
        if symbol.avgHoldingDays != nil { text += " · held \(TradingRecordText.days(symbol.avgHoldingDays)) on average" }
        return text
    }
}

// MARK: - Worth changing (G2, R51)

/// From the same answer as the record, so it follows the range picked and
/// the record's dates. Nothing shows when the answer has no part of it.
private struct WorthChangingSection: View {
    let record: TradingBehavior
    let asked: TradingAsk

    var body: some View {
        let ceiling = WorthChangingText.ceiling(record)
        let none = WorthChangingText.noCeilingLine(record)
        let exits = WorthChangingText.exits(record)
        let fills = WorthChangingText.fills(record)
        if ceiling != nil || none != nil || exits != nil || fills != nil {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    // The record's own dates: this block is the same answer (R50).
                    Text(TradingRecordText.asked(asked)).font(.footnote).foregroundStyle(.inkSecondary)
                    if let ceiling {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ceiling.headline).heroFont()
                                .accessibilityIdentifier("worth-changing-ceiling")
                            Text(ceiling.sentence).font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        if let parts = WorthChangingText.parts(record) {
                            // The headline's own three parts, which add to it.
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(parts.rows, id: \.label) { FigureRow(label: $0.label, value: $0.value) }
                                ForEach(parts.notes, id: \.self) { note in
                                    Text(note).font(.footnote).foregroundStyle(.inkSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .accessibilityIdentifier("worth-changing-parts")
                        }
                    } else if let none {
                        Text(none).font(.subheadline).foregroundStyle(.inkSecondary)
                            .accessibilityIdentifier("worth-changing-no-ceiling")
                    }
                    if let exits { part("When you sold", exits, id: "worth-changing-exits") }
                    if let fills { part("The prices you filled at", fills, id: "worth-changing-fills") }
                }
                .padding(.vertical, 6)
            } header: { Text("Worth changing").sectionByline() }
            .id("worth")
        }
    }

    private func part(_ title: String, _ lines: [String], id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Text(line).font(.subheadline)
                    .foregroundStyle(index == lines.count - 1 ? Color.inkSecondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.well, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}

// MARK: - The broker's own figures (G3b, R53)

/// The broker's return figures and account values, per account, as the
/// broker reports them. Each block loads and fails alone (R54); accounts are
/// never added together.
private struct BrokerFiguresSection: View {
    let returns: BrokerReturnsState
    let values: BrokerValuesState
    let refusals: [BrokerFigureRefusal]
    let names: [String: String]
    let retry: () -> Void

    var body: some View {
        Section {
            Text(BrokerFiguresText.whose).font(.footnote).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("broker-whose")
            returnsBlock
            valuesBlock
            // One Try again for both blocks, and only when a figure failed:
            // a refusal does not change on retry.
            if returns == .refused || values == .refused, BrokerFiguresText.canRetry(refusals) {
                Button("Try again", action: retry).buttonStyle(.borderless)
                    .accessibilityIdentifier("broker-refused-retry")
            }
        } header: { Text("Your broker's figures").sectionByline() }
        .id("broker")
    }

    @ViewBuilder
    private var returnsBlock: some View {
        switch returns {
        case .loading:
            skeleton("Reading your broker's return figures")
        case .loaded(let rates):
            ForEach(Array(BrokerFiguresText.returns(rates, names: names).enumerated()), id: \.offset) { _, group in
                ReturnGroupView(group: group)
            }
            refused("returns", id: "broker-returns-refused")
        case .refused:
            refused("returns", id: "broker-returns-refused")
        default:
            failure(returns.line ?? "", canRetry: returns.canRetry, retry: retry, id: "broker-returns-line")
        }
    }

    /// Each account the broker refused this figure for, in words (R63).
    @ViewBuilder
    private func refused(_ figure: String, id: String) -> some View {
        let lines = BrokerFiguresText.refusals(refusals, figure: figure, names: names)
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(lines, id: \.self) { line in
                    Text(line).font(.subheadline).foregroundStyle(Color.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityIdentifier(id)
        }
    }

    @ViewBuilder
    private var valuesBlock: some View {
        switch values {
        case .loading:
            skeleton("Reading your account values")
        case .loaded(let points):
            ForEach(Array(BrokerFiguresText.values(points, names: names).enumerated()), id: \.offset) { index, series in
                ValueSeriesView(series: series).id("values-\(index)")
            }
            refused("values", id: "broker-values-refused")
        case .refused:
            refused("values", id: "broker-values-refused")
        default:
            failure(values.line ?? "", canRetry: values.canRetry, retry: retry, id: "broker-values-line")
        }
    }

    private func skeleton(_ label: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SkeletonBlock(height: 12, width: 180)
            SkeletonBlock(height: 80)
        }
        .padding(.vertical, 6)
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    private func failure(_ line: String, canRetry: Bool, retry: @escaping () -> Void, id: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(line).foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
            if canRetry { Button("Try again", action: retry).buttonStyle(.borderless) }
        }
        .accessibilityIdentifier(id)
    }
}

/// One account's return figures, shortest period first.
private struct ReturnGroupView: View {
    let group: BrokerFiguresText.ReturnGroup
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Return, \(group.account)").font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let asOf = group.asOf {
                Text(asOf).font(.footnote).foregroundStyle(.inkSecondary)
            }
            ForEach(group.rows, id: \.period) { row in
                AdaptiveRow(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.period).foregroundStyle(.inkSecondary)
                        if let asOf = row.asOf { Text(asOf).font(.caption).foregroundStyle(.inkSecondary) }
                    }
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 12) }
                    Text(row.value).fontWeight(.medium).monospacedDigit()
                        .foregroundStyle(color(row.points))
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.well, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
        .accessibilityIdentifier("broker-returns")
    }

    /// The app's one pair by the sign as printed; quiet ink for zero or none.
    private func color(_ points: Double?) -> Color {
        guard let points else { return .inkSecondary }
        let shown = (points * 100).rounded()
        return shown > 0 ? .gain : shown < 0 ? .loss : .inkSecondary
    }
}

/// One account's value over time: its own line, never summed with another.
private struct ValueSeriesView: View {
    let series: BrokerFiguresText.ValueSeries

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Account value, \(series.account)").font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let value = series.latestValue, let day = series.latestDay {
                AdaptiveRow(alignment: .firstTextBaseline, spacing: 6) {
                    Text(value).font(.title3.weight(.semibold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text(day).font(.subheadline).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if let dates = series.dates {
                Text(dates).font(.footnote).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if series.points.count > 1 {
                // The axis labels stop growing at the largest sizes, where
                // they overlapped; the dates and last value above say the
                // same in full size.
                chart.frame(height: 120)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityLabel("Account value, \(series.account)")
                    .accessibilityValue([series.dates, series.latest.map { "last \($0)" }].compactMap { $0 }.joined(separator: ", "))
            }
            ForEach([series.currency, series.skipped].compactMap { $0 }, id: \.self) { note in
                Text(note).font(.footnote).foregroundStyle(.inkSecondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.well, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
        .accessibilityIdentifier("broker-values")
    }

    private var chart: some View {
        let low = series.points.map(\.value).min() ?? 0
        let high = series.points.map(\.value).max() ?? 1
        let pad = max((high - low) * 0.08, high * 0.002)
        return Chart(series.points) { point in
            AreaMark(x: .value("Date", point.date), yStart: .value("Floor", low - pad), yEnd: .value("Value", point.value))
                .foregroundStyle(ChartStyle.fill(.brand))
            LineMark(x: .value("Date", point.date), y: .value("Value", point.value))
                .foregroundStyle(Color.brand)
                .lineStyle(ChartStyle.line)
        }
        .chartYScale(domain: (low - pad)...(high + pad))
        .chartXAxis {
            AxisMarks(values: .stride(by: .month, count: 3)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated), centered: false)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(Color.hairline)
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(amount.formatted(.number.notation(.compactName)))
                    }
                }
            }
        }
    }
}

// MARK: - Timing (G2, R50–R52)

/// Timing over the whole record the broker gave: its own dates, the two
/// costliest habits with their trades, how far trades went against the
/// user, and the measured share, always.
private struct TimingSection: View {
    let state: TradingTimingState
    let retry: () -> Void

    var body: some View {
        Section {
            switch state {
            case .loading:
                VStack(alignment: .leading, spacing: 10) {
                    SkeletonBlock(height: 12, width: 240)
                    SkeletonBlock(height: 90)
                    SkeletonBlock(height: 90)
                }
                .padding(.vertical, 6)
                .accessibilityElement()
                .accessibilityLabel("Reading your timing")
            case .loaded(let timing):
                Text(TimingText.dates(timing)).font(.footnote).foregroundStyle(.inkSecondary)
                    .accessibilityIdentifier("timing-dates")
                Text(TimingText.notAdditive).font(.footnote).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(TimingText.habits(timing), id: \.key) { HabitView(habit: $0) }
                if let against = TimingText.againstYou(timing) { AgainstYouView(against: against) }
                Text(TimingText.coverage(timing)).font(.footnote).foregroundStyle(.inkSecondary)
                    .accessibilityIdentifier("timing-coverage")
            case .nothingMeasured(let timing):
                Text(TimingText.dates(timing)).font(.footnote).foregroundStyle(.inkSecondary)
                Text(state.line ?? "").foregroundStyle(.inkSecondary)
                Text(TimingText.coverage(timing)).font(.footnote).foregroundStyle(.inkSecondary)
            case .brokerUnreadable, .tooManyReads, .failed:
                Text(state.line ?? "").foregroundStyle(.inkSecondary)
                Button("Try again", action: retry)
            }
        } header: { Text("Timing, whole record").sectionByline() }
        .id("timing")
        .accessibilityIdentifier("timing")
    }
}

/// One habit: what it cost, what that figure is, and the trades behind it.
private struct HabitView: View {
    let habit: TimingText.Habit
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(alignment: .firstTextBaseline, spacing: 12) {
                Text(habit.title).font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                // Side by side only: stacked, a spacer would open a gap.
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                    Text(habit.dollars).font(.body.weight(.semibold).monospacedDigit())
                    Text(habit.count).font(.footnote).foregroundStyle(.inkSecondary)
                }
            }
            .accessibilityElement(children: .combine)
            Text(habit.meaning).font(.footnote).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            // A habit with no trades draws no table.
            if !habit.rows.isEmpty {
                if typeSize.isAccessibilitySize {
                    ForEach(Array(habit.rows.enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.symbol).font(.subheadline.weight(.semibold))
                            if let units = row.units { Text(units).font(.footnote).foregroundStyle(.inkSecondary) }
                            Text("Opened \(row.opened)").font(.footnote).foregroundStyle(.inkSecondary)
                            ForEach(Array(zip(habit.columns, row.values).enumerated()), id: \.offset) { _, pair in
                                Text("\(pair.0): \(pair.1)").font(.footnote.monospacedDigit())
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                } else {
                    Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 6) {
                        GridRow {
                            Text("Trade, opened").gridColumnAlignment(.leading)
                            ForEach(habit.columns, id: \.self) { Text($0).multilineTextAlignment(.trailing) }
                        }
                        .font(.caption2.weight(.semibold)).foregroundStyle(.inkSecondary)
                        ForEach(Array(habit.rows.enumerated()), id: \.offset) { _, row in
                            GridRow {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(row.symbol).font(.footnote.weight(.semibold))
                                    if let units = row.units { Text(units).font(.caption2).foregroundStyle(.inkSecondary) }
                                    Text(row.opened).font(.caption2).foregroundStyle(.inkSecondary)
                                        .lineLimit(1).minimumScaleFactor(0.9)
                                }
                                .gridColumnAlignment(.leading)
                                ForEach(Array(row.values.enumerated()), id: \.offset) { _, value in
                                    Text(value).font(.footnote.monospacedDigit())
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if let shown = habit.shown {
                    Text(shown).font(.caption).foregroundStyle(.inkSecondary)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityIdentifier("timing-habit-\(habit.key)")
    }
}

/// How far trades went against the user while held, each with its count.
private struct AgainstYouView: View {
    let against: TimingText.AgainstYou

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How far trades went against you").font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let worked = against.worked { FigureRow(label: "Trades that worked (\(worked.count))", value: worked.value) }
            if let didnt = against.didnt { FigureRow(label: "Trades that didn't (\(didnt.count))", value: didnt.value) }
            Text(against.note).font(.footnote).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
        .accessibilityIdentifier("timing-against-you")
    }
}

// MARK: - What was left out (R49)

/// Every line, always on screen, never collapsed.
private struct LeftOutSection: View {
    let record: TradingBehavior
    let range: TradingRange

    var body: some View {
        Section {
            // Every trade left out, by reason, with its count and the stocks
            // named in it (H2a, R58); then the lines that are not reasons.
            let byReason = TradeCoverageText.leftOut(record.coverage, record: record)
            ForEach(byReason, id: \.self) { line in
                Text(line).font(.footnote).foregroundStyle(Color.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !byReason.isEmpty {
                NavigationLink { TradeListView(range: range, filter: .leftOut) } label: {
                    Text("See the trades left out").font(.footnote)
                }
                .accessibilityIdentifier("your-trading-left-out-list")
            }
            if record.coverage == nil {
                // An answer with no coverage block: the G1 lines, all of them.
                ForEach(Array(TradingRecordText.leftOut(record).enumerated()), id: \.offset) { _, line in
                    Text(line.text).font(.footnote)
                        .foregroundStyle(line.dropsAStock ? Color.caution : .inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ForEach(TradingRecordText.leftOutContext(record), id: \.self) { line in
                    Text(line).font(.footnote).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: { Text("What was left out").sectionByline() }
        .id("leftout")
        .accessibilityIdentifier("your-trading-left-out")
    }
}

// MARK: - What the answer rests on (H2a, R58, R61, R63, R64)

/// The count of trades read and left out, which opens the list; any account
/// that could not be read; and when the record was read.
private struct CoverageLines: View {
    let coverage: TradeCoverage?
    let range: TradingRange
    let names: [String: String]

    var body: some View {
        if let count = TradeCoverageText.readCount(coverage) {
            VStack(alignment: .leading, spacing: 6) {
                NavigationLink {
                    TradeListView(range: range, filter: (coverage?.leftOut ?? 0) > 0 ? .leftOut : .all)
                } label: {
                    Text(count).font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("your-trading-read-count")
                if let main = TradeCoverageText.mainReason(coverage) {
                    Text(main).font(.subheadline).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("your-trading-main-reason")
                }
                if let unread = TradeCoverageText.unread(coverage, names: names) {
                    Text(unread).font(.subheadline).foregroundStyle(Color.caution)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("your-trading-unread")
                }
                Text(TradeCoverageText.readTime(coverage)).font(.footnote).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("your-trading-read-time")
            }
        }
    }
}

/// The row that opens every trade in the range.
private struct EveryTradeSection: View {
    let range: TradingRange

    var body: some View {
        Section {
            NavigationLink { TradeListView(range: range, filter: .all) } label: {
                Label("Every trade in this range", systemImage: "list.bullet.rectangle")
                    .labelStyle(AdaptiveLabelStyle())
            }
            .accessibilityIdentifier("your-trading-every-trade")
        }
        .id("trades")
    }
}

// MARK: - The trade list (H2a)

/// Every buy, sale and option event in the range, each with its status in
/// words. Read when opened, never with the screen (R54).
struct TradeListView: View {
    @Environment(AppSession.self) private var session
    let range: TradingRange
    @State var filter: TradeFilter

    private var store: TradingRecordStore { session.tradingRecord }

    var body: some View {
        List {
            Group {
                if session.isDemo { SampleDataNotice() }
                Section {
                    Picker("Show", selection: $filter) {
                        ForEach(TradeFilter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("trade-list-filter")
                    if let asked = store.asked[range] {
                        Text(TradingRecordText.asked(asked)).font(.footnote).foregroundStyle(.inkSecondary)
                    }
                }
                switch store.trades[range] ?? .loading {
                case .loading:
                    Section {
                        ForEach(0..<6, id: \.self) { _ in SkeletonBlock(height: 44) }
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Reading your trades")
                case .loaded(let list):
                    let rows = filter.rows(list)
                    let accounts = (list.rows ?? []).map(\.accountId)
                    let several = Set(accounts).count > 1
                    if let unread = TradeCoverageText.unread(list.coverage, names: store.accountNames) {
                        Section {
                            Text(unread).font(.subheadline).foregroundStyle(Color.caution)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("trade-list-unread")
                        }
                    }
                    Section {
                        if rows.isEmpty {
                            Text(filter == .leftOut ? "No trade was left out in this range." : "No buys or sales in this range.")
                                .foregroundStyle(.inkSecondary)
                        }
                        ForEach(rows, id: \.row) { row in
                            TradeRowLine(
                                row: row,
                                account: several ? TradeCoverageText.account(row.accountId, among: accounts, names: store.accountNames) : nil
                            )
                        }
                    } footer: {
                        if let tally = TradeCoverageText.tally(list.coverage) {
                            Text(tally).font(.footnote)
                        }
                    }
                    .accessibilityIdentifier("trade-list-rows")
                case let state:
                    Section {
                        Text(state.line ?? "").foregroundStyle(.inkSecondary)
                        Button("Try again") { Task { await store.loadTrades(range, force: true) } }
                    }
                }
            }
            .listRowBackground(Color.surface)
        }
        .screenBackground()
        .navigationTitle(filter == .leftOut ? "Trades left out" : "Every trade")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await store.loadTrades(range) }
        .refreshable { await store.loadTrades(range, force: true) }
    }
}

/// One trade: what was done, in what, and what became of it.
private struct TradeRowLine: View {
    let row: BrokerTradeRow
    /// Named only when the list spans more than one account.
    let account: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            AdaptiveRow(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(TradeCoverageText.side(row)) \(TradeCoverageText.instrument(row))")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                if let day = TradingRecordText.day(row.date) {
                    Text(day).font(.footnote).foregroundStyle(.inkSecondary)
                }
            }
            if let quantity = TradeCoverageText.quantity(row) {
                Text(quantity).font(.footnote.monospacedDigit()).foregroundStyle(.inkSecondary)
            }
            if let account {
                Text(account).font(.footnote).foregroundStyle(.inkSecondary)
            }
            Text(TradeCoverageText.status(row)).font(.footnote)
                .foregroundStyle(statusColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var statusColor: Color {
        switch row.status {
        case "counted": row.realised.map(moneyColor) ?? .inkSecondary
        case "open": .inkSecondary
        default: .caution
        }
    }
}
