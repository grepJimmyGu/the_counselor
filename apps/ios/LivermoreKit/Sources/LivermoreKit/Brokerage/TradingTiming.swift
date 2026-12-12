import Foundation
import LivermoreAPI

/// Entry and exit timing measured on the user's whole broker record (revamp
/// G2): `GET /api/mirror/timing`. The backend saves an answer for an hour and
/// answers 429 past 30 reads an hour, so the app reads it once per visit.
public typealias TradingTimingView = Components.Schemas.TimingView
public typealias TimingHabit = Components.Schemas.LeakView
public typealias TimingHabitTrade = Components.Schemas.LeakTradeView

extension BrokerageService {
    /// The timing analysis. Takes no dates: it covers the whole record the
    /// broker gives, whatever range the screen shows above it.
    public func timing() async throws(APIFailure) -> TradingTimingView {
        let output = try await APIFailure.perform { try await client.mirrorTimingApiMirrorTimingGet() }
        switch output {
        case .ok(let ok):
            guard case .json(let view) = ok.body else { throw .server(status: 200) }
            return view
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }
}

/// The timing block's states. It loads and fails apart from the record (R54).
public enum TradingTimingState: Equatable, Sendable {
    case loading
    case loaded(TradingTimingView)
    /// The record has no closed position Livermore could measure.
    case nothingMeasured(TradingTimingView)
    case brokerUnreadable
    case tooManyReads
    case failed(String)

    public init(timing: TradingTimingView) {
        self = (timing.coverage?.episodesAnalysed ?? 0) > 0 ? .loaded(timing) : .nothingMeasured(timing)
    }

    public init(failure: APIFailure) {
        switch failure {
        case .upstream, .turnedOff: self = .brokerUnreadable
        case .server(status: 429): self = .tooManyReads
        default: self = .failed(failure.message)
        }
    }

    public var line: String? {
        switch self {
        case .loading, .loaded: nil
        case .nothingMeasured(let timing):
            (timing.coverage?.episodesTotal ?? 0) == 0
                ? "Your broker's record has no closed position, so there is no timing to measure."
                : "None of your \(timing.coverage?.episodesTotal ?? 0) closed positions could be measured: Livermore holds no price history for their stocks."
        case .brokerUnreadable: "Your broker couldn't be read just now."
        case .tooManyReads: "Timing has been read too many times in the last hour. Try again later."
        case .failed(let message): message
        }
    }

    public var canRetry: Bool {
        switch self {
        case .brokerUnreadable, .tooManyReads, .failed: true
        default: false
        }
    }
}

// MARK: - Words

/// Worth changing (from the record's answer, so it follows the range picked)
/// and timing (its own answer, over the whole record). Every figure is the
/// backend's (R46); every counterfactual says it is one in its own sentence
/// (R51); every figure carries its count (R52).
public enum WorthChangingText {
    static let componentLabel: [String: String] = [
        "exit_gap": "when you sold", "fees": "fees", "execution": "the prices you filled at",
    ]

    /// The headline and the sentence beside it, only for a ceiling above zero.
    /// "A ceiling, not an expectation" sits directly under the headline
    /// (`CeilingBlock.notAnExpectation`, I2), so the sentence does not say it
    /// again.
    public struct Ceiling: Equatable, Sendable {
        public let headline: String
        public let sentence: String
    }

    /// Fees are money already paid, not a decision that could have gone
    /// another way (`recoverable()` in the backend says so), so a headline
    /// needs at least one counterfactual part, and the sentence never calls
    /// fees a decision.
    public static func ceiling(_ record: TradingBehavior) -> Ceiling? {
        guard let roll = record.recoverable, roll.dollars > 0, counterfactuals(roll) > 0 else { return nil }
        let parts = (roll.components ?? []).map { componentLabel[$0] ?? $0 }
        let across = parts.isEmpty ? "" : ", across \(parts.count) \(parts.count == 1 ? "part" : "parts"): \(parts.joined(separator: ", "))"
        let why: String
        switch (roll.fees > 0, counterfactuals(roll)) {
        case (true, 1):
            why = "Fees are what you paid; the other part assumes a different decision went perfectly."
        case (true, _):
            why = "Fees are what you paid; each other part assumes a different decision went perfectly, and you could not have taken all of them at once."
        default:
            why = "Each part assumes a different decision went perfectly, and you could not have taken all of them at once."
        }
        return Ceiling(
            headline: "up to \(MoneyText.plain(roll.dollars))",
            sentence: "In this range\(across). \(why)"
        )
    }

