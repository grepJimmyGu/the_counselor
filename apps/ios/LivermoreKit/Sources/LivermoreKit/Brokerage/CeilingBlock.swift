import Foundation
import LivermoreAPI

/// "The most it could come to", drawn (revamp I2, R76–R79). Every figure is
/// the backend's, from the record's answer, so the block follows the range.
/// The words for each chart are here, tested, beside the numbers the views
/// draw.
public enum CeilingBlock {
    /// Directly under the headline.
    public static let notAnExpectation = "A ceiling, not an expectation"

    // MARK: The headline's three parts (R76)

    public enum PartKind: String, CaseIterable, Sendable { case exits, fills, fees }

    /// One part of the headline: its dollars, its share of the bar, and its
    /// count. Parts are the backend's `recoverable` figures, each floored at
    /// zero, so they add to the headline.
    public struct Part: Equatable, Sendable, Identifiable {
        public let kind: PartKind
        public let label: String
        public let dollars: Double
        public let value: String
        /// "41 of 52 sales", or for fees, what they are (`feesCount`).
        public let count: String
        /// dollars ÷ headline; 0 when the headline is zero.
        public let share: Double
        public var id: String { kind.rawValue }
    }

    /// The three parts in the bar's order: when you sold, the prices you
    /// filled at, fees. Nil when there is no headline (R76: no bar then).
    public static func parts(_ record: TradingBehavior) -> [Part]? {
        guard let roll = record.recoverable, WorthChangingText.ceiling(record) != nil, roll.dollars > 0 else { return nil }
        let gap = record.exitGap
        let xq = record.execution
        func share(_ d: Double) -> Double { roll.dollars > 0 ? max(d, 0) / roll.dollars : 0 }
        return [
            Part(kind: .exits, label: "When you sold", dollars: roll.exitGap, value: MoneyText.plain(roll.exitGap),
                 count: gap.map { "\($0.sellsMeasured) of \($0.sellsTotal) sales" } ?? "no sales measured",
                 share: share(roll.exitGap)),
            Part(kind: .fills, label: "The prices you filled at", dollars: roll.execution, value: MoneyText.plain(roll.execution),
                 count: xq.map { "\($0.fillsMeasured) of \($0.fillsTotal) fills" } ?? "no fills measured",
                 share: share(roll.execution)),
            Part(kind: .fees, label: "Fees in this range", dollars: roll.fees, value: MoneyText.plain(roll.fees),
                 count: feesCount, share: share(roll.fees)),
        ]
    }

    /// Fees have no count on the wire; this says what they are.
    public static let feesCount = "what you paid; not a what-if"

    /// "$2,382.85" from "up to $2,382.85", for the headline drawn on two
    /// lines at the accessibility sizes.
    public static func headlineAmount(_ headline: String) -> String {
        headline.hasPrefix("up to ") ? String(headline.dropFirst("up to ".count)) : headline
    }

    /// One spoken sentence for the bar.
    public static func partsSpoken(_ parts: [Part], headline: String) -> String {
        let pieces = parts.map { "\($0.label.lowercased()) \($0.value)" }
        return "The headline, \(headline), in three parts: " + pieces.joined(separator: ", ") + "."
    }

    // MARK: Sales, two sides (R77)

    /// Sales that look early against sales that look well timed, priced at
    /// one close. Only when the backend sends both sides.
    public struct SalesSides: Equatable, Sendable {
        public let early: Double
        public let well: Double            // positive: the size of the well-timed side
        public let earlyValue: String
        public let wellValue: String
        /// early ÷ (early + well), the bar's split point from the centre.
        public let earlyShare: Double
        public let pricedAt: String         // "priced at the close of Dec 10"
        public let spoken: String
    }

    public static func salesSides(_ record: TradingBehavior, locale: Locale = .current) -> SalesSides? {
        guard let gap = record.exitGap, gap.sellsMeasured > 0,
              let early = gap.soldEarlyDollars, let wellSigned = gap.soldWellDollars,
              early > 0, wellSigned < 0 else { return nil }
        let well = -wellSigned
        let close = TradingRecordText.day(gap.asOf, locale: locale)
        let pricedAt = close.map { "Priced at the close of \($0)." } ?? "The date these sales were priced at was not returned."
        let a = MoneyText.plain(early), b = MoneyText.plain(well)
        return SalesSides(
            early: early, well: well, earlyValue: a, wellValue: b,
            earlyShare: early / (early + well), pricedAt: pricedAt,
            spoken: "Sales that look early, \(a), against sales that look well timed, \(b). \(pricedAt)"
        )
    }

    // MARK: Fills in the day's range (R78)

    /// Where the average buy and the average sale landed between each day's
    /// low (0) and high (1), the midpoint at 0.5.
    public struct FillsStrip: Equatable, Sendable {
        public let buy: Double?
        public let sell: Double?
        public let count: String           // "80 of 87 fills"
        public let spoken: String
    }

    public static func fillsStrip(_ record: TradingBehavior) -> FillsStrip? {
        guard let xq = record.execution, xq.fillsMeasured > 0,
              xq.buyPercentile != nil || xq.sellPercentile != nil else { return nil }
        let clamp = { (v: Double) in min(max(v, 0), 1) }
        var parts: [String] = []
        if let b = xq.buyPercentile { parts.append("average buy at the \(WorthChangingText.ordinal(b)) percentile") }
        if let s = xq.sellPercentile { parts.append("average sale at the \(WorthChangingText.ordinal(s))") }
        let count = "\(xq.fillsMeasured) of \(xq.fillsTotal) fills"
        return FillsStrip(
            buy: xq.buyPercentile.map(clamp), sell: xq.sellPercentile.map(clamp), count: count,
            spoken: "Each day's range from low to high, the midpoint marked: " + parts.joined(separator: ", ") + ". \(count)."
        )
    }

    // MARK: By stock (R79)

    /// Which side of the two-sided bar a stock's sales fall on.
    public enum Side: String, Sendable {
        case early, well
        /// The bar's own words.
        public var label: String { self == .early ? "Looks early" : "Well timed" }
    }

    public struct StockRow: Equatable, Sendable, Identifiable {
        public let symbol: String
        public let side: Side
        /// Unsigned: the side says which way.
        public let value: String
        public let sales: String          // "2 sales"
        public var id: String { symbol }
    }

    /// The backend's rows, largest first as sent. No plus or minus: on this
    /// app plus is green and minus red, and here "more" is not a gain.
    public static func byStock(_ record: TradingBehavior) -> [StockRow] {
        (record.exitGap?.bySymbol ?? []).map {
            StockRow(symbol: $0.symbol, side: $0.dollars > 0 ? .early : .well, value: MoneyText.plain(abs($0.dollars)),
                     sales: $0.sellsMeasured == 1 ? "1 sale" : "\($0.sellsMeasured) sales")
        }
    }

    /// Above the table: the two sides, defined. Never "now": the close is a
    /// stored one, named above.
    public static let byStockNote = "Looks early: what you sold is worth more at that close than you sold it for. Well timed: the sale came out ahead. A what-if, at the same close as above."

    /// How many rows show before "Show all".
    public static let byStockShown = 8
}
