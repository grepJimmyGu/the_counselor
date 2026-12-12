import Foundation

/// Money as this app prints it: "$1,234.50", "+$412.50", "-$88.10".
/// `Fmt.signedMoney` in LivermoreUI prints through `signed`.
public enum MoneyText {
    public static func plain(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    public static func signed(_ value: Double) -> String {
        (value < 0 ? "-" : "+") + abs(value).formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }
}

/// The words on the "Your trading" screen, kept apart from the views so the
/// rules are tested (revamp G1). Three rules, carried over from the website's
/// panel (`trading-behavior-panel.tsx`):
///
/// 1. **The win rate never shows alone** (R47): it is one block with the
///    average win and the average loss, and the sentence comparing them shows
///    whenever the backend gave the ratio.
/// 2. **A pattern shows only when both sides exist** (R48):
///    "winners held / losers held" only when `holds_losers_longer` is not
///    null. The words say what happened; no advice, no score, no prediction.
/// 3. **What was left out is always stated** (R49), every line, never
///    collapsed.
///
/// Every figure is one the backend returned (R46). The only arithmetic here
/// is turning the ratio round when losses are the larger side, as the
/// website does, so the sentence always reads "N× your average …".
public enum TradingRecordText {
    /// Days held: "same day", "1 day", "12 days".
    public static func days(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        if value < 1 { return "same day" }
        let whole = Int(value.rounded())
        return whole == 1 ? "1 day" : "\(whole) days"
    }

    /// A date as the backend sends it ("2026-01-03") printed "Jan 3, 2026".
    public static func day(_ iso: String?, locale: Locale = .current) -> String? {
        guard let iso, iso.count >= 10 else { return nil }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: String(iso.prefix(10))) else { return nil }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().year().locale(locale)
        style.timeZone = TimeZone(identifier: "UTC")!
        return date.formatted(style)
    }

    /// The range as it was asked: "Last 12 months: Dec 11, 2025 to Dec 11, 2026."
    public static func asked(_ ask: TradingAsk, locale: Locale = .current) -> String {
        "\(ask.range.label): \(day(ask.start, locale: locale) ?? ask.start) to \(day(ask.end, locale: locale) ?? ask.end)."
    }

    /// The dates on the record (R50): the range as it was asked, then the
    /// first and last trade the backend found in it.
    public static func dates(_ record: TradingBehavior, asked ask: TradingAsk, locale: Locale = .current) -> String {
        var line = asked(ask, locale: locale)
        if let first = day(record.windowStart, locale: locale), let last = day(record.windowEnd, locale: locale) {
            line += first == last ? " Trades found on \(first)." : " Trades found from \(first) to \(last)."
        } else {
            line += " No trade dates were returned."
        }
        return line
    }

    // MARK: - The record

    /// "7 wins, 5 losses".
    public static func tally(_ record: TradingBehavior) -> String {
        "\(record.wins) \(record.wins == 1 ? "win" : "wins"), \(record.losses) \(record.losses == 1 ? "loss" : "losses")"
    }

    /// The win-rate block (R47): the rate, its tally and both averages,
    /// always together. Nil when the backend gave no win rate.
    public struct WinRateBlock: Equatable, Sendable {
        public let rate: String
        public let tally: String
        public let averageWin: String
        public let averageLoss: String
        /// The sentence comparing them; nil only when there is no ratio.
        public let comparison: String?
    }

    public static func winRate(_ record: TradingBehavior) -> WinRateBlock? {
        guard let rate = record.winRate else { return nil }
        return WinRateBlock(
            rate: PercentText.plain(rate, decimals: 0),
            tally: tally(record),
            averageWin: record.avgWin.map(MoneyText.signed) ?? "no winning trades",
            averageLoss: record.avgLoss.map { MoneyText.signed(-$0) } ?? "no losing trades",
            comparison: comparison(record)
        )
    }

    /// Both directions, as on the website. The backend's average loss is a
    /// positive size; it is printed as one here ("$310.50").
    public static func comparison(_ record: TradingBehavior) -> String? {
        guard let ratio = record.winLossRatio, ratio > 0, ratio.isFinite,
              let win = record.avgWin, let loss = record.avgLoss else { return nil }
        if ratio >= 1 {
            return "Your average win (\(MoneyText.plain(win))) is \(String(format: "%.1f", ratio))× your average loss (\(MoneyText.plain(loss)))."
        }
        return "Your average loss (\(MoneyText.plain(loss))) is \(String(format: "%.1f", 1 / ratio))× your average win (\(MoneyText.plain(win)))."
    }

    /// The hold figure and a label naming the measure: the median, or the
    /// average only when there is no median.
    public static func hold(_ record: TradingBehavior) -> (label: String, value: String)? {
        if let median = record.medianHoldingDays { return ("Median hold", days(median)) }
        if let average = record.avgHoldingDays { return ("Average hold", days(average)) }
        return nil
    }

    /// Winners held against losers held (R48), only when the backend said
    /// which was longer.
    public struct HeldBlock: Equatable, Sendable {
        public let winners: String
        public let losers: String
        public let sentence: String
    }