    /// The parts that price a decision: the exit gap and the buy fills.
    static func counterfactuals(_ roll: Components.Schemas.RollUpView) -> Int {
        (roll.exitGap > 0 ? 1 : 0) + (roll.execution > 0 ? 1 : 0)
    }

    /// The headline's three parts, each the backend's own figure, so what is
    /// shown adds to the headline (G3b). Shown with the ceiling only.
    public struct Part: Equatable, Sendable {
        public let label: String
        public let value: String
    }

    public struct Parts: Equatable, Sendable {
        public let rows: [Part]
        /// What the parts count that the cards below them do not, said only
        /// when a card's figure differs from its part.
        public let notes: [String]
    }

    public static func parts(_ record: TradingBehavior) -> Parts? {
        guard let roll = record.recoverable, ceiling(record) != nil else { return nil }
        var notes: [String] = []
        // `recoverable()` floors each part at zero: a decision that went the
        // user's way is not netted against the others.
        let exitsAhead = record.exitGap.map { $0.sellsMeasured > 0 && $0.dollars < 0 } ?? false
        let buysAhead = record.execution.map { $0.fillsMeasured > 0 && $0.buyDollars < 0 } ?? false
        if exitsAhead || buysAhead {
            notes.append("A part that went in your favour counts as zero here and is not taken off the others.")
        }
        if let gap = record.exitGap, gap.sellsMeasured > 0, gap.dollars > 0, !gap.isMaterial {
            notes.append("The exit figure below is left out of the headline: it is too small against what you sold to count.")
        }
        if let xq = record.execution, xq.fillsMeasured > 0, xq.sellDollars != 0 {
            notes.append("The fill part counts your buys only: pricing your sells too would count the same sales twice.")
        }
        return Parts(
            rows: [
                Part(label: "When you sold", value: MoneyText.plain(roll.exitGap)),
                Part(label: "Fees in this range", value: MoneyText.plain(roll.fees)),
                Part(label: "The prices you filled at", value: MoneyText.plain(roll.execution)),
            ],
            notes: notes
        )
    }

    /// No headline (the parts came to zero, or fees are the only part above
    /// zero): one line instead.
    public static func noCeilingLine(_ record: TradingBehavior) -> String? {
        guard let roll = record.recoverable, ceiling(record) == nil else { return nil }
        if roll.fees > 0 {
            return "No headline figure: in this range the only part above zero is fees, \(MoneyText.plain(roll.fees)), which you paid."
        }
        return "No headline figure: in this range the parts below come to zero or less."
    }

    /// The exit figure, both sides when both exist, with its count and the
    /// date it was priced at (R50, R51).
    public static func exits(_ record: TradingBehavior, locale: Locale = .current) -> [String]? {
        guard let gap = record.exitGap, gap.sellsMeasured > 0 else { return nil }
        var lines: [String] = []
        // Priced at the newest stored close, which can be days old: the
        // sentence names that close, never "today".
        let close = TradingRecordText.day(gap.asOf, locale: locale)
        let at = close.map { " at the close of \($0)" } ?? ""
        let held = close != nil ? "to that day" : "to the day it was priced"
        if gap.dollars > 0 {
            let most = gap.largestSymbol.map { ", most of it \($0)" } ?? ""
            lines.append("What you sold is worth \(MoneyText.plain(gap.dollars)) more\(at) than what you sold it for\(most). This counts exits only, and assumes you would have held every one of them \(held).")
        } else {
            lines.append("What you sold is worth \(MoneyText.plain(-gap.dollars)) less\(at) than what you sold it for, so your exits came out ahead by that much.")
        }
        if let early = gap.soldEarlyDollars, let well = gap.soldWellDollars, early > 0, well < 0 {
            lines.append("That is a net of two numbers: \(MoneyText.plain(early)) of sales that look early against \(MoneyText.plain(-well)) that look well-timed.")
        }
        if close == nil { lines.append("The date these sales were priced at was not returned.") }
        lines.append("Measured on \(gap.sellsMeasured) of \(gap.sellsTotal) sales.")
        return lines
    }

