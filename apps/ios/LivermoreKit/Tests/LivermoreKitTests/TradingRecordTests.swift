import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp G1: "Your trading", the user's own record read back from
// `GET /api/snaptrade/behavior`. The fixtures are the sample account's, run
// through the generated client so they cannot drift from the schema.

private let server = URL(string: "https://api.test")!
private let behaviorOp = "snaptrade_behavior_api_snaptrade_behavior_get"

/// 2026-12-11, noon UTC.
private let today = Date(timeIntervalSince1970: 1_796_990_400)
private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

@MainActor
private func store(_ reply: MockTransport.Reply) -> (TradingRecordStore, MockTransport) {
    let transport = MockTransport()
    transport.stub(behaviorOp, reply)
    let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
    return (TradingRecordStore(service: BrokerageService(client: client), today: { today }), transport)
}

@MainActor
private func decoded(_ json: String) async throws -> TradingBehavior {
    let (store, _) = store(.json(status: 200, json))
    await store.load(.year)
    return try #require(store.state(.year)?.record)
}

@MainActor
@Suite("Your trading (G1)")
struct TradingRecordTests {
    // MARK: Decoding and the request

    @Test("every sample fixture decodes through the generated client")
    func fixturesDecode() async throws {
        for json in [DemoTrading.year, DemoTrading.recent, DemoTrading.openOnly, DemoTrading.none] {
            let (store, _) = store(.json(status: 200, json))
            await store.load(.year)
            let state = try #require(store.state(.year))
            if case .failed(let message) = state { Issue.record("fixture failed to decode: \(message)") }
        }
        let year = try await decoded(DemoTrading.year)
        #expect(year.roundTrips == 31)
        #expect(year.realisedPnl == -1284.0)
        #expect(year.excluded == [["SMCI", "split_unreconciled"]])
        #expect(year.unmatchedSellSymbols == ["GOOGL", "META"])
        #expect(year.exitGap?.asOf == "2026-12-10")
        #expect(year.recoverable?.components == ["exit_gap", "fees", "execution"])
    }

    @Test("each range is sent as its start date, counted back from today")
    func rangeStartDates() async throws {
        #expect(TradingRange.year.startDate(from: today, calendar: utc) == "2025-12-11")
        #expect(TradingRange.sixMonths.startDate(from: today, calendar: utc) == "2026-06-11")
        #expect(TradingRange.month.startDate(from: today, calendar: utc) == "2026-11-11")
        #expect(TradingRange.picker == [.month, .sixMonths, .year])

        let (store, transport) = store(.json(status: 200, DemoTrading.year))
        await store.load(.year)
        let path = try #require(transport.requests.first?.path)
        #expect(path.hasPrefix("/api/snaptrade/behavior?start_date="))
        #expect(!path.contains("end_date"))
    }

    // MARK: R54 — reads nothing until asked, once per visit, cleared at sign-out

    @Test("nothing is read until the screen asks; a range is read once per visit; sign-out clears it")
    func readsOnlyWhenAsked() async throws {
        let transport = MockTransport()
        transport.stub(behaviorOp, .json(status: 200, DemoTrading.year))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
        #expect(session.tradingRecord.latest == nil)
        #expect(!transport.requests.contains { $0.operationID == behaviorOp })

        await session.tradingRecord.load(.year)
        await session.tradingRecord.load(.year)
        #expect(transport.requests.filter { $0.operationID == behaviorOp }.count == 1)
        let latest = try #require(session.tradingRecord.latest)
        #expect(latest.range == .year && latest.record.realisedPnl == -1284.0)

        await session.tradingRecord.load(.year, force: true)
        #expect(transport.requests.filter { $0.operationID == behaviorOp }.count == 2)

        session.signOut()
        #expect(session.tradingRecord.latest == nil)
        #expect(session.tradingRecord.state(.year) == nil)
    }

