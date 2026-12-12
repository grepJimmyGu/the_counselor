import Foundation
import LivermoreAPI

/// Two prices on shares already held (revamp H3b, R66–R73).
///
/// "Your trading" can say, under its answer, how many of the user's share holdings have no
/// kept trade, and open a screen that keeps a give-up price and a target on
/// one of them. The holdings come from the broker through the session's
/// `BrokerageLink`, the kept trades from its `TradePlans`; nothing here reads
/// anything new.

/// Which of the broker's instrument kinds count as a share holding. Kept in
/// one place: the day a broker sends a new word, it is one edit here. The
/// broker's SDK types a stock as "stock"; the production capture of
/// 2026-08-27 carried "equity", so both count. A closed-end fund trades on an
/// exchange like a share; a mutual fund does not.
public enum ShareKinds {
    public static let counted: Set<String> = ["stock", "equity", "etf", "adr", "cef"]
    public static let notCounted: Set<String> = ["option", "crypto", "future", "mutualfund", "cfd", "other"]
}

/// One stock the user holds, across however many accounts hold it.
public struct HeldShares: Identifiable, Equatable, Sendable {
    /// One account's holding, as the broker gave it.
    public struct Lot: Equatable, Sendable {
        public let accountID: String
        public let units: Double
        /// The broker's average cost per share, or nil when it gave none.
        public let cost: Double?
        /// The broker's last price per share.
        public let lastPrice: Double?
        /// When the broker read these positions (ISO).
        public let asOf: String?
    }

    public let symbol: String
    public let lots: [Lot]
    public var id: String { symbol }

    public var totalUnits: Double { lots.map(\.units).reduce(0, +) }

    /// The total as a share count, only when it is a whole number: the kept
    /// trade's `quantity` is whole, and a fraction is never rounded.
    public var wholeQuantity: Int? {
        let total = totalUnits
        let rounded = total.rounded()
        guard abs(total - rounded) < 1e-6, rounded >= 1 else { return nil }
        return Int(rounded)
    }

    /// The broker's cost, only when the stock sits in one account. With two
    /// or more, each account's own cost is shown and none is blended.
    public var singleCost: Double? { lots.count == 1 ? lots[0].cost : nil }

    /// The broker's last price, from the first account that gave one.
    public var brokerPrice: Double? { lots.compactMap(\.lastPrice).first }

    /// When the broker read them, from the first account that said.
    public var asOf: String? { lots.compactMap(\.asOf).first }
}

/// What "Your trading" can say about the holdings, once both lists are in.
public enum HoldingCoverage: Equatable, Sendable {
    /// One of the two lists is not read, or a holding's kind is unknown: no
    /// count is shown.
    case unknown
    /// Every share holding, and those with no open kept trade.
    case known(all: [HeldShares], uncovered: [HeldShares])

    /// "4 of your 5 share holdings have no kept trade." Nil when unknown or
    /// when there are no share holdings at all.
    public var line: String? {
        guard case .known(let all, let uncovered) = self, !all.isEmpty else { return nil }
        let total = all.count
        if uncovered.isEmpty {
            return total == 1
                ? "Your one share holding has a kept trade."
                : "Each of your \(total) share holdings has a kept trade."
        }
        if total == 1 { return "Your one share holding has no kept trade." }
        let verb = uncovered.count == 1 ? "has" : "have"
        return "\(uncovered.count) of your \(total) share holdings \(verb) no kept trade."
    }

    public var uncovered: [HeldShares] {
        if case .known(_, let uncovered) = self { return uncovered }
        return []
    }

    /// Both lists, read in full. A broker read that failed, or a link not
    /// read yet, or trades not loaded, give `.unknown`: a failed read never
    /// shows a count (R71).
    public static func from(
        holdings: [BrokerHolding]?, trades: [TradePlan]?
    ) -> HoldingCoverage {
        guard let holdings, let trades, let all = shareHoldings(holdings) else { return .unknown }
        // A share trade on the same stock that is not closed covers it. A
        // call or put on the stock sets no give-up on the shares themselves.
        let covered = Set(trades.filter { $0.state != .closed && $0.instrument == .shares }.map { $0.symbol.uppercased() })
        return .known(all: all, uncovered: all.filter { !covered.contains($0.symbol) })
    }

