import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp G3b: the broker's own figures on "Your trading"
// (`GET /api/snaptrade/performance`, `GET /api/snaptrade/balance-history`).
// Fixtures are the sample account's, run through the generated client.

private let server = URL(string: "https://api.test")!
private let returnsOp = "snaptrade_performance_api_snaptrade_performance_get"
private let valuesOp = "snaptrade_balance_history_api_snaptrade_balance_history_get"
private let accountsOp = "snaptrade_accounts_api_snaptrade_accounts_get"
private let en = Locale(identifier: "en_US")
private let names = ["acct-1": "Sample Brokerage ···4821"]
private let pacific = TimeZone(identifier: "America/Los_Angeles")!

@MainActor
private func service(_ stubs: [String: MockTransport.Reply]) -> (BrokerageService, MockTransport) {
    let transport = MockTransport()
    for (op, reply) in stubs { transport.stub(op, reply) }
    return (BrokerageService(client: Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())), transport)
}

@MainActor
private func rates(_ json: String) async throws -> [BrokerReturnRate] {
    try await service([returnsOp: .json(status: 200, json)]).0.performance()
}

@MainActor
private func points(_ json: String) async throws -> [BrokerBalancePoint] {
    try await service([valuesOp: .json(status: 200, json)]).0.balanceHistory()
}

@MainActor
@Suite("Your trading: the broker's own figures (G3b)")
struct BrokerFiguresTests {
    @Test("every sample answer decodes through the generated client")
    func fixturesDecode() async throws {
        #expect(try await rates(DemoBrokerFigures.returns).count == 6)
        #expect(try await rates(DemoBrokerFigures.joined(DemoBrokerFigures.returns, DemoBrokerFigures.secondReturns)).count == 9)
        #expect(try await points(DemoBrokerFigures.values).count == 53)
        #expect(try await points(DemoBrokerFigures.joined(DemoBrokerFigures.values, DemoBrokerFigures.secondValues)).count == 106)
        #expect(try await rates("[]").isEmpty)
    }

    // MARK: Returns (R53, R56)

    @Test("returns are grouped by account, shortest period first, signed, with one as-of date")
    func returnsGrouped() async throws {
        let groups = BrokerFiguresText.returns(try await rates(DemoBrokerFigures.returns), names: names, locale: en, timeZone: pacific)
        #expect(groups.count == 1)
        let group = try #require(groups.first)
        #expect(group.account == "Sample Brokerage ···4821")
        #expect(group.asOf == "As of Dec 10, 2026.")
        #expect(group.rows.map(\.period) == ["1 day", "1 week", "1 month", "Year to date", "1 year", "All time"])
        #expect(group.rows.map(\.value) == ["-0.31%", "+1.12%", "-2.05%", "+9.87%", "+11.30%", "+18.42%"])
        #expect(group.rows.allSatisfy { $0.asOf == nil })
    }

    @Test("an account the names don't cover is numbered; mixed days go per row; unknown periods follow as sent")
    func returnsMixed() async throws {
        let all = try await rates(DemoBrokerFigures.joined(DemoBrokerFigures.returns, DemoBrokerFigures.secondReturns))
        let groups = BrokerFiguresText.returns(all, names: names, locale: en, timeZone: pacific)
        #expect(groups.map(\.account) == ["Sample Brokerage ···4821", "Account 2"])
        let second = groups[1]
        #expect(second.asOf == nil)
        #expect(second.rows.map(\.period) == ["1 month", "1 year", "3M"])
        #expect(second.rows.map(\.value) == ["Not given", "+4.20%", "0.00%"])
        #expect(second.rows.map(\.asOf) == ["as of Dec 10, 2026", "as of Dec 9, 2026", "as of Dec 9, 2026"])
        // Never one figure across accounts.
        #expect(groups.flatMap(\.rows).count == all.count)
    }

