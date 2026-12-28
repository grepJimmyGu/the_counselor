import Foundation
import Testing
@testable import LivermoreKit

/// "This stock and you" (Slice K5b): each line shows only when its data
/// exists, and the card is absent for a stock neither held nor traded.
@Suite("This stock and you (K5b)")
struct YourPositionTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: Data(json.utf8))
    }

    private func holdings(_ rows: String = #"""
        [{"account_id":"a1","symbol":"NVDA","units":40,"average_purchase_price":142.50,"last_price":156.14,"cash_equivalent":false,"kind":"equity","as_of":"2026-12-11T20:55:00Z"},
         {"account_id":"a1","symbol":"SPAXX","units":1520,"average_purchase_price":1,"last_price":1,"cash_equivalent":true,"kind":"mutualfund","as_of":"2026-12-11T20:55:00Z"}]
        """#) throws -> [BrokerHolding] { try decode([BrokerHolding].self, rows) }

    private func value(_ accounts: String = #"[{"account_id":"a1","name":"Individual","institution_name":"Sample Brokerage","number":"30014821","value":40000.0,"counted":true}]"#) throws -> AccountValueReading {
        try decode(AccountValueReading.self, #"{"linked":true,"accounts":\#(accounts),"total":40000,"read_at":"2026-12-11T21:00:00Z"}"#)
    }

    private func plan(_ symbol: String = "NVDA", state: String = "watching") throws -> TradePlan {
        try decode(TradePlan.self, #"""
        {"id":"p1","symbol":"\#(symbol)","instrument":"shares","entry":138.81,"give_up":124.30,"target":171.22,
         "horizon":"short","price_at_save":141.20,"state":"\#(state)","created_at":"2026-12-03T19:12:00Z","updated_at":"2026-12-03T19:12:00Z"}
        """#)
    }

    private func timing(_ episodes: String) throws -> TradingTimingView {
        try decode(TradingTimingView.self, #"{"episodes":[\#(episodes)],"coverage":{"window_start":"2025-03-04","window_end":"2026-12-09"}}"#)
    }

    private func episode(_ symbol: String, _ opened: String, _ closed: String?, result: Double?, after: Double?) -> String {
        let shut = closed.map { "\"\($0)\"" } ?? "null"
        let r = result.map { "\($0)" } ?? "null"
        let a = after.map { "\($0)" } ?? "null"
        return #"{"symbol":"\#(symbol)","opened_on":"\#(opened)","closed_on":\#(shut),"realised_return":\#(r),"after_exit_20d":\#(a)}"#
    }

    private var nvdaRecord: String {
        [episode("NVDA", "2026-05-05", "2026-05-28", result: -0.07, after: 0.09),
         episode("NVDA", "2025-11-01", "2025-11-19", result: -0.02, after: 0.05),
         episode("NVDA", "2025-04-30", "2025-05-13", result: 0.07, after: -0.01),
         episode("NVDA", "2026-12-04", "2026-12-04", result: 0.0, after: nil),
         episode("NVDA", "2026-07-01", nil, result: nil, after: nil),
         episode("AMD", "2026-05-04", "2026-05-09", result: 0.05, after: 0.09)].joined(separator: ",")
    }

    @Test("held, with a plan and a record: every line, share of the account first")
    func full() throws {
        let p = try #require(YourPosition.make(symbol: "nvda", holdings: try holdings(), accountValue: try value(),
                                               plans: [try plan()], timing: try timing(nvdaRecord)))
        #expect(p.held.count == 1)   // the sweep fund is not a holding
        #expect(YourPositionText.held(p.held[0]) == "15.6% of this account, Sample Brokerage ···4821: 40 shares, $6,245.60.")
        let now = HoldingPriceNow(price: 156.14, time: nil, source: "your broker")
        #expect(YourPositionText.cost(p, now: now) == "Your average cost $142.50; the price now $156.14 (your broker), +9.6%. Held since Jul 1, 2026.")
        #expect(YourPositionText.plan(p.plans[0]) == "Your kept plan: entry $138.81, give-up $124.30, target $171.22.")
        #expect(YourPositionText.levels(p.plans[0], price: 156.14) == ["Entry $138.81: $17.33 below the price (11.1%)."])
        #expect(YourPositionText.record(p) == [
            "4 closed positions in NVDA since Apr 30, 2025: 1 gained, 2 lost, 1 level.",
            "20 trading days after the 3 sales Livermore could measure, the price was higher after 2 of them; median +5.0% from the sale price.",
        ])
        let source = YourPositionText.source(p, now: TradeCoverageText.timestamp("2026-12-11T22:00:00Z")!, timeZone: TimeZone(identifier: "UTC")!)
        #expect(source == ["Holdings from your broker, as of Dec 11 at 8:55\u{202F}PM.", "Record from your broker's trade history, through Dec 9, 2026."])
    }

    @Test("under three closed positions each is listed plainly, not summarised")
    func underThree() throws {
        let record = [episode("TSLA", "2026-10-10", "2026-10-27", result: -0.05, after: -0.06),
                      episode("TSLA", "2026-04-08", "2026-04-20", result: 0.031, after: nil)].joined(separator: ",")
        let p = try #require(YourPosition.make(symbol: "TSLA", holdings: try holdings(), accountValue: try value(),
                                               plans: [], timing: try timing(record)))
        #expect(p.held.isEmpty && p.heldSince == nil)
        #expect(YourPositionText.cost(p, now: nil) == nil)
        #expect(YourPositionText.record(p) == [
            "Held Oct 10, 2026 to Oct 27, 2026: \u{2212}5.0%. 20 trading days after the sale: \u{2212}6.0% from the sale price.",
            "Held Apr 8, 2026 to Apr 20, 2026: +3.1%.",
        ])
        #expect(YourPositionText.source(p) == ["Record from your broker's trade history, through Dec 9, 2026."])
    }

    @Test("held with no record: no record lines and no held-since")
    func heldOnly() throws {
        let p = try #require(YourPosition.make(symbol: "NVDA", holdings: try holdings(), accountValue: try value(),
                                               plans: [], timing: nil))
        #expect(YourPositionText.record(p).isEmpty && p.heldSince == nil && p.plans.isEmpty)
        #expect(YourPositionText.cost(p, now: nil) == "Your average cost $142.50.")
    }

    @Test("absent for a stock neither held nor traded, even with a kept plan on it")
    func absent() throws {
        #expect(YourPosition.make(symbol: "IBM", holdings: try holdings(), accountValue: try value(),
                                  plans: [try plan("IBM")], timing: try timing(nvdaRecord)) == nil)
        #expect(YourPosition.make(symbol: "NVDA", holdings: [], accountValue: nil, plans: [], timing: nil) == nil)
    }

    @Test("a closed plan is not shown; an open one is")
    func plans() throws {
        let p = try #require(YourPosition.make(symbol: "NVDA", holdings: try holdings(), accountValue: try value(),
                                               plans: [try plan(state: "closed")], timing: nil))
        #expect(p.plans.isEmpty)
    }

    @Test("no account value: the share is left out, never guessed")
    func noShare() throws {
        let p = try #require(YourPosition.make(symbol: "NVDA", holdings: try holdings(), accountValue: nil, plans: [], timing: nil))
        #expect(YourPositionText.held(p.held[0]) == "40 shares, $6,245.60, in account a1.")
    }

    @Test("two accounts: a line each, each account's own cost, none blended")
    func twoAccounts() throws {
        let rows = #"""
        [{"account_id":"a1","symbol":"MSFT","units":6,"average_purchase_price":498.00,"last_price":517.99,"kind":"equity"},
         {"account_id":"a2","symbol":"MSFT","units":4,"average_purchase_price":505.10,"last_price":517.99,"kind":"equity"}]
        """#
        let accounts = #"[{"account_id":"a1","name":"Individual","value":40000.0,"counted":true},{"account_id":"a2","name":"Roth IRA","value":10000.0,"counted":true}]"#
        let p = try #require(YourPosition.make(symbol: "MSFT", holdings: try holdings(rows), accountValue: try value(accounts),
                                               plans: [], timing: nil))
        #expect(p.held.map { YourPositionText.held($0) } == [
            "7.8% of this account, Individual: 6 shares, $3,107.94.",
            "20.7% of this account, Roth IRA: 4 shares, $2,071.96.",
        ])
        #expect(YourPositionText.cost(p, now: nil) == "Your average cost $498.00 in Individual, $505.10 in Roth IRA.")
    }

    @Test("a broker read older than a day says so")
    func stale() throws {
        let p = try #require(YourPosition.make(symbol: "NVDA", holdings: try holdings(), accountValue: try value(), plans: [], timing: nil))
        let later = TradeCoverageText.timestamp("2026-12-13T09:00:00Z")!
        #expect(YourPositionText.source(p, now: later, timeZone: TimeZone(identifier: "UTC")!)
                == ["Holdings from your broker, as of Dec 11 at 8:55\u{202F}PM, more than a day ago."])
    }

    @Test("no line advises or judges")
    func words() throws {
        let p = try #require(YourPosition.make(symbol: "NVDA", holdings: try holdings(), accountValue: try value(),
                                               plans: [try plan()], timing: try timing(nvdaRecord)))
        var text = p.held.map { YourPositionText.held($0) } + YourPositionText.record(p) + YourPositionText.source(p)
        text += [YourPositionText.cost(p, now: HoldingPriceNow(price: 150, time: nil, source: "live quote")) ?? ""]
        text += p.plans.flatMap { [YourPositionText.plan($0)] + YourPositionText.levels($0, price: 150) }
        let all = text.joined(separator: " ").lowercased()
        for banned in ["sell", "trim", "consider", "should", "concentrat", "too much", "overweight", "tax", "risk", "hold onto", "you may want"] {
            #expect(!all.contains(banned), "\(banned)")
        }
    }
}