    /// The share holdings, the same stock in two accounts counted once. Nil
    /// when any non-cash holding names no kind, or a kind on neither list:
    /// the count could not be exact.
    public static func shareHoldings(_ holdings: [BrokerHolding]) -> [HeldShares]? {
        var bySymbol: [String: [HeldShares.Lot]] = [:]
        var order: [String] = []
        for holding in holdings where holding.cashEquivalent != true {
            guard let kind = holding.kind?.lowercased() else { return nil }
            if ShareKinds.notCounted.contains(kind) { continue }
            guard ShareKinds.counted.contains(kind) else { return nil }
            guard holding.units > 0 else { continue }   // a short is not a holding
            let symbol = holding.symbol.uppercased()
            if bySymbol[symbol] == nil { order.append(symbol) }
            bySymbol[symbol, default: []].append(HeldShares.Lot(
                accountID: holding.accountId, units: holding.units, cost: holding.averagePurchasePrice,
                lastPrice: holding.lastPrice, asOf: holding.asOf
            ))
        }
        return order.map { HeldShares(symbol: $0, lots: bySymbol[$0] ?? []) }
    }
}

// MARK: - Words

public enum HoldingText {
    /// "40 shares", "12.5 shares".
    public static func shares(_ units: Double) -> String {
        let text = units.formatted(.number.precision(.fractionLength(0...4)))
        return units == 1 ? "1 share" : "\(text) shares"
    }

    /// "40 shares at an average cost of $142.50", or "… no cost from your broker".
    public static func lot(_ lot: HeldShares.Lot) -> String {
        guard let cost = lot.cost else { return "\(shares(lot.units)), with no cost from your broker" }
        return "\(shares(lot.units)) at an average cost of \(MoneyText.plain(cost))"
    }

    /// Under a holding held in more than one account (no blended cost).
    public static let costByAccount = "The cost differs by account; each is shown as your broker gave it, and none is kept with the trade."

    /// When the broker gave no cost at all.
    public static let noCost = "Your broker gave no cost for these shares, so no gain or loss on cost is shown."

    /// "Your broker's figures as of Dec 11, 4:00pm." in the phone's zone.
    public static func asOf(_ iso: String?, locale: Locale = .current, timeZone: TimeZone = .current) -> String? {
        guard let iso, let date = TradeCoverageText.timestamp(iso) else { return nil }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute().locale(locale)
        style.timeZone = timeZone
        return "Your broker's figures as of \(date.formatted(style))."
    }

    /// What a price comes to on the shares held: from the price now, and from
    /// the cost when one cost is known. "−$640.00 from the price now · +$1,560.00
    /// against cost".
    public static func comesTo(price: Double, priceNow: Double, units: Double, cost: Double?) -> String {
        var parts = ["\(MoneyText.signed((price - priceNow) * units)) from the price now"]
        if let cost { parts.append("\(MoneyText.signed((price - cost) * units)) against cost") }
        return parts.joined(separator: " · ")
    }

    /// The signals each horizon reads, by the Price tab's titles.
    public static let horizonSignals: [SignalHorizon: String] = [
        .short: "price against the 20-day average, the five-day move and how stretched (RSI)",
        .long: "price against the 200-day average, the 50-day against the 200-day, and against the market",
    ]

    /// What the horizon choice is stored for. Never a promise of a reminder.
    public static func horizonLine(_ horizon: SignalHorizon) -> String {
        "Kept with the trade as the signals it is read against: \(horizonSignals[horizon] ?? "")."
    }

    /// When no exact count can be given: a read that failed, or a holding
    /// whose kind is missing or a word the app does not know. Kinds the app
    /// does not count (options, crypto, funds) are skipped and do not withhold it.
    public static let noCount = "No count is shown: your broker's holdings could not all be read, or your broker did not say what kind one of them is."

    /// "Price when set", for a holding where a trade shows its entry (R66).
    public static let priceWhenSet = "Price when set"
}

// MARK: - Keeping it