    /// Where fills landed in the day's range, with "N of M fills".
    public static func fills(_ record: TradingBehavior) -> [String]? {
        guard let xq = record.execution, xq.fillsMeasured > 0 else { return nil }
        var lines: [String] = []
        if let buy = xq.buyPercentile {
            var line = "Your buys filled at the \(ordinal(buy)) percentile of the day's range on average"
            if let sell = xq.sellPercentile { line += ", your sells at the \(ordinal(sell))" }
            lines.append(line + ".")
        }
        lines.append(xq.dollars > 0
            ? "Filling at each day's midpoint instead would have been worth \(MoneyText.plain(xq.dollars))."
            : "You filled \(MoneyText.plain(-xq.dollars)) ahead of each day's midpoint overall.")
        lines.append("Measured on \(xq.fillsMeasured) of \(xq.fillsTotal) fills.")
        return lines
    }

    /// 0.61 → "61st".
    static func ordinal(_ fraction: Double) -> String {
        let n = Int((fraction * 100).rounded())
        let suffix: String
        switch (n % 100, n % 10) {
        case (11...13, _): suffix = "th"
        case (_, 1): suffix = "st"
        case (_, 2): suffix = "nd"
        case (_, 3): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }
}

public enum TimingText {
    /// The timing block's own dates, and that they are not the range above (R50).
    public static func dates(_ timing: TradingTimingView, locale: Locale = .current) -> String {
        let cov = timing.coverage
        if let first = TradingRecordText.day(cov?.windowStart, locale: locale),
           let last = TradingRecordText.day(cov?.windowEnd, locale: locale) {
            return "Your whole record from your broker, \(first) to \(last). It covers every trade the broker gave, not the range picked above."
        }
        return "Your whole record from your broker. It covers every trade the broker gave, not the range picked above."
    }

    /// "Measured on N of M closed positions across K stocks", always (R52).
    public static func coverage(_ timing: TradingTimingView) -> String {
        let analysed = timing.coverage?.episodesAnalysed ?? 0
        let total = timing.coverage?.episodesTotal ?? 0
        let stocks = timing.coverage?.symbolsMeasured ?? 0
        var line = "Measured on \(analysed) of \(total) closed positions across \(stocks) \(stocks == 1 ? "stock" : "stocks")."
        if analysed < total { line += " The rest are in stocks Livermore holds no price history for." }
        return line
    }

    /// One costly habit, with the trades behind it.
    public struct Habit: Equatable, Sendable {
        public let key: String
        public let title: String
        public let dollars: String
        /// "4 trades".
        public let count: String
        /// What the dollars are, and that they are a counterfactual (R51).
        public let meaning: String
        /// Column headers that name each number.
        public let columns: [String]
        public let rows: [Row]
        /// "The 5 costliest of 9." when not every trade is shown.
        public let shown: String?

        public struct Row: Equatable, Sendable {
            public let symbol: String
            /// "40 shares", when the backend sent the units.
            public let units: String?
            /// "Feb 3, 2026": the day the position was opened.
            public let opened: String
            public let values: [String]
        }
    }

    /// Each title says what `timing_outcome` tests (timing/classify.py),
    /// not a reading of it.
    static let titles: [String: String] = [
        "giveback": "You get well ahead, then keep less than half of it",
        "panic_exit": "You sell at a loss after a fall, and the stock rises in the days after",
        "premature_exit": "You sell at a gain, and the stock keeps rising in the days after",
        "early_entry": "You buy, the stock falls in the days after, and is higher 20 days on",
        "chased": "You buy after a run, and the stock falls in the days after",
    ]

