import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp Slice H, H2a: every trade counted. The record's `coverage` block (R58,
// R61, R63, R64) and the trade list (`GET /api/snaptrade/trades`). Fixtures
// are the sample account's, run through the generated client.

private let server = URL(string: "https://api.test")!
private let behaviorOp = "snaptrade_behavior_api_snaptrade_behavior_get"
private let tradesOp = "snaptrade_trades_api_snaptrade_trades_get"
private let en = Locale(identifier: "en_US")
private let pacific = TimeZone(identifier: "America/Los_Angeles")!

/// 2026-12-11, noon UTC.
private let today = Date(timeIntervalSince1970: 1_796_990_400)
private let yearStart = TradingRange.year.startDate(from: today)
private let monthStart = TradingRange.month.startDate(from: today)

@MainActor
private func store(behavior: String? = nil, trades: MockTransport.Reply? = nil) -> (TradingRecordStore, MockTransport) {
    let transport = MockTransport()
    if let behavior { transport.stub(behaviorOp, .json(status: 200, behavior)) }
    if let trades { transport.stub(tradesOp, trades) }
    let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
    return (TradingRecordStore(service: BrokerageService(client: client), today: { today }), transport)
}

@MainActor
private func record(_ start: String) async throws -> TradingBehavior {
    let (store, _) = store(behavior: DemoTrading.reply(startDate: start, today: today).body)
    await store.load(.year)
    return try #require(store.state(.year)?.record)
}

@MainActor
private func list(_ start: String) async throws -> TradeList {
    let (store, _) = store(trades: .json(status: 200, DemoTrading.tradesReply(startDate: start, today: today).body))
    await store.loadTrades(.year)
    return try #require(store.trades[.year]?.list)
}

private func coverage(_ json: String) throws -> TradeCoverage {
    try JSONDecoder().decode(TradeCoverage.self, from: Data(json.utf8))
}

private func row(_ json: String) throws -> BrokerTradeRow {
    try JSONDecoder().decode(BrokerTradeRow.self, from: Data(json.utf8))
}

@MainActor
@Suite("Your trading: every trade counted (H2a)")
struct TradeCoverageTests {
    // MARK: The sample account (R57) and R58 on it

    @Test("the sample's record and trade list decode, and the list's statuses add up to the record's counts",
          arguments: [yearStart, monthStart])
    func fixturesAddUp(start: String) async throws {
        let record = try await record(start)
        let cov = try #require(record.coverage)
        let list = try await list(start)
        let rows = list.rows ?? []
        #expect(rows.count == cov.tradesRead)
        #expect(rows.filter { $0.status == "counted" }.count == cov.counted)
        #expect(rows.filter { $0.status == "open" }.count == cov.stillOpen)
        #expect(rows.filter { $0.status == "left_out" }.count == cov.leftOut)
        #expect((cov.counted ?? 0) + (cov.stillOpen ?? 0) + (cov.leftOut ?? 0) == cov.tradesRead)
        #expect((cov.leftOutByReason ?? []).map(\.count).reduce(0, +) == cov.leftOut)
        #expect(list.coverage.tradesRead == cov.tradesRead)
        // Newest first.
        let dates = rows.compactMap(\.date)
        #expect(dates == dates.sorted(by: >))
    }

    @Test("the year's sample adds up to its record: buys, sales, closed trades, wins and losses, realised (R57)")
    func yearSample() async throws {
        let record = try await record(yearStart)
        let rows = try await list(yearStart).rows ?? []
        #expect(rows.filter { $0.side == "bought" }.count == record.totalBuys)
        #expect(rows.filter { $0.side == "sold" }.count == record.totalSells)
        // Each counted sale or expiry closed one counted purchase: one round trip each.
        let closings = rows.filter { $0.status == "counted" && $0.realised != nil }
        #expect(closings.count == record.roundTrips)
        #expect(rows.filter { $0.status == "counted" && $0.realised == nil }.count == record.roundTrips)
        #expect(closings.filter { ($0.realised ?? 0) > 0 }.count == record.wins)
        #expect(closings.filter { ($0.realised ?? 0) <= 0 }.count == record.losses)
        #expect(rows.filter { $0.reason == "before_history" }.count == record.unmatchedSells)
        #expect(rows.filter { $0.status == "open" }.count == record.openLots)
        #expect(rows.contains { $0.option?.ticker == "AAPL260116C00200000" })
        let realised = rows.compactMap(\.realised).reduce(0, +)
        #expect(abs(realised - record.realisedPnl) < 0.05)
    }

