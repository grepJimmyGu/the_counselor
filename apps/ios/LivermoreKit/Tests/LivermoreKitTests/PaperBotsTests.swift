import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Slice K3b: a rule from the rule test run forward as a paper bot with
// made-up money. The mapping to the server's request, every state a bot can
// be in, the fact line, the trade row with and without the next open, the
// server's refusals as it wrote them, and the sample account's cases.

private let server = URL(string: "https://api.test")!

private enum Op {
    static let list = "list_bots_api_paper_bots_get"
    static let deploy = "deploy_bot_api_paper_bots_post"
    static let detail = "bot_detail_api_paper_bots__bot_id__get"
    static let seen = "mark_seen_api_paper_bots__bot_id__seen_post"
}

@MainActor
private func session() -> (AppSession, MockTransport) {
    let transport = MockTransport()
    let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
    return (session, transport)
}

private func json(_ body: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
}

/// A bot as the server sends it.
private func summaryJSON(id: String = "b1", status: String = "running", reason: String? = nil,
                         last: String? = "2027-01-15", waiting: String? = nil, unseen: Int = 0) -> String {
    let lastValue = last.map { "\"\($0)\"" } ?? "null"
    let waitingValue = waiting.map { "\"\($0)\"" } ?? "null"
    let reasonValue = reason.map { "\"\($0)\"" } ?? "null"
    return #"""
    {"id":"\#(id)","symbol":"NVDA","rule":"moving_average_filter","params":{"window":50},
     "rule_in_words":"Hold NVDA while its close is above its 50-day average; otherwise hold cash.",
     "status":"\#(status)","reason":\#(reasonValue),"starting_cash":10000.0,"first_session":"2026-12-28",
     "last_judged_session":\#(lastValue),"value":10412.0,"change":0.0412,"holding":"in","unseen_fills":\#(unseen),
     "created_at":"2026-12-27T22:00:00","held_value":10650.0,"held_change":0.065,"waiting_on":\#(waitingValue)}
    """#
}

private func decode<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(text.utf8))
}

private func fill(side: String = "buy", nextOpen: Double? = 142.10) throws -> PaperBotFill {
    let open = nextOpen.map { "\($0)" } ?? "null"
    return try decode(PaperBotFill.self, #"""
    {"session_date":"2026-12-29","side":"\#(side)","shares":21.53,"price":141.83,"cost":3.05,
     "cash_after":0.0,"shares_after":21.53,"next_open":\#(open),"seen":false}
    """#)
}

@Suite("Paper bots (K3b)")
@MainActor
struct PaperBotsTests {

    // MARK: The mapping

    @Test("each tested rule maps to the server's names; RSI's window stays 14")
    func mapping() {
        #expect(PaperBotDraft.params(.standard(.aboveAverage)) == ["window": 200])
        #expect(PaperBotDraft.params(.standard(.averageCross)) == ["fast_window": 50, "slow_window": 200])
        #expect(PaperBotDraft.params(.standard(.rsi)) == ["window": 14, "buy_below": 30, "sell_above": 60])
        #expect(PaperBotDraft.params(.standard(.breakout)) == ["entry_window": 60, "exit_window": 20])
        var rule = RuleTest.Rule.standard(.averageCross)
        rule.first = 20; rule.second = 100
        let body = PaperBotDraft.body(rule: rule, symbol: "nvda", startingCash: 25_000)
        #expect(body.rule == "moving_average_crossover" && body.symbol == "NVDA" && body.startingCash == 25_000)
        #expect(body.params?.additionalProperties == ["fast_window": 20, "slow_window": 100])
    }

    @Test("every value a rule test slot can hold is within the server's ranges")
    func slotsWithinRanges() {
        #expect(RuleTest.Choices.average.allSatisfy { (5...400).contains($0) })
        #expect(RuleTest.Choices.rsiBuyBelow.allSatisfy { (5...50).contains($0) })
        #expect(RuleTest.Choices.rsiSellAbove.allSatisfy { (50...95).contains($0) })
        #expect((RuleTest.Choices.highWindow + RuleTest.Choices.lowWindow).allSatisfy { (5...250).contains($0) })
    }

    @Test("the starting amount is $1,000 to $1,000,000, typed with or without commas")
    func startingCash() {
        #expect(PaperBotDraft.startingCash("10,000") == 10_000)
        #expect(PaperBotDraft.startingCash("$1,000,000") == 1_000_000)
        #expect(PaperBotDraft.startingCash("999") == nil)
        #expect(PaperBotDraft.startingCash("1000001") == nil)
        #expect(PaperBotDraft.startingCash("") == nil)
    }

    @Test("deploying sends the mapped rule and returns the bot with its first close")
    func deploySends() async throws {
        let (session, transport) = session()
        transport.stub(Op.deploy, .json(status: 201, summaryJSON(last: nil)))
        let bot = try await session.paperBots.deploy(rule: .standard(.rsi), symbol: "nvda", startingCash: 10_000)
        let sent = json(try #require(transport.requests.first { $0.operationID == Op.deploy }).body)
        #expect(sent["rule"] as? String == "rsi_mean_reversion" && sent["symbol"] as? String == "NVDA")
        #expect((sent["params"] as? [String: Double])?["window"] == 14)
        #expect(PaperBotText.state(bot) == "It first judges at the close on Mon, Dec 28, 2026.")
        #expect(session.paperBots.bots.map(\.id) == ["b1"])
    }

    // MARK: Refusals, as the server wrote them

    @Test("the limit reached reads the server's 402 text")
    func limitReached() async {
        let (session, transport) = session()
        transport.stub(Op.deploy, .json(status: 402, #"{"detail":{"error":"upgrade_required","entitlement":{"code":"paper_bots_limit_reached","detail":"You have 3 running bots, the most allowed. Stop one to deploy another."}}}"#))
        await #expect(throws: APIFailure.upgradeRequired("You have 3 running bots, the most allowed. Stop one to deploy another.")) {
            try await session.paperBots.deploy(rule: .standard(.aboveAverage), symbol: "NVDA", startingCash: 10_000)
        }
    }

    @Test("switched off reads the server's 503 text")
    func switchedOff() async {
        let (session, transport) = session()
        transport.stub(Op.deploy, .json(status: 503, #"{"detail":"Paper bots are switched off."}"#))
        await #expect(throws: APIFailure.turnedOff("Paper bots are switched off.")) {
            try await session.paperBots.deploy(rule: .standard(.aboveAverage), symbol: "NVDA", startingCash: 10_000)
        }
    }

    @Test("no network is the app's network message, and the list keeps what it had")
    func noNetwork() async {
        let (session, transport) = session()
        transport.stub(Op.deploy, .failure)
        await #expect(throws: APIFailure.network) {
            try await session.paperBots.deploy(rule: .standard(.aboveAverage), symbol: "NVDA", startingCash: 10_000)
        }
        #expect(session.paperBots.bots.isEmpty)
        await session.paperBots.refresh()          // list not stubbed: no network
        #expect(session.paperBots.failure == .network)
    }

    // MARK: States

    @Test("each state reads truthfully")
    func states() throws {
        func state(_ text: String) throws -> String? { PaperBotText.state(try decode(PaperBotSummary.self, text)) }
        #expect(try state(summaryJSON(last: nil)) == "It first judges at the close on Mon, Dec 28, 2026.")
        #expect(try state(summaryJSON(last: nil, waiting: "2026-12-28"))
                == "Waiting on the closing price of Mon, Dec 28, 2026; it is judged once that price arrives.")
        #expect(try state(summaryJSON(waiting: "2027-01-19"))
                == "Waiting on the closing price of Tue, Jan 19, 2027; it is judged once that price arrives.")
        #expect(try state(summaryJSON(status: "paused", reason: "No prices for NVDA since 2026-12-08; the bot judges nothing until they return."))
                == "No prices for NVDA since 2026-12-08; the bot judges nothing until they return.")
        #expect(try state(summaryJSON(status: "stopped")) == "Stopped. Its record is kept; it judges no more.")
        #expect(try state(summaryJSON()) == nil)    // judged through the last close
    }

    // MARK: The fact line and the trade row

    @Test("the fact line states the start, the value at the last close, and the held value")
    func factLine() async throws {
        let detail = try await AppSession.demo().paperBots.detail("sample-bot-nvda")
        let last = try #require(detail.days.last)
        #expect(PaperBotText.factLine(detail)
                == "$10,000 on Nov 2, 2026 is \(PaperBotText.money(last.value)) at the close on Dec 24, 2026; held, it would be \(PaperBotText.money(last.heldValue)).")
        let notYet = try decode(PaperBotDetail.self, #"{"id":"b","symbol":"NVDA","rule":"breakout","params":{},"rule_in_words":"x","status":"running","starting_cash":10000,"first_session":"2026-12-28","value":10000,"change":0,"holding":"out","unseen_fills":0,"created_at":"2026-12-27T22:00:00","days":[],"fills":[],"costs_paid":0,"fill_basis":"x"}"#)
        #expect(PaperBotText.factLine(notYet) == nil)
    }

    @Test("a trade row: the closing price used and the cost, and the next day's open once known")
    func tradeRow() throws {
        let bought = try fill()
        #expect(PaperBotText.fillLine(bought) == "Dec 29, 2026 · Bought 21.53 shares at $141.83, the closing price · cost $3.05")
        #expect(PaperBotText.nextOpenLine(bought)
                == "Next day's open $142.10: that order would have cost $3,059.41, against $3,053.60 at the close.")
        let sold = try fill(side: "sell")
        #expect(PaperBotText.fillLine(sold).contains("Sold 21.53 shares"))
        #expect(PaperBotText.nextOpenLine(sold).contains("would have brought $3,059.41"))
        #expect(PaperBotText.nextOpenLine(try fill(nextOpen: nil)) == "Next day's open: not known yet.")
    }

    @Test("no word of promise or result in what the app writes")
    func words() async throws {
        let detail = try await AppSession.demo().paperBots.detail("sample-bot-nvda")
        var text = PaperBotText.deployFacts(symbol: "NVDA") + [PaperBotText.note, PaperBotText.sectionTitle]
        text += detail.fills.map(PaperBotText.fillLine) + detail.fills.map(PaperBotText.nextOpenLine)
        text.append(PaperBotText.factLine(detail) ?? "")
        let banned = ["profit", "earn", " win", "beat", "works", "will "]
        for line in text { for word in banned { #expect(!line.lowercased().contains(word), "\(word) in: \(line)") } }
        #expect(PaperBotText.sectionTitle == "Paper bots · made-up money")
        #expect(PaperBotText.note.contains("Made-up money") && PaperBotText.note.contains("not advice"))
    }

    // MARK: Seen, and never on the Plans badge

    @Test("opening a bot marks its trades seen; unseen trades never reach the Plans badge")
    func seenAndBadge() async throws {
        let (session, transport) = session()
        transport.stub(Op.list, .json(status: 200, #"{"bots":[\#(summaryJSON(unseen: 2))],"unseen_fills":2,"running":1,"max_running":3}"#))
        transport.stub(Op.seen, .json(status: 204, ""))
        transport.stub("list_trades_api_trades_get", .json(status: 200, "[]"))
        transport.stub("reminder_status_api_trades_reminders_get", .json(status: 500, "{}"))
        await session.paperBots.refresh()
        await session.plans.refresh()
        #expect(session.paperBots.bots.first?.unseenFills == 2)
        #expect(session.actionsBadge == 0)
        await session.paperBots.markSeen("b1")
        #expect(session.paperBots.bots.first?.unseenFills == 0)
        #expect(transport.requests.contains { $0.operationID == Op.seen && $0.path.hasSuffix("/api/paper-bots/b1/seen") })
    }

    // MARK: The sample account

    @Test("the sample account: one bot with five trades, the last unseen")
    func demoDefault() async throws {
        let session = AppSession.demo()
        await session.paperBots.refresh()
        let bot = try #require(session.paperBots.bots.first)
        #expect(session.paperBots.bots.count == 1 && bot.unseenFills == 1 && bot.status == .running)
        let detail = try await session.paperBots.detail(bot.id)
        #expect(detail.fills.count == 5 && detail.fills.filter { !$0.seen }.count == 1)
        #expect(detail.fills.last?.nextOpen != nil || detail.fills.dropLast().allSatisfy { $0.nextOpen != nil })
        #expect(detail.comparison != nil)
    }

    @Test("the sample account's other cases: none, not yet judged, paused, switched off")
    func demoCases() {
        #expect((DemoPaperBots(arguments: ["-demoPaperBotsNone"]).list["bots"] as? [Any])?.isEmpty == true)
        let new = (DemoPaperBots(arguments: ["-demoPaperBotNew"]).list["bots"] as? [[String: Any]])?.first
        #expect(new?["last_judged_session"] is NSNull && new?["first_session"] as? String == "2026-12-28")
        let paused = (DemoPaperBots(arguments: ["-demoPaperBotPaused"]).list["bots"] as? [[String: Any]])?.first
        #expect(paused?["status"] as? String == "paused" && (paused?["reason"] as? String)?.contains("No prices") == true)
        let (status, body) = DemoPaperBots(arguments: ["-demoPaperBotsOff"]).deploy(["symbol": "NVDA"])
        #expect(status == 503 && body["detail"] as? String == "Paper bots are switched off.")
        let full = DemoPaperBots(arguments: [])
        _ = full.deploy(["symbol": "AAPL"]); _ = full.deploy(["symbol": "MSFT"])
        let (limited, refusal) = full.deploy(["symbol": "AMD"])
        #expect(limited == 402 && (refusal["detail"] as? [String: Any]) != nil)
    }
}
