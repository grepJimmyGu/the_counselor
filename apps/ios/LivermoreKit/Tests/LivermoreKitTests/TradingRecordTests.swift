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

/// A clock the test moves.
private final class Clock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

@MainActor
@Suite("Your trading (G1)")
struct TradingRecordTests {
    // MARK: Decoding and the request

    @Test("every sample fixture decodes through the generated client")
    func fixturesDecode() async throws {
        for json in [DemoTrading.year, DemoTrading.recent, DemoTrading.openOnly, DemoTrading.salesOnly,
                     DemoTrading.mixed, DemoTrading.none] {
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
        #expect(latest.asked.range == .year && latest.record.realisedPnl == -1284.0)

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
        // Changed openly in Slice H (H2a): a sale is now matched against the
        // broker's whole history (R59), so a sale with no purchase was bought
        // before that history starts, not merely before the range.
        (.json(status: 200, DemoTrading.salesOnly), "You sold in this range, but the shares were bought before your broker's history starts, so there is no cost to measure the sales against."),
        (.json(status: 200, DemoTrading.mixed), "You bought in this range, and your sales in it were of shares bought before your broker's history starts, so no trade closed in this range has a cost to measure against."),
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
        let lines = TradingRecordText.leftOut(record).map(\.text)
        #expect(lines.contains("3 lots are still open; gains and losses not yet taken aren't counted."))
        // No sales: the sale line says so rather than claiming each had its purchase.
        #expect(lines.contains("No sales in this range."))
        #expect(!lines.contains("Every sale was matched to its purchase in your broker's history."))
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
            sentences += TradingRecordText.leftOut(record).map(\.text)
            if let block = TradingRecordText.winRate(record) { sentences += [block.comparison ?? ""] }
            if let held = TradingRecordText.held(record) { sentences.append(held.sentence) }
        }
        let states: [TradingRecordState] = [.noTrades, .brokerUnreadable, .tooManyReads]
        sentences += states.compactMap(\.line)
        // The page and the two blocks drawn in I2 and I3.
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var literals: [String] = []
        for file in ["YourTradingView.swift", "CeilingSection.swift", "TimingBlockSection.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent("Sources/LivermoreUI/Plans/\(file)"), encoding: .utf8)
            literals += source.matches(of: /"([^"\\]|\\.)*"/).map { String($0.output.0) }
        }
        // G2's sentences too: worth changing and timing.
        for json in [DemoTrading.year, DemoTrading.recent] {
            let record = try await decoded(json)
            if let c = WorthChangingText.ceiling(record) { sentences.append(c.sentence) }
            sentences += [WorthChangingText.noCeilingLine(record)].compactMap { $0 }
            sentences += (WorthChangingText.exits(record) ?? []) + (WorthChangingText.fills(record) ?? [])
        }
        let timing = try await decodeTiming(DemoTrading.timing)
        sentences += [TimingText.dates(timing), TimingText.coverage(timing), TimingText.notAdditive]
        // I3: the timing block's own words.
        sentences += Array(TimingBlock.outcomeTitles.values) + Array(TimingBlock.setupTests.values) + TimingBlock.setupColumns
        sentences += [TimingBlock.positionsKey, TimingBlock.positionsMeasured] + TimingBlock.LegendMark.allCases.map(TimingBlock.legendLabel)
        sentences += [ TimingBlock.sameDayWhy, TimingBlock.noPattern,
                      TimingBlock.outcomesNote, TimingBlock.setupsNote, CeilingBlock.byStockNote]
        sentences += ["premature_exit", "giveback", "chased", "other"].map(TimingBlock.whatIf)
        sentences += [TimingBlock.afterBuy(timing)?.spoken, TimingBlock.afterSell(timing)?.spoken,
                      TimingBlock.kept(timing)?.line].compactMap { $0 }
        sentences += [TimingText.againstYou(timing)?.note].compactMap { $0 }
        sentences += [TradingTimingState.brokerUnreadable, .tooManyReads].compactMap(\.line)
        // Whole words, so "an expectation" (the ceiling's required words) is
        // not read as "expect".
        let banned = ["should", "you need", "try to", "consider", "recommend", "score", "predict", "will",
                      "expect", "expects", "better", "worse", "good", "bad", "mistake"]
        for text in sentences + literals {
            for word in banned {
                let hit = text.lowercased().range(of: "\\b\(word)\\b", options: .regularExpression) != nil
                #expect(!hit, "\"\(text)\" contains \"\(word)\"")
            }
        }
    }

    // MARK: R49 — what was left out, every line

    @Test("what was left out names every part, whether or not it is zero")
    func leftOut() async throws {
        let year = try await decoded(DemoTrading.year)
        #expect(TradingRecordText.leftOut(year).map(\.text) == [
            // Changed openly in the H2a review: since #440 the split can be
            // anywhere in the history, not only in the range.
            "SMCI is left out of everything above: it had a stock split where the buy and sell records don't line up, with or without adjusting for the split.",
            "Measured on 11 of 12 stocks you traded, matching each sale to the oldest shares bought in the same account.",
            // Changed openly in Slice H (R59): matched against the whole history.
            "3 sales (GOOGL, META) sold shares bought before your broker's history starts. There is no cost basis for them, so they are left out of the profit and loss.",
            "5 lots are still open; gains and losses not yet taken aren't counted.",
            "1 stock split was accounted for so share counts line up. This changes no dollars.",
            "Fees are taken off: $41.20 paid in this range.",
        ])
        let recent = try await decoded(DemoTrading.recent)
        // Only the dropped stock is set apart, by a flag, not by its wording.
        #expect(TradingRecordText.leftOut(year).map(\.dropsAStock) == [true, false, false, false, false, false])
        let lines = TradingRecordText.leftOut(recent).map(\.text)
        #expect(TradingRecordText.leftOut(recent).allSatisfy { !$0.dropsAStock })
        #expect(lines.count == 6)
        // Sales, none of them without a purchase: the plain sentence.
        let matched = try await decoded(DemoTrading.recent
            .replacingOccurrences(of: #""unmatched_sells":1,"unmatched_sell_symbols":["MSFT"]"#,
                                  with: #""unmatched_sells":0,"unmatched_sell_symbols":[]"#))
        #expect(TradingRecordText.leftOut(matched).map(\.text).contains("Every sale was matched to its purchase in your broker's history."))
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
        let en = Locale(identifier: "en_US")
        let ask = TradingRange.year.asked(on: today, calendar: utc)
        #expect(ask == TradingAsk(range: .year, start: "2025-12-11", end: "2026-12-11"))
        #expect(TradingRecordText.dates(year, asked: ask, locale: en)
            == "Last 12 months: Dec 11, 2025 to Dec 11, 2026. Trades found from Jan 5, 2026 to Dec 9, 2026.")
        #expect(TradingRecordText.rowDates(year, asked: ask, locale: en)
            == "Dec 11, 2025 to Dec 11, 2026; trades Jan 5, 2026 to Dec 9, 2026")
        #expect(TradingRecordText.hold(year)! == ("Median hold", "9 days"))
        #expect(TradingRecordText.days(0.4) == "same day")
        #expect(TradingRecordText.days(1) == "1 day")
    }

    @Test("the dates printed are the ones sent, even when shown later from memory")
    func datesAreTheOnesSent() async throws {
        let clock = Clock(today)
        let transport = MockTransport()
        transport.stub(behaviorOp, .json(status: 200, DemoTrading.year))
        let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
        let store = TradingRecordStore(service: BrokerageService(client: client), today: { clock.now })
        await store.load(.year)
        let sent = try #require(transport.requests.first?.path)
        let asked = try #require(store.asked[.year])
        #expect(sent == "/api/snaptrade/behavior?start_date=\(asked.start)")
        // Midnight passes, and two days more: what is shown keeps its dates.
        clock.now = today.addingTimeInterval(2 * 86_400 + 43_200)
        #expect(store.asked[.year] == asked)
        #expect(store.latest?.asked == asked)
        // A new read asks with the new dates.
        await store.load(.year, force: true)
        #expect(store.asked[.year] != asked)
        #expect(transport.requests.last?.path == "/api/snaptrade/behavior?start_date=\(store.asked[.year]!.start)")
    }

    @Test("sales only, or buys with earlier sales, keep their record but give the Plans row no figure")
    func nothingClosedStates() async throws {
        let (sales, _) = store(.json(status: 200, DemoTrading.salesOnly))
        await sales.load(.month)
        guard case .earlierSalesOnly(let record) = sales.state(.month) else {
            Issue.record("expected earlierSalesOnly"); return
        }
        #expect(TradingRecordText.leftOut(record).map(\.text)
            .contains("3 sales (AAPL, MSFT) sold shares bought before your broker's history starts. There is no cost basis for them, so they are left out of the profit and loss."))
        #expect(sales.latest == nil)

        let (mixed, _) = store(.json(status: 200, DemoTrading.mixed))
        await mixed.load(.month)
        guard case .nothingClosed = mixed.state(.month) else { Issue.record("expected nothingClosed"); return }
        #expect(mixed.latest == nil)
    }

    @Test("made and lost the most lists each stock once, highest first")
    func byResult() async throws {
        let year = try await decoded(DemoTrading.year)
        #expect(TradingRecordText.byResult(year).map(\.symbol) == ["NVDA", "MSFT", "AAPL", "PLTR", "TSLA", "AMD"])
        #expect(MoneyText.signed(-1284) == "-$1,284.00")
        #expect(MoneyText.signed(412.18) == "+$412.18")
    }
}
