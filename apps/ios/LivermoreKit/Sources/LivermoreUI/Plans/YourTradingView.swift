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
                        Text(rowDates(latest.range, latest.record))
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

    private func rowDates(_ range: TradingRange, _ record: TradingBehavior) -> String {
        if let first = TradingRecordText.day(record.windowStart), let last = TradingRecordText.day(record.windowEnd) {
            return "\(range.label), trades \(first) to \(last)"
        }
        return range.label
    }
}

// MARK: - The screen

/// "Your trading" (revamp G1): the user's own record, read from their broker
/// through `GET /api/snaptrade/behavior`, formatted and never recomputed
/// (R46). The broker's own figures (G3) and worth changing and timing (G2)
/// will sit between the record and what was left out.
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
            RecordSections(record: record, range: range)
            LeftOutSection(record: record)
        case .nothingClosed(let record):
            Section {
                Text(dates(record)).font(.footnote).foregroundStyle(.inkSecondary)
                Text(state.line ?? "").foregroundStyle(.inkSecondary)
            } header: { Text("The record").sectionByline() }
            .accessibilityIdentifier("your-trading-nothing-closed")
            LeftOutSection(record: record)
        case .noTrades:
            Section {
                Text(askedLine).font(.footnote).foregroundStyle(.inkSecondary)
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

    private var askedLine: String {
        let start = range.startDate()
        return "\(range.label): \(TradingRecordText.day(start) ?? start) to today."
    }

    private func dates(_ record: TradingBehavior) -> String {
        TradingRecordText.dates(record, range: range, asked: range.startDate())
    }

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
    let range: TradingRange
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                // Dates above the headline (R50).
                Text(TradingRecordText.dates(record, range: range, asked: range.startDate()))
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
                if let held = TradingRecordText.held(record) {
                    HeldView(held: held)
                }
            }
            .padding(.vertical, 6)
        } header: { Text("The record").sectionByline() }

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

    var body: some View {
        AdaptiveRow(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(symbol.symbol).font(.body.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.inkSecondary)
            }
            Spacer(minLength: 8)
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

// MARK: - What was left out (R49)

/// Every line, always on screen, never collapsed.
private struct LeftOutSection: View {
    let record: TradingBehavior

    var body: some View {
        Section {
            ForEach(Array(TradingRecordText.leftOut(record).enumerated()), id: \.offset) { _, line in
                Text(line).font(.footnote)
                    .foregroundStyle(line.contains("left out of everything") ? Color.caution : .inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: { Text("What was left out").sectionByline() }
        .accessibilityIdentifier("your-trading-left-out")
    }
}
