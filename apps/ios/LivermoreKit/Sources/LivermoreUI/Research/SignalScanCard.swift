import LivermoreAPI
import LivermoreKit
import SwiftUI

/// Where the indicator scan stands for a company.
enum SignalScanState {
    case loading
    case loaded(SignalScan)
    /// No scan: a failure, or a backend without the route. The card hides.
    case unavailable
}

// MARK: - The card

/// What is unusual about the stock's trend and indicators at its last close,
/// against its own history (Slice K4), in K1's "Against its own history"
/// form: the backend's sentences, rarest first, one per family. When nothing
/// is unusual the card says so, with the last unusual day. Its distance from
/// the 200- and 50-day averages is always shown. Each reading opens its
/// earlier runs and what followed them.
struct SignalScanCard: View {
    let state: SignalScanState
    let symbol: String
    let historyStart: Date?

    var body: some View {
        switch state {
        case .loading:
            Card {
                Text("Against its own history").eyebrowStyle()
                SkeletonBlock(height: 72)
            }
        case .unavailable:
            EmptyView()
        case .loaded(let scan):
            if !scan.isEmpty { loaded(scan) }
        }
    }

    private func loaded(_ scan: SignalScan) -> some View {
        let items = scan.items ?? []
        let shown = Set(items.map(\.key))
        let averages = (scan.always ?? []).filter { !shown.contains($0.key) }
        return Card {
            Text("Against its own history").eyebrowStyle()
            if scan.status == "too_little_history" {
                if let message = scan.message {
                    WordFlowText(message).font(.subheadline)
                        .accessibilityIdentifier("signal-scan-too-little")
                }
            } else {
                if let lead = items.first {
                    row(lead, prominent: true)
                    ForEach(items.dropFirst(), id: \.key) { reading in
                        Divider()
                        row(reading, prominent: false)
                    }
                } else if let nothing = scan.nothingUnusual {
                    VStack(alignment: .leading, spacing: 6) {
                        WordFlowText(nothing).font(.title3.weight(.semibold))
                        if let last = scan.lastUnusual {
                            Text(SignalScanFormat.lastUnusual(last))
                                .font(.footnote).foregroundStyle(.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("signal-scan-nothing")
                }
                if !averages.isEmpty {
                    Divider()
                    Text("Its averages").font(.caption.weight(.semibold)).foregroundStyle(.inkSecondary)
                    ForEach(averages, id: \.key) { reading in
                        row(reading, prominent: false)
                    }
                }
                if let asOf = scan.asOf {
                    Text("\(SignalScanFormat.asOf(asOf)), from its stored daily prices")
                        .font(.caption).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier("signal-scan")
    }

    private func row(_ reading: SignalReading, prominent: Bool) -> some View {
        NavigationLink {
            SignalReadingView(reading: reading, symbol: symbol, historyStart: historyStart)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: prominent ? 6 : 3) {
                    WordFlowText(reading.sentence)
                        .font(prominent ? .title3.weight(.semibold) : .subheadline)
                    if let also = reading.also, !also.isEmpty {
                        WordFlowText("Also unusual, saying the same: \(also.joined(separator: ", ")).")
                            .font(.caption).foregroundStyle(.inkSecondary)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.inkSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows each earlier run and what followed it.")
        .accessibilityIdentifier("signal-\(reading.key)")
    }
}

// MARK: - One reading

/// A reading's earlier runs and what the price did after them, beside what
/// it did after any day. Below five earlier runs it says there are too few
/// cases instead of comparing.
struct SignalReadingView: View {
    let reading: SignalReading
    let symbol: String
    let historyStart: Date?

    /// The runs shown, latest first.
    static let runsShown = 12

    /// Under "What followed", always.
    static let followedNote = "What happened after earlier cases. It is not a forecast, and the cases overlap."

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                Card {
                    Text(reading.label).eyebrowStyle()
                    WordFlowText(reading.sentence).font(.title3.weight(.semibold))
                    if let also = reading.also, !also.isEmpty {
                        WordFlowText("Also unusual, saying the same: \(also.joined(separator: ", ")).")
                            .font(.footnote).foregroundStyle(.inkSecondary)
                    }
                    if let ignored = reading.ignored {
                        Notice(text: ignored)
                    }
                }
                Card("Against its history") {
                    FactRow("Days at least this extreme", SignalScanFormat.share(reading.shareOfDays))
                    FactRow("Separate earlier runs", "\(reading.earlierRuns)")
                    FactRow("Its record", "\(SignalScanFormat.value(key: reading.key, reading.recordValue)), \(SignalScanFormat.day(reading.recordDate))")
                    FactRow("History from", SignalScanFormat.day(reading.historyStart))
                }
                .accessibilityIdentifier("signal-reading-facts")
                Card("Each earlier run") {
                    Text("A run begins on the first day at least this extreme and ends after more than 10 sessions without one. Beside each, the change 20 and 60 sessions after it began. Closes are adjusted for later splits and dividends.")
                        .font(.footnote).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    RunsTable(runs: Array((reading.runs ?? []).reversed().prefix(Self.runsShown)))
                    if (reading.runs ?? []).count > Self.runsShown {
                        Text("The latest \(Self.runsShown) of \(reading.runs?.count ?? 0).")
                            .font(.caption).foregroundStyle(.inkSecondary)
                    }
                    if (reading.runs ?? []).isEmpty {
                        Text("No earlier run.").font(.subheadline)
                    }
                }
                .accessibilityIdentifier("signal-reading-runs")
                Card("What followed") {
                    if reading.canCompare, let followed = reading.followed, let baseline = reading.baseline {
                        FollowedBlock(title: "After the \(followed.days.formatted()) earlier days at least this extreme", followed: followed)
                        Divider()
                        FollowedBlock(title: "After every one of its \(baseline.days.formatted()) days since \(SignalScanFormat.day(reading.historyStart))", followed: baseline)
                    } else {
                        Notice(text: reading.tooFewNote ?? "Too few earlier cases to say anything about what followed.")
                            .accessibilityIdentifier("signal-reading-too-few")
                    }
                    // Always: the days fall in a few runs, so they are not
                    // that many separate cases, and figures beside a
                    // baseline invite reading them as a prediction.
                    Text(SignalReadingView.followedNote)
                        .font(.footnote).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("signal-reading-followed-note")
                }
                Card {
                    NavigationLink { RuleTestView(symbol: symbol, historyStart: historyStart) } label: {
                        MoreRow(title: "Test a rule on \(symbol)", detail: "A simple rule over its history, beside holding it",
                                systemImage: "clock.arrow.circlepath")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("signal-reading-test-a-rule")
                }
            }
            .padding(Metrics.screenPadding)
        }
        .screenBackground()
        .navigationTitle(reading.label)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// Each run's start, close, and the change 20 and 60 sessions later: four
/// columns at ordinary sizes, one run under another at the accessibility
/// sizes, where four columns do not fit.
private struct RunsTable: View {
    let runs: [SignalRun]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(runs, id: \.start) { run in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(SignalScanFormat.day(run.start)).font(.subheadline.weight(.semibold))
                        FactRow("Close", SignalScanFormat.close(run.close))
                        FactRow("20 sessions later", SignalScanFormat.change(run.change20))
                        FactRow("60 sessions later", SignalScanFormat.change(run.change60))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    Text("Began").gridColumnAlignment(.leading)
                    Text("Close")
                    Text("20 later")
                    Text("60 later")
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.inkSecondary)
                .accessibilityHidden(true)
                ForEach(runs, id: \.start) { run in
                    // A modifier on a GridRow reaches each cell, so VoiceOver
                    // read the row four times: the first cell reads the whole
                    // row and the others are hidden.
                    GridRow {
                        Text(SignalScanFormat.day(run.start)).gridColumnAlignment(.leading)
                            .accessibilityLabel(Self.spoken(run))
                        Group {
                            Text(SignalScanFormat.close(run.close))
                            Text(SignalScanFormat.change(run.change20))
                            Text(SignalScanFormat.change(run.change60))
                        }
                        .accessibilityHidden(true)
                    }
                    .font(.subheadline.monospacedDigit())
                }
            }
        }
    }
}

extension RunsTable {
    static func spoken(_ run: SignalRun) -> String {
        "Began \(SignalScanFormat.day(run.start)), close \(SignalScanFormat.close(run.close)), "
            + "\(SignalScanFormat.change(run.change20)) 20 sessions later, \(SignalScanFormat.change(run.change60)) 60 sessions later"
    }
}

private struct FollowedBlock: View {
    let title: String
    let followed: SignalFollowed

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            FactRow("Median change, 20 sessions later", SignalScanFormat.change(followed.median20))
            FactRow("Higher 20 sessions later", followed.shareHigher20.map { "\(SignalScanFormat.share($0)) of them" } ?? "—")
            FactRow("Median change, 60 sessions later", SignalScanFormat.change(followed.median60))
            FactRow("Higher 60 sessions later", followed.shareHigher60.map { "\(SignalScanFormat.share($0)) of them" } ?? "—")
        }
        .accessibilityElement(children: .combine)
    }
}

/// A label and its figure: on one line at ordinary sizes, as `DetailRow`;
/// the label over the figure at the accessibility sizes, where side by side
/// broke the label a word per line and split "+11.2%".
private struct FactRow: View {
    let label: String
    let value: String
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                WordFlowText(value).fontWeight(.medium).monospacedDigit()
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else {
            DetailRow(label, value)
        }
    }
}
