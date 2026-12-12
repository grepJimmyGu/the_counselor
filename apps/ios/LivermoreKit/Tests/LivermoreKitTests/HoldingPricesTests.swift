import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp H3b: the count of share holdings with no kept trade, and keeping two
// prices on one (R66–R73).

private let server = URL(string: "https://api.test")!

private func holding(
    _ symbol: String, units: Double, cost: Double? = 100, kind: String? = "stock", account: String = "a1",
    cash: Bool = false, asOf: String? = "2026-12-11T20:55:00Z"
) -> String {
    let kindJSON = kind.map { "\"\($0)\"" } ?? "null"
    let costJSON = cost.map { "\($0)" } ?? "null"
    let asOfJSON = asOf.map { "\"\($0)\"" } ?? "null"
    return #"{"account_id":"\#(account)","symbol":"\#(symbol)","units":\#(units),"average_purchase_price":\#(costJSON),"last_price":110,"open_pnl":0,"cash_equivalent":\#(cash),"kind":\#(kindJSON),"as_of":\#(asOfJSON)}"#
}

private func holdings(_ rows: String...) throws -> [BrokerHolding] {
    try JSONDecoder().decode([BrokerHolding].self, from: Data("[\(rows.joined(separator: ","))]".utf8))
}

private func tradeJSON(id: String = "t1", symbol: String, instrument: String = "shares", state: String = "in_trade") -> String {
    let option = instrument == "shares" ? "null"
        : #"{"kind":"\#(instrument)","strike":350,"premium":12.4,"expiration":"2027-01-15","contract_id":"AAPL270115C00350000","is_estimate":true}"#
    return #"""
    {"id":"\#(id)","symbol":"\#(symbol)","instrument":"\#(instrument)","entry":100,"give_up":90,"target":120,
     "risk_percent":1.0,"quantity":null,"horizon":"short","option":\#(option),"price_at_save":100,"state":"\#(state)",
     "entered_price":null,"entered_at":null,"closed_at":null,"closed_reason":null,"closed_price":null,
     "fired":{},"reminders":[],"created_at":"2026-12-07T15:02:00","updated_at":"2026-12-07T15:02:00"}
    """#
}

private func trades(_ rows: String...) throws -> [TradePlan] {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
        let text = try decoder.singleValueContainer().decode(String.self)
        return TradeCoverageText.timestamp(text) ?? Date(timeIntervalSince1970: 0)
    }
    return try decoder.decode([TradePlan].self, from: Data("[\(rows.joined(separator: ","))]".utf8))
}

private func json(_ body: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
}

@MainActor
@Suite("Prices on shares already held")
struct HoldingPricesTests {
    @Test("the counted and not-counted kinds are kept in one place, and do not overlap")
    func kinds() {
        #expect(ShareKinds.counted == ["stock", "equity", "etf", "adr", "cef"])
        #expect(ShareKinds.notCounted == ["option", "crypto", "future", "mutualfund", "cfd", "other"])
        #expect(ShareKinds.counted.isDisjoint(with: ShareKinds.notCounted))
    }

    @Test("share holdings: stock, equity, ETF, ADR and closed-end fund; not options, crypto, funds, cash or shorts")
    func shareHoldings() throws {
        let rows = try holdings(
            holding("NVDA", units: 40, kind: "stock"), holding("AAPL", units: 25, kind: "Equity"),
            holding("SPY", units: 3, kind: "etf"), holding("TSM", units: 2, kind: "adr"), holding("PDI", units: 9, kind: "cef"),
            holding("AAPL270115C00350000", units: 1, kind: "option"), holding("BTC", units: 0.5, kind: "crypto"),
            holding("SWVXX", units: 100, kind: "mutualfund"), holding("SPAXX", units: 1500, kind: "mutualfund", cash: true),
            holding("TSLA", units: -5, kind: "stock")
        )
        let held = try #require(HoldingCoverage.shareHoldings(rows))
        #expect(held.map(\.symbol) == ["NVDA", "AAPL", "SPY", "TSM", "PDI"])
    }

    @Test("a non-cash holding with no kind, or a kind on neither list, means no count at all")
    func unknownKinds() throws {
        #expect(HoldingCoverage.shareHoldings(try holdings(holding("NVDA", units: 40), holding("X", units: 1, kind: nil))) == nil)
        #expect(HoldingCoverage.shareHoldings(try holdings(holding("NVDA", units: 40), holding("W", units: 1, kind: "warrant"))) == nil)
        // Cash with no kind does not block the count.
        #expect(HoldingCoverage.shareHoldings(try holdings(holding("NVDA", units: 40), holding("SPAXX", units: 9, kind: nil, cash: true)))?.count == 1)
        let coverage = HoldingCoverage.from(holdings: try holdings(holding("X", units: 1, kind: nil)), trades: [])
        #expect(coverage == .unknown && coverage.line == nil)
    }

    @Test("the same stock in two accounts counts once, with no blended cost; a share count only for a whole total")
    func twoAccounts() throws {
        let held = try #require(HoldingCoverage.shareHoldings(try holdings(
            holding("MSFT", units: 6, cost: 498, account: "a1"), holding("MSFT", units: 4, cost: 505.10, account: "a2"),
            holding("NVDA", units: 12.5, cost: 140)
        )))
        #expect(held.count == 2)
        let msft = try #require(held.first { $0.symbol == "MSFT" })
        #expect(msft.totalUnits == 10 && msft.wholeQuantity == 10)
        #expect(msft.singleCost == nil)
        #expect(msft.lots.map(\.cost) == [498, 505.10])
        let nvda = try #require(held.first { $0.symbol == "NVDA" })
        #expect(nvda.wholeQuantity == nil)          // 12.5 is never rounded
        #expect(nvda.singleCost == 140)
    }

    @Test("an open share trade covers a holding; a call on it or a closed trade does not")
    func coverage() throws {
        let rows = try holdings(holding("NVDA", units: 40), holding("AAPL", units: 25), holding("MSFT", units: 6))
        let kept = try trades(
            tradeJSON(id: "1", symbol: "nvda", state: "watching"),
            tradeJSON(id: "2", symbol: "AAPL", instrument: "call"),
            tradeJSON(id: "3", symbol: "MSFT", state: "closed")
        )
        let coverage = HoldingCoverage.from(holdings: rows, trades: kept)
        #expect(coverage.uncovered.map(\.symbol) == ["AAPL", "MSFT"])
        #expect(coverage.line == "2 of your 3 share holdings have no kept trade.")
    }

    @Test("the count's words: all covered, one uncovered, a single holding, none at all")
    func lines() throws {
        let rows = try holdings(holding("NVDA", units: 40), holding("AAPL", units: 25))
        let both = try trades(tradeJSON(id: "1", symbol: "NVDA"), tradeJSON(id: "2", symbol: "AAPL"))
        #expect(HoldingCoverage.from(holdings: rows, trades: both).line == "Each of your 2 share holdings has a kept trade.")
        let one = try trades(tradeJSON(id: "1", symbol: "NVDA"))
        #expect(HoldingCoverage.from(holdings: rows, trades: one).line == "1 of your 2 share holdings has no kept trade.")
        let single = try holdings(holding("NVDA", units: 40))
        #expect(HoldingCoverage.from(holdings: single, trades: []).line == "Your one share holding has no kept trade.")
        #expect(HoldingCoverage.from(holdings: single, trades: one).line == "Your one share holding has a kept trade.")
        #expect(HoldingCoverage.from(holdings: [], trades: []).line == nil)
    }

    @Test("with no count, the words name the real condition, not kinds the app skips")
    func noCountWords() throws {
        #expect(HoldingText.noCount == "No count is shown: your broker's holdings could not all be read, or your broker did not say what kind one of them is.")
        // A kind the app does not count is skipped; the count still shows.
        let rows = try holdings(holding("NVDA", units: 40), holding("BTC", units: 1, kind: "crypto"))
        #expect(HoldingCoverage.from(holdings: rows, trades: []).line != nil)
    }

    @Test("either list not read means no count")
    func unread() throws {
        #expect(HoldingCoverage.from(holdings: nil, trades: []) == .unknown)
        #expect(HoldingCoverage.from(holdings: try holdings(holding("NVDA", units: 1)), trades: nil) == .unknown)
    }

    @Test("what a price comes to on the shares held, from the price now and against cost when known")
    func comesTo() {
        #expect(HoldingText.comesTo(price: 140, priceNow: 156, units: 40, cost: 142.5) == "-$640.00 from the price now · -$100.00 against cost")
        #expect(HoldingText.comesTo(price: 180, priceNow: 156, units: 40, cost: nil) == "+$960.00 from the price now")
        #expect(HoldingText.lot(.init(accountID: "a", units: 40, cost: 142.5, lastPrice: nil, asOf: nil)) == "40 shares at an average cost of $142.50")
        #expect(HoldingText.lot(.init(accountID: "a", units: 12.5, cost: nil, lastPrice: nil, asOf: nil)) == "12.5 shares, with no cost from your broker")
    }

    @Test("the horizon's line says what it is stored for, never that a reminder will come")
    func horizonLine() {
        for horizon in SignalHorizon.allCases {
            let line = HoldingText.horizonLine(horizon)
            #expect(line.hasPrefix("Kept with the trade as the signals it is read against"))
            #expect(!line.localizedCaseInsensitiveContains("remind"))
        }
    }

    @Test("the price now: the live quote, else the broker's last price with the broker's time")
    func priceNow() throws {
        let held = try #require(HoldingCoverage.shareHoldings(try holdings(holding("NVDA", units: 40)))?.first)
        let broker = try #require(HoldingPriceNow.of(held, quote: nil))
        #expect(broker.price == 110 && broker.source == "your broker")
        #expect(broker.time?.timeIntervalSince1970 == 1_797_022_500)   // 2026-12-11 20:55 Z
        let utc = TimeZone(identifier: "UTC")!
        #expect(broker.line(locale: Locale(identifier: "en_US"), timeZone: utc).hasPrefix("$110.00 · your broker, Dec 11"))
    }

    @Test("keeping a holding sends H3a's contract: in a trade, entry and price at save the price now, cost only from one account")
    func keep() async throws {
        let transport = MockTransport()
        transport.stub("list_trades_api_trades_get", .json(status: 200, "[]"))
        transport.stub("create_trade_api_trades_post", .json(status: 201, tradeJSON(id: "h1", symbol: "MSFT")))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
        let one = try #require(HoldingCoverage.shareHoldings(try holdings(holding("MSFT", units: 6, cost: 498)))?.first)
        try await session.plans.keepHolding(one, priceNow: 517.99, giveUp: 490, target: 560, horizon: .long)
        var sent = json(try #require(transport.requests.last { $0.operationID == "create_trade_api_trades_post" }).body)
        #expect(sent["origin"] as? String == "holding" && sent["state"] as? String == "in_trade")
        #expect(sent["entry"] as? Double == 517.99 && sent["price_at_save"] as? Double == 517.99)
        #expect(sent["entered_price"] as? Double == 498 && sent["quantity"] as? Int == 6)
        #expect(sent["instrument"] as? String == "shares" && sent["horizon"] as? String == "long")
        #expect(session.plans.trades.map(\.id) == ["h1"])

        let two = try #require(HoldingCoverage.shareHoldings(try holdings(
            holding("MSFT", units: 6, cost: 498, account: "a1"), holding("MSFT", units: 4.5, cost: 505, account: "a2")
        ))?.first)
        try await session.plans.keepHolding(two, priceNow: 517.99, giveUp: 490, target: 560, horizon: .short)
        sent = json(try #require(transport.requests.last { $0.operationID == "create_trade_api_trades_post" }).body)
        #expect(sent["entered_price"] == nil || sent["entered_price"] is NSNull)
        #expect(sent["quantity"] == nil || sent["quantity"] is NSNull)
    }

    @Test("a holding's prices are judged against the price now, and a wrong order never leaves the phone")
    func order() async throws {
        let transport = MockTransport()
        transport.stub("list_trades_api_trades_get", .json(status: 200, "[]"))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
        let held = try #require(HoldingCoverage.shareHoldings(try holdings(holding("MSFT", units: 6)))?.first)
        await #expect(throws: APIFailure.rejected("The give-up price must be below the price now.")) {
            try await session.plans.keepHolding(held, priceNow: 500, giveUp: 505, target: 560, horizon: .short)
        }
        await #expect(throws: APIFailure.rejected("The target must be above the price now.")) {
            try await session.plans.keepHolding(held, priceNow: 500, giveUp: 480, target: 499, horizon: .short)
        }
        #expect(!transport.requests.contains { $0.operationID == "create_trade_api_trades_post" })
    }

    @Test("moving a holding's prices sends the price now and no entry")
    func move() async throws {
        let transport = MockTransport()
        let row = tradeJSON(id: "h1", symbol: "MSFT").replacingOccurrences(of: #""fired":{}"#, with: #""origin":"holding","fired":{}"#)
        transport.stub("list_trades_api_trades_get", .json(status: 200, "[\(row)]"))
        transport.stub("reminder_status_api_trades_reminders_get", .json(status: 500, "{}"))
        transport.stub("update_trade_api_trades__trade_id__patch", .json(status: 200, row))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
        await session.plans.refresh()
        let trade = try #require(session.plans.trades.first)
        #expect(trade.isHolding)
        try await session.plans.moveHolding(trade, giveUp: 95, target: nil, priceNow: 104.004)
        let sent = json(try #require(transport.requests.last { $0.operationID == "update_trade_api_trades__trade_id__patch" }).body)
        #expect(sent["price_now"] as? Double == 104.0 && sent["give_up"] as? Double == 95)
        #expect(sent["entry"] == nil || sent["entry"] is NSNull)
        await #expect(throws: APIFailure.rejected("The give-up price must be below the price now.")) {
            try await session.plans.moveHolding(trade, giveUp: 105, target: nil, priceNow: 104)
        }
    }

    @Test("the sample account: two of its three share holdings have no kept trade")
    func sample() throws {
        let rows = try JSONDecoder().decode([BrokerHolding].self, from: Data(DemoData.brokerageHoldings.utf8))
        let coverage = HoldingCoverage.from(holdings: rows, trades: try trades(tradeJSON(id: "n", symbol: "NVDA", state: "watching"),
                                                                              tradeJSON(id: "a", symbol: "AAPL", instrument: "call")))
        #expect(coverage.line == "2 of your 3 share holdings have no kept trade.")
    }
}
