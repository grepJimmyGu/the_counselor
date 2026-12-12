import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp G2: worth changing (from the record's answer) and timing
// (`GET /api/mirror/timing`, over the whole record). Fixtures are the sample
// account's, run through the generated client.

private let server = URL(string: "https://api.test")!
private let timingOp = "mirror_timing_api_mirror_timing_get"
private let behaviorOp = "snaptrade_behavior_api_snaptrade_behavior_get"
private let en = Locale(identifier: "en_US")

/// A timing answer decoded through the generated client.
@MainActor
func decodeTiming(_ json: String) async throws -> TradingTimingView {
    let transport = MockTransport()
    transport.stub(timingOp, .json(status: 200, json))
    let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
    return try await BrokerageService(client: client).timing()
}

@MainActor
private func record(_ json: String) async throws -> TradingBehavior {
    let transport = MockTransport()
    transport.stub(behaviorOp, .json(status: 200, json))
    let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
    return try await BrokerageService(client: client).behavior(startDate: "2025-12-11")
}

@MainActor
@Suite("Your trading: worth changing and timing (G2)")
struct TradingTimingTests {
    // MARK: Reading timing

    @Test("timing is read once per visit, a failure is not retried on its own, and sign-out clears it")
    func readOncePerVisit() async throws {
        let transport = MockTransport()
        transport.stub(timingOp, .json(status: 429, #"{"detail":"You've refreshed this a lot in the last hour. Try again shortly."}"#))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
        let store = session.tradingRecord
        #expect(store.timing == nil)
        await store.loadTiming()
        await store.loadTiming()
        #expect(transport.requests.filter { $0.operationID == timingOp }.count == 1)
        #expect(store.timing == .tooManyReads)
        #expect(store.timing?.line == "Timing has been read too many times in the last hour. Try again later.")

        transport.stub(timingOp, .json(status: 200, DemoTrading.timing))
        await store.loadTiming(force: true)
        #expect(transport.requests.filter { $0.operationID == timingOp }.count == 2)
        guard case .loaded = store.timing else { Issue.record("expected loaded"); return }

        // Reading a range never reads timing, and the other way round.
        #expect(!transport.requests.contains { $0.operationID == behaviorOp })
        session.signOut()
        #expect(store.timing == nil)
    }

    @Test("timing failures and an empty measurement each have their own line", arguments: [
        (MockTransport.Reply.json(status: 502, "{}"), "Your broker couldn't be read just now."),
        (.json(status: 503, "{}"), "Your broker couldn't be read just now."),
        (.json(status: 200, DemoTrading.timingNone), "None of your 6 positions could be measured: Livermore holds no price history for their stocks."),
        (.json(status: 200, #"{"leaks":[],"coverage":{"episodes_total":0,"episodes_analysed":0}}"#), "Your broker's record has no closed position, so there is no timing to measure."),
    ])
    func timingLines(reply: MockTransport.Reply, line: String) async throws {
        let transport = MockTransport()
        transport.stub(timingOp, reply)
        let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
        let store = TradingRecordStore(service: BrokerageService(client: client))
        await store.loadTiming()
        #expect(store.timing?.line == line)
    }

    // MARK: Worth changing (R51)

    @Test("the ceiling has a headline only above zero, and says it is a ceiling in the same sentence")
    func ceiling() async throws {
        // Changed openly in G3b: the sample answers' `recoverable` used to be
        // built by hand ($2,500.15 counted both halves of the fills; the 1M
        // answer had negative parts). The backend's `recoverable()` adds only
        // the material exit gap, fees and the BUY half of the fills, each
        // floored at zero, so the fixtures now hold what it would send.
        let year = try await record(DemoTrading.year)
        let ceiling = try #require(WorthChangingText.ceiling(year))
        #expect(ceiling.headline == "up to $2,382.85")
        #expect(ceiling.sentence == "In this range, across 3 parts: when you sold, fees, the prices you filled at. Fees are what you paid; each other part assumes a different decision went perfectly, and you could not have taken all of them at once.")
        #expect(WorthChangingText.noCeilingLine(year) == nil)

        // Fees alone are money already paid, not a decision: no headline.
        let recent = try await record(DemoTrading.recent)
        #expect(WorthChangingText.ceiling(recent) == nil)
        #expect(WorthChangingText.parts(recent) == nil)
        #expect(WorthChangingText.noCeilingLine(recent) == "No headline figure: in this range the only part above zero is fees, $6.00, which you paid.")

        let zero = try await record(DemoTrading.recent.replacingOccurrences(
            of: #""recoverable":{"dollars":6.0,"exit_gap":0.0,"fees":6.0,"execution":0.0,"components":["fees"]}"#,
            with: #""recoverable":{"dollars":0.0,"exit_gap":0.0,"fees":0.0,"execution":0.0,"components":[]}"#))
        #expect(WorthChangingText.ceiling(zero) == nil)
        #expect(WorthChangingText.parts(zero) == nil)
        #expect(WorthChangingText.noCeilingLine(zero) == "No headline figure: in this range the parts below come to zero or less.")
    }

    @Test("fees are never called a decision: fees only, fees and one part, fees and two", arguments: [
        (#"{"dollars":6.0,"exit_gap":0.0,"fees":6.0,"execution":0.0,"components":["fees"]}"#, nil as String?),
        (#"{"dollars":46.0,"exit_gap":40.0,"fees":6.0,"execution":0.0,"components":["exit_gap","fees"]}"#,
         "In this range, across 2 parts: when you sold, fees. Fees are what you paid; the other part assumes a different decision went perfectly."),
        (#"{"dollars":56.0,"exit_gap":40.0,"fees":6.0,"execution":10.0,"components":["exit_gap","fees","execution"]}"#,
         "In this range, across 3 parts: when you sold, fees, the prices you filled at. Fees are what you paid; each other part assumes a different decision went perfectly, and you could not have taken all of them at once."),
        (#"{"dollars":50.0,"exit_gap":40.0,"fees":0.0,"execution":10.0,"components":["exit_gap","execution"]}"#,
         "In this range, across 2 parts: when you sold, the prices you filled at. Each part assumes a different decision went perfectly, and you could not have taken all of them at once."),
    ])
    func feesAreNotADecision(roll: String, sentence: String?) async throws {
        let json = DemoTrading.recent.replacingOccurrences(
            of: #""recoverable":{"dollars":6.0,"exit_gap":0.0,"fees":6.0,"execution":0.0,"components":["fees"]}"#,
            with: #""recoverable":"# + roll)
        let rec = try await record(json)
        #expect(WorthChangingText.ceiling(rec)?.sentence == sentence)
        #expect((WorthChangingText.noCeilingLine(rec) != nil) == (sentence == nil))
    }

    @Test("a part held at zero because it went the user's way says so")
    func flooredPart() async throws {
        // 1M: exits came out $84.20 ahead and buys beat the midpoint; with one
        // counterfactual part above zero there is a headline and its parts.
        let json = DemoTrading.recent.replacingOccurrences(
            of: #""recoverable":{"dollars":6.0,"exit_gap":0.0,"fees":6.0,"execution":0.0,"components":["fees"]}"#,
            with: #""recoverable":{"dollars":16.0,"exit_gap":0.0,"fees":6.0,"execution":10.0,"components":["fees","execution"]}"#)
            .replacingOccurrences(of: #""buy_dollars":-8.0"#, with: #""buy_dollars":10.0"#)
        let parts = try #require(WorthChangingText.parts(try await record(json)))
        #expect(parts.rows.map(\.value) == ["$0.00", "$6.00", "$10.00"])
        #expect(parts.notes.contains("A part that went in your favour counts as zero here and is not taken off the others."))
        // The 1Y sample has no part that went the user's way.
        let year = try #require(WorthChangingText.parts(try await record(DemoTrading.year)))
        #expect(!year.notes.contains { $0.hasPrefix("A part that went") })
    }

    @Test("the headline's three parts are shown and add to it, fees included (G3b)")
    func parts() async throws {
        let year = try await record(DemoTrading.year)
        let parts = try #require(WorthChangingText.parts(year))
        #expect(parts.rows == [
            .init(label: "When you sold", value: "$2,140.55"),
            .init(label: "Fees in this range", value: "$41.20"),
            .init(label: "The prices you filled at", value: "$201.10"),
        ])
        // The parts are the backend's own and add to its headline.
        let roll = try #require(year.recoverable)
        #expect(abs(roll.exitGap + roll.fees + roll.execution - roll.dollars) < 0.005)
        // The fill card below prints both halves ($318.40); the part is buys only, and says why.
        #expect(parts.notes == ["The fill part counts your buys only: pricing your sells too would count the same sales twice."])

        // An exit gap too small to count shows in its card and is left out of the headline, which says so.
        let recent = try await record(DemoTrading.recent
            .replacingOccurrences(of: #""exit_gap":{"dollars":-84.2"#, with: #""exit_gap":{"dollars":40.0"#)
            .replacingOccurrences(of: #""buy_dollars":-8.0"#, with: #""buy_dollars":10.0"#)
            .replacingOccurrences(
                of: #""recoverable":{"dollars":6.0,"exit_gap":0.0,"fees":6.0,"execution":0.0,"components":["fees"]}"#,
                with: #""recoverable":{"dollars":16.0,"exit_gap":0.0,"fees":6.0,"execution":10.0,"components":["fees","execution"]}"#))
        let small = try #require(WorthChangingText.parts(recent))
        #expect(small.rows.map(\.value) == ["$0.00", "$6.00", "$10.00"])
        #expect(small.notes.first == "The exit figure below is left out of the headline: it is too small against what you sold to count.")
    }

    @Test("exits print both sides only when both exist, with the count and the date priced at")
    func exits() async throws {
        let year = try await record(DemoTrading.year)
        #expect(WorthChangingText.exits(year, locale: en) == [
            "What you sold is worth $2,140.55 more at the close of Dec 10, 2026 than what you sold it for, most of it NVDA. This counts exits only, and assumes you would have held every one of them to that day.",
            "That is a net of two numbers: $4,310.20 of sales that look early against $2,169.65 that look well-timed.",
            "Measured on 34 of 39 sales.",
        ])
        let recent = try await record(DemoTrading.recent)
        #expect(WorthChangingText.exits(recent, locale: en) == [
            "What you sold is worth $84.20 less at the close of Dec 10, 2026 than what you sold it for, so your exits came out ahead by that much.",
            "Measured on 5 of 6 sales.",
        ])
        // No pricing date returned: no date in the sentence, and it says so.
        let undated = try await record(DemoTrading.year.replacingOccurrences(of: #""as_of":"2026-12-10""#, with: #""as_of":null"#))
        #expect(WorthChangingText.exits(undated, locale: en) == [
            "What you sold is worth $2,140.55 more than what you sold it for, most of it NVDA. This counts exits only, and assumes you would have held every one of them to the day it was priced.",
            "That is a net of two numbers: $4,310.20 of sales that look early against $2,169.65 that look well-timed.",
            "The date these sales were priced at was not returned.",
            "Measured on 34 of 39 sales.",
        ])
        #expect(WorthChangingText.exits(try await record(DemoTrading.openOnly)) == nil)
    }

    @Test("fills say where they landed and N of M fills")
    func fills() async throws {
        #expect(WorthChangingText.fills(try await record(DemoTrading.year)) == [
            "Your buys filled at the 61st percentile of the day's range on average, your sells at the 44th.",
            "Filling at each day's midpoint instead would have been worth $318.40.",
            "Measured on 80 of 87 fills.",
        ])
        #expect(WorthChangingText.fills(try await record(DemoTrading.recent))?[1] == "You filled $12.50 ahead of each day's midpoint overall.")
        #expect(WorthChangingText.ordinal(0.11) == "11th" && WorthChangingText.ordinal(0.22) == "22nd" && WorthChangingText.ordinal(0.03) == "3rd")
    }

    // MARK: Timing (R50, R52)

    @Test("timing names its own dates and that it is not the range above")
    func timingDates() async throws {
        let timing = try await decodeTiming(DemoTrading.timing)
        #expect(TimingText.dates(timing, locale: en) == "Your whole record from your broker, Mar 4, 2025 to Dec 9, 2026. It covers every trade the broker gave, not the range picked above.")
        // Changed openly in the #443 review: the detail is renamed so it is not
        // read as the same thing as "What to change".
        #expect(TimingText.notAdditive == "The figures here and \"The most it could come to\" above price some of the same sales in different ways and over different periods, so they are not to be added together.")
        // Changed openly in the I1 review: the counts include positions still
        // held, so the line no longer calls them "closed" and says how many
        // are open.
        // Changed openly in the I4 review: "the rest" named, so it cannot be
        // read as the rest of the 33.
        #expect(TimingText.coverage(timing) == "Measured on 33 of your 40 positions across 10 stocks. 2 of them are still held. The other 7 are in stocks Livermore holds no price history for.")
        let one = try await decodeTiming(#"{"leaks":[],"setups":[],"outcomes":{},"excursions":{"winner_n":0,"loser_n":0},"coverage":{"episodes_total":5,"episodes_analysed":4,"symbols_measured":1,"excluded":[]}}"#)
        #expect(TimingText.coverage(one) == "Measured on 4 of your 5 positions across 1 stock. The other one is in a stock Livermore holds no price history for.")
    }

    @Test("how far trades went against you carries both counts and the same-day note")
    func againstYou() async throws {
        let against = try #require(TimingText.againstYou(try await decodeTiming(DemoTrading.timing)))
        #expect(against.worked?.value == "-4.2%" && against.worked?.count == "14 trades")
        #expect(against.didnt?.value == "-11.8%" && against.didnt?.count == "11 trades")
        #expect(against.note == "The deepest fall while you held, the middle value of each group. 3 positions opened and closed the same day are left out: the day's range is known, not where in it you were.")
        #expect(TimingText.againstYou(try await decodeTiming(DemoTrading.timingNone)) == nil)
    }
}
