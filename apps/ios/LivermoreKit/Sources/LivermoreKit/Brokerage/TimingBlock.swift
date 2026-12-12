import Foundation
import LivermoreAPI

public typealias TimingEpisode = Components.Schemas.EpisodeView

/// Timing, drawn (revamp I3, R80–R84): the whole record, its own dates. Every
/// figure is the backend's; the words for each chart are here, tested.
public enum TimingBlock {
    // MARK: Every closed position, one line each (R80)

    /// One position drawn from its entry (0): its deepest fall and best point
    /// while held, where it was sold, and the ring 20 trading days after.
    public struct PositionLine: Hashable, Sendable, Identifiable {
        public let id: String
        public let symbol: String
        /// "Feb 3 – Mar 10, 2026".
        public let dates: String
        public let low: Double           // mae, ≤ 0
        public let high: Double          // mfe, ≥ 0
        public let sold: Double          // realised return
        public let ring: Double?         // 20 trading days after the sale, from entry
        /// "+4.2%".
        public let result: String
        public let spoken: String
        public let episode: TimingEpisode

        public static func == (a: PositionLine, b: PositionLine) -> Bool { a.id == b.id && a.spoken == b.spoken }
        public func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    /// Opened and closed the same session: listed with its result, no bar.
    public struct SameDayRow: Equatable, Sendable, Identifiable {
        public let id: String
        public let symbol: String
        public let day: String
        public let result: String
    }

    public struct Positions: Equatable, Sendable {
        public let lines: [PositionLine]
        public let sameDay: [SameDayRow]
        /// The shared scale, entry at 0, padded a little.
        public let low: Double
        public let high: Double
        /// "The 200 newest of 240 measured positions." when capped.
        public let capped: String?
        /// Positions with no daily prices to draw them from, counted.
        public let undrawn: Int
        /// "2 still held: an open position has no sale or ring yet, so it
        /// isn't drawn." Counted over every measured position.
        public let stillHeld: String?
    }

    public static let positionsShown = 12

    static func stillHeldLine(_ n: Int) -> String? {
        guard n > 0 else { return nil }
        return "\(n) still held: an open position has no sale or ring yet, so \(n == 1 ? "it isn't" : "they aren't") drawn."
    }

    /// The legend drawn above the lines, mark by mark, in the order a
    /// position happens: buy, the run while held, the sale, 20 days on.
    public enum LegendMark: String, CaseIterable, Sendable { case buy, held, sold, after }
    public static func legendLabel(_ mark: LegendMark) -> String {
        switch mark {
        case .buy: "Your average buy"
        case .held: "Deepest fall to best point while held"
        case .sold: "Where you sold"
        case .after: "20 trading days after the sale"
        }
    }
    /// Kept from the paragraph the legend replaced (I4).
    public static let positionsMeasured = "Every figure is measured from your buy price."

    /// The paragraph the legend replaced, still read by VoiceOver for it.
    public static let positionsKey = "Each line starts at your average buy price (the tick). The bar runs from the deepest fall to the best point while you held; the dot is where you sold; the ring is where the stock was 20 trading days after the sale. Every figure is measured from your buy price."

    public static let sameDayWhy = "Opened and closed the same day: daily prices show the day's range, not where in it you were, so there is no fall or best point to draw."

