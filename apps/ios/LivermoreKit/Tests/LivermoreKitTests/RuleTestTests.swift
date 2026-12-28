import Foundation
import LivermoreAPI
@testable import LivermoreKit
import Testing

/// "Test a rule" (Slice K2): the four rules, the period, and every line the
/// result screen states.
@Suite("Test a rule (K2)")
struct RuleTestTests {
    let utc = RuleTest.utc

    func day(_ iso: String) -> Date { RuleTest.parse(iso)! }

    func json(_ strategy: StrategyJSON) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(strategy)) as! [String: Any]
    }

    @Test("each rule reads as its sentence and sends its engine type, rules and template")
    func strategies() throws {
        let period = day("2016-12-27")...day("2026-12-27")
        let cases: [(RuleTest.Rule, String, String, [[String: Int]])] = [
            (.standard(.aboveAverage), "Hold NVDA only while it is above its 200-day average", "moving_average_filter", [["lookback_days": 200]]),
            (.standard(.averageCross), "Hold NVDA only while its 50-day average is above its 200-day average", "moving_average_crossover", [["fast_window": 50, "slow_window": 200]]),
            (.standard(.rsi), "Buy NVDA when its 14-day RSI falls below 30; sell when it rises above 60", "rsi_mean_reversion", [["lookback_days": 14, "threshold": 30], ["lookback_days": 14, "threshold": 60]]),
            (.standard(.breakout), "Buy NVDA at a 60-day high; sell at a 20-day low", "breakout", [["entry_window": 60, "exit_window": 20]]),
        ]
        for (rule, sentence, type, rules) in cases {
            #expect(rule.sentence("NVDA") == sentence)
            let body = try json(RuleTest.strategy(rule: rule, symbol: "nvda", period: period))
            #expect(body["strategy_type"] as? String == type)
            #expect(body["universe"] as? [String] == ["NVDA"])
            #expect(body["initial_capital"] as? Double == 10_000)
            #expect(body["rebalance_frequency"] as? String == "daily")
            #expect(body["start_date"] as? String == "2016-12-27" && body["end_date"] as? String == "2026-12-27")
            // Costs are not sent: the engine applies its defaults (0.05% + 0.05%),
            // and the summary states the ones it used.
            #expect(body["transaction_cost_bps"] == nil && body["slippage_bps"] == nil)
            let sent = (body["rules"] as? [[String: Any]] ?? []).map { rule in
                rule.compactMapValues { ($0 as? NSNumber)?.intValue }
            }
            for (index, expected) in rules.enumerated() {
                for (key, value) in expected { #expect(sent[index][key] == value, "\(type) \(key)") }
            }
            // No stop-loss or take-profit: the engine accepts and ignores them.
            #expect((body["risk_management"] as? [String: Any])?["stop_loss_pct"] == nil
                    || (body["risk_management"] as? [String: Any])?["stop_loss_pct"] is NSNull)
        }
        #expect(Set(RuleTest.Kind.allCases.map(\.templateID)).count == 4)
    }

    @Test("two averages offer only a faster one below the slower")
    func averagesStayOrdered() {
        var rule = RuleTest.Rule.standard(.averageCross)
        rule.second = 100
        #expect(rule.firstChoices == [20, 50])
        rule.first = 100
        #expect(rule.secondChoices == [150, 200])
    }

    @Test("the period: ten years, or from as soon as the stock's history allows, or too little")
    func period() {
        let today = day("2026-12-27").addingTimeInterval(17 * 3600)   // noon in New York
        let rule = RuleTest.Rule.standard(.aboveAverage)
        let ten = RuleTest.period(rule: rule, firstStored: nil, today: today)
        #expect(ten?.lowerBound == day("2016-12-27") && ten?.upperBound == day("2026-12-27"))
        // 9:26 pm in New York (02:26 UTC) is already the 28th in UTC: the test
        // still ends on the 27th, the market's date.
        let evening = day("2026-12-28").addingTimeInterval(2 * 3600 + 26 * 60)
        #expect(RuleTest.period(rule: rule, firstStored: nil, today: evening)?.upperBound == day("2026-12-27"))
        // A stock listed in 2022: start after its 200-day warm-up (305 + 10 + 7 days).
        let young = RuleTest.period(rule: rule, firstStored: day("2022-03-01"), today: today)
        #expect(young?.lowerBound == utc.date(byAdding: .day, value: 322, to: day("2022-03-01")))
        // A few months of prices: too little for a 200-day rule.
        #expect(RuleTest.period(rule: rule, firstStored: day("2026-06-01"), today: today) == nil)
        // The same few months are enough for the RSI rule (14-day window).
        #expect(RuleTest.period(rule: .standard(.rsi), firstStored: day("2026-06-01"), today: today) != nil)
    }

    @Test("the company page's six years say only 'at least that old' near their edge")
    func firstStoredFromHistory() {
        let today = day("2026-12-27")
        #expect(RuleTest.firstStored(historyStart: day("2020-12-28"), yearsKept: 6, today: today) == nil)
        #expect(RuleTest.firstStored(historyStart: day("2023-04-03"), yearsKept: 6, today: today) == day("2023-04-03"))
        #expect(RuleTest.firstStored(historyStart: nil, yearsKept: 6, today: today) == nil)
    }

    @Test("the backend's refusal names the first stored day")
    func refusal() {
        let message = "Strategy requires data from 2016-06-01 for indicator warmup, but earliest cached date is 2018-05-02 (700 days short)."
        #expect(RuleTest.earliestFromRefusal(message) == day("2018-05-02"))
        #expect(RuleTest.earliestFromRefusal("Only 12 trading days cached for X.") == nil)
    }

    // MARK: The result

    static let base = """
    {"symbol":"NVDA","first_date":"2016-01-04","last_date":"2026-12-24","starting_value":10000,
     "rule":{"ending_value":2341269,"yearly_rate":0.6431,"largest_fall":-0.418,"largest_fall_peak_date":"2021-11-29","largest_fall_trough_date":"2022-06-16"},
     "held":{"ending_value":1803234,"yearly_rate":0.6052,"largest_fall":-0.663,"largest_fall_peak_date":"2021-11-29","largest_fall_trough_date":"2022-10-14"},
     "share_of_days_holding":0.71,
     "trades":{"finished":17,"gained":8,"lost":9,"median_return":-0.014,
               "best":{"entry_date":"2016-01-04","exit_date":"2018-10-24","return_pct":6.70},
               "worst":{"entry_date":"2020-02-03","exit_date":"2020-03-09","return_pct":-0.12}},
     "two_best":[{"entry_date":"2016-01-04","exit_date":"2018-10-24","return_pct":6.70},
                 {"entry_date":"2023-01-12","exit_date":"2025-01-27","return_pct":6.01}],
     "concentration":0.7313,
     "years":[{"year":2016,"rule":1.2,"held":2.2,"partial":false},{"year":2017,"rule":0.8,"held":0.8,"partial":false}],
     "years_trailed":1,"years_level":1,"in_stock_at_end":false,"in_stock_or_cash_since":"2026-11-18",
     "transaction_cost_bps":5,"slippage_bps":5,
     "held_costs_note":"The held line has no trading costs; the rule's line pays them on every trade.",
     "unavailable":{}}
    """

    func summary(_ text: String = base) throws -> BacktestSummary {
        try JSONDecoder().decode(BacktestSummary.self, from: Data(text.utf8))
    }

    @Test("the outcome as a fact, the table, and what sits behind it")
    func outcome() throws {
        let o = RuleTest.outcome(try summary())
        #expect(o.line == "$10,000 became $2.34M under the rule and $1.80M held, Jan 4, 2016 to Dec 24, 2026.")
        #expect(o.rows.map(\.label) == ["Ending value", "Yearly rate", "Largest fall", "Days in the stock"])
        #expect(o.rows[0].rule == "$2.34M" && o.rows[0].held == "$1.80M")
        #expect(o.rows[1].rule == "+64.3%" && o.rows[1].held == "+60.5%")
        #expect(o.rows[2].rule == "-41.8%" && o.rows[2].held == "-66.3%")
        #expect(o.rows[2].ruleDetail == "to Jun 16, 2022" && o.rows[2].heldDetail == "to Oct 14, 2022")
        #expect(o.rows[2].spoken == "Largest fall: rule -41.8% to Jun 16, 2022, held -66.3% to Oct 14, 2022")
        #expect(o.rows[3].rule == "71%" && o.rows[3].held == "100%")
        #expect(o.rows[0].spoken == "Ending value: rule $2.34M, held $1.80M")
        let behind = Dictionary(uniqueKeysWithValues: o.behind.map { ($0.label, $0.value) })
        #expect(behind["Trades"] == "17 finished: 8 gained, 9 lost")
        #expect(behind["The middle trade"] == "-1.4%")
        #expect(behind["From the two best trades"] == "73% of the rule's growth (+670.0% from Jan 4, 2016, +601.0% from Jan 12, 2023)")
        #expect(behind["Years the rule ended lower than holding"] == "Lower in 1 of 2 calendar years, about level in 1")
        #expect(behind["Now"] == "In cash since Nov 18, 2026")
        #expect(o.costs == "Each trade pays 0.05% in costs and 0.05% in slippage.")
        #expect(o.heldCosts.contains("no trading costs"))
        #expect(o.shortNote == nil)
    }

    @Test("a position still held at the end is said, and not counted as finished")
    func openPosition() throws {
        let text = Self.base.replacingOccurrences(of: "\"in_stock_at_end\":false", with: "\"in_stock_at_end\":true")
            .replacingOccurrences(of: "\"unavailable\":{}", with: "\"open_trade\":{\"entry_date\":\"2026-12-01\",\"return_so_far\":0.034},\"unavailable\":{}")
        let now = RuleTest.outcome(try summary(text)).behind.first { $0.label == "Now" }?.value
        #expect(now == "In NVDA since Dec 1, 2026, +3.4% so far (not counted as a finished trade)")
    }

    @Test("a rule that never trades, a short stretch, and no held line each say so")
    func degenerate() throws {
        let text = """
        {"symbol":"NEWCO","first_date":"2026-06-02","last_date":"2026-12-24","starting_value":10000,
         "rule":{"ending_value":10000,"yearly_rate":0.0,"largest_fall":0.0},
         "share_of_days_holding":0,"trades":{"finished":0,"gained":0,"lost":0},
         "in_stock_at_end":false,"in_stock_or_cash_since":"2026-06-02",
         "transaction_cost_bps":5,"slippage_bps":5,"held_costs_note":"x",
         "unavailable":{"held":"No held-throughout line for this test.","trades":"The rule finished no trade in this period."}}
        """
        let o = RuleTest.outcome(try summary(text))
        #expect(o.line == "$10,000 became $10,000 under the rule, Jun 2, 2026 to Dec 24, 2026.")
        #expect(o.rows.allSatisfy { $0.held == "—" })
        #expect(o.rows[2].rule == "None")
        #expect(o.behind.first?.value == "None finished in this period")
        #expect(!o.behind.contains { $0.label == "From the two best trades" || $0.label == "The middle trade" })
        #expect(o.shortNote == "Only 7 months of prices: too short a stretch to say much.")
        #expect(o.behind.last?.value == "In cash since Jun 2, 2026")
    }

    @Test("nothing the screen says promises, recommends or claims to beat anything")
    func plainWords() throws {
        let o = RuleTest.outcome(try summary())
        let text = ([RuleTest.note, o.line, o.costs, o.heldCosts] + o.rows.flatMap { [$0.label, $0.rule, $0.held] }
                    + o.behind.flatMap { [$0.label, $0.value] } + RuleTest.Kind.allCases.map(\.title)).joined(separator: " ").lowercased()
        for banned in ["bot", " win", "beat", "works", "recommend", "should", "guarantee", "will "] {
            #expect(!text.contains(banned), "\(banned)")
        }
        #expect(RuleTest.note.contains("Past prices only") && RuleTest.note.contains("taxes are not counted")
                && RuleTest.note.contains("held line has no trading costs") && RuleTest.note.contains("says nothing about what happens next"))
    }

    @Test("the demo sample decodes as a live answer would, with its summary")
    func demoSample() throws {
        let url = try #require(Bundle.module.url(forResource: "rule-test-nvda", withExtension: "json"))
        let result = try JSONDecoder().decode(BacktestResult.self, from: Data(contentsOf: url))
        let summary = try #require(result.summary)
        #expect(summary.symbol == "NVDA" && summary.trades.finished > 0)
        let points = RuleTest.points(result)
        #expect(!points.isEmpty && points.count <= 261 && points.allSatisfy { $0.held != nil })
        #expect(points.last?.date == RuleTest.parse(result.equityCurve.last!.date))
    }
}
