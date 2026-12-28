import Foundation
import LivermoreAPI

/// "This stock and you" (Slice K5b): facts about the signed-in user and one
/// stock, from what the app already holds: the broker's positions and account
/// values (`BrokerageLink`), the kept plans (`TradePlans`) and the measured
/// positions of "Your trading" (`/api/mirror/timing`).
///
/// Facts only. No line says or implies sell, hold or trim, or calls a share of
/// the account high or low. Nothing about tax, account type or horizon: the
/// broker gives none of them. Never logged, never shared.
public struct YourPosition: Equatable, Sendable {
    /// One account's holding of the stock.
    public struct Held: Equatable, Sendable {
        public let accountID: String
        /// "Sample Brokerage ···4821", as the app names accounts elsewhere.
        public let account: String
        public let units: Double
        /// Units × the broker's last price.
        public let value: Double?
        /// `value` ÷ that account's value, both as the broker reported them.
        public let share: Double?
        /// The broker's average cost per share.
        public let cost: Double?
        /// When the broker read the positions (ISO).
        public let asOf: String?
    }

    /// One closed position in the record.
    public struct Closed: Equatable, Sendable {
        public let opened: String
        public let closed: String
        public let result: Double?
        /// The stock 20 trading days after the sale, from the sale price.
        public let after20: Double?
    }

    public let symbol: String
    public let held: [Held]
    /// Open kept plans on the stock (watching or in the trade).
    public let plans: [TradePlan]
    /// Closed positions, newest first.
    public let closed: [Closed]
    /// The open position's first buy, when the record has it and the broker
    /// shows the stock held.
    public let heldSince: String?
    /// The last day the record covers.
    public let recordThrough: String?

    /// The card's facts, or nil when the stock is neither held nor in the
    /// record: then there is no card at all.
    public static func make(
        symbol: String, holdings: [BrokerHolding], accountValue: AccountValueReading?,
        plans: [TradePlan], timing: TradingTimingView?
    ) -> YourPosition? {
        let key = symbol.uppercased()
        let items = accountValue?.accounts ?? []
        let held = holdings
            .filter { $0.symbol.uppercased() == key && $0.cashEquivalent != true && $0.units > 0 }
            .map { position -> Held in
                let item = items.first { $0.accountId == position.accountId }
                let value = position.lastPrice.map { $0 * position.units }
                var share: Double?
                if let value, let total = item?.value, total > 0 { share = value / total }
                return Held(accountID: position.accountId, account: label(item, id: position.accountId),
                            units: position.units, value: value, share: share,
                            cost: position.averagePurchasePrice, asOf: position.asOf)
            }
            .sorted { ($0.value ?? 0) > ($1.value ?? 0) }
        let episodes = (timing?.episodes ?? []).filter { $0.symbol.uppercased() == key }
        let closed = episodes.compactMap { e -> Closed? in
            guard let shut = e.closedOn else { return nil }
            return Closed(opened: e.openedOn, closed: shut, result: e.realisedReturn, after20: e.afterExit20d)
        }
        .sorted { $0.closed > $1.closed }
        guard !held.isEmpty || !closed.isEmpty else { return nil }
        let open = episodes.filter { $0.closedOn == nil }.map(\.openedOn).min()
        let kept = plans.filter { $0.symbol.uppercased() == key && $0.state != .closed }
        return YourPosition(
            symbol: key, held: held, plans: kept, closed: closed,
            heldSince: held.isEmpty ? nil : open, recordThrough: timing?.coverage?.windowEnd
        )
    }

    /// The account as the rest of the app names it (`BrokerAccount.displayName`):
    /// "Sample Brokerage ···4821".
    static func label(_ item: Components.Schemas.AccountValueItem?, id: String) -> String {
        guard let item else { return "account \(id)" }
        let institution = item.institutionName ?? item.name ?? "Brokerage account"
        if let number = item.number, number.count >= 4 { return "\(institution) ···\(number.suffix(4))" }
        if let name = item.name, name != institution { return "\(institution) — \(name)" }
        return institution
    }
}

/// The card's words. Kept apart from the view so each line's presence and
/// absence is tested.
public enum YourPositionText {
    private static let minus = "\u{2212}"

    /// "+9.6%" / "−7.0%" / "0.0%", with the app's minus sign.
    public static func change(_ fraction: Double) -> String {
        PercentText.signed(fraction, decimals: 1).replacingOccurrences(of: "-", with: minus)
    }

    static func day(_ iso: String) -> String {
        TradingRecordText.day(iso, locale: Locale(identifier: "en_US")) ?? iso
    }

    static func shares(_ units: Double) -> String {
        let whole = units.rounded()
        let count = abs(units - whole) < 1e-6 ? String(Int(whole)) : String(format: "%.4g", units)
        return units == 1 ? "1 share" : "\(count) shares"
    }