    public static func positions(_ timing: TradingTimingView, locale: Locale = .current) -> Positions? {
        let closed = (timing.episodes ?? []).filter { $0.closedOn != nil }
        guard !closed.isEmpty else { return nil }
        var lines: [PositionLine] = []
        var same: [SameDayRow] = []
        var undrawn = 0
        for (index, e) in closed.enumerated() {
            let id = "\(e.symbol)-\(e.openedOn)-\(index)"
            let result = pct(e.realisedReturn)
            if e.sameDay == true {
                same.append(SameDayRow(id: id, symbol: e.symbol, day: TradingRecordText.day(e.closedOn, locale: locale) ?? (e.closedOn ?? ""), result: result))
                continue
            }
            guard let low = e.mae, let high = e.mfe, let sold = e.realisedReturn else { undrawn += 1; continue }
            let opened = TradingRecordText.day(e.openedOn, locale: locale) ?? e.openedOn
            let closedDay = TradingRecordText.day(e.closedOn, locale: locale) ?? (e.closedOn ?? "")
            var spoken = "\(e.symbol), \(opened) to \(closedDay): deepest fall \(pct(low)), best point \(pct(high)), sold at \(result)"
            if let ring = e.afterExit20dFromEntry { spoken += ", 20 trading days later \(pct(ring)) from your buy price" }
            lines.append(PositionLine(
                id: id, symbol: e.symbol, dates: "\(opened) – \(closedDay)", low: low, high: high, sold: sold,
                ring: e.afterExit20dFromEntry, result: result, spoken: spoken + ".", episode: e
            ))
        }
        let values = lines.flatMap { [$0.low, $0.high, $0.sold] + ($0.ring.map { [$0] } ?? []) }
        let lo = min(values.min() ?? 0, 0), hi = max(values.max() ?? 0, 0)
        let pad = max((hi - lo) * 0.04, 0.005)
        let count = timing.episodesCount ?? closed.count
        let sent = timing.episodes?.count ?? 0
        return Positions(
            lines: lines, sameDay: same, low: lo - pad, high: hi + pad,
            capped: count > sent ? "The \(sent) newest of \(count) measured positions." : nil,
            undrawn: undrawn,
            stillHeld: stillHeldLine(timing.episodesOpen ?? 0)
        )
    }

    // MARK: The stock after you buy, and after you sell (R81)

    public struct ProfilePoint: Equatable, Sendable, Identifiable {
        public let horizon: Int
        public let n: Int
        public let median: Double?
        public let q1: Double?
        public let q3: Double?
        public var id: Int { horizon }
    }

    public struct Profile: Equatable, Sendable {
        public let title: String
        public let subtitle: String
        public let points: [ProfilePoint]
        /// False: draw the band only, no line, and say so.
        public let consistent: Bool
        public let spoken: String
    }

    public static let noPattern = "No consistent pattern: at every horizon the middle half of these moves spans zero."

    /// Opening buys only: add-ons are a different decision.
    public static func afterBuy(_ timing: TradingTimingView) -> Profile? {
        guard let p = timing.openingEntryProfile else { return nil }
        let points = (p.horizons ?? []).map {
            ProfilePoint(horizon: $0.horizon, n: $0.n, median: $0.median, q1: $0.q1, q3: $0.q3)
        }
        return profile(
            title: "The stock after you buy", subtitle: "Your first buy of each position, from its fill price.",
            points: points, consistent: p.hasConsistentPattern ?? false
        )
    }

    /// Final sales only: partial exits are a different decision. The wire
    /// sends the exit profile negated; here it is turned back, so a stock
    /// that rose after the sale reads upward: median → −median, q1 → −q3,
    /// q3 → −q1. The only place it is turned (I1 left the wire alone).
    public static func afterSell(_ timing: TradingTimingView) -> Profile? {
        guard let p = timing.finalExitProfile else { return nil }
        let points = (p.horizons ?? []).map { turnedBack($0) }
        return profile(
            title: "The stock after you sell", subtitle: "The last sale of each position, from its sale price.",
            points: points, consistent: p.hasConsistentPattern ?? false
        )
    }

    public static func turnedBack(_ h: Components.Schemas.HorizonView) -> ProfilePoint {
        ProfilePoint(horizon: h.horizon, n: h.n, median: h.median.map { -$0 }, q1: h.q3.map { -$0 }, q3: h.q1.map { -$0 })
    }

    /// The numbers under a profile chart, as a headed table. "Middle value"
    /// only when the pattern is consistent, as the chart draws its line.
    public static func profileColumns(consistent: Bool) -> [String] {
        consistent ? ["Trading days after", "Middle value", "Middle half", "Positions"]
                   : ["Trading days after", "Middle half", "Positions"]
    }

    /// One row of that table, in the columns' order.
    public static func profileCells(_ p: ProfilePoint, consistent: Bool) -> [String] {
        let half = "\(pct(p.q1)) to \(pct(p.q3))"
        return consistent ? ["\(p.horizon)", pct(p.median), half, "\(p.n)"] : ["\(p.horizon)", half, "\(p.n)"]
    }