    public static func held(_ record: TradingBehavior) -> HeldBlock? {
        guard let losersLonger = record.holdsLosersLonger else { return nil }
        return HeldBlock(
            winners: days(record.avgHoldingDaysWinners),
            losers: days(record.avgHoldingDaysLosers),
            sentence: losersLonger
                ? "On average you held losing trades longer than winning ones."
                : "On average you held winning trades at least as long as losing ones."
        )
    }

    /// "Made and lost the most": the backend's best and worst, each stock
    /// once, highest realised first.
    public static func byResult(_ record: TradingBehavior) -> [TradedSymbol] {
        var seen = Set<String>()
        return ((record.topSymbolsByPnl ?? []) + (record.worstSymbolsByPnl ?? []))
            .filter { seen.insert($0.symbol).inserted }
            .sorted { $0.realisedPnl > $1.realisedPnl }
    }

    // MARK: - What was left out (R49)

    /// Why a stock was left out, in words. An unknown reason is shown as the
    /// backend sent it rather than dropped.
    public static func reason(_ code: String) -> String {
        switch code {
        case "split_unreconciled":
            // One wording with the coverage reason (H2a review): the split can
            // be anywhere in the history since #440, not only in the range.
            "it had a stock split where the buy and sell records don't line up, with or without adjusting for the split"
        default: code
        }
    }

    /// The Plans row's dates: the range as asked, then the trades found.
    public static func rowDates(_ record: TradingBehavior, asked ask: TradingAsk, locale: Locale = .current) -> String {
        let range = "\(day(ask.start, locale: locale) ?? ask.start) to \(day(ask.end, locale: locale) ?? ask.end)"
        guard let first = day(record.windowStart, locale: locale), let last = day(record.windowEnd, locale: locale) else {
            return range
        }
        return "\(range); trades \(first) to \(last)"
    }

    /// One line of what was left out. `dropsAStock` marks a stock left out of
    /// every figure, which the screen sets apart.
    public struct LeftOutLine: Equatable, Sendable {
        public let text: String
        public let dropsAStock: Bool
        /// Not a reason anything was left out: what the figures rest on.
        public var isContext: Bool = false
    }

    /// The lines of "what was left out" that are not reasons: what the
    /// figures are measured on, lots still open, splits accounted for, fees.
    /// Shown under the coverage reasons, which name the stocks (H2a review).
    public static func leftOutContext(_ record: TradingBehavior) -> [String] {
        leftOut(record).filter(\.isContext).map(\.text)
    }

    /// Every line, in order, whether or not it is zero.
    public static func leftOut(_ record: TradingBehavior) -> [LeftOutLine] {
        var lines: [LeftOutLine] = []
        func add(_ text: String, dropsAStock: Bool = false, context: Bool = false) {
            lines.append(LeftOutLine(text: text, dropsAStock: dropsAStock, isContext: context))
        }
        func addContext(_ text: String) { add(text, context: true) }

        let excluded = (record.excluded ?? []).compactMap { pair -> (String, String)? in
            guard let symbol = pair.first else { return nil }
            return (symbol, pair.count > 1 ? pair[1] : "")
        }
        if excluded.isEmpty {
            add("No stock is left out.")
        } else {
            for (symbol, code) in excluded {
                add("\(symbol) is left out of everything above: \(reason(code)).", dropsAStock: true)
            }
        }

        let total = record.symbolsTotal ?? 0
        let included = record.symbolsIncluded ?? 0
        add("Measured on \(included) of \(total) \(total == 1 ? "stock" : "stocks") you traded, matching each sale to the oldest shares bought in the same account.", context: true)

        let unmatched = record.unmatchedSells ?? 0
        if record.totalSells == 0 {
            add("No sales in this range.")
        } else if unmatched == 0 {
            // Slice H: each sale is matched against the broker's whole
            // history, not only this range (R59).
            add("Every sale was matched to its purchase in your broker's history.")
        } else {
            let symbols = (record.unmatchedSellSymbols ?? []).joined(separator: ", ")
            let what = unmatched == 1 ? "1 sale" : "\(unmatched) sales"
            add("\(what)\(symbols.isEmpty ? "" : " (\(symbols))") sold shares bought before your broker's history starts. There is no cost basis for \(unmatched == 1 ? "it" : "them"), so \(unmatched == 1 ? "it is" : "they are") left out of the profit and loss.")
        }

        let open = record.openLots ?? 0
        addContext(open == 0
            ? "No lots are still open."
            : "\(open == 1 ? "1 lot is" : "\(open) lots are") still open; gains and losses not yet taken aren't counted.")

        let splits = record.splitsAdjusted ?? 0
        addContext(splits == 0
            ? "No stock splits needed accounting for."
            : "\(splits == 1 ? "1 stock split was" : "\(splits) stock splits were") accounted for so share counts line up. This changes no dollars.")

        add("Fees are taken off: \(MoneyText.plain(record.feesPaid)) paid in this range.", context: true)
        return lines
    }
}