extension TradePlans {
    /// Keeps a give-up price and a target on shares already held (H3a's
    /// contract): in a trade, `entry` and the price at save both the price
    /// now, the broker's cost only when the stock sits in one account, the
    /// share count only when whole.
    @discardableResult
    public func keepHolding(
        _ held: HeldShares, priceNow: Double, giveUp: Double, target: Double, horizon: SignalHorizon
    ) async throws(APIFailure) -> TradePlan {
        let idea = TradeIdea(instrument: .shares, entry: priceNow, giveUp: giveUp, target: target)
        if let problem = HoldingRule.problem(priceNow: priceNow, giveUp: giveUp, target: target) ?? idea.problem {
            throw .rejected(problem)
        }
        let body = Components.Schemas.TradePlanCreate(
            enteredPrice: held.singleCost,
            entry: TradeIdea.cents(priceNow), giveUp: giveUp,
            horizon: horizon == .long ? .long : .short,
            instrument: .shares,
            origin: .holding,
            priceAtSave: TradeIdea.cents(priceNow),
            quantity: held.wholeQuantity,
            state: .inTrade,
            symbol: held.symbol, target: target
        )
        return try await keep(body)
    }

    /// Moves a holding's prices, judged against the price now (R67).
    public func moveHolding(_ trade: TradePlan, giveUp: Double?, target: Double?, priceNow: Double) async throws(APIFailure) {
        if let problem = HoldingRule.problem(priceNow: priceNow, giveUp: giveUp ?? trade.giveUp, target: target ?? trade.target) {
            throw .rejected(problem)
        }
        try await moveWithPriceNow(trade, giveUp: giveUp, target: target, priceNow: TradeIdea.cents(priceNow))
    }
}

/// The holding's order rule, in the app's words: against the price now, not
/// the cost (R67).
public enum HoldingRule {
    public static func problem(priceNow: Double, giveUp: Double, target: Double) -> String? {
        if giveUp >= priceNow { return "The give-up price must be below the price now." }
        if target <= priceNow { return "The target must be above the price now." }
        return nil
    }
}

extension Components.Schemas.TradePlanView {
    /// Kept on shares already held (H3).
    public var isHolding: Bool { origin == .holding }
}

// MARK: - From the session

extension HoldingCoverage {
    /// From the session's stores, read in full: a broker that is linked and
    /// read without failure, and kept trades loaded without failure.
    @MainActor
    public static func from(link: BrokerageLink, plans: TradePlans) -> HoldingCoverage {
        let holdings = link.isLinked && link.loadedAt != nil && link.failure == nil ? link.holdings : nil
        let trades = plans.loadedAt != nil && plans.failure == nil ? plans.trades : nil
        return from(holdings: holdings, trades: trades)
    }
}

/// The price a holding's two prices are judged against, with its time and
/// where it came from.
public struct HoldingPriceNow: Equatable, Sendable {
    public let price: Double
    public let time: Date?
    /// "live quote" or "your broker".
    public let source: String

    /// The live quote when there is one; otherwise the broker's last price at
    /// the time the broker read the positions.
    public static func of(_ held: HeldShares, quote: LiveQuote?) -> HoldingPriceNow? {
        if let quote, quote.price > 0 {
            return HoldingPriceNow(
                price: quote.price, time: quote.asOf.map { Date(timeIntervalSince1970: $0) }, source: "live quote"
            )
        }
        guard let price = held.brokerPrice, price > 0 else { return nil }
        return HoldingPriceNow(price: price, time: held.asOf.flatMap(TradeCoverageText.timestamp), source: "your broker")
    }

    /// "$156.14 · live quote, Dec 11, 3:59pm".
    public func line(locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        guard let time else { return "\(MoneyText.plain(price)) · \(source)" }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute().locale(locale)
        style.timeZone = timeZone
        return "\(MoneyText.plain(price)) · \(source), \(time.formatted(style))"
    }
}

extension HoldingPriceNow {
    /// For a kept holding: the live quote, else the broker's last price for
    /// that stock (whatever its kind, as the holding was already kept).
    public static func of(symbol: String, quote: LiveQuote?, holdings: [BrokerHolding]) -> HoldingPriceNow? {
        let key = symbol.uppercased()
        let lots = holdings.filter { $0.symbol.uppercased() == key && $0.cashEquivalent != true && $0.units > 0 }
            .map { HeldShares.Lot(accountID: $0.accountId, units: $0.units, cost: $0.averagePurchasePrice,
                                  lastPrice: $0.lastPrice, asOf: $0.asOf) }
        return of(HeldShares(symbol: key, lots: lots), quote: quote)
    }
}