    /// The same row worded out, for when the table does not fit across.
    public static func profileLine(_ p: ProfilePoint, consistent: Bool) -> String {
        let med = consistent ? "middle value \(pct(p.median)), " : ""
        return "\(p.horizon) \(p.horizon == 1 ? "trading day" : "trading days") after: \(med)middle half \(pct(p.q1)) to \(pct(p.q3)), \(p.n) \(p.n == 1 ? "position" : "positions")"
    }

    static func profile(title: String, subtitle: String, points: [ProfilePoint], consistent: Bool) -> Profile? {
        let measured = points.filter { $0.n > 0 }
        guard !measured.isEmpty else { return nil }
        let parts = measured.map { p -> String in
            let med = consistent ? "middle value \(pct(p.median)), " : ""
            return "\(p.horizon) \(p.horizon == 1 ? "day" : "days"): \(med)middle half \(pct(p.q1)) to \(pct(p.q3)), \(p.n) \(p.n == 1 ? "position" : "positions")"
        }
        var spoken = "\(title). " + parts.joined(separator: "; ") + "."
        if !consistent { spoken += " " + noPattern }
        return Profile(title: title, subtitle: subtitle, points: points, consistent: consistent, spoken: spoken)
    }

    // MARK: Which test each position met (R82)

    /// Not "how each position ended": positions still held are counted too,
    /// and the two buy-side tests can be met before a sale.
    public static let outcomesTitle = "Which test each position met"

    public struct OutcomeRow: Equatable, Sendable, Identifiable {
        public let key: String          // the backend's label, or "none"
        public let title: String
        public let count: Int
        public let countText: String    // "7 positions"
        /// "A what-if: $960.20 on 7 trades", for the costly tests the backend priced.
        public let whatIf: String?
        public let costly: Bool
        public var id: String { key }
    }

    /// In reading order: the five costly tests, the two that went the
    /// user's way, then none of the tests. Every row shows, zero included.
    public static let outcomeOrder = ["chased", "early_entry", "panic_exit", "premature_exit", "giveback",
                                      "trend_exhaustion_exit", "efficient_stop"]
    static let costly: Set<String> = ["chased", "early_entry", "panic_exit", "premature_exit", "giveback"]

    /// Each worded as what `timing_outcome` tests (timing/classify.py). The
    /// five costly titles are the ones "Your trading" already used.
    public static let outcomeTitles: [String: String] = [
        "chased": "You buy after a run, and the stock falls in the days after",
        "early_entry": "You buy, the stock falls in the days after, and is higher 20 days on",
        "panic_exit": "You sell at a loss after a fall, and the stock rises in the days after",
        "premature_exit": "You sell at a gain, and the stock keeps rising in the days after",
        "giveback": "You get well ahead, then keep less than half of it",
        "trend_exhaustion_exit": "You sell after the position was 10% or more ahead at its best, and the stock falls in the days after",
        "efficient_stop": "You sell at a loss, and the stock is 3% or more lower 20 trading days on",
        "none": "None of the tests",
    ]

    public static let outcomesNote = "Each position is tested in this order and filed under the first test it meets. The tests are about what happened after, so they describe your record; they are not advice."

