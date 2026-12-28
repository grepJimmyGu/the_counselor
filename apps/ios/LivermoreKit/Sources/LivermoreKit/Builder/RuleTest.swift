import Foundation
import LivermoreAPI

public typealias BacktestSummary = Components.Schemas.BacktestSummary

/// "Test a rule" (Slice K2): one stock, one of four plain rules, run over
/// history and set beside simply holding the stock.
///
/// The rule is a sentence with slots, not free text: no language model reads
/// it. Each maps to an engine strategy type the engine warms up properly
/// (not `custom_build`), and offers only numbers the engine handles. There is
/// no stop-loss field: the engine accepts one and ignores it.
public enum RuleTest {

    // MARK: The four rules

    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case aboveAverage, averageCross, rsi, breakout
        public var id: String { rawValue }

        /// Sent as the run's `template_id`: these are templates.
        public var templateID: String {
            switch self {
            case .aboveAverage: "k2-above-average"
            case .averageCross: "k2-average-cross"
            case .rsi: "k2-rsi"
            case .breakout: "k2-breakout"
            }
        }

        public var strategyType: String {
            switch self {
            case .aboveAverage: "moving_average_filter"
            case .averageCross: "moving_average_crossover"
            case .rsi: "rsi_mean_reversion"
            case .breakout: "breakout"
            }
        }