    @Test("Plans and its row never ask for the record; only the screen does")
    func plansReadsNothing() throws {
        let ui = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LivermoreUI/Plans")
        let tab = try String(contentsOf: ui.appendingPathComponent("PlansTab.swift"), encoding: .utf8)
        #expect(tab.contains("YourTradingRow()"))
        #expect(!tab.contains("tradingRecord"))
        let screen = try String(contentsOf: ui.appendingPathComponent("YourTradingView.swift"), encoding: .utf8)
        let row = try #require(screen.components(separatedBy: "struct YourTradingRow").last?
            .components(separatedBy: "// MARK: - The screen").first)
        #expect(!row.contains(".load("))
        #expect(!row.contains("refresh()"))
    }

    // MARK: R55 — every state its own line

    @Test("each state has its own plain line", arguments: [
        (MockTransport.Reply.json(status: 200, DemoTrading.none), "No trades in this range."),
        (.json(status: 200, DemoTrading.openOnly), "You bought in this range but haven't closed a position yet, so there is nothing to measure until you sell."),
        (.json(status: 502, #"{"detail":"Couldn't read your trading history."}"#), "Your broker couldn't be read just now."),
        (.json(status: 503, #"{"detail":"Brokerage connections aren't available right now."}"#), "Your broker couldn't be read just now."),
        (.json(status: 429, #"{"detail":"Too many requests."}"#), "Your trading has been read too many times in the last hour. Try again later."),
    ])
    func stateLines(reply: MockTransport.Reply, line: String) async throws {
        let (store, _) = store(reply)
        await store.load(.year)
        let state = try #require(store.state(.year))
        #expect(state.line == line)
    }

    @Test("the failures offer Try again, and a retry reads again")
    func retry() async throws {
        let (store, transport) = store(.json(status: 502, "{}"))
        await store.load(.year)
        #expect(store.state(.year) == .brokerUnreadable)
        #expect(store.state(.year)?.canRetry == true)
        transport.stub(behaviorOp, .json(status: 200, DemoTrading.year))
        await store.load(.year, force: true)
        #expect(store.state(.year)?.record != nil)
        #expect(store.state(.year)?.canRetry == false)
        // Neither "no trades" nor a record offers a retry.
        #expect(TradingRecordState.noTrades.canRetry == false)
    }

    @Test("a bought-but-not-closed range keeps its record, so what was left out still shows")
    func nothingClosedKeepsRecord() async throws {
        let (store, _) = store(.json(status: 200, DemoTrading.openOnly))
        await store.load(.month)
        guard case .nothingClosed(let record) = store.state(.month) else {
            Issue.record("expected nothingClosed"); return
        }
        #expect(TradingRecordText.leftOut(record).contains("3 lots are still open; gains and losses not yet taken aren't counted."))
    }

    @Test("an expired session signs out")
    func expired() async throws {
        let transport = MockTransport()
        transport.stub(behaviorOp, .json(status: 401, #"{"detail":"Invalid or expired session token."}"#))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
        await session.tradingRecord.load(.year)
        #expect(!session.isSignedIn)
    }

    // MARK: R47 — the win rate never alone

    @Test("the win rate always comes with the average win and loss, and the comparison when there is a ratio")
    func winRateNeverAlone() async throws {
        let year = try await decoded(DemoTrading.year)
        let block = try #require(TradingRecordText.winRate(year))
        #expect(block.rate == "58%")
        #expect(block.tally == "18 wins, 13 losses")
        #expect(block.averageWin == "+$412.18")
        #expect(block.averageLoss == "-$669.48")
        #expect(block.comparison == "Your average loss ($669.48) is 1.6× your average win ($412.18).")

        let recent = try await decoded(DemoTrading.recent)
        #expect(TradingRecordText.winRate(recent)?.comparison == "Your average win ($240.80) is 1.2× your average loss ($205.00).")
    }

    @Test("with no losses the block still names the average loss, and there is no comparison")
    func noLosses() async throws {
        let json = DemoTrading.recent
            .replacingOccurrences(of: #""avg_loss":205.0"#, with: #""avg_loss":null"#)
            .replacingOccurrences(of: #""win_loss_ratio":1.1746"#, with: #""win_loss_ratio":null"#)
        let record = try await decoded(json)
        let block = try #require(TradingRecordText.winRate(record))
        #expect(block.averageLoss == "no losing trades")
        #expect(block.comparison == nil)
    }

    // MARK: R48 — a pattern only when both sides exist; no advice

    @Test("winners and losers held shows only when holds_losers_longer is set")
    func heldOnlyWithBothSides() async throws {
        let year = try await decoded(DemoTrading.year)
        let held = try #require(TradingRecordText.held(year))
        #expect(held.winners == "8 days" && held.losers == "19 days")
        #expect(held.sentence == "On average you held losing trades longer than winning ones.")

        let json = DemoTrading.year.replacingOccurrences(of: #""holds_losers_longer":true"#, with: #""holds_losers_longer":null"#)
        #expect(TradingRecordText.held(try await decoded(json)) == nil)
    }

    @Test("no sentence on the screen advises, scores or predicts")
    func noAdvice() async throws {
        var sentences: [String] = []
        for json in [DemoTrading.year, DemoTrading.recent] {
            let record = try await decoded(json)
            sentences += TradingRecordText.leftOut(record)
            if let block = TradingRecordText.winRate(record) { sentences += [block.comparison ?? ""] }
            if let held = TradingRecordText.held(record) { sentences.append(held.sentence) }
        }
        let states: [TradingRecordState] = [.noTrades, .brokerUnreadable, .tooManyReads]
        sentences += states.compactMap(\.line)
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LivermoreUI/Plans/YourTradingView.swift"), encoding: .utf8)
        let literals = source.matches(of: /"([^"\\]|\\.)*"/).map { String($0.output.0) }
        let banned = ["should", "you need", "try to", "consider ", "recommend", "score", "predict", "will ",
                      "expect", "better", "worse", "good", "bad", "mistake"]
        for text in sentences + literals {
            for word in banned {
                #expect(!text.lowercased().contains(word), "\"\(text)\" contains \"\(word)\"")
            }
        }
    }

    // MARK: R49 — what was left out, every line

    @Test("what was left out names every part, whether or not it is zero")
    func leftOut() async throws {
        let year = try await decoded(DemoTrading.year)
        #expect(TradingRecordText.leftOut(year) == [
            "SMCI is left out of everything above: it split during this range and the buy and sell records don't line up, either as the broker reported them or adjusted for the split.",
            "Measured on 11 of 12 stocks you traded, matching each sale to the oldest shares bought in the same account.",
            "3 sales (GOOGL, META) closed a position opened before this range. There is no cost basis for them here, so they are left out of the profit and loss.",
            "5 lots are still open; gains and losses not yet taken aren't counted.",
            "1 stock split was accounted for so share counts line up. This changes no dollars.",
            "Fees are taken off: $41.20 paid in this range.",
        ])
        let recent = try await decoded(DemoTrading.recent)
        let lines = TradingRecordText.leftOut(recent)
        #expect(lines.count == 6)
        #expect(lines.first == "No stock is left out.")
        #expect(lines.contains("No stock splits needed accounting for."))
    }

    @Test("an unknown exclusion reason is shown as sent, not dropped")
    func unknownReason() {
        #expect(TradingRecordText.reason("broker_restated") == "broker_restated")
    }

    // MARK: R50 / R56 — dates and formatting

    @Test("the record names the range asked for and the trade dates returned")
    func dates() async throws {
        let year = try await decoded(DemoTrading.year)
        #expect(TradingRecordText.dates(year, range: .year, asked: "2025-12-11", locale: Locale(identifier: "en_US"))
            == "Last 12 months: Dec 11, 2025 to today. Trades found from Jan 5, 2026 to Dec 9, 2026.")
        #expect(TradingRecordText.hold(year)! == ("Median hold", "9 days"))
        #expect(TradingRecordText.days(0.4) == "same day")
        #expect(TradingRecordText.days(1) == "1 day")
    }

    @Test("made and lost the most lists each stock once, highest first")
    func byResult() async throws {
        let year = try await decoded(DemoTrading.year)
        #expect(TradingRecordText.byResult(year).map(\.symbol) == ["NVDA", "MSFT", "AAPL", "PLTR", "TSLA", "AMD"])
        #expect(MoneyText.signed(-1284) == "-$1,284.00")
        #expect(MoneyText.signed(412.18) == "+$412.18")
    }
}