    public static func outcomes(_ timing: TradingTimingView) -> [OutcomeRow]? {
        let counts = timing.outcomes?.additionalProperties ?? [:]
        // Every measured position, still held or not: the buy-side tests
        // can be met before a sale, so a held one may be counted above.
        let measured = timing.coverage?.episodesAnalysed ?? 0
        guard measured > 0 else { return nil }
        let leaks = Dictionary((timing.leaks ?? []).map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var rows = outcomeOrder.map { key -> OutcomeRow in
            let n = counts[key] ?? 0
            let leak = leaks[key].flatMap { $0.dollars > 0 ? $0 : nil }
            return OutcomeRow(
                key: key, title: outcomeTitles[key] ?? key, count: n, countText: positionsText(n),
                whatIf: leak.map { "A what-if: \(MoneyText.plain($0.dollars)) on \($0.n) \($0.n == 1 ? "trade" : "trades")" },
                costly: costly.contains(key)
            )
        }
        let none = max(measured - counts.values.reduce(0, +), 0)
        rows.append(OutcomeRow(key: "none", title: outcomeTitles["none"]!, count: none, countText: positionsText(none),
                               whatIf: nil, costly: false))
        return rows
    }

    /// Under the rows: what they count, and how many are still held.
    public static func outcomesCounted(_ timing: TradingTimingView) -> String? {
        let measured = timing.coverage?.episodesAnalysed ?? 0
        let open = timing.episodesOpen ?? 0
        guard measured > 0, open > 0 else { return nil }
        return "Every measured position is counted: \(measured), of which \(open) \(open == 1 ? "is" : "are") still held. A position still held can meet a buy-side test; until it is sold it meets none of the sale-side ones."
    }

    /// What a costly test's dollars are (the same words the habit pages use).
    public static func whatIf(_ key: String) -> String {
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

    // MARK: Kept of the best gain (R83)

    public struct Kept: Equatable, Sendable {
        public let share: Double
        public let value: String     // "46%"
        public let line: String
    }

    public static func kept(_ timing: TradingTimingView) -> Kept? {
        guard let ex = timing.excursions, let capture = ex.medianCapture, let n = ex.captureN, n > 0 else { return nil }
        let value = "\(Int((capture * 100).rounded()))%"
        return Kept(
            share: min(max(capture, 0), 1), value: value,
            line: "Of the best gain while you held, you kept \(value), the middle value of \(n) winning \(n == 1 ? "trade" : "trades")."
        )
    }

    // MARK: By setup (R84)

    public struct SetupRow: Equatable, Sendable, Identifiable {
        public let key: String
        public let test: String
        public let positions: String
        /// How many have a result, only when it differs from `positions`.
        public let withResult: String?
        /// "2 of 2": wins over positions with a result.
        public let wins: String
        public let result: String
        public let deepest: String
        public let kept: String
        public var id: String { key }
    }

    /// Each setup worded as the test `setup_type` applies at the buy
    /// (timing/classify.py), in the order it applies them.
    public static let setupOrder = ["extended_momentum", "breakout", "pullback", "oversold", "trend_continuation", "unclassified"]
    public static let setupTests: [String: String] = [
        "extended_momentum": "RSI 70 or more, 10% or more above the 20-day average, and up 5% or more in 5 days",
        "breakout": "Within 0.5% of the 20-day high, on 1.5 times the usual volume or more",
        "pullback": "Above the 50-day average, and 0 to 3% above the 20-day average",
        "oversold": "RSI 30 or less, and below both the 20-day and the 50-day average",
        "trend_continuation": "Above the 50-day average, 0 to 10% above the 20-day average, and not near the 20-day high",
        "unclassified": "None of these",
    ]

    public static let setupsNote = "Each buy is tested in this order and filed under the first test it meets. Every row shows however few positions it has. None is a recommendation."

    public static func setups(_ timing: TradingTimingView) -> [SetupRow]? {
        let rows = timing.setups ?? []
        guard !rows.isEmpty else { return nil }
        let byKey = Dictionary(rows.map { ($0.setup, $0) }, uniquingKeysWith: { a, _ in a })
        let keys = setupOrder.filter { byKey[$0] != nil } + rows.map(\.setup).filter { !setupOrder.contains($0) }
        return keys.compactMap { key in
            guard let r = byKey[key] else { return nil }
            return SetupRow(
                key: key, test: setupTests[key] ?? key.replacingOccurrences(of: "_", with: " "),
                positions: "\(r.n)", withResult: (r.closed ?? r.n) != r.n ? "\(r.closed ?? r.n)" : nil,
                wins: "\(r.wins) of \(r.closed ?? r.n)", result: pct(r.medianReturn),
                deepest: pct(r.medianMae), kept: r.medianCapture.map { "\(Int(($0 * 100).rounded()))%" } ?? "—"
            )
        }
    }

    public static let setupColumns = ["Positions", "With a result", "Wins", "Middle result", "Middle deepest fall", "Middle share kept"]

    // MARK: Words

    static func positionsText(_ n: Int) -> String { "\(n) \(n == 1 ? "position" : "positions")" }
    static func pct(_ value: Double?) -> String { value.map { PercentText.signed($0, decimals: 1) } ?? "—" }
}

/// One trade behind a costly test, in words.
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
