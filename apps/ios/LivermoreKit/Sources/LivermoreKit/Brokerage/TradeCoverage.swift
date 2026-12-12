import Foundation
import LivermoreAPI

/// Every trade the broker sent, and what became of it in the analysis
/// (revamp Slice H, H2a). `GET /api/snaptrade/behavior` carries the counts in
/// its `coverage` block; `GET /api/snaptrade/trades` lists the rows. Both read
/// the backend's one-hour copy of the whole history, so switching range asks
/// the broker nothing (R65). Every count is the backend's (R46).
public typealias TradeCoverage = Components.Schemas.TradeCoverageView
public typealias BrokerTradeRow = Components.Schemas.TradeRowView
public typealias TradeList = Components.Schemas.TradesView
public typealias BrokerFiguresAnswer = Components.Schemas.BrokerFiguresView
public typealias BrokerFigureRefusal = Components.Schemas.FigureRefusalView

extension BrokerageService {
    /// Every buy, sale and option event dated from `startDate` to today, each
    /// with its status. Read from the backend's hour; nothing is written.
    public func trades(startDate: String) async throws(APIFailure) -> TradeList {
        let output = try await APIFailure.perform {
            try await client.snaptradeTradesApiSnaptradeTradesGet(query: .init(startDate: startDate))
        }
        switch output {
        case .ok(let ok):
            guard case .json(let list) = ok.body else { throw .server(status: 200) }
            return list
        case .unprocessableContent:
            throw .server(status: 422)
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }

    /// The broker's return figures and account values in one answer, with
    /// every figure the broker refused named per account (R63).
    public func brokerFigures() async throws(APIFailure) -> BrokerFiguresAnswer {
        let output = try await APIFailure.perform { try await client.snaptradeBrokerFiguresApiSnaptradeBrokerFiguresGet() }
        switch output {
        case .ok(let ok):
            guard case .json(let answer) = ok.body else { throw .server(status: 200) }
            return answer
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }
}

/// The trade list's states. It loads when opened, never with the screen.
public enum TradeListState: Equatable, Sendable {
    case loading
    case loaded(TradeList)
    case brokerUnreadable
    case tooManyReads
    case failed(String)

    init(failure: APIFailure) {
        switch failure {
        case .upstream, .turnedOff: self = .brokerUnreadable
        case .server(status: 429): self = .tooManyReads
        default: self = .failed(failure.message)
        }
    }

    public var line: String? {
        switch self {
        case .loading, .loaded: nil
        case .brokerUnreadable: "Your broker couldn't be read just now."
        case .tooManyReads: "Your trading has been read too many times in the last hour. Try again later."
        case .failed(let message): message
        }
    }

    public var canRetry: Bool {
        switch self {
        case .brokerUnreadable, .tooManyReads, .failed: true
        default: false
        }
    }

    public var list: TradeList? {
        if case .loaded(let list) = self { return list }
        return nil
    }
}

/// Which rows the list shows.
public enum TradeFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All", leftOut = "Left out"
    /// The range's share sales and purchases: the trades behind the exit gap
    /// and the fills (H2b). "What to change" opened these; since I3 removed
    /// it, no screen does. Not offered in the picker.
    case sales = "Sales", buys = "Buys"
    public var id: String { rawValue }

    /// The two the list's picker offers.
    public static let picker: [TradeFilter] = [.all, .leftOut]

    public func rows(_ list: TradeList) -> [BrokerTradeRow] {
        let rows = list.rows ?? []
        switch self {
        case .all: return rows
        case .leftOut: return rows.filter { $0.status == "left_out" }
        case .sales: return rows.filter { $0.side == "sold" && $0.option == nil }
        case .buys: return rows.filter { $0.side == "bought" && $0.option == nil }
        }
    }

    /// The list's title for this filter.
    public var title: String {
        switch self {
        case .all: "Every trade"
        case .leftOut: "Trades left out"
        case .sales: "Your sales of shares"
        case .buys: "Your buys of shares"
        }
    }
}

// MARK: - Words

/// The words for what the range rests on and for each trade, kept apart from
/// the views so they are tested. Facts only: no advice, score or prediction.
public enum TradeCoverageText {
    /// Why a trade was left out, as the backend's closed list names it. A
    /// reason the app does not know is printed as "a reason this app doesn't
    /// know yet", never dropped.
    static let reasons: [String: String] = [
        "before_history": "bought before your broker's history starts",
        "no_price": "your broker sent no price",
        "no_units": "your broker sent no number of shares",
        "no_date": "your broker sent no date, so it can't be placed in any range",
        "split_unreconciled": "a stock split where the buy and sell records don't line up, with or without adjusting for the split",
        "transfer_no_basis": "shares moved in with no cost, so there is nothing to measure against",
        "exercised_or_assigned": "the option was exercised or assigned",
        "unknown_instrument": "your broker didn't say what was traded",
        "transferred_out": "shares moved out of the account without a sale",
        "expired_no_record": "the option is past its expiry and your broker sent no record of how it closed",
    ]

