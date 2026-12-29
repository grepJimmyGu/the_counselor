import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Slice L5 on the phone: the classic-rules table's words, which rows open the
// rule test and on what rule, and how often the route is called. The JSON is
// shaped like the route's answer; its figures are made up for the test.

private let server = URL(string: "https://api.test")!
private let op = "classic_rules_api_classic_rules_post"

private func row(_ id: String, template: String? = nil, rules: String = "[]", bot: Bool = false,
                 status: String = "ran", against: String = "below") -> String {
    let figures = status == "ran"
        ? #""ending_value":23410.4,"held_ending_value":41200.0,"largest_fall":-0.341,"held_largest_fall":-0.66,"trades":18,"share_of_days_in_stock":0.62,"against_holding":"\#(against)","#
        : #""reason":"The rule needs 200 days of prices before it starts.","#
    let tmpl = template.map { #""template":"\#($0)","# } ?? ""
    return #"{"id":"\#(id)","name":"Rule \#(id)","sentence":"Hold NVDA while …","source":"Author, Year","checked":"Read the paper","status":"\#(status)",\#(figures)"paper_bot":\#(bot),"rule_test":{\#(tmpl)"strategy_type":"x","rules":\#(rules)}}"#
}

private func viewJSON(_ status: String = "ready", rows: [String]) -> String {
    #"{"symbol":"NVDA","session_date":"2026-12-24","status":"\#(status)","count_line":"5 published rules on NVDA, Dec 23, 2016 to Dec 24, 2026: 1 ended above holding, 4 below.","first_date":"2016-12-23","last_date":"2026-12-24","starting_value":10000,"transaction_cost_bps":5,"slippage_bps":5,"rows":[\#(rows.joined(separator: ","))]}"#
}

private func decode(_ json: String) throws -> ClassicRulesView {
    try JSONDecoder().decode(ClassicRulesView.self, from: Data(json.utf8))
}

@MainActor
@Suite("Classic rules (L5 on the phone)")
struct ClassicRulesTests {
    @Test("the period and the starting money once; every figure beside holding's")
    func words() throws {
        let view = try decode(viewJSON(rows: [row("a")]))
        // The period is in the count line; the line under it is the money only.
        #expect(ClassicRulesText.starting(view) == "Starting with $10,000 in each.")
        let period = try #require(ClassicRulesText.period(view))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        #expect(utc.dateComponents([.year, .month, .day], from: period.lowerBound) == DateComponents(year: 2016, month: 12, day: 23))
        #expect(utc.dateComponents([.year, .month, .day], from: period.upperBound) == DateComponents(year: 2026, month: 12, day: 24))
        #expect(ClassicRulesText.costs(view)?.hasPrefix("Costs: 5 basis points a trade, and 5 of slippage.") == true)
        let r = try #require(view.rows?.first)
        #expect(ClassicRulesText.ending(r) == "$23,410 · holding: $41,200")
        #expect(ClassicRulesText.fall(r) == "−34% · holding: −66%")
        #expect(ClassicRulesText.activity(r) == "18 trades · in the stock 62% of days")
        #expect(ClassicRulesText.against(r) == "Ended below holding")
    }

    @Test("a row that could not run has no figures, only its reason")
    func couldNotRun() throws {
        let r = try #require(try decode(viewJSON(rows: [row("x", status: "could_not_run")])).rows?.first)
        #expect(r.status == .couldNotRun && r.reason?.contains("200 days") == true)
        #expect(ClassicRulesText.ending(r) == nil && ClassicRulesText.fall(r) == nil && ClassicRulesText.against(r) == nil)
    }

    @Test("the rows keep the server's order, losers included; nothing is ranked")
    func order() throws {
        let view = try decode(viewJSON(rows: [row("c", against: "below"), row("a", against: "above"), row("b", against: "level")]))
        #expect(view.rows?.map(\.id) == ["c", "a", "b"])
    }

    @Test("a row naming one of the rule test's templates opens it on that rule with its numbers; the others do not")
    func ruleTestMapping() throws {
        let view = try decode(viewJSON(rows: [
            row("bll", template: "k2-above-average", rules: #"[{"lookback_days":150}]"#, bot: true),
            row("cross", template: "k2-average-cross", rules: #"[{"fast_window":50,"slow_window":200}]"#, bot: true),
            row("macd"),
        ]))
        let rows = try #require(view.rows)
        #expect(ClassicRulesText.ruleTest(rows[0]) == RuleTest.Rule(kind: .aboveAverage, first: 150, second: 0))
        #expect(ClassicRulesText.ruleTest(rows[1]) == RuleTest.Rule(kind: .averageCross, first: 50, second: 200))
        #expect(ClassicRulesText.ruleTest(rows[2]) == nil)
    }

    @Test("a ready table is kept for the session; a 'not run' one is asked again")
    func store() async {
        let transport = MockTransport()
        transport.stub(op, .json(status: 200, viewJSON(rows: [row("a")])))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(), transport: transport)
        _ = try? await session.classicRules.table("nvda")
        _ = try? await session.classicRules.table("NVDA")
        #expect(transport.requests.filter { $0.operationID == op }.count == 1)

        let signedOut = MockTransport()
        signedOut.stub(op, .json(status: 200, #"{"symbol":"NVDA","session_date":"2026-12-24","status":"not_run","message":"Sign in to run the rules on NVDA.","rows":[]}"#))
        let other = AppSession(serverURL: server, store: InMemorySessionStore(), transport: signedOut)
        let first = try? await other.classicRules.table("NVDA")
        _ = try? await other.classicRules.table("NVDA")
        #expect(first?.status == .notRun && first?.message == "Sign in to run the rules on NVDA.")
        #expect(signedOut.requests.filter { $0.operationID == op }.count == 2)
    }

    // MARK: Periods (Slice M2b)

    @Test("the request carries the chosen period; nil leaves the server's default; tables are kept per period")
    func periodRequest() async throws {
        let transport = MockTransport()
        transport.stub(op, .json(status: 200, viewJSON(rows: [row("a")])))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(), transport: transport)
        _ = try? await session.classicRules.table("NVDA")
        _ = try? await session.classicRules.table("NVDA", period: "3y")
        _ = try? await session.classicRules.table("NVDA", period: "3y")
        let bodies = transport.requests.filter { $0.operationID == op }
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.body.utf8)) as? [String: Any] }
        #expect(bodies.count == 2)
        #expect(bodies[0]["period"] == nil && bodies[1]["period"] as? String == "3y")
    }

    @Test("the offered periods in the server's order, the table's own, and a row with no trade")
    func periodsAndNoTrade() throws {
        let noTrade = #"{"id":"cross","name":"Golden cross","sentence":"…","source":"s","checked":"c","status":"ran","ending_value":10000,"held_ending_value":12000,"no_trade":true,"note":"No trade in this period.","paper_bot":true,"rule_test":{"strategy_type":"x","rules":[]}}"#
        let json = viewJSON(rows: [row("a"), noTrade])
            .replacingOccurrences(of: #""status":"ready","#, with: #""status":"ready","period":"18m","periods":[{"id":"6m","label":"6 months"},{"id":"1y","label":"1 year"},{"id":"18m","label":"18 months"},{"id":"10y","label":"10 years"}],"note":"Stored prices start later, so the table starts on Mar 2, 2026.","#)
        let view = try decode(json)
        #expect(ClassicRulesText.offered(view).map(\.id) == ["6m", "1y", "18m", "10y"])
        #expect(ClassicRulesText.periodID(view) == "18m")
        // A table from before M2a has no period: it ran ten years.
        #expect(ClassicRulesText.periodID(try decode(viewJSON(rows: [row("a")]))) == "10y")
        #expect(view.note?.hasPrefix("Stored prices start later") == true)
        let r = try #require(view.rows?.last)
        #expect(r.noTrade == true && ClassicRulesText.ending(r) == nil && ClassicRulesText.against(r) == nil)
        #expect(r.note == "No trade in this period.")
    }

    @Test("REGRESSION: a period this build does not know still decodes, and can be asked for")
    func unknownPeriod() async throws {
        // `period` and `periods[].id` were closed enums: a period added on the
        // server later would have failed the whole table on older builds.
        let json = viewJSON(rows: [row("a")])
            .replacingOccurrences(of: #""status":"ready","#, with: #""status":"ready","period":"2y","periods":[{"id":"18m","label":"18 months"},{"id":"2y","label":"2 years"}],"#)
        let view = try decode(json)
        #expect(ClassicRulesText.periodID(view) == "2y" && ClassicRulesText.offered(view).map(\.id) == ["18m", "2y"])
        let transport = MockTransport()
        transport.stub(op, .json(status: 200, json))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(), transport: transport)
        _ = try await session.classicRules.table("NVDA", period: "2y")
        let body = try #require(transport.requests.last.flatMap { try? JSONSerialization.jsonObject(with: Data($0.body.utf8)) as? [String: Any] })
        #expect(body["period"] as? String == "2y")
    }

    @Test("the rule test's periods mirror the server's, 18 months first by default; months back from the market's date")
    func ruleTestPeriods() {
        #expect(RulePeriod.all.map(\.id) == ["6m", "1y", "18m", "3y", "5y", "10y"])
        #expect(RulePeriod.standard.months == 18)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let noon = utc.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 17))!
        let range = RuleTest.period(rule: .standard(.rsi), firstStored: nil, today: noon, months: 18)
        #expect(range.map { utc.dateComponents([.year, .month, .day], from: $0.lowerBound) } == DateComponents(year: 2025, month: 6, day: 24))
    }

    @Test("no word in the table's own lines ranks or recommends")
    func noRankingWords() throws {
        let view = try decode(viewJSON(rows: [row("a", against: "above")]))
        let r = try #require(view.rows?.first)
        let lines = [ClassicRulesText.starting(view), ClassicRulesText.costs(view), ClassicRulesText.ending(r),
                     ClassicRulesText.fall(r), ClassicRulesText.activity(r), ClassicRulesText.against(r)]
            .compactMap { $0 }.joined(separator: " ").lowercased()
        for word in ["best", "winner", "top", "recommend", "should", "buy now"] {
            #expect(!lines.contains(word), "says \(word)")
        }
    }
}
