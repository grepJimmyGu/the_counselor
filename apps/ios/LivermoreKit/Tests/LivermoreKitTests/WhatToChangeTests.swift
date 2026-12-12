import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp Slice H, H2b: "What to change" (R62), as settled with the planner on
// 2026-12-11. Three items at most, one per price; each material habit its own
// fact; dollars never added inside an item; one sentence for the step and no
// control; no stock chosen by Livermore.

private let server = URL(string: "https://api.test")!
private let behaviorOp = "snaptrade_behavior_api_snaptrade_behavior_get"
private let timingOp = "mirror_timing_api_mirror_timing_get"
private let en = Locale(identifier: "en_US")

/// 2026-12-11, noon UTC.
private let today = Date(timeIntervalSince1970: 1_796_990_400)
private let yearStart = TradingRange.year.startDate(from: today)
private let monthStart = TradingRange.month.startDate(from: today)

@MainActor
private func store(behavior: String, timing: MockTransport.Reply? = nil) -> (TradingRecordStore, MockTransport) {
    let transport = MockTransport()
    transport.stub(behaviorOp, .json(status: 200, behavior))
    if let timing { transport.stub(timingOp, timing) }
    let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
    return (TradingRecordStore(service: BrokerageService(client: client), today: { today }), transport)
}

private var yearBody: String { DemoTrading.reply(startDate: yearStart, today: today).body }
private var monthBody: String { DemoTrading.reply(startDate: monthStart, today: today).body }

@MainActor
@Suite("Your trading: what to change (H2b)")
struct WhatToChangeTests {
    @Test("the sample year: three items by price, each habit its own fact, ordered by the largest habit in each")
    func items() async throws {
        let (store, _) = store(behavior: yearBody, timing: .json(status: 200, DemoTrading.timing))
        await store.loadTiming()
        await store.load(.year)
        let items = store.whatToChange(.year, locale: en)
        #expect(items.map(\.price) == [.target, .giveUp, .entry])
        #expect(items.map(\.title) == ["Target", "Give-up price", "Entry price"])
        #expect(items[0].facts.map(\.key) == ["exit_gap", "giveback"])
        #expect(items[1].facts.map(\.key) == ["panic_exit"])
        // early_entry has 2 trades: not a habit, so not here (n >= 3).
        #expect(items[2].facts.map(\.key) == ["buy_fills"])

        let gap = items[0].facts[0]
        #expect(gap.title == "What you sold is worth more at the close of Dec 10, 2026 than you sold it for")
        #expect(gap.count == "34 of 39 sales")
        #expect(gap.dollars == "$2,140.55")
        #expect(gap.whatIf.hasPrefix("A what-if:"))
        #expect(gap.evidence == .sales)
        #expect(items[2].facts[0].count == "80 of 87 fills" && items[2].facts[0].evidence == .buys)
        // A timing habit's evidence is its own trades, never a stock picked to act on.
        #expect(items[0].facts[1].evidence == .timing(key: "giveback", symbols: ["NVDA", "AMD", "TSLA", "AAPL"]))
    }

    @Test("dollars inside an item are never added together")
    func notAdded() async throws {
        let (store, _) = store(behavior: yearBody, timing: .json(status: 200, DemoTrading.timing))
        await store.loadTiming()
        await store.load(.year)
        let target = try #require(store.whatToChange(.year).first)
        let sum = MoneyText.plain(2140.55 + 1840.5)
        let text = [target.title, target.step] + target.facts.flatMap { [$0.title, $0.count, $0.dollars, $0.whatIf, $0.dates ?? ""] }
        #expect(!text.contains { $0.contains(sum) })
        #expect(target.largest == 2140.55)
    }