    public static func reason(_ code: String?) -> String {
        guard let code else { return "a reason this app doesn't know yet" }
        return reasons[code] ?? "a reason this app doesn't know yet"
    }

    static func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }

    /// The answer's last line (R61): "214 buys and sales read from your
    /// broker, 6 left out." Nil when the backend sent no counts.
    public static func readCount(_ coverage: TradeCoverage?) -> String? {
        guard let coverage, let read = coverage.tradesRead else { return nil }
        if read == 0 { return "No buys or sales in this range." }
        let left = coverage.leftOut ?? 0
        let what = count(read, "buy or sale", "buys and sales")
        return "\(what) read from your broker, \(left == 0 ? "none" : "\(left)") left out."
    }

    /// The largest reason trades were left out, under the count line, so a
    /// high left-out count reads as explained at a glance: "Most of them, 13:
    /// a stock split that doesn't reconcile either way." Nil when none.
    public static func mainReason(_ coverage: TradeCoverage?) -> String? {
        guard let coverage, let left = coverage.leftOut, left > 0,
              let top = (coverage.leftOutByReason ?? []).max(by: { $0.count < $1.count }) else { return nil }
        if top.count == left {
            return left == 1 ? "Left out: \(reason(top.reason))." : "All of them: \(reason(top.reason))."
        }
        // "Most" only when it is more than half (H2a review).
        if top.count * 2 > left {
            return "Most of them, \(top.count): \(reason(top.reason))."
        }
        return "The largest group, \(top.count) of \(left): \(reason(top.reason))."
    }