    /// Under the timing block's dates: the two blocks overlap.
    public static let notAdditive = "The figures here and \"The most it could come to\" above price some of the same sales in different ways and over different periods, so they are not to be added together."

    static func meaning(_ key: String) -> String {
        switch key {
        case "premature_exit", "panic_exit":
            "What the shares in each position's last sale gained in the 5 trading days after it. A counterfactual: it assumes you would have held."
        case "giveback":
            "The gain from each trade's best point while you held down to where you sold. A counterfactual: no one sells at the top."
        case "early_entry", "chased":
            "How far each stock fell, on average over the 1, 3 and 5 trading days after your first buy of each position. A counterfactual: it assumes a later buy at the lower price."
        default:
            "A counterfactual figure from these trades: what a different decision would have been worth."
        }
    }

    /// The two costliest habits with dollars above zero (R51, R52). A habit
    /// whose trades the server did not send has no rows.
    public static func habits(_ timing: TradingTimingView, locale: Locale = .current) -> [Habit] {
        (timing.leaks ?? []).filter { $0.dollars > 0 }.prefix(2).map { leak in
            let giveback = leak.key == "giveback"
            let columns = giveback
                ? ["Best while held", "When sold", "20 days after sale"]
                : ["When sold", "5 days after sale", "20 days after sale"]
            let trades = leak.trades ?? []
            let rows = trades.prefix(5).map { t in
                let values = giveback
                    ? [pct(t.mfe), pct(t.realisedReturn), pct(t.afterExit20d)]
                    : [pct(t.realisedReturn), pct(t.afterExit5d), pct(t.afterExit20d)]
                let opened = TradingRecordText.day(t.openedOn, locale: locale) ?? t.openedOn
                let units = t.units.map { "\(Int($0.rounded())) shares" }
                return Habit.Row(symbol: t.symbol, units: units, opened: opened, values: values)
            }
            return Habit(
                key: leak.key,
                title: titles[leak.key] ?? leak.key.replacingOccurrences(of: "_", with: " "),
                dollars: MoneyText.plain(leak.dollars),
                count: "\(leak.n) \(leak.n == 1 ? "trade" : "trades")",
                meaning: meaning(leak.key),
                columns: columns,
                rows: Array(rows),
                shown: trades.count > rows.count ? "The \(rows.count) costliest of \(trades.count)." : nil
            )
        }
    }

    /// How far trades went against the user while held, each with its count.
    public struct AgainstYou: Equatable, Sendable {
        public let worked: (value: String, count: String)?
        public let didnt: (value: String, count: String)?
        public let note: String

        public static func == (a: AgainstYou, b: AgainstYou) -> Bool {
            a.worked?.value == b.worked?.value && a.worked?.count == b.worked?.count
                && a.didnt?.value == b.didnt?.value && a.didnt?.count == b.didnt?.count && a.note == b.note
        }
    }

    public static func againstYou(_ timing: TradingTimingView) -> AgainstYou? {
        guard let ex = timing.excursions, (ex.winnerN ?? 0) > 0 || (ex.loserN ?? 0) > 0 else { return nil }
        func trades(_ n: Int) -> String { "\(n) \(n == 1 ? "trade" : "trades")" }
        var note = "The deepest fall while you held, the middle value of each group."
        let sameDay = ex.sameDayExcluded ?? 0
        if sameDay > 0 {
            note += " \(sameDay) \(sameDay == 1 ? "position" : "positions") opened and closed the same day \(sameDay == 1 ? "is" : "are") left out: the day's range is known, not where in it you were."
        }
        return AgainstYou(
            worked: (ex.winnerN ?? 0) > 0 ? (pct(ex.winnerMae), trades(ex.winnerN ?? 0)) : nil,
            didnt: (ex.loserN ?? 0) > 0 ? (pct(ex.loserMae), trades(ex.loserN ?? 0)) : nil,
            note: note
        )
    }

    static func pct(_ value: Double?) -> String {
        value.map { PercentText.signed($0, decimals: 1) } ?? "—"
    }
}