    // MARK: R61 — the answer's count line

    @Test("the count line says how many were read and how many left out")
    func readCount() async throws {
        #expect(TradeCoverageText.readCount(try await record(yearStart).coverage)
            == "90 buys and sales read from your broker, 23 left out.")
        #expect(TradeCoverageText.readCount(try await record(monthStart).coverage)
            == "15 buys and sales read from your broker, 1 left out.")
        #expect(TradeCoverageText.readCount(try coverage(#"{"trades_read":3,"left_out":0}"#))
            == "3 buys and sales read from your broker, none left out.")
        #expect(TradeCoverageText.readCount(try coverage(#"{"trades_read":1,"left_out":1}"#))
            == "1 buy or sale read from your broker, 1 left out.")
        #expect(TradeCoverageText.readCount(try coverage(#"{"trades_read":0}"#)) == "No buys or sales in this range.")
        // An older backend with no coverage block: no line, never a made-up one.
        #expect(TradeCoverageText.readCount(nil) == nil)
        // The largest reason under it, so a high count reads as explained.
        #expect(TradeCoverageText.mainReason(try await record(yearStart).coverage)
            == "Most of them, 13: a stock split where the buy and sell records don't line up, with or without adjusting for the split.")
        #expect(TradeCoverageText.mainReason(try await record(monthStart).coverage)
            == "Left out: bought before your broker's history starts.")
        #expect(TradeCoverageText.mainReason(try coverage(#"{"left_out":2,"left_out_by_reason":[{"reason":"no_price","count":2}]}"#))
            == "All of them: your broker sent no price.")
        #expect(TradeCoverageText.mainReason(try coverage(#"{"left_out":0}"#)) == nil)
        // "Most" only when it is more than half (H2a review).
        #expect(TradeCoverageText.mainReason(try coverage(#"{"left_out":10,"left_out_by_reason":[{"reason":"no_price","count":4},{"reason":"no_units","count":3},{"reason":"no_date","count":3}]}"#))
            == "The largest group, 4 of 10: your broker sent no price.")
        #expect(TradeCoverageText.mainReason(try coverage(#"{"left_out":10,"left_out_by_reason":[{"reason":"no_price","count":5},{"reason":"no_units","count":5}]}"#))
            == "The largest group, 5 of 10: your broker sent no price.")
    }

    // MARK: R64 — when it was read, where the history starts

    @Test("the read line gives the time in the phone's zone, the history's first date, and the once-a-day refresh")
    func readTime() throws {
        // 01:06 UTC on Dec 12 is 5:06pm on Dec 11 in California.
        let cov = try coverage(#"{"fetched_at":"2026-12-12T01:06:03.123456+00:00","history_start":"2024-03-04"}"#)
        let sameEvening = Date(timeIntervalSince1970: 1_797_040_000)   // Dec 11, 6:46pm PST
        #expect(TradeCoverageText.readTime(cov, now: sameEvening, locale: en, timeZone: pacific)
            == "Read at 5:06pm. Your broker's history starts Mar 4, 2024. Today's trades can be a day late: the broker refreshes once a day.")
        let nextDay = sameEvening.addingTimeInterval(24 * 3600)
        #expect(TradeCoverageText.readTime(cov, now: nextDay, locale: en, timeZone: pacific)
            .hasPrefix("Read Dec 11 at 5:06pm."))
        #expect(TradeCoverageText.readTime(nil, locale: en, timeZone: pacific)
            == "Today's trades can be a day late: the broker refreshes once a day.")
        #expect(TradeCoverageText.timestamp("2026-12-12T01:06:03+00:00") != nil)
        #expect(TradeCoverageText.timestamp("2026-12-12T01:06:03.5Z") != nil)
    }

    // MARK: R63 — an account that could not be read

    @Test("an account that could not be read is named")
    func unread() throws {
        let one = try coverage(#"{"accounts_unread":[{"account_id":"acct-2","name":"Roth IRA","institution_name":"Sample Brokerage"}]}"#)
        #expect(TradeCoverageText.unread(one, names: [:])
            == "Sample Brokerage Roth IRA couldn't be read, so its trades are not in anything here.")
        #expect(TradeCoverageText.unread(one, names: ["acct-2": "Sample Brokerage ···9917"])
            == "Sample Brokerage ···9917 couldn't be read, so its trades are not in anything here.")
        let two = try coverage(#"{"accounts_unread":[{"account_id":"a"},{"account_id":"b","name":"IRA"}]}"#)
        #expect(TradeCoverageText.unread(two, names: [:])
            == "2 accounts couldn't be read (An account, IRA), so their trades are not in anything here.")
        #expect(TradeCoverageText.unread(try coverage("{}"), names: [:]) == nil)
    }

    // MARK: R58 — left out, by reason

    @Test("what was left out is listed by reason, largest first, with sales matched only in part")
    func leftOut() async throws {
        #expect(TradeCoverageText.leftOut(try await record(yearStart).coverage) == [
            "13 trades: a stock split where the buy and sell records don't line up, with or without adjusting for the split.",
            "5 trades: your broker sent no price.",
            "3 trades: bought before your broker's history starts.",
            "2 trades: the option was exercised or assigned.",
        ])
        // With the record, the stocks are named in the reason's own line,
        // so nothing is said twice (H2a review).
        let year = try await record(yearStart)
        #expect(Array(TradeCoverageText.leftOut(year.coverage, record: year).prefix(3)) == [
            "13 trades in SMCI: a stock split where the buy and sell records don't line up, with or without adjusting for the split.",
            "5 trades: your broker sent no price.",
            "3 sales (GOOGL, META): bought before your broker's history starts. There is no cost basis for them, so they are left out of the profit and loss.",
        ])
        #expect(TradingRecordText.leftOutContext(year) == [
            "Measured on 11 of 12 stocks you traded, matching each sale to the oldest shares bought in the same account.",
            "5 lots are still open; gains and losses not yet taken aren't counted.",
            "1 stock split was accounted for so share counts line up. This changes no dollars.",
            "Fees are taken off: $41.20 paid in this range.",
        ])
        let partly = try coverage(#"{"partly_matched":1}"#)
        #expect(TradeCoverageText.leftOut(partly) == [
            "1 sale was matched only in part: some of the shares were bought before your broker's history starts. The part with a purchase is counted.",
        ])
        #expect(TradeCoverageText.leftOut(try coverage(#"{"left_out_by_reason":[{"reason":"something_new","count":1}]}"#))
            == ["1 trade: a reason this app doesn't know yet."])
        // Every reason on the backend's closed list has its own words.
        for code in ["before_history", "no_price", "no_units", "no_date", "split_unreconciled", "transfer_no_basis",
                     "transferred_out", "exercised_or_assigned", "expired_no_record", "unknown_instrument"] {
            #expect(TradeCoverageText.reasons[code] != nil, "\(code) has no words")
        }
    }

    // MARK: One trade in words

    @Test("a trade reads as what was done, in what, how many at what price, and its status")
    func rowWords() throws {
        let option = try row(#"{"row":1,"date":"2026-01-14","account_id":"a","instrument":"AAPL260116C00200000","symbol":"AAPL","option":{"ticker":"AAPL260116C00200000","kind":"CALL","strike":200,"expiry":"2026-01-16","underlying":"AAPL","is_mini":false},"side":"sold","units":2,"price":4.65,"status":"counted","realised":310.0}"#)
        #expect(TradeCoverageText.side(option) == "Sold")
        #expect(TradeCoverageText.instrument(option, locale: en) == "AAPL $200 call, Jan 16, 2026")
        #expect(TradeCoverageText.quantity(option) == "2 contracts at $4.65")
        #expect(TradeCoverageText.status(option) == "Counted: +$310.00")

        // A partly matched sale says how much of it is counted (H2a review).
        let partSold = try row(#"{"row":7,"account_id":"a","instrument":"NVDA","side":"sold","units":100,"price":130.0,"status":"counted","units_matched":40,"realised":300.0}"#)
        #expect(TradeCoverageText.status(partSold)
            == "Counted for 40 of 100 shares: +$300.00. The rest were bought before your broker's history starts.")

        let early = try row(#"{"row":2,"date":"2026-11-04","account_id":"a","instrument":"GOOGL","symbol":"GOOGL","side":"sold","units":12,"price":176.4,"status":"left_out","reason":"before_history"}"#)
        #expect(TradeCoverageText.instrument(early) == "GOOGL")
        #expect(TradeCoverageText.quantity(early) == "12 shares at $176.40")
        #expect(TradeCoverageText.status(early) == "Left out: bought before your broker's history starts")

        let open = try row(#"{"row":3,"account_id":"a","instrument":"NVDA","side":"bought","units":0.5,"status":"open"}"#)
        #expect(TradeCoverageText.quantity(open) == "0.5 shares")
        #expect(TradeCoverageText.status(open) == "Still open")

        let expired = try row(#"{"row":4,"account_id":"a","instrument":"X","side":"expired","units":1,"status":"counted","realised":-520.0,"option":{"ticker":"X","strike":150.5,"kind":"PUT","is_mini":true}}"#)
        #expect(TradeCoverageText.side(expired) == "Expired")
        #expect(TradeCoverageText.instrument(expired, locale: en) == "X $150.50 put (mini)")
        #expect(TradeCoverageText.quantity(expired) == "1 contract")

        // A row restated for a later split says so (H1b review).
        let split = try row(#"{"row":6,"account_id":"a","instrument":"NVDA","side":"bought","units":1000,"price":5.0,"status":"counted","split_factor":10.0}"#)
        #expect(TradeCoverageText.quantity(split) == "1,000 shares at $5.00, shown after a 10-for-1 split")
        #expect(TradeCoverageText.splitNote(1.5) == "shown after a 3-for-2 split")
        #expect(TradeCoverageText.splitNote(nil) == nil)

        // A transfer with no share count has no direction (H1b).
        let transfer = try row(#"{"row":5,"account_id":"a","instrument":"MSFT","side":"transfer","units":0,"status":"left_out","reason":"no_units"}"#)
        #expect("\(TradeCoverageText.side(transfer)) \(TradeCoverageText.instrument(transfer))" == "Transfer of MSFT")
        #expect(TradeCoverageText.quantity(transfer) == nil)
        #expect(TradeCoverageText.status(transfer) == "Left out: your broker sent no number of shares")
    }

    @Test("a row's account is named by Brokerage's name, or numbered in the list's order")
    func accountLabel() {
        let ids = ["acct-1", "acct-2", "acct-1"]
        #expect(TradeCoverageText.account("acct-1", among: ids, names: ["acct-1": "Schwab ···4821"]) == "Schwab ···4821")
        #expect(TradeCoverageText.account("acct-2", among: ids, names: [:]) == "Account 2")
    }

    @Test("a contract in Traded most is written in words, a stock as its symbol")
    func symbolWords() throws {
        let contract = try JSONDecoder().decode(TradedSymbol.self, from: Data(#"{"symbol":"AAPL260116C00150000","trades":1,"buys":1,"sells":1,"realised_pnl":10,"option":{"ticker":"AAPL260116C00150000","kind":"CALL","strike":150,"expiry":"2026-01-16","underlying":"AAPL","is_mini":false}}"#.utf8))
        #expect(TradeCoverageText.symbol(contract, locale: en) == "AAPL $150 call, Jan 16, 2026")
        let stock = try JSONDecoder().decode(TradedSymbol.self, from: Data(#"{"symbol":"NVDA","trades":1,"buys":1,"sells":1,"realised_pnl":10}"#.utf8))
        #expect(TradeCoverageText.symbol(stock) == "NVDA")
    }

    // MARK: The list's reads (R54) and states

    @Test("the list is read once per visit, with the dates the record was asked with, and sign-out clears it")
    func listReads() async throws {
        let (store, transport) = store(
            behavior: DemoTrading.reply(startDate: yearStart, today: today).body,
            trades: .json(status: 200, DemoTrading.tradesReply(startDate: yearStart, today: today).body)
        )
        await store.load(.year)
        await store.loadTrades(.year)
        await store.loadTrades(.year)
        let reads = transport.requests.filter { $0.operationID == tradesOp }
        #expect(reads.count == 1)
        #expect(reads.first?.path == "/api/snaptrade/trades?start_date=\(store.asked[.year]!.start)")
        #expect(store.trades[.year]?.list?.rows?.count == 90)

        let leftOut = TradeFilter.leftOut.rows(try #require(store.trades[.year]?.list))
        #expect(leftOut.count == 23 && leftOut.allSatisfy { $0.status == "left_out" })

        store.reset()
        #expect(store.trades.isEmpty)
    }

    @Test("the list is read only when opened: neither the screen nor Plans asks for it")
    func listOnlyOnTap() throws {
        let ui = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LivermoreUI/Plans")
        let screen = try String(contentsOf: ui.appendingPathComponent("YourTradingView.swift"), encoding: .utf8)
        let parts = screen.components(separatedBy: "struct TradeListView")
        #expect(parts.count == 2)
        #expect(!parts[0].contains("loadTrades"))
        #expect(parts[1].contains(".task { await store.loadTrades(range) }"))
        let tab = try String(contentsOf: ui.appendingPathComponent("PlansTab.swift"), encoding: .utf8)
        let plans = try String(contentsOf: ui.appendingPathComponent("PlansViews.swift"), encoding: .utf8)
        for source in [tab, plans] {
            for call in ["loadTrades", "loadFigures", ".load(", "loadTiming"] { #expect(!source.contains(call)) }
        }
    }

    @Test("each failure has its line and offers Try again", arguments: [
        (MockTransport.Reply.json(status: 502, #"{"detail":"x"}"#), "Your broker couldn't be read just now."),
        (.json(status: 429, #"{"detail":"Too many requests."}"#), "Your trading has been read too many times in the last hour. Try again later."),
    ])
    func listFailures(reply: MockTransport.Reply, line: String) async throws {
        let (store, _) = store(trades: reply)
        await store.loadTrades(.month)
        #expect(store.trades[.month]?.line == line)
        #expect(store.trades[.month]?.canRetry == true)
    }

    @Test("no sentence about coverage or a trade advises, scores or predicts")
    func noAdvice() async throws {
        let cov = try await record(yearStart).coverage
        var sentences = [TradeCoverageText.readCount(cov), TradeCoverageText.readTime(cov),
                         TradeCoverageText.tally(cov)].compactMap { $0 }
        sentences += TradeCoverageText.leftOut(cov)
        sentences += TradeCoverageText.reasons.values
        sentences += (try await list(yearStart).rows ?? []).map(TradeCoverageText.status)
        let banned = ["should", "you need", "try to", "consider", "recommend", "score", "predict", "will",
                      "expect", "better", "worse", "good", "bad", "beat", "outperform"]
        for text in sentences {
            for word in banned {
                #expect(text.lowercased().range(of: "\\b\(word)\\b", options: .regularExpression) == nil, "\"\(text)\" contains \"\(word)\"")
            }
        }
    }
}
