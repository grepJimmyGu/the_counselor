import Charts
import LivermoreKit
import SwiftUI

/// Opens the rule test for a stock (a navigation value).
struct RuleTestRoute: Hashable {
    let symbol: String
    var historyStart: Date? = nil
}

/// "Test a rule on {stock}" (Slice K2): pick one of four plain rules, run it
/// over the stock's history, and see it beside simply holding the stock,
/// with the facts that keep the result honest. Nothing is saved here.
struct RuleTestView: View {
    let symbol: String
    /// The company page's history start (it holds the last few years only).
    let historyStart: Date?

    @Environment(AppSession.self) private var session
    @State private var rule: RuleTest.Rule

    /// The classic-rules table's days, when opened from one of its rows: the
    /// test runs over exactly those days while its period is the table's, so
    /// the figures one tap apart can agree.
    let fixedPeriod: ClosedRange<Date>?
    /// The table's period id ("18m") for those days.
    let fixedPeriodID: String?
    /// The period chosen (M2b): 18 months unless opened from a table row.
    @State private var periodID: String

    /// `rule`: the rule to start on. A row of the classic-rules table (L5)
    /// opens the screen on its own rule, numbers, days (`period`) and period
    /// (`periodID`). Anywhere else it starts on 18 months (M2b).
    init(symbol: String, historyStart: Date?, rule: RuleTest.Rule = .standard(.aboveAverage),
         period: ClosedRange<Date>? = nil, periodID: String? = nil) {
        self.symbol = symbol
        self.historyStart = historyStart
        self.fixedPeriod = period
        let id = RulePeriod.with(id: periodID)?.id ?? RulePeriod.standardID
        self.fixedPeriodID = period == nil ? nil : id
        _periodID = State(initialValue: id)
        _rule = State(initialValue: rule)
    }

    /// The table's days are in use: opened from a row, its period unchanged.
    private var onTableDays: Bool { fixedPeriod != nil && periodID == fixedPeriodID }
    @State private var phase: Phase = .idle
    /// The stock's first stored day, once the backend has named it.
    @State private var firstStored: Date?

    enum Phase {
        case idle, running
        case done(BacktestResult)
        case failed(APIFailure)
    }

    private var today: Date { Date() }

