import Foundation

/// "What to change" on "Your trading" (revamp Slice H, H2b, R62).
///
/// At most three items, one per price a trade is decided by: the target, the
/// give-up price, the entry price. An item shows only when at least one of
/// its habits is material, and lists each material habit as its own fact,
/// with its count, its dollars and what those dollars are (a what-if, R51).
/// Dollars inside an item are never added together: the exit gap and
/// `premature_exit` price overlapping sales two ways.
///
/// The step is one plain sentence naming the field on the trade screen where
/// that price gets decided. No tappable action: a kept trade always has all
/// three prices, and the trade screen reads only as a purchase, so the app
/// has no control that answers the gap (settled with the planner,
/// 2026-12-11). Livermore never picks a stock to act on; the symbols behind a
/// habit are evidence of what was done.
public enum ChangePrice: String, CaseIterable, Sendable {
    case target, giveUp, entry
}

/// What one habit rests on, for the row that shows its trades.
public enum ChangeEvidence: Equatable, Sendable {
    /// The range's share sales (the exit gap).
    case sales
    /// The range's share purchases (where buys filled).
    case buys
    /// A timing habit's trades: its key, and its stocks in the order the
    /// backend sent them.
    case timing(key: String, symbols: [String])
}

/// One measured habit inside an item.
public struct ChangeFact: Equatable, Sendable {
    public let key: String
    /// The measured fact, never a verdict.
    public let title: String
    /// "34 of 39 sales", "4 trades".
    public let count: String
    /// "$2,140.55".
    public let dollars: String
    /// What the dollars are: a what-if, and what it assumes (R51).
    public let whatIf: String
    /// The period the fact covers (the range picked, or the whole record).
    public let dates: String?
    public let evidence: ChangeEvidence
    /// For ordering items only; never shown summed.
    public let amount: Double
}

public struct ChangeItem: Equatable, Sendable {
    public let price: ChangePrice
    /// "Target", "Give-up price", "Entry price".
    public let title: String
    public let facts: [ChangeFact]
    /// The step, last in the item: where that price gets decided.
    public let step: String

    /// The largest single habit in it, which orders the items.
    public var largest: Double { facts.map(\.amount).max() ?? 0 }
}

public enum WhatToChangeText {
    static let titles: [ChangePrice: String] = [
        .target: "Target", .giveUp: "Give-up price", .entry: "Entry price",
    ]

    /// The field names are the trade screen's own ("Enter at", "Give up at",
    /// "Target"). Steps, never outcomes.
    static let steps: [ChangePrice: String] = [
        .target: "When you next consider a trade, the Target field is where the sale gets decided.",
        .giveUp: "When you next consider a trade, the Give up at field is where a sale after a fall gets decided.",
        .entry: "When you next consider a trade, the Enter at field is where the price you buy at gets decided.",
    ]

    /// Which price each timing habit is about.
    static let timingPrice: [String: ChangePrice] = [
        "premature_exit": .target, "giveback": .target,
        "panic_exit": .giveUp,
        "early_entry": .entry, "chased": .entry,
    ]

    /// What a timing habit's dollars are, as a what-if (R51). Its own words,
    /// not the timing block's: no "would have" on this list.
    static func timingWhatIf(_ key: String) -> String {
        switch key {
        case "premature_exit", "panic_exit":
            "A what-if: what the shares in each position's last sale gained in the 5 trading days after it, as if you had held them."
        case "giveback":
            "A what-if: the gain from each trade's best point while you held down to where you sold. No one sells at the top."
        case "early_entry", "chased":
            "A what-if: how far each stock fell on average over the 1, 3 and 5 trading days after your first buy, as if you had bought later at that lower price."
        default:
            "A what-if: what a different decision on these trades comes to."
        }
    }

    /// The fewest trades a timing habit needs to be offered here.
    public static let minTimingTrades = 3

    /// When nothing is material: one line saying so and what was measured.
    public static let nothingMaterial = "Nothing measured here is large enough to act on. Measured: what your sales in this range are worth now against what you sold them for, where your buys filled in each day's range, and, over your whole record, the timing of your trades."

    /// When nothing is material and timing could not be read.
    public static let nothingMaterialNoTiming = "Nothing measured in this range is large enough to act on. Measured: what your sales are worth now against what you sold them for, and where your buys filled in each day's range. The timing of your trades couldn't be read, so it isn't part of this."

    /// "NVDA, AMD and TSLA", "NVDA, AMD, TSLA and 2 more".
    public static func symbols(_ list: [String]) -> String {
        switch list.count {
        case 0: return ""
        case 1: return list[0]
        case 2...3: return list.dropLast().joined(separator: ", ") + " and " + list.last!
        default: return list.prefix(3).joined(separator: ", ") + " and \(list.count - 3) more"
        }
    }

    /// Under the items while timing is still being read.
    public static let timingLoading = "Reading the timing of your trades; any habit it finds is added below."