        /// The rule's name in the picker.
        public var title: String {
            switch self {
            case .aboveAverage: "Above its average"
            case .averageCross: "One average above another"
            case .rsi: "RSI low and high"
            case .breakout: "New high, new low"
            }
        }
    }

    /// The numbers a rule's slots offer, each a value the engine handles.
    public enum Choices {
        public static let average = [50, 100, 150, 200]
        public static let fastAverage = [20, 50, 100]
        public static let slowAverage = [100, 150, 200]
        public static let rsiBuyBelow = [20, 25, 30, 35, 40]
        public static let rsiSellAbove = [50, 55, 60, 65, 70, 75]
        public static let highWindow = [20, 50, 60, 100, 250]
        public static let lowWindow = [10, 20, 50]
    }

    /// A rule with its slots filled. `first` and `second` are the two numbers
    /// (the average for `aboveAverage` uses only `first`).
    public struct Rule: Equatable, Hashable, Sendable {
        public var kind: Kind
        public var first: Int
        public var second: Int

        public init(kind: Kind, first: Int, second: Int) {
            self.kind = kind
            self.first = first
            self.second = second
        }

        public static func standard(_ kind: Kind) -> Rule {
            switch kind {
            case .aboveAverage: Rule(kind: kind, first: 200, second: 0)
            case .averageCross: Rule(kind: kind, first: 50, second: 200)
            case .rsi: Rule(kind: kind, first: 30, second: 60)
            case .breakout: Rule(kind: kind, first: 60, second: 20)
            }
        }

        /// The options each slot offers; for two averages, only a faster
        /// one below the slower.
        public var firstChoices: [Int] {
            switch kind {
            case .aboveAverage: Choices.average
            case .averageCross: Choices.fastAverage.filter { $0 < second }
            case .rsi: Choices.rsiBuyBelow
            case .breakout: Choices.highWindow
            }
        }

        public var secondChoices: [Int] {
            switch kind {
            case .aboveAverage: []
            case .averageCross: Choices.slowAverage.filter { $0 > first }
            case .rsi: Choices.rsiSellAbove
            case .breakout: Choices.lowWindow
            }
        }

        /// The sentence, in pieces: plain text and the two slots.
        public enum Piece: Equatable, Sendable { case text(String), first, second, stock }

        public var pieces: [Piece] {
            switch kind {
            case .aboveAverage:
                [.text("Hold"), .stock, .text("only while it is above its"), .first, .text("-day average")]
            case .averageCross:
                [.text("Hold"), .stock, .text("only while its"), .first, .text("-day average is above its"),
                 .second, .text("-day average")]
            case .rsi:
                [.text("Buy"), .stock, .text("when its 14-day RSI falls below"), .first,
                 .text("; sell when it rises above"), .second]
            case .breakout:
                [.text("Buy"), .stock, .text("at a"), .first, .text("-day high; sell at a"), .second, .text("-day low")]
            }
        }

        /// The whole sentence, for VoiceOver and the result's heading.
        public func sentence(_ symbol: String) -> String {
            var out = ""
            for piece in pieces {
                let word: String
                switch piece {
                case .text(let t): word = t
                case .first: word = "\(first)"
                case .second: word = "\(second)"
                case .stock: word = symbol
                }
                let glued = word.hasPrefix("-") || word.hasPrefix(";")
                out += (out.isEmpty || glued ? "" : " ") + word
            }
            return out
        }

        /// The engine's `rules` for this strategy type.
        var rules: [[String: Any]] {
            switch kind {
            case .aboveAverage: [["lookback_days": first]]
            case .averageCross: [["fast_window": first, "slow_window": second]]
            case .rsi: [["lookback_days": 14, "threshold": first], ["lookback_days": 14, "threshold": second]]
            case .breakout: [["entry_window": first, "exit_window": second]]
            }
        }

        /// The longest window the rule reads: what the backend's data check
        /// asks for before the first day (`_estimate_lookback`).
        var warmupWindow: Int {
            switch kind {
            case .aboveAverage: first
            case .averageCross: second
            case .rsi: 14
            case .breakout: first
            }
        }
    }

    // MARK: The period

    public static let startingValue = 10_000.0
    public static let yearsBack = 10
    /// The shortest test worth showing.
    public static let minimumDays = 90

    /// The period to test: the last `months` (ten years unless told), or from as soon after the
    /// stock's first stored price as the rule's warm-up allows. The backend
    /// refuses a start that leaves too little history before it, so this
    /// mirrors its check: `1.5 x the longest window + 5` days, plus its own
    /// 10 days, plus a week of margin. Nil when that leaves under three
    /// months: too little history to test.
    public static func period(rule: Rule, firstStored: Date?, today: Date, months: Int = yearsBack * 12,
                              calendar: Calendar = utc) -> ClosedRange<Date>? {
        // The market's date, not UTC's: at 9 pm in New York it is already
        // tomorrow in UTC, and the test would claim to run to a day not yet
        // traded.
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let parts = newYork.dateComponents([.year, .month, .day], from: today)
        guard let end = calendar.date(from: parts) else { return nil }
        guard let back = calendar.date(byAdding: .month, value: -months, to: end) else { return nil }
        var start = back
        if let firstStored {
            let warmup = Int(Double(rule.warmupWindow) * 1.5) + 5 + 10 + 7
            if let earliest = calendar.date(byAdding: .day, value: warmup, to: calendar.startOfDay(for: firstStored)) {
                start = max(start, earliest)
            }
        }
        guard let shortest = calendar.date(byAdding: .day, value: minimumDays, to: start), shortest <= end else { return nil }
        return start...end
    }

    /// The stock's first stored day, as far as the company page's history
    /// tells it. That history holds the last `PriceHistory.yearsKept` years,
    /// so a first day near that edge says only "at least that old": nil,
    /// and the backend's own check says the rest (`earliestFromRefusal`).
    public static func firstStored(historyStart: Date?, yearsKept: Int, today: Date, calendar: Calendar = utc) -> Date? {
        guard let historyStart,
              let edge = calendar.date(byAdding: .year, value: -yearsKept, to: today),
              let clearlyInside = calendar.date(byAdding: .day, value: 30, to: edge)
        else { return nil }
        return historyStart > clearlyInside ? historyStart : nil
    }

    /// The backend refuses a start with too little history before it, and
    /// names the stock's first stored day: "... but earliest cached date is
    /// 2018-05-02 (412 days short)." That day, so the test can start from it.
    public static func earliestFromRefusal(_ message: String) -> Date? {
        guard let range = message.range(of: "earliest cached date is ") else { return nil }
        return parse(String(message[range.upperBound...].prefix(10)))
    }

    /// The strategy the engine runs: $10,000, daily, the engine's default
    /// costs (0.05% a trade plus 0.05% slippage).
    public static func strategy(rule: Rule, symbol: String, period: ClosedRange<Date>) throws -> StrategyJSON {
        let object: [String: Any] = [
            "strategy_name": rule.sentence(symbol),
            "strategy_type": rule.kind.strategyType,
            "universe": [symbol.uppercased()],
            "benchmark": "SPY",
            "start_date": isoDay(period.lowerBound),
            "end_date": isoDay(period.upperBound),
            "initial_capital": startingValue,
            "rebalance_frequency": "daily",
            "rules": rule.rules,
            "position_sizing": ["method": "equal_weight"],
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(StrategyJSON.self, from: data)
    }

    // MARK: The result, as lines to show

    public struct Outcome: Equatable, Sendable {
        /// "$10,000 became $2.34M under the rule and $1.80M held, Jan 4, 2016 to Dec 24, 2026."
        public let line: String
        public let rows: [Row]
        public let behind: [Fact]
        /// "Only 5 months of prices: ..." when the test is short.
        public let shortNote: String?
        public let costs: String
        public let heldCosts: String
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public let label: String
        public let rule: String
        public let held: String
        /// A second, smaller line under a figure ("to Jun 16, 2022").
        public var ruleDetail: String? = nil
        public var heldDetail: String? = nil
        public var id: String { label }
        /// "Largest fall: rule -41.8% to Jun 16, 2022, held -66.3% to Oct 14, 2022".
        public var spoken: String {
            let r = [rule, ruleDetail].compactMap { $0 }.joined(separator: " ")
            let h = [held, heldDetail].compactMap { $0 }.joined(separator: " ")
            return "\(label): rule \(r), held \(h)"
        }
    }

    public struct Fact: Equatable, Sendable, Identifiable {
        public let label: String
        public let value: String
        public var id: String { label }
    }

    /// Always shown, under the result: what the test is and is not.
    public static let note = "Past prices only. One stock, chosen after the fact. Costs as stated above; taxes are not counted. The held line has no trading costs. A past result says nothing about what happens next."

    public static func outcome(_ summary: BacktestSummary) -> Outcome {
        let first = day(summary.firstDate), last = day(summary.lastDate)
        let start = money(summary.startingValue)
        let held = summary.held
        let line: String
        if let held {
            line = "\(start) became \(money(summary.rule.endingValue)) under the rule and \(money(held.endingValue)) held, \(first) to \(last)."
        } else {
            line = "\(start) became \(money(summary.rule.endingValue)) under the rule, \(first) to \(last)."
        }

        let none = "—"
        let rows = [
            Row(label: "Ending value", rule: money(summary.rule.endingValue), held: held.map { money($0.endingValue) } ?? none),
            Row(label: "Yearly rate", rule: signedPercent(summary.rule.yearlyRate), held: signedPercent(held?.yearlyRate)),
            Row(label: "Largest fall", rule: fall(summary.rule), held: held.map(fall) ?? none,
                ruleDetail: trough(summary.rule), heldDetail: held.flatMap(trough)),
            Row(label: "Days in the stock", rule: percent(summary.shareOfDaysHolding), held: held == nil ? none : "100%"),
        ]

        var behind: [Fact] = []
        let trades = summary.trades
        if trades.finished == 0 {
            behind.append(Fact(label: "Trades", value: "None finished in this period"))
        } else {
            behind.append(Fact(label: "Trades", value: "\(trades.finished) finished: \(trades.gained) gained, \(trades.lost) lost"))
            if let median = trades.medianReturn {
                behind.append(Fact(label: "The middle trade", value: signedPercent(median)))
            }
        }
        if let share = summary.concentration, let best = summary.twoBest, best.count == 2 {
            behind.append(Fact(
                label: "From the two best trades",
                value: "\(percent(share)) of the rule's growth (\(signedPercent(best[0].returnPct)) from \(day(best[0].entryDate)), \(signedPercent(best[1].returnPct)) from \(day(best[1].entryDate)))"
            ))
        }
        if let trailed = summary.yearsTrailed {
            // Lower means more than half a point below holding; a year in
            // the stock throughout differs only by its costs and is level.
            let years = summary.years?.count ?? 0
            var value = "Lower in \(trailed) of \(years) calendar \(years == 1 ? "year" : "years")"
            if let level = summary.yearsLevel, level > 0 { value += ", about level in \(level)" }
            behind.append(Fact(label: "Years the rule ended lower than holding", value: value))
        }
        if let open = summary.openTrade {
            behind.append(Fact(label: "Now",
                               value: "In \(summary.symbol) since \(day(open.entryDate)), \(signedPercent(open.returnSoFar)) so far (not counted as a finished trade)"))
        } else {
            behind.append(Fact(label: "Now",
                               value: summary.inStockAtEnd ? "In \(summary.symbol) since \(day(summary.inStockOrCashSince))"
                                                           : "In cash since \(day(summary.inStockOrCashSince))"))
        }

        var shortNote: String?
        if let a = parse(summary.firstDate), let b = parse(summary.lastDate) {
            let months = Int((b.timeIntervalSince(a) / (86_400 * 30.44)).rounded())
            if months < 24 {
                shortNote = "Only \(months) \(months == 1 ? "month" : "months") of prices: too short a stretch to say much."
            }
        }

        let cost = summary.transactionCostBps / 100, slip = summary.slippageBps / 100
        return Outcome(
            line: line, rows: rows, behind: behind, shortNote: shortNote,
            costs: "Each trade pays \(trimmed(cost))% in costs and \(trimmed(slip))% in slippage.",
            heldCosts: summary.heldCostsNote
        )
    }

    /// The two lines of the chart, by day.
    public struct Point: Identifiable, Equatable, Sendable {
        public let date: Date
        public let rule: Double
        public let held: Double?
        public var id: Date { date }
    }

    /// At most `limit` points, the last one always kept.
    public static func points(_ result: BacktestResult, limit: Int = 260) -> [Point] {
        let held = Dictionary((result.buyAndHoldCurve ?? []).map { (String($0.date.prefix(10)), $0.value) },
                              uniquingKeysWith: { a, _ in a })
        let curve = result.equityCurve
        guard !curve.isEmpty else { return [] }
        let step = max(1, Int((Double(curve.count) / Double(limit)).rounded(.up)))
        return curve.enumerated().compactMap { index, point in
            guard index % step == 0 || index == curve.count - 1 else { return nil }
            let key = String(point.date.prefix(10))
            guard let date = parse(key) else { return nil }
            return Point(date: date, rule: point.value, held: held[key])
        }
    }

    // MARK: Formatting

    public static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    static func isoDay(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = utc; f.timeZone = utc.timeZone; f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func parse(_ iso: String) -> Date? {
        let f = DateFormatter()
        f.calendar = utc; f.timeZone = utc.timeZone; f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(iso.prefix(10)))
    }

    /// "Jan 4, 2016".
    public static func day(_ iso: String) -> String {
        guard let date = parse(iso) else { return iso }
        let f = DateFormatter()
        f.calendar = utc; f.timeZone = utc.timeZone; f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d, yyyy"
        return f.string(from: date)
    }

    /// "$2.34M", "$45,600", "$9,876".
    public static func money(_ value: Double) -> String {
        if abs(value) >= 1_000_000 {
            return "$" + String(format: "%.2fM", value / 1_000_000)
        }
        return value.formatted(.currency(code: "USD").precision(.fractionLength(0)).locale(Locale(identifier: "en_US")))
    }

    static func signedPercent(_ fraction: Double?) -> String {
        guard let fraction else { return "—" }
        let text = String(format: "%.1f%%", abs(fraction) * 100)
        if text == "0.0%" { return text }
        return (fraction < 0 ? "-" : "+") + text
    }

    static func percent(_ fraction: Double) -> String {
        String(format: "%.0f%%", fraction * 100)
    }

    private static func fall(_ leg: Components.Schemas.SummaryLeg) -> String {
        guard let value = leg.largestFall else { return "—" }
        if value == 0 { return "None" }
        return "-" + String(format: "%.1f%%", abs(value) * 100)
    }

    private static func trough(_ leg: Components.Schemas.SummaryLeg) -> String? {
        guard let value = leg.largestFall, value < 0, let date = leg.largestFallTroughDate else { return nil }
        return "to \(day(date))"
    }

    private static func trimmed(_ value: Double) -> String {
        let text = String(format: "%.2f", value)
        return text.hasSuffix("0") ? String(text.dropLast()) : text
    }
}