    @Test("the step is one sentence naming the trade screen's field, with no stock in it")
    func steps() async throws {
        let (store, _) = store(behavior: yearBody, timing: .json(status: 200, DemoTrading.timing))
        await store.loadTiming()
        await store.load(.year)
        let steps = store.whatToChange(.year).map(\.step)
        #expect(steps == [
            "When you next consider a trade, the Target field is where the sale gets decided.",
            "When you next consider a trade, the Give up at field is where a sale after a fall gets decided.",
            "When you next consider a trade, the Enter at field is where the price you buy at gets decided.",
        ])
        for step in steps {
            for symbol in ["NVDA", "AMD", "TSLA", "AAPL", "MSFT", "PLTR"] { #expect(!step.contains(symbol)) }
        }
    }

    @Test("timing arriving late keeps the items on screen in place and adds new ones below")
    func lateTiming() async throws {
        let (late, _) = store(behavior: yearBody, timing: .json(status: 200, DemoTrading.timing))
        await late.load(.year)
        #expect(late.whatToChange(.year).map(\.price) == [.target, .entry])
        await late.loadTiming()
        // Give-up ($960.20) is larger than entry's largest ($201.10), but entry
        // was already on screen: it keeps its place, give-up goes below.
        #expect(late.whatToChange(.year).map(\.price) == [.target, .entry, .giveUp])
        #expect(late.whatToChange(.year)[1].facts.map(\.key) == ["buy_fills"])

        // Within the hour, with timing already read: by dollars from the first paint.
        let (early, _) = store(behavior: yearBody, timing: .json(status: 200, DemoTrading.timing))
        await early.loadTiming()
        await early.load(.year)
        #expect(early.whatToChange(.year).map(\.price) == [.target, .giveUp, .entry])
    }

    @Test("a timing habit needs three trades to be offered: two is not a habit")
    func timingFloor() throws {
        let record = try JSONDecoder().decode(TradingBehavior.self, from: Data(DemoTrading.none.utf8))
        let ask = TradingRange.year.asked(on: today)
        func timing(_ n: Int) throws -> TradingTimingView {
            try JSONDecoder().decode(TradingTimingView.self, from: Data(#"{"leaks":[{"key":"panic_exit","n":\#(n),"dollars":12.0,"trades":[]}],"setups":[],"outcomes":{}}"#.utf8))
        }
        #expect(WhatToChangeText.items(record: record, timing: try timing(2), asked: ask).isEmpty)
        let three = WhatToChangeText.items(record: record, timing: try timing(3), asked: ask)
        #expect(three.map(\.price) == [.giveUp] && three[0].facts.map(\.count) == ["3 trades"])
    }

    @Test("with nothing material, no item: the screen says so and what was measured")
    func nothingMaterial() async throws {
        let (store, _) = store(behavior: monthBody, timing: .json(status: 200, DemoTrading.timingNone))
        await store.loadTiming()
        await store.load(.month)
        #expect(store.whatToChange(.month).isEmpty)
        #expect(WhatToChangeText.nothingMaterial.contains("Measured:"))
        #expect(WhatToChangeText.nothingMaterialNoTiming.contains("couldn't be read"))
    }

    @Test("symbols as evidence read as a short list")
    func symbolList() {
        #expect(WhatToChangeText.symbols(["NVDA"]) == "NVDA")
        #expect(WhatToChangeText.symbols(["NVDA", "AMD", "TSLA"]) == "NVDA, AMD and TSLA")
        #expect(WhatToChangeText.symbols(["A", "B", "C", "D", "E"]) == "A, B, C and 2 more")
    }

    @Test("no sentence is advice, a score, a prediction or an outcome")
    func noAdvice() async throws {
        let (store, _) = store(behavior: yearBody, timing: .json(status: 200, DemoTrading.timing))
        await store.loadTiming()
        await store.load(.year)
        var sentences = [WhatToChangeText.nothingMaterial, WhatToChangeText.nothingMaterialNoTiming, WhatToChangeText.timingLoading]
        for item in store.whatToChange(.year) {
            sentences += [item.title, item.step] + item.facts.flatMap { [$0.title, $0.whatIf] }
        }
        let banned = ["should", "you need", "try to", "consider buying", "recommend", "score", "predict", "will",
                      "expect", "better", "worse", "good", "bad", "beat", "outperform", "would have",
                      "keep more", "to keep more of your gains", "you could"]
        for text in sentences {
            for word in banned {
                #expect(text.lowercased().range(of: "\\b\(word)\\b", options: .regularExpression) == nil, "\"\(text)\" contains \"\(word)\"")
            }
        }
    }
}