    /// The items for one range's record and the timing answer (when it has
    /// arrived), ordered by the largest single habit in each.
    public static func items(
        record: TradingBehavior, timing: TradingTimingView?, asked: TradingAsk,
        locale: Locale = .current
    ) -> [ChangeItem] {
        var facts: [ChangePrice: [ChangeFact]] = [:]
        let range = TradingRecordText.asked(asked, locale: locale)

        if let gap = record.exitGap, gap.isMaterial == true, gap.dollars > 0 {
            let close = TradingRecordText.day(gap.asOf, locale: locale)
            facts[.target, default: []].append(ChangeFact(
                key: "exit_gap",
                title: close.map { "What you sold is worth more at the close of \($0) than you sold it for" }
                    ?? "What you sold is worth more at the latest close than you sold it for",
                count: "\(gap.sellsMeasured) of \(gap.sellsTotal) sales",
                dollars: MoneyText.plain(gap.dollars),
                whatIf: "A what-if: it assumes you held every one of those shares\(close.map { " to \($0)" } ?? ""), and it counts the sales only.",
                dates: range, evidence: .sales, amount: gap.dollars
            ))
        }

        if let xq = record.execution, (record.remedies ?? []).contains("entry_timing"), xq.buyDollars > 0 {
            let where_ = xq.buyPercentile.map { "Your buys filled at the \(WorthChangingText.ordinal($0)) percentile of each day's range on average" }
                ?? "Your buys filled above the middle of each day's range"
            facts[.entry, default: []].append(ChangeFact(
                key: "buy_fills",
                title: where_,
                count: "\(xq.fillsMeasured) of \(xq.fillsTotal) fills",
                dollars: MoneyText.plain(xq.buyDollars),
                whatIf: "A what-if: what buying at each day's midpoint instead comes to.",
                dates: range, evidence: .buys, amount: xq.buyDollars
            ))
        }

        if let timing {
            let dates = TimingText.dates(timing, locale: locale)
            // A timing habit is offered as something to change only with at
            // least three trades behind it: one or two trades are not a habit
            // (planner, review of #443). Below that it stays in the Timing
            // detail. The exit gap and fills carry the backend's own
            // materiality mark; timing has none past $1.
            for leak in timing.leaks ?? [] where leak.dollars > 0 && leak.n >= minTimingTrades {
                guard let price = timingPrice[leak.key] else { continue }
                var symbols: [String] = []
                for trade in leak.trades ?? [] where !symbols.contains(trade.symbol) { symbols.append(trade.symbol) }
                facts[price, default: []].append(ChangeFact(
                    key: leak.key,
                    title: TimingText.titles[leak.key] ?? leak.key.replacingOccurrences(of: "_", with: " "),
                    count: "\(leak.n) \(leak.n == 1 ? "trade" : "trades")",
                    dollars: MoneyText.plain(leak.dollars),
                    whatIf: timingWhatIf(leak.key),
                    dates: dates, evidence: .timing(key: leak.key, symbols: symbols), amount: leak.dollars
                ))
            }
        }

        let items = ChangePrice.allCases.compactMap { price -> ChangeItem? in
            guard let list = facts[price], !list.isEmpty else { return nil }
            return ChangeItem(price: price, title: titles[price]!, facts: list.sorted { $0.amount > $1.amount },
                              step: steps[price]!)
        }
        return items.sorted { $0.largest > $1.largest }
    }

    /// Keeps the items already on screen where they are and adds new ones
    /// below, largest first (timing arrives seconds after the record). With
    /// nothing on screen yet, the order is by dollars from the first paint.
    public static func order(_ items: [ChangeItem], keeping shown: [ChangePrice]) -> [ChangePrice] {
        let present = Set(items.map(\.price))
        let kept = shown.filter { present.contains($0) }
        let added = items.filter { !kept.contains($0.price) }.sorted { $0.largest > $1.largest }.map(\.price)
        return kept + added
    }

    public static func arranged(_ items: [ChangeItem], by order: [ChangePrice]) -> [ChangeItem] {
        let byPrice = Dictionary(uniqueKeysWithValues: items.map { ($0.price, $0) })
        let ordered = order.compactMap { byPrice[$0] }
        return ordered + items.filter { !order.contains($0.price) }
    }
}

extension TimingText {
    /// What a timing habit's dollars are (public for the trades view).
    public static func meaningOf(_ key: String) -> String { meaning(key) }
}

/// One trade behind a timing habit, in words.
public enum HabitTradeText {
    /// "40 shares, opened Feb 3, 2026, sold Mar 10, 2026".
    public static func line(_ trade: TimingHabitTrade, locale: Locale = .current) -> String {
        var parts: [String] = []
        if let units = trade.units { parts.append("\(Int(units.rounded())) shares") }
        parts.append("opened \(TradingRecordText.day(trade.openedOn, locale: locale) ?? trade.openedOn)")
        if let closed = TradingRecordText.day(trade.closedOn, locale: locale) { parts.append("sold \(closed)") }
        return parts.joined(separator: ", ")
    }
}