    @Test("no date from the broker is said once, not left blank")
    func returnsUndated() async throws {
        let undated = try await rates(#"[{"account_id":"acct-1","timeframe":"1Y","return_percent":3.0}]"#)
        let group = try #require(BrokerFiguresText.returns(undated, names: [:], locale: en).first)
        #expect(group.account == "Account 1")
        #expect(group.asOf == "Your broker gave no date for these figures.")
        #expect(group.rows.first?.asOf == nil)
    }

    @Test("a figure computed late in the evening prints the phone's day, not the next UTC day")
    func asOfInPhoneTimeZone() async throws {
        // 6:30 pm in California on Dec 10 is 02:30 UTC on Dec 11.
        let late = try await rates(#"[{"account_id":"acct-1","timeframe":"1Y","return_percent":3.0,"created_date":"2026-12-11T02:30:00Z"}]"#)
        #expect(BrokerFiguresText.returns(late, names: names, locale: en, timeZone: pacific).first?.asOf == "As of Dec 10, 2026.")
        #expect(BrokerFiguresText.returns(late, names: names, locale: en, timeZone: TimeZone(identifier: "UTC")!).first?.asOf == "As of Dec 11, 2026.")
        // Fractional seconds and an offset, as Python can send them.
        #expect(BrokerFiguresText.computedDay("2026-12-10T18:30:00.123456-08:00", locale: en, timeZone: pacific) == "Dec 10, 2026")
        // A date with no time is that day, wherever the phone is.
        #expect(BrokerFiguresText.computedDay("2026-12-10", locale: en, timeZone: TimeZone(identifier: "Asia/Tokyo")!) == "Dec 10, 2026")
    }

    // MARK: Account value

    @Test("one series per account, never summed, days without a value left out and counted")
    func values() async throws {
        let all = try await points(DemoBrokerFigures.joined(DemoBrokerFigures.values, DemoBrokerFigures.secondValues))
        let series = BrokerFiguresText.values(all, names: names, locale: en)
        #expect(series.map(\.account) == ["Sample Brokerage ···4821", "Account 2"])
        let first = series[0]
        #expect(first.points.count == 50)
        #expect(first.skipped == "3 days had no value from your broker.")
        #expect(first.currency == nil)
        #expect(first.dates == "Dec 11, 2025 to Dec 10, 2026.")
        #expect(first.points.map(\.date) == first.points.map(\.date).sorted())
        let last = try #require(all.last { $0.accountId == "acct-1" && $0.totalValue != nil }?.totalValue)
        #expect(first.latest == "\(MoneyText.plain(last)) on Dec 10, 2026")
        // Each point is the broker's own value for that account.
        let own = Set(all.filter { $0.accountId == "acct-1" }.compactMap(\.totalValue))
        #expect(first.points.allSatisfy { own.contains($0.value) })

        let second = series[1]
        #expect(second.currency == "Values in CAD.")
        #expect(second.skipped == nil)
        #expect(second.latest?.contains("CA$") == true)
    }

    @Test("a value the broker could not read is never drawn as zero")
    func nullIsNotZero() async throws {
        let rows = try await points(#"""
        [{"account_id":"a","date":"2026-12-01","total_value":100.0,"currency":"USD"},
         {"account_id":"a","date":"2026-12-02","total_value":null,"currency":"USD"},
         {"account_id":"a","date":"2026-12-03","total_value":0.0,"currency":"USD"}]
        """#)
        let series = try #require(BrokerFiguresText.values(rows, names: [:], locale: en).first)
        #expect(series.points.map(\.value) == [100.0, 0.0])
        #expect(series.skipped == "1 day had no value from your broker.")
    }

    // MARK: Reads (R54) and states (R55)

    @Test("each block is read once per visit, fails alone, retries on its own, and sign-out clears it")
    func readsAndStates() async throws {
        let transport = MockTransport()
        transport.stub(returnsOp, .json(status: 502, #"{"detail":"Couldn't read your performance."}"#))
        transport.stub(valuesOp, .json(status: 200, DemoBrokerFigures.values))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
        let store = session.tradingRecord
        #expect(store.returns == nil && store.values == nil)

        await store.loadReturns()
        await store.loadValues()
        await store.loadReturns()
        await store.loadValues()
        #expect(transport.requests.filter { $0.operationID == returnsOp }.count == 1)
        #expect(transport.requests.filter { $0.operationID == valuesOp }.count == 1)
        #expect(store.returns == .brokerUnreadable)
        #expect(store.returns?.line == "Your broker's return figures couldn't be read just now.")
        #expect(store.returns?.canRetry == true)
        #expect(store.values?.rows?.count == 53)

        transport.stub(returnsOp, .json(status: 200, DemoBrokerFigures.returns))
        await store.loadReturns(force: true)
        #expect(store.returns?.rows?.count == 6)
        #expect(transport.requests.filter { $0.operationID == valuesOp }.count == 1)

        session.signOut()
        #expect(store.returns == nil && store.values == nil && store.accountNames.isEmpty)
    }

    @Test("each failure and an empty answer has its own line", arguments: [
        (MockTransport.Reply.json(status: 200, "[]"), "Your broker reported no return figures.", "Your broker reported no account value history."),
        (.json(status: 502, #"{"detail":"x"}"#), "Your broker's return figures couldn't be read just now.", "Your broker's account values couldn't be read just now."),
        (.json(status: 503, #"{"detail":"Brokerage connections aren't available right now."}"#), "Your broker's return figures couldn't be read just now.", "Your broker's account values couldn't be read just now."),
        (.json(status: 429, #"{"detail":"Too many requests."}"#), "Your broker has been read too many times in the last hour. Try again later.", "Your broker has been read too many times in the last hour. Try again later."),
    ])
    func lines(reply: MockTransport.Reply, returnsLine: String, valuesLine: String) async throws {
        let transport = MockTransport()
        transport.stub(returnsOp, reply)
        transport.stub(valuesOp, reply)
        let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
        await session.tradingRecord.loadReturns()
        await session.tradingRecord.loadValues()
        #expect(session.tradingRecord.returns?.line == returnsLine)
        #expect(session.tradingRecord.values?.line == valuesLine)
    }

    @Test("accounts are named from the link when it has them, and read only when it has none")
    func naming() async throws {
        let transport = MockTransport()
        transport.stub(accountsOp, .json(status: 200, #"[{"id":"acct-9","name":"Individual","number":"55551234","institution_name":"Schwab"}]"#))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
        let known = try await service([accountsOp: .json(status: 200, #"[{"id":"acct-1","name":"Individual","number":"30014821","institution_name":"Sample Brokerage"}]"#)]).0.accounts()
        await session.tradingRecord.nameAccounts(known: known)
        #expect(session.tradingRecord.accountNames == ["acct-1": "Sample Brokerage ···4821"])
        #expect(!transport.requests.contains { $0.operationID == accountsOp })

        session.signOut()
        await session.tradingRecord.nameAccounts(known: [])
        #expect(session.tradingRecord.accountNames == ["acct-9": "Schwab ···1234"])
        await session.tradingRecord.nameAccounts(known: [])
        #expect(transport.requests.filter { $0.operationID == accountsOp }.count == 1)
    }

    @Test("the figures are labelled the broker's and say Livermore does not see deposits and withdrawals (R53)")
    func whose() {
        #expect(BrokerFiguresText.whose.contains("your broker's"))
        #expect(BrokerFiguresText.whose.contains("does not see your deposits and withdrawals"))
        #expect(BrokerFiguresText.whose.contains("no return of its own"))
    }

    @Test("Plans and its row never read the broker's figures; only the screen does")
    func plansReadsNothing() throws {
        let ui = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LivermoreUI/Plans")
        let screen = try String(contentsOf: ui.appendingPathComponent("YourTradingView.swift"), encoding: .utf8)
        let row = try #require(screen.components(separatedBy: "struct YourTradingRow").last?
            .components(separatedBy: "// MARK: - The screen").first)
        for call in ["loadReturns", "loadValues", "nameAccounts"] { #expect(!row.contains(call)) }
        let tab = try String(contentsOf: ui.appendingPathComponent("PlansTab.swift"), encoding: .utf8)
        #expect(!tab.contains("loadReturns") && !tab.contains("loadValues"))
    }

    @Test("no sentence in the block advises, scores or predicts")
    func noAdvice() async throws {
        var sentences = [BrokerFiguresText.whose]
        let all = try await rates(DemoBrokerFigures.joined(DemoBrokerFigures.returns, DemoBrokerFigures.secondReturns))
        sentences += BrokerFiguresText.returns(all, names: names, locale: en).compactMap(\.asOf)
        let values = try await points(DemoBrokerFigures.joined(DemoBrokerFigures.values, DemoBrokerFigures.secondValues))
        sentences += BrokerFiguresText.values(values, names: names, locale: en).flatMap { [$0.dates, $0.skipped, $0.currency].compactMap { $0 } }
        sentences += [BrokerReturnsState.noneReported, .brokerUnreadable, .tooManyReads].compactMap(\.line)
        sentences += [BrokerValuesState.noneReported, .brokerUnreadable, .tooManyReads].compactMap(\.line)
        let banned = ["should", "you need", "try to", "consider", "recommend", "score", "predict", "will",
                      "expect", "better", "worse", "good", "bad", "beat", "outperform"]
        for text in sentences {
            for word in banned {
                #expect(text.lowercased().range(of: "\\b\(word)\\b", options: .regularExpression) == nil, "\"\(text)\" contains \"\(word)\"")
            }
        }
    }
}