    /// Line 1, one per account: the share of the account first.
    /// "15.6% of this account, Individual (Sample Brokerage ··4821): 40 shares, $6,245.60."
    public static func held(_ h: YourPosition.Held) -> String {
        let worth = h.value.map { ", \(MoneyText.plain($0))" } ?? ""
        if let share = h.share {
            return "\(PercentText.plain(share, decimals: 1)) of this account, \(h.account): \(shares(h.units))\(worth)."
        }
        return "\(shares(h.units))\(worth), in \(h.account)."
    }

    /// Line 2: the cost against the price now, and since when. `now` is the
    /// same latest price the page header shows, so the two never disagree.
    /// "Your average cost $142.50; the price now $156.14, +9.6%. Held since Jul 23, 2026."
    public static func cost(_ p: YourPosition, now: Double?) -> String? {
        let costs = p.held.compactMap { h in h.cost.map { (h.account, $0) } }
        var parts: [String] = []
        if costs.count == 1, p.held.count == 1 {
            var text = "Your average cost \(MoneyText.plain(costs[0].1))"
            if let now, now > 0 {
                text += "; the price now \(MoneyText.plain(now))"
                if costs[0].1 > 0 { text += ", \(change(now / costs[0].1 - 1))" }
            }
            parts.append(text + ".")
        } else if !costs.isEmpty {
            // Each account's own cost; none is blended.
            var text = "Your average cost " + costs.map { "\(MoneyText.plain($0.1)) in \($0.0)" }.joined(separator: ", ")
            if let now, now > 0 { text += "; the price now \(MoneyText.plain(now))" }
            parts.append(text + ".")
        }
        if let since = p.heldSince { parts.append("Held since \(day(since)).") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Line 3, per open kept plan: its prices.
    public static func plan(_ trade: TradePlan) -> String {
        let kind = trade.instrument == .shares ? "" : " (\(trade.instrument.rawValue))"
        return "Your kept plan\(kind): entry \(MoneyText.plain(trade.entry)), give-up \(MoneyText.plain(trade.giveUp)), target \(MoneyText.plain(trade.target))."
    }

    /// Where the price is against a plan's levels, in Today's words:
    /// "Entry $138.81: $17.33 below the price (11.1%)."
    public static func levels(_ trade: TradePlan, price: Double?) -> [String] {
        PricesYouCareAbout.tradeLevels([trade]).compactMap { row in
            guard case .trade(_, let name) = row.source else { return nil }
            guard let price, price > 0 else { return "\(name) \(MoneyText.plain(row.level))." }
            let gap = row.level - price
            let direction = gap >= 0 ? "above" : "below"
            return "\(name) \(MoneyText.plain(row.level)): \(MoneyText.plain(abs(gap))) \(direction) the price (\(String(format: "%.1f", abs(gap) / price * 100))%)."
        }
    }

    /// Line 4: the record. Three or more closed positions are summarised;
    /// fewer are listed one by one.
    public static func record(_ p: YourPosition) -> [String] {
        let closed = p.closed
        guard !closed.isEmpty else { return [] }
        if closed.count < 3 {
            return closed.map { c in
                var text = "Held \(day(c.opened)) to \(day(c.closed))"
                text += c.result.map { ": \(change($0))." } ?? "."
                if let after = c.after20 {
                    text += " 20 trading days after the sale: \(change(after)) from the sale price."
                }
                return text
            }
        }
        let directions = closed.compactMap(\.result).map { PercentText.direction($0, decimals: 1) }
        let gained = directions.filter { $0 == .up }.count
        let lost = directions.filter { $0 == .down }.count
        let level = directions.filter { $0 == .flat }.count
        let since = closed.map(\.opened).min().map(day) ?? ""
        var tally = "\(gained) gained, \(lost) lost"
        if level > 0 { tally += ", \(level) level" }
        var lines = ["\(closed.count) closed positions in \(p.symbol) since \(since): \(tally)."]
        let measured = closed.compactMap(\.after20)
        if !measured.isEmpty {
            let higher = measured.filter { PercentText.direction($0, decimals: 1) == .up }.count
            let sorted = measured.sorted()
            let mid = sorted.count / 2
            let median = sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
            lines.append("20 trading days after the \(measured.count) sales Livermore could measure, the price was higher after \(higher) of them; median \(change(median)) from the sale price.")
        }
        return lines
    }

    /// The source and date of the figures. Older than a day is said.
    public static func source(_ p: YourPosition, now: Date = .now, timeZone: TimeZone = .current) -> [String] {
        var lines: [String] = []
        if let iso = p.held.compactMap(\.asOf).first, let read = TradeCoverageText.timestamp(iso) {
            var style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute().locale(Locale(identifier: "en_US"))
            style.timeZone = timeZone
            var text = "Holdings from your broker, as of \(read.formatted(style))"
            if now.timeIntervalSince(read) > 86_400 { text += ", more than a day ago" }
            lines.append(text + ".")
        } else if !p.held.isEmpty {
            lines.append("Holdings from your broker; it gave no time for this read.")
        }
        if !p.closed.isEmpty {
            lines.append("Record from your broker's trade history" + (p.recordThrough.map { ", through \(day($0))." } ?? "."))
        }
        return lines
    }
}
