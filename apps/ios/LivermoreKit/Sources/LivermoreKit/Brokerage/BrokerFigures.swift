import Foundation
import LivermoreAPI

/// The broker's own figures (revamp G3b; read since H2a through
/// `GET /api/snaptrade/broker-figures`, which also names every refusal —
/// `BrokerageService.brokerFigures()`). Both are passed through from the
/// broker: Livermore sees no deposits or withdrawals and computes no return of
/// its own (R53). The app groups and formats; it never adds accounts together.
public typealias BrokerReturnRate = Components.Schemas.ReturnRateView
public typealias BrokerBalancePoint = Components.Schemas.BalancePointView

/// One broker block's states (R54, R55). The two blocks load and fail apart.
public enum BrokerFigureState<Rows: Equatable & Sendable>: Equatable, Sendable {
    case loading
    case loaded(Rows)
    /// The broker answered with nothing to show.
    case noneReported
    /// Nothing to show because the broker refused, or failed to give, this
    /// figure for every account; the refusals are named under the block (R63).
    case refused
    /// 502 or 503.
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

    public var canRetry: Bool {
        switch self {
        case .brokerUnreadable, .tooManyReads, .failed, .refused: true
        default: false
        }
    }

    public var rows: Rows? {
        if case .loaded(let rows) = self { return rows }
        return nil
    }
}

extension BrokerFigureState where Rows == [BrokerReturnRate] {
    init(rates: [BrokerReturnRate], refused: Bool = false) {
        self = !rates.isEmpty ? .loaded(rates) : refused ? .refused : .noneReported
    }

    public var line: String? {
        switch self {
        case .loading, .loaded, .refused: nil
        case .noneReported: "Your broker reported no return figures."
        case .brokerUnreadable: "Your broker's return figures couldn't be read just now."
        case .tooManyReads: "Your broker has been read too many times in the last hour. Try again later."
        case .failed(let message): message
        }
    }
}

extension BrokerFigureState where Rows == [BrokerBalancePoint] {
    init(points: [BrokerBalancePoint], refused: Bool = false) {
        self = !points.isEmpty ? .loaded(points) : refused ? .refused : .noneReported
    }

    public var line: String? {
        switch self {
        case .loading, .loaded, .refused: nil
        case .noneReported: "Your broker reported no account value history."
        case .brokerUnreadable: "Your broker's account values couldn't be read just now."
        case .tooManyReads: "Your broker has been read too many times in the last hour. Try again later."
        case .failed(let message): message
        }
    }
}

public typealias BrokerReturnsState = BrokerFigureState<[BrokerReturnRate]>
public typealias BrokerValuesState = BrokerFigureState<[BrokerBalancePoint]>

// MARK: - Words

/// The words for the broker's figures, kept apart from the views so the rules
/// are tested. Every figure is the broker's (R46, R53): grouping and
/// formatting only, no sums across accounts, no return worked out here.
public enum BrokerFiguresText {
    /// R53, said once above both blocks.
    public static let whose = "These figures are your broker's, as it reports them. Livermore does not see your deposits and withdrawals, so it shows no return of its own."

    /// Each account `figure` ("returns" or "values") was refused or failed
    /// for, in words (R63). A refusal is never shown as "none reported".
    /// Whether Try again can help: only a failure, never a refusal, which
    /// does not change on retry (H2a review).
    public static func canRetry(_ refused: [BrokerFigureRefusal]) -> Bool {
        refused.contains { $0.kind != "refused" }
    }

    public static func refusals(
        _ refused: [BrokerFigureRefusal], figure: String, names: [String: String]
    ) -> [String] {
        let what = figure == "returns" ? "return figures" : "account values"
        return refused.filter { $0.figure == figure }.map { refusal in
            let account = names[refusal.accountId]
                ?? [refusal.institutionName, refusal.name].compactMap { $0 }.joined(separator: " ")
            let label = account.isEmpty ? "one account" : account
            // Not "your broker": the refusal comes from the service between
            // Livermore and the broker (H2a review), and naming the broker
            // would send the user to the wrong party.
            return refusal.kind == "refused"
                ? "Livermore was refused the \(what) for \(label)."
                : "The \(what) for \(label) couldn't be read just now."
        }
    }

    /// The broker's timeframes, shortest first; anything else follows in the
    /// order it was sent.
    static let order = ["1D", "1W", "1M", "YTD", "1Y", "ALL"]
    static let periodNames = [
        "1D": "1 day", "1W": "1 week", "1M": "1 month", "YTD": "Year to date", "1Y": "1 year", "ALL": "All time",
    ]

    /// An account as Brokerage names it ("Schwab ···4821"); "Account 2" when
    /// the accounts could not be read, numbered in the order the broker sent
    /// them so two accounts are still told apart.
    static func accountName(_ id: String, position: Int, names: [String: String]) -> String {
        names[id] ?? "Account \(position + 1)"
    }

