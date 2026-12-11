#if DEBUG
import Foundation

/// The sample account's broker figures (revamp G3b, R57), shaped like the
/// real `GET /api/snaptrade/performance` and `/balance-history` answers (the
/// SDK's RateOfReturnObject and AccountValueHistoryItem, as G3a declares them)
/// and decoded through the generated client in `BrokerFiguresTests`.
/// Made-up figures; no real account.
///
/// The default is the sample account (`acct-1`, which `/accounts` names):
/// six timeframes computed on one day, and a year of weekly values with
/// three weeks the broker gave no value for. `-demoBrokerMixed` adds a second
/// account that `/accounts` does not list, valued in CAD, whose figures were
/// computed on two different days and include a timeframe the app does not
/// know. The states: `-demoBrokerNone` (both answer empty),
/// `-demoBrokerDown` (both 502), `-demoReturnsDown` (only returns fail),
/// `-demoBrokerTooMany` (both 429), `-demoBrokerSlow` (both wait 3 s).
public enum DemoBrokerFigures {
    static var arguments: [String] { ProcessInfo.processInfo.arguments }

    public static let returns = #"""
    [{"account_id":"acct-1","timeframe":"ALL","return_percent":18.42,"created_date":"2026-12-10T06:00:00Z"},
     {"account_id":"acct-1","timeframe":"1D","return_percent":-0.31,"created_date":"2026-12-10T06:00:00Z"},
     {"account_id":"acct-1","timeframe":"YTD","return_percent":9.87,"created_date":"2026-12-10T06:00:00Z"},
     {"account_id":"acct-1","timeframe":"1W","return_percent":1.12,"created_date":"2026-12-10T06:00:00Z"},
     {"account_id":"acct-1","timeframe":"1Y","return_percent":11.3,"created_date":"2026-12-10T06:00:00Z"},
     {"account_id":"acct-1","timeframe":"1M","return_percent":-2.05,"created_date":"2026-12-10T06:00:00Z"}]
    """#

    /// A second account: two days, a missing figure, a timeframe the app
    /// does not name.
    public static let secondReturns = #"""
    [{"account_id":"acct-2","timeframe":"1Y","return_percent":4.2,"created_date":"2026-12-09T06:00:00Z"},
     {"account_id":"acct-2","timeframe":"3M","return_percent":0.0,"created_date":"2026-12-09T06:00:00Z"},
     {"account_id":"acct-2","timeframe":"1M","return_percent":null,"created_date":"2026-12-10T06:00:00Z"}]
    """#

    /// 53 weeks of one account, in USD, three of them with no value.
    public static var values: String { weekly("acct-1", currency: "USD", start: 31_200, missing: [6, 7, 30]) }

    /// The second account, in CAD.
    public static var secondValues: String { weekly("acct-2", currency: "CAD", start: 12_400, missing: []) }

    /// Weekly rows from 2025-12-11 to 2026-12-10 on a fixed, made-up path.
    static func weekly(_ account: String, currency: String, start: Double, missing: Set<Int>) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let first = calendar.date(from: DateComponents(year: 2025, month: 12, day: 11))!
        let rows = (0..<53).map { week -> String in
            let day = calendar.date(byAdding: .day, value: 7 * week, to: first)!
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let iso = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            let path = start * (1 + 0.0042 * Double(week) + 0.035 * sin(Double(week) / 4.5))
            let value = missing.contains(week) ? "null" : String(format: "%.2f", path)
            return #"{"account_id":"\#(account)","date":"\#(iso)","total_value":\#(value),"currency":"\#(currency)"}"#
        }
        return "[" + rows.joined(separator: ",") + "]"
    }

    static func joined(_ a: String, _ b: String) -> String {
        let trim = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines).dropFirst().dropLast() }
        return "[" + trim(a) + "," + trim(b) + "]"
    }

    static func failure(returns: Bool) -> (status: Int, body: String)? {
        if arguments.contains("-demoBrokerDown") || (returns && arguments.contains("-demoReturnsDown")) {
            return (502, returns ? #"{"detail":"Couldn't read your performance."}"# : #"{"detail":"Couldn't read your balance history."}"#)
        }
        if arguments.contains("-demoBrokerTooMany") { return (429, #"{"detail":"Too many requests."}"#) }
        if arguments.contains("-demoBrokerNone") { return (200, "[]") }
        return nil
    }

    static func returnsReply() -> (status: Int, body: String) {
        if let failure = failure(returns: true) { return failure }
        return (200, arguments.contains("-demoBrokerMixed") ? joined(returns, secondReturns) : returns)
    }

    static func valuesReply() -> (status: Int, body: String) {
        if let failure = failure(returns: false) { return failure }
        return (200, arguments.contains("-demoBrokerMixed") ? joined(values, secondValues) : values)
    }
}
#endif