    private var period: ClosedRange<Date>? {
        if onTableDays, let fixedPeriod { return fixedPeriod }
        let known = firstStored ?? RuleTest.firstStored(historyStart: historyStart, yearsKept: PriceHistory.yearsKept, today: today)
        let months = RulePeriod.with(id: periodID)?.months ?? RulePeriod.standard.months
        return RuleTest.period(rule: rule, firstStored: known, today: today, months: months)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                if session.isDemo { SampleDataNotice() }
                ruleCard
                result
                Card { Text(RuleTest.note).font(.footnote).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("rule-test-note") }
                // K3b: after a result, the same rule run forward with made-up money.
                if case .done = phase { PaperBotDeployControl(symbol: symbol, rule: rule) }
            }
            .padding(Metrics.screenPadding)
        }
        .screenBackground()
        .navigationTitle("Test a rule")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .bottomBar {
            if let message = barMessage {
                Text(message.text).font(.footnote).foregroundStyle(message.tint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: run) {
                HStack(spacing: 8) {
                    if case .running = phase { ProgressView().tint(.white) }
                    Text(isRunning ? "Running the test…" : "Run the test")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(isRunning || period == nil)
            .accessibilityIdentifier("rule-test-run")
        }
        .onChange(of: rule) { phase = .idle }
        .onChange(of: periodID) { phase = .idle }
    }

    private var isRunning: Bool { if case .running = phase { true } else { false } }

    // MARK: The rule

    private var ruleCard: some View {
        Card("The rule") {
            // A menu with an ordinary label: the menu-style picker's own label
            // clipped at the largest text sizes instead of wrapping.
            Menu {
                Picker("Rule", selection: Binding(get: { rule.kind }, set: { rule = .standard($0) })) {
                    ForEach(RuleTest.Kind.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(rule.kind.title).fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.brand)
                .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityLabel("Rule: \(rule.kind.title)")
            .accessibilityIdentifier("rule-test-kind")

            FlowLayout(spacing: 5) {
                ForEach(Array(words.enumerated()), id: \.offset) { _, word in
                    switch word {
                    // The slots are 44-point targets; every word takes the same
                    // height so the line reads level.
                    case .word(let text): Text(text).font(.title3).fixedSize().frame(minHeight: 44)
                    case .stock: Text(symbol).font(.title3.weight(.semibold)).fixedSize().frame(minHeight: 44)
                    case .first(let suffix): slot(value: rule.first, choices: rule.firstChoices, suffix: suffix) { rule.first = $0 }
                    case .second(let suffix): slot(value: rule.second, choices: rule.secondChoices, suffix: suffix) { rule.second = $0 }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(rule.sentence(symbol))

            // M2b: the period beside the rule's numbers; ten years stays one choice.
            Menu {
                Picker("Period", selection: $periodID) {
                    ForEach(RulePeriod.all) { Text($0.label).tag($0.id) }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Over the last \(RulePeriod.with(id: periodID)?.label ?? RulePeriod.standard.label)")
                        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.brand)
                .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityLabel("Period: \(RulePeriod.with(id: periodID)?.label ?? RulePeriod.standard.label)")
            .accessibilityIdentifier("rule-test-period")

            if let period {
                Text("From \(RuleTest.day(iso(period.lowerBound))) to \(RuleTest.day(iso(period.upperBound))), starting with \(RuleTest.money(RuleTest.startingValue))."
                     + (onTableDays ? " The same days as the published-rules table." : ""))
                    .font(.footnote).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Notice(text: tooLittleHistory, systemImage: "calendar.badge.exclamationmark", tint: .caution)
                    .accessibilityIdentifier("rule-test-too-little")
            }
        }
    }

    private enum Word { case word(String), stock, first(String?), second(String?) }

    /// The sentence word by word, so it wraps at any text size. A word that
    /// starts with "-" ("-day") stays on its slot: "200-day", never "200 -day".
    private var words: [Word] {
        var out: [Word] = []
        for piece in rule.pieces {
            switch piece {
            case .text(let text):
                for word in text.split(separator: " ").map(String.init) {
                    if word.hasPrefix("-"), let last = out.last {
                        switch last {
                        case .first(nil): out[out.count - 1] = .first(word); continue
                        case .second(nil): out[out.count - 1] = .second(word); continue
                        default: break
                        }
                    }
                    out.append(.word(word))
                }
            case .stock: out.append(.stock)
            case .first: out.append(.first(nil))
            case .second: out.append(.second(nil))
            }
        }
        return out
    }

    @ViewBuilder
    private func slot(value: Int, choices: [Int], suffix: String?, set: @escaping (Int) -> Void) -> some View {
        HStack(alignment: .center, spacing: 0) {
            slotMenu(value: value, choices: choices, set: set)
            if let suffix { Text(suffix).font(.title3).frame(minHeight: 44) }
        }
        // Its own size in the flowing sentence: never squeezed to "…".
        .fixedSize()
    }

    private func slotMenu(value: Int, choices: [Int], set: @escaping (Int) -> Void) -> some View {
        Menu {
            ForEach(choices, id: \.self) { choice in
                Button("\(choice)") { set(choice) }
            }
        } label: {
            HStack(spacing: 2) {
                Text("\(value)").font(.title3.weight(.semibold)).monospacedDigit()
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .foregroundStyle(.brand)
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .background(Color.brand.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .accessibilityLabel("\(value), change")
    }

    private var tooLittleHistory: String {
        if let first = firstStored ?? RuleTest.firstStored(historyStart: historyStart, yearsKept: PriceHistory.yearsKept, today: today) {
            return "\(symbol)'s prices on Livermore begin \(RuleTest.day(iso(first))). This rule needs about \(Int(Double(longestWindow) * 1.5)) days of prices before its first day, which leaves less than three months to test."
        }
        return "There isn't enough of \(symbol)'s price history on Livermore to test this rule."
    }

    private var longestWindow: Int {
        switch rule.kind {
        case .aboveAverage, .breakout: rule.first
        case .averageCross: rule.second
        case .rsi: 14
        }
    }

    // MARK: Running

    private var barMessage: (text: String, tint: Color)? {
        if case .failed(let failure) = phase {
            if case .upgradeRequired = failure, !session.isSignedIn {
                return ("You've used the one test available without an account. Sign in from the Account tab to run more.", .caution)
            }
            return (failure.message, .loss)
        }
        if !session.isSignedIn { return ("One test without an account. Sign in to run more.", .inkSecondary) }
        return nil
    }

    private func run() {
        guard let period, !isRunning else { return }
        phase = .running
        let rule = rule, symbol = symbol, signedIn = session.isSignedIn
        Task {
            do throws(APIFailure) {
                phase = .done(try await attempt(rule: rule, symbol: symbol, period: period, signedIn: signedIn))
            } catch {
                // The data check names the stock's first stored day when the
                // ten years reach past it: start from there, once.
                if case .rejected(let message) = error, let first = RuleTest.earliestFromRefusal(message) {
                    firstStored = first
                    if let shorter = self.period {
                        do throws(APIFailure) {
                            phase = .done(try await attempt(rule: rule, symbol: symbol, period: shorter, signedIn: signedIn))
                            return
                        } catch {
                            phase = .failed(error)
                            return
                        }
                    }
                    phase = .idle   // too little history: the card says so
                    return
                }
                if error == .notSignedIn { session.signOut() }
                phase = .failed(error)
            }
        }
    }

    private func attempt(rule: RuleTest.Rule, symbol: String, period: ClosedRange<Date>, signedIn: Bool) async throws(APIFailure) -> BacktestResult {
        let strategy: StrategyJSON
        do { strategy = try RuleTest.strategy(rule: rule, symbol: symbol, period: period) } catch { throw .unreadable }
        return try await session.backtests.run(strategy, templateID: rule.kind.templateID, signedIn: signedIn)
    }

    private func iso(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = RuleTest.utc; f.timeZone = RuleTest.utc.timeZone; f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    // MARK: The result

    @ViewBuilder
    private var result: some View {
        switch phase {
        case .idle, .failed:
            EmptyView()
        case .running:
            Card { SkeletonBlock(height: 28); SkeletonBlock(height: 180); SkeletonBlock(height: 120) }
                .accessibilityElement()
                .accessibilityLabel("Running the test")
        case .done(let result):
            if let summary = result.summary {
                RuleTestResult(outcome: RuleTest.outcome(summary), points: RuleTest.points(result), symbol: symbol)
            } else {
                Card { Notice(text: "Livermore ran the test but couldn't summarise it.", tint: .caution) }
            }
        }
    }
}

/// The result, in the brief's order: the outcome as a fact, the two lines,
/// the table, what sits behind it, the costs.
private struct RuleTestResult: View {
    let outcome: RuleTest.Outcome
    let points: [RuleTest.Point]
    let symbol: String
    /// Three columns at ordinary sizes; label over figures at the
    /// accessibility sizes, where three columns do not fit.
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
            Card {
                // Word by word, so a figure ("$151,943") never splits.
                WordFlowText(outcome.line)
                    .font(.title3.weight(.semibold))
                    .accessibilityIdentifier("rule-test-outcome")
                if let short = outcome.shortNote {
                    Notice(text: short, systemImage: "calendar", tint: .caution)
                }
                chart
            }
            Card("The rule against holding") {
                table
            }
            Card("What sits behind it") {
                ForEach(outcome.behind) { fact in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(fact.label).font(.caption.weight(.semibold)).foregroundStyle(.inkSecondary)
                        Text(fact.value).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
                Divider()
                Text(outcome.costs).font(.footnote).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(outcome.heldCosts).font(.footnote).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("rule-test-behind")
        }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 6) {
            Chart {
                ForEach(points) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Value", point.rule), series: .value("Line", "The rule"))
                        .foregroundStyle(Color.brand)
                    if let held = point.held {
                        LineMark(x: .value("Date", point.date), y: .value("Value", held), series: .value("Line", "Held"))
                            .foregroundStyle(Color.inkSecondary)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                }
            }
            .chartYScale(type: .log)
            .chartXAxis {
                // Few enough years that each reads in full at any size.
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.year())
                }
            }
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel { if let v = value.as(Double.self) { Text(RuleTest.money(v)) } }
                }
            }
            .frame(height: 200)
            // Axis labels grow only so far: past that the plot shrinks to a
            // sliver (the figures themselves are in the table below).
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityElement()
            .accessibilityLabel("Chart of the rule and of holding \(symbol). \(outcome.line)")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    legend("The rule", color: .brand, dashed: false)
                    legend("Held throughout", color: .inkSecondary, dashed: true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    legend("The rule", color: .brand, dashed: false)
                    legend("Held throughout", color: .inkSecondary, dashed: true)
                }
            }
            .font(.caption).foregroundStyle(.inkSecondary)
            .accessibilityHidden(true)
            Text("Value on a ratio scale: equal steps are equal percentage changes.")
                .font(.caption2).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func legend(_ title: String, color: Color, dashed: Bool) -> some View {
        HStack(spacing: 5) {
            Capsule().stroke(color, style: StrokeStyle(lineWidth: 2, dash: dashed ? [4, 3] : []))
                .frame(width: 18, height: 2)
            Text(title).fixedSize()
        }
    }

    private func cell(_ value: String, detail: String?, strong: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value).fontWeight(strong ? .medium : .regular).monospacedDigit().fixedSize()
            if let detail { Text(detail).font(.caption2).foregroundStyle(.inkSecondary).fixedSize() }
        }
        .frame(width: 104, alignment: .trailing)
    }

    private var table: some View {
        VStack(spacing: 0) {
            if !typeSize.isAccessibilitySize {
                HStack {
                    Text("").frame(maxWidth: .infinity, alignment: .leading)
                    Text("The rule").frame(width: 104, alignment: .trailing)
                    Text("Held").frame(width: 104, alignment: .trailing)
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.inkSecondary)
                .accessibilityHidden(true)
            }
            ForEach(outcome.rows) { row in
                Group {
                    if !typeSize.isAccessibilitySize {
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.label).foregroundStyle(.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        cell(row.rule, detail: row.ruleDetail, strong: true)
                        cell(row.held, detail: row.heldDetail, strong: false)
                    }
                    } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.label).foregroundStyle(.inkSecondary)
                        Text("The rule: \([row.rule, row.ruleDetail].compactMap { $0 }.joined(separator: " "))").fontWeight(.medium)
                        Text("Held: \([row.held, row.heldDetail].compactMap { $0 }.joined(separator: " "))")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .font(.subheadline)
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.hairline).frame(height: 0.5) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.spoken)
            }
        }
        .accessibilityIdentifier("rule-test-table")
    }
}