    /// Account ids in the order first sent.
    static func accountOrder(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    // MARK: Returns

    public struct ReturnRow: Equatable, Sendable {
        public let period: String
        /// "+5.97%", or "Not given" when the broker sent none.
        public let value: String
        /// The sign that colours it; nil when there is no figure.
        public let points: Double?
        /// Set only when the group's rows were computed on different days.
        public let asOf: String?
    }

    public struct ReturnGroup: Equatable, Sendable {
        public let account: String
        /// "As of Dec 10, 2026." when every row shares a day, a line saying so
        /// when no row has one; nil otherwise (each row then carries its own).
        public let asOf: String?
        public let rows: [ReturnRow]
    }

    public static func returns(
        _ rates: [BrokerReturnRate], names: [String: String], locale: Locale = .current, timeZone: TimeZone = .current
    ) -> [ReturnGroup] {
        let accounts = accountOrder(rates.map(\.accountId))
        return accounts.enumerated().map { position, id in
            let mine = rates.filter { $0.accountId == id }
            let known = order.flatMap { period in mine.filter { $0.timeframe?.uppercased() == period } }
            let rest = mine.filter { !order.contains($0.timeframe?.uppercased() ?? "") }
            let sorted = known + rest
            let days = Set(sorted.map { computedDay($0.createdDate, locale: locale, timeZone: timeZone) })
            let shared: String? = days.count == 1 ? days.first ?? nil : nil
            let undated = days == [nil]
            return ReturnGroup(
                account: accountName(id, position: position, names: names),
                asOf: undated ? "Your broker gave no date for these figures." : shared.map { "As of \($0)." },
                rows: sorted.map { rate in
                    let period = rate.timeframe.map { periodNames[$0.uppercased()] ?? $0 } ?? "No period given"
                    return ReturnRow(
                        period: period,
                        value: rate.returnPercent.map { PercentText.signedPoints($0, decimals: 2) } ?? "Not given",
                        points: rate.returnPercent,
                        asOf: shared == nil && !undated ? computedDay(rate.createdDate, locale: locale, timeZone: timeZone).map { "as of \($0)" } : nil
                    )
                }
            )
        }
    }

    /// The day a figure was computed, in the phone's time zone. The broker
    /// sends a timestamp ("2026-12-11T02:00:00Z"), whose first ten characters
    /// are a UTC day: read that way, a figure fetched at 6 pm in California
    /// would print tomorrow. A date with no time is read as that day.
    static func computedDay(_ text: String?, locale: Locale = .current, timeZone: TimeZone = .current) -> String? {
        guard let text else { return nil }
        guard text.contains("T"), let instant = SizingAccount.date(from: text) else {
            return TradingRecordText.day(text, locale: locale)
        }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().year().locale(locale)
        style.timeZone = timeZone
        return instant.formatted(style)
    }

    // MARK: Account value

    public struct ValuePoint: Equatable, Sendable, Identifiable {
        public let day: String
        public let date: Date
        public let value: Double
        public var id: String { day }
    }

    public struct ValueSeries: Equatable, Sendable {
        public let account: String
        /// Days with a value, oldest first.
        public let points: [ValuePoint]
        /// "Dec 11, 2025 to Dec 10, 2026." over the days with a value.
        public let dates: String?
        /// The last value and its day: "$40,000.00 on Dec 10, 2026".
        public let latest: String?
        /// The same apart, so the figure never wraps from its currency sign.
        public let latestValue: String?
        public let latestDay: String?
        /// "3 days had no value from your broker." Only when some did not.
        public let skipped: String?
        /// "Values in CAD." for any currency other than USD; nil for USD.
        public let currency: String?
        public let currencyCode: String
    }

    /// One series per account, never summed (accounts can be in different
    /// currencies). Days the broker sent no value are left out and counted.
    public static func values(
        _ rows: [BrokerBalancePoint], names: [String: String], locale: Locale = .current
    ) -> [ValueSeries] {
        let accounts = accountOrder(rows.map(\.accountId))
        return accounts.enumerated().map { position, id in
            let mine = rows.filter { $0.accountId == id }
            let code = (mine.compactMap(\.currency).first ?? "USD").uppercased()
            let points = mine.compactMap { row -> ValuePoint? in
                guard let value = row.totalValue, value.isFinite, let day = row.date,
                      let date = isoDate(day) else { return nil }
                return ValuePoint(day: String(day.prefix(10)), date: date, value: value)
            }
            .sorted { $0.date < $1.date }
            let missing = mine.count - points.count
            let first = points.first.flatMap { TradingRecordText.day($0.day, locale: locale) }
            let last = points.last.flatMap { TradingRecordText.day($0.day, locale: locale) }
            return ValueSeries(
                account: accountName(id, position: position, names: names),
                points: points,
                dates: first.flatMap { first in last.map { first == $0 ? "On \(first)." : "\(first) to \($0)." } },
                latest: points.last.flatMap { point in last.map { "\(money(point.value, code: code, locale: locale)) on \($0)" } },
                latestValue: points.last.map { money($0.value, code: code, locale: locale) },
                latestDay: last.map { "on \($0)" },
                skipped: missing > 0 ? "\(missing) \(missing == 1 ? "day" : "days") had no value from your broker." : nil,
                currency: code == "USD" ? nil : "Values in \(code).",
                currencyCode: code
            )
        }
    }

    /// Money in the account's own currency: "$40,000.00", "CA$52,000.00".
    public static func money(_ value: Double, code: String, locale: Locale = .current) -> String {
        code == "USD" ? MoneyText.plain(value)
            : value.formatted(.currency(code: code).precision(.fractionLength(2)).locale(locale))
    }

    static func isoDate(_ text: String) -> Date? {
        guard text.count >= 10 else { return nil }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        return parser.date(from: String(text.prefix(10)))
    }
}