    /// When the record was read and where the broker's history starts (R64).
    /// "Read at 5:06pm." today; "Read Dec 10 at 5:06pm." on another day.
    public static func readTime(
        _ coverage: TradeCoverage?, now: Date = .now,
        locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        var parts: [String] = []
        if let stamp = coverage?.fetchedAt, let read = timestamp(stamp) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let time = DateFormatter()
            time.locale = locale
            time.timeZone = timeZone
            time.dateFormat = "h:mma"
            time.amSymbol = "am"
            time.pmSymbol = "pm"
            let clock = time.string(from: read)
            if calendar.isDate(read, inSameDayAs: now) {
                parts.append("Read at \(clock).")
            } else {
                var day = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(locale)
                day.timeZone = timeZone
                parts.append("Read \(read.formatted(day)) at \(clock).")
            }
        }
        if let start = TradingRecordText.day(coverage?.historyStart, locale: locale) {
            parts.append("Your broker's history starts \(start).")
        }
        parts.append("Today's trades can be a day late: the broker refreshes once a day.")
        return parts.joined(separator: " ")
    }

    /// Accounts whose trades could not be read, named (R63). Nil when every
    /// account answered.
    public static func unread(_ coverage: TradeCoverage?, names: [String: String]) -> String? {
        let unread = coverage?.accountsUnread ?? []
        guard !unread.isEmpty else { return nil }
        let labels = unread.map { account in
            names[account.accountId]
                ?? [account.institutionName, account.name].compactMap { $0 }.joined(separator: " ").nonEmpty
                ?? "An account"
        }
        if labels.count == 1 {
            return "\(labels[0]) couldn't be read, so its trades are not in anything here."
        }
        return "\(labels.count) accounts couldn't be read (\(labels.joined(separator: ", "))), so their trades are not in anything here."
    }

    /// One line per reason, largest first, then a line for sales matched
    /// only in part. Empty when nothing was left out. With the record, the
    /// stocks are named in the reason's own line, so nothing is said twice
    /// (H2a review): "13 trades in SMCI: …", "3 sales (GOOGL, META): …".
    public static func leftOut(_ coverage: TradeCoverage?, record: TradingBehavior? = nil) -> [String] {
        guard let coverage else { return [] }
        let splitStocks = (record?.excluded ?? []).compactMap { pair -> String? in
            pair.count > 1 && pair[1] == "split_unreconciled" ? pair.first : nil
        }
        let earlySales = record?.unmatchedSellSymbols ?? []
        var lines = (coverage.leftOutByReason ?? [])
            .sorted { $0.count > $1.count }
            .map { entry -> String in
                switch entry.reason {
                case "split_unreconciled" where !splitStocks.isEmpty:
                    return "\(count(entry.count, "trade", "trades")) in \(splitStocks.joined(separator: ", ")): \(reason(entry.reason))."
                case "before_history" where !earlySales.isEmpty:
                    return "\(count(entry.count, "sale", "sales")) (\(earlySales.joined(separator: ", "))): \(reason(entry.reason)). There is no cost basis for \(entry.count == 1 ? "it" : "them"), so \(entry.count == 1 ? "it is" : "they are") left out of the profit and loss."
                default:
                    return "\(count(entry.count, "trade", "trades")): \(reason(entry.reason))."
                }
            }
        let partly = coverage.partlyMatched ?? 0
        if partly > 0 {
            lines.append("\(count(partly, "sale was", "sales were")) matched only in part: some of the shares were bought before your broker's history starts. The part with a purchase is counted.")
        }
        return lines
    }

    /// "Counted 205, still open 3, left out 6."
    public static func tally(_ coverage: TradeCoverage?) -> String? {
        guard let coverage, let read = coverage.tradesRead, read > 0 else { return nil }
        return "Counted \(coverage.counted ?? 0), still open \(coverage.stillOpen ?? 0), left out \(coverage.leftOut ?? 0)."
    }

    // MARK: One trade

    /// "Bought", "Sold", "Expired"…
    public static func side(_ row: BrokerTradeRow) -> String {
        switch row.side {
        case "bought": "Bought"
        case "sold": "Sold"
        case "expired": "Expired"
        case "exercised": "Exercised"
        case "assigned": "Assigned"
        case "transferred_in": "Moved in"
        case "transferred_out": "Moved out"
        // A transfer the broker sent with no share count: no direction; its
        // status line says the count is missing.
        case "transfer": "Transfer of"
        default: row.side.capitalized
        }
    }

    /// A stock in "Traded most", or its contract in words when it is one (H1b).
    public static func symbol(_ traded: TradedSymbol, locale: Locale = .current) -> String {
        guard let option = traded.option else { return traded.symbol }
        return contract(option, fallback: traded.symbol, locale: locale)
    }

    /// The stock, or the contract in words: "AAPL $200 call, Jan 16, 2026".
    public static func instrument(_ row: BrokerTradeRow, locale: Locale = .current) -> String {
        guard let option = row.option else { return row.instrument }
        return contract(option, fallback: row.symbol ?? option.ticker, locale: locale)
    }

    static func contract(_ option: Components.Schemas.TradedOptionView, fallback: String, locale: Locale) -> String {
        var text = option.underlying ?? fallback
        if let strike = option.strike {
            text += " " + strike.formatted(.currency(code: "USD").precision(.fractionLength(strike.rounded() == strike ? 0 : 2)).locale(locale))
        }
        if let kind = option.kind { text += " \(kind.lowercased())" }
        if option.isMini == true { text += " (mini)" }
        if let expiry = TradingRecordText.day(option.expiry, locale: locale) { text += ", \(expiry)" }
        return text
    }

    static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...4))) }

    /// The account a row is in, named as Brokerage names it, or "Account 2"
    /// by its order among the list's accounts when it has no name.
    public static func account(_ id: String, among ids: [String], names: [String: String]) -> String {
        var seen: [String] = []
        for each in ids where !seen.contains(each) { seen.append(each) }
        return names[id] ?? "Account \((seen.firstIndex(of: id) ?? seen.count) + 1)"
    }

    /// "10 shares at $130.00", "2 contracts at $4.50", "10 shares"; a row
    /// restated for a later split says so: "1,000 shares at $5.00, shown
    /// after a 10-for-1 split".
    public static func quantity(_ row: BrokerTradeRow) -> String? {
        guard row.units > 0 else { return nil }
        let units = row.units.formatted(.number.precision(.fractionLength(0...4)))
        let noun = row.option != nil
            ? (row.units == 1 ? "contract" : "contracts")
            : (row.units == 1 ? "share" : "shares")
        var text = row.price.map { "\(units) \(noun) at \(MoneyText.plain($0))" } ?? "\(units) \(noun)"
        if let split = splitNote(row.splitFactor) { text += ", \(split)" }
        return text
    }

    /// "shown after a 10-for-1 split", "shown after a 3-for-2 split".
    static func splitNote(_ factor: Double?) -> String? {
        guard let factor, factor > 0, abs(factor - 1) > 1e-9 else { return nil }
        for denominator in 1...10 {
            let numerator = factor * Double(denominator)
            if abs(numerator - numerator.rounded()) < 1e-6 {
                return "shown after a \(Int(numerator.rounded()))-for-\(denominator) split"
            }
        }
        return "shown after a split"
    }

    /// Its status in words: "Counted: +$300.00", "Still open", "Left out:
    /// bought before your broker's history starts".
    public static func status(_ row: BrokerTradeRow) -> String {
        switch row.status {
        case "counted":
            guard let realised = row.realised else { return "Counted" }
            let matched = row.unitsMatched ?? row.units
            if matched < row.units - 1e-6 {
                // Only part of the sale has a purchase (H2a review).
                let noun = row.option != nil ? "contracts" : "shares"
                let of = "\(number(matched)) of \(number(row.units)) \(noun)"
                return "Counted for \(of): \(MoneyText.signed(realised)). The rest were bought before your broker's history starts."
            }
            return "Counted: \(MoneyText.signed(realised))"
        case "open":
            return "Still open"
        default:
            return "Left out: \(reason(row.reason))"
        }
    }

    /// An ISO timestamp from the backend, with or without fractional seconds
    /// (Python writes six digits, which ISO8601DateFormatter does not read).
    static func timestamp(_ text: String) -> Date? {
        var value = text
        if let dot = value.firstIndex(of: "."), value.distance(from: value.startIndex, to: dot) >= 19 {
            let rest = value[value.index(after: dot)...]
            let zone = rest.drop { $0.isNumber }
            value = String(value[..<dot]) + zone
        }
        if value.count == 19 { value += "Z" }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime]
        return parser.date(from: value)
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
