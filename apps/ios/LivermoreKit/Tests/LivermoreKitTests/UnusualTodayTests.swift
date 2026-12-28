import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Slice L2 on the phone (L1b part 2): Today's "unusual today" marks and the
// summary line, Ask's samples, and how often the route is called.

private let server = URL(string: "https://api.test")!
private let op = "unusual_today_api_unusual_today_post"

/// A checked row. `newFiling` is the server's `finding_new` (D17: a lead in
/// a filing filed within seven days of the session); `unusual_new` follows.
private func checked(_ symbol: String, session: String = "2026-12-24", finding: Bool? = false, newFiling: Bool = false,
                     filed: String? = nil, label: String? = nil, scan: Bool? = false, labels: [String] = []) -> UnusualTodayRow {
    UnusualTodayRow(findingFiled: filed, findingLabel: label, findingNew: newFiling, findingUnusual: finding,
                    scanLabels: labels, scanUnusual: scan, sessionDate: session, status: .checked, symbol: symbol,
                    unusual: finding == true || scan == true, unusualNew: newFiling || scan == true)
}

private func notChecked(_ symbol: String, _ message: String = "Checked after today's close.") -> UnusualTodayRow {
    UnusualTodayRow(message: message, status: .notChecked, symbol: symbol)
}

private func byID(_ rows: [UnusualTodayRow]) -> [String: UnusualTodayRow] {
    Dictionary(uniqueKeysWithValues: rows.map { ($0.symbol, $0) })
}

private func rowJSON(_ symbol: String, unusual: Bool = false, finding: Bool = false, scan: Bool = false,
                     session: String = "2026-12-24") -> String {
    #"{"symbol":"\#(symbol)","status":"checked","session_date":"\#(session)","unusual":\#(unusual),"unusual_new":\#(unusual),"finding_unusual":\#(finding),"finding_new":\#(finding),"scan_unusual":\#(scan),"scan_labels":[]}"#
}

@MainActor
@Suite("Unusual today (L2 on the phone)")
struct UnusualTodayTests {
    // MARK: The mark (D17: only what is new)

    @Test("the mark: a scan reading, a new filing with its date, or both, one a line")
    func mark() {
        #expect(UnusualToday.mark(checked("TSLA", scan: true, labels: ["21-day volatility", "PPO"]))
                == "Unusual at the close · 21-day volatility, PPO")
        #expect(UnusualToday.mark(checked("NVDA", finding: true, newFiling: true, filed: "2026-12-17", label: "Gross margin"))
                == "New filing · Gross margin, filed Dec 17")
        #expect(UnusualToday.mark(checked("NVDA", finding: true, newFiling: true, filed: "2026-12-17", label: "Gross margin",
                                          scan: true, labels: ["RSI (14 days)"]))
                == "Unusual at the close · RSI (14 days)\nNew filing · Gross margin, filed Dec 17")
        #expect(UnusualToday.mark(checked("AAPL")) == nil)
        #expect(UnusualToday.mark(notChecked("AMZN")) == nil)
        #expect(UnusualToday.mark(nil) == nil)
    }

    @Test("REGRESSION: an old filing's lead marks nothing; with an unusual scan, the mark is the scan's only")
    func oldFilingIsNotMarked() {
        // Jimmy's account read "6 of your 8 stocks have something unusual": most
        // were leads in filings filed weeks before (D17).
        let old = checked("AAPL", finding: true, filed: "2026-11-19", label: "Gross margin")
        #expect(old.unusual == true && UnusualToday.mark(old) == nil && UnusualToday.questions(old).isEmpty)
        let scanToo = checked("MSFT", finding: true, filed: "2026-11-19", label: "Gross margin", scan: true, labels: ["RSI (14 days)"])
        #expect(UnusualToday.mark(scanToo) == "Unusual at the close · RSI (14 days)")
        #expect(UnusualToday.questions(scanToo) == [.price])
    }

    @Test("the mark opens the matching questions: the new filing's, the price's, or both")
    func markQuestions() {
        #expect(UnusualToday.questions(checked("A", finding: true, newFiling: true)) == [.filing])
        #expect(UnusualToday.questions(checked("B", scan: true)) == [.price])
        #expect(UnusualToday.questions(checked("C", finding: true, newFiling: true, scan: true)) == [.filing, .price])
        #expect(UnusualToday.questions(checked("D")).isEmpty)
    }

    // MARK: The summary line

    @Test("the line counts what is new, each part with its date; an old filing is not counted")
    func summaryNew() {
        let rows = byID([checked("NVDA", finding: true, newFiling: true), checked("AAPL", finding: true),
                         checked("MSFT", scan: true), checked("META")])
        #expect(UnusualToday.summary(symbols: ["NVDA", "AAPL", "MSFT", "META"], rows: rows, own: true, signedIn: true)
                == "2 of your 4 stocks have something new: 1 unusual at the close on Dec 24, 1 with a new filing.")
    }

    @Test("when nothing is new it says so, with the date, even beside an old filing's lead")
    func summaryNothing() {
        let rows = byID([checked("AAPL", finding: true), checked("MSFT")])
        #expect(UnusualToday.summary(symbols: ["AAPL", "MSFT"], rows: rows, own: true, signedIn: true)
                == "Nothing new in your 2 stocks: no unusual reading at the close on Dec 24, and no new filing with anything unusual.")
        #expect(UnusualToday.summary(symbols: ["AAPL"], rows: rows, own: false, signedIn: false)?.hasPrefix("Nothing new in these 1 stock") == true)
    }

    @Test("not checked, in plain sentences: signed in, after today's close; signed out, sign in; a fund, not a stock")
    func summaryNotChecked() {
        let rows = byID([checked("NVDA", scan: true), notChecked("AMZN"), notChecked("SPAXX", UnusualToday.notCovered)])
        #expect(UnusualToday.summary(symbols: ["NVDA", "AMZN", "SPAXX"], rows: rows, own: true, signedIn: true)
                == "1 of your 3 stocks has something new: 1 unusual at the close on Dec 24. 1 will be checked after today's close. 1 isn't a stock Livermore checks.")
        #expect(UnusualToday.summary(symbols: ["NVDA", "AMZN"], rows: rows, own: true, signedIn: false)
                == "1 of your 2 stocks has something new: 1 unusual at the close on Dec 24. Sign in so Livermore can check the other 1 now.")
        let none = byID([notChecked("AMZN"), notChecked("TSLA")])
        #expect(UnusualToday.summary(symbols: ["AMZN", "TSLA"], rows: none, own: true, signedIn: true)
                == "None of your 2 stocks has been checked yet. They will be checked after today's close.")
        #expect(UnusualToday.summary(symbols: ["AMZN"], rows: none, own: true, signedIn: false)?.contains("Sign in") == true)
        #expect(UnusualToday.summary(symbols: ["AMZN"], rows: [:], own: true, signedIn: true) == nil)
    }

    @Test("REGRESSION: the line counts every card, not the ones checked so far")
    func summaryCountsEveryCard() {
        // A real account with 21 cards read "of your 8 stocks" (L3 review).
        let symbols = (1...21).map { "S\($0)" }
        var list = (1...8).map { checked("S\($0)") }
        list[0] = checked("S1", scan: true)
        list[1] = checked("S2", scan: true)
        let rows = byID(list)   // S9 to S21: no row yet, or not checked
        #expect(UnusualToday.summary(symbols: symbols, rows: rows, own: true, signedIn: true)
                == "2 of your 21 stocks have something new: 2 unusual at the close on Dec 24. 13 will be checked after today's close.")
        let quiet = byID((1...8).map { checked("S\($0)") })
        #expect(UnusualToday.summary(symbols: symbols, rows: quiet, own: true, signedIn: true)
                == "Nothing new in the 8 of your 21 stocks checked so far: no unusual reading at the close on Dec 24, and no new filing with anything unusual. 13 will be checked after today's close.")
    }

    @Test("rows from two sessions name both closes, never pretending they are one")
    func summaryTwoSessions() {
        let rows = byID([checked("NVDA", session: "2026-12-23"), checked("AAPL", session: "2026-12-24")])
        #expect(UnusualToday.summary(symbols: ["NVDA", "AAPL"], rows: rows, own: true, signedIn: true)
                == "Nothing new in your 2 stocks: no unusual reading at the closes on Dec 23 and Dec 24, and no new filing with anything unusual.")
    }

    // MARK: Order

    @Test("unusual cards first, then cards with a price, then the rest")
    func unusualFirst() {
        let moves = ["AAPL": TodayMove(price: 230, ratio: 2.0, symbol: "AAPL"), "MSFT": TodayMove(price: 500, ratio: 0.1, symbol: "MSFT"),
                     "NVDA": TodayMove(price: 140, ratio: 0.5, symbol: "NVDA")]
        let trade = [PricesYouCareAbout.LevelRow(symbol: "NVDA", source: .trade(id: "t", name: "Entry"), level: 138)]
        let cards = YourStocks.cards(watchlist: ["AAPL", "MSFT", "NVDA"], holdings: [], trades: trade, watched: [:],
                                     moves: moves, unusual: ["MSFT"])
        #expect(cards.map(\.symbol) == ["MSFT", "NVDA", "AAPL"])
    }

    // MARK: Samples

    @Test("a sample is the first sample name, in the job's order, unusual that way at the newest close")
    func samplePick() {
        let view = UnusualTodayView(checked: 4, rows: [
            checked("MSFT", session: "2026-12-23", finding: true),   // an older session: not used
            checked("NVDA", finding: true),
            checked("AAPL", scan: true),
            checked("AMZN", finding: true),
        ], sessionDate: "2026-12-24", unusual: 4)
        #expect(UnusualToday.sample(for: .filing, in: view)?.symbol == "NVDA")
        #expect(UnusualToday.sample(for: .price, in: view)?.symbol == "AAPL")
        #expect(UnusualToday.sample(for: .rule, in: view) == nil)
    }

    @Test("before the job's first run there are no rows, so no sample at all")
    func noSample() {
        let view = UnusualTodayView(checked: 0, rows: UnusualToday.sampleSymbols.map { notChecked($0) },
                                    sessionDate: "2026-12-24", unusual: 0)
        #expect(UnusualToday.sample(for: .filing, in: view) == nil)
        #expect(UnusualToday.sample(for: .price, in: view) == nil)
    }

    @Test("samples: one light call for the names, then detail only for the one or two picked, once a session")
    func samplesCalls() async {
        let transport = MockTransport()
        let rows = UnusualToday.sampleSymbols.map { s in
            s == "NVDA" ? rowJSON(s, unusual: true, finding: true) : s == "TSLA" ? rowJSON(s, unusual: true, scan: true) : rowJSON(s)
        }.joined(separator: ",")
        transport.stub(op, .json(status: 200, #"{"session_date":"2026-12-24","rows":[\#(rows)],"checked":20,"unusual":2}"#))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(), transport: transport)
        await session.unusualToday.loadSamples()
        await session.unusualToday.loadSamples()
        let sent = transport.requests.filter { $0.operationID == op }.map(\.body)
        #expect(sent.count == 2)
        let bodies = sent.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        #expect(bodies.first?["detail"] as? Bool == false && (bodies.first?["symbols"] as? [String])?.count == 20)
        #expect(bodies.last?["detail"] as? Bool == true && bodies.last?["symbols"] as? [String] == ["NVDA", "TSLA"])
        #expect(session.unusualToday.samples[.filing]?.symbol == "NVDA")
        #expect(session.unusualToday.samples[.price]?.symbol == "TSLA")
    }

    // MARK: The store

    @Test("signed in, a 'not checked' row is asked again once per load, three times at most; answered ones never")
    func storeCalls() async {
        let transport = MockTransport()
        transport.stub(op, .json(status: 200, #"{"session_date":"2026-12-24","rows":[\#(rowJSON("NVDA", unusual: true, finding: true)),{"symbol":"AMZN","status":"not_checked","message":"Checked after today's close."},{"symbol":"SPAXX","status":"not_checked","message":"Livermore doesn't check this stock."}],"checked":1,"unusual":1}"#))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(), transport: transport)
        let store = session.unusualToday
        for _ in 0..<6 { await store.load(["NVDA", "AMZN", "SPAXX"], signedIn: true) }
        #expect(store.rows["NVDA"]?.unusual == true && store.hasRead)
        let sent = transport.requests.filter { $0.operationID == op }.map(\.body)
        #expect(sent.count == 1 + UnusualTodayStore.notCheckedTries)
        // Later ones ask for AMZN only: answered rows and an uncovered fund are not asked again.
        #expect(sent.dropFirst().allSatisfy { $0.contains("AMZN") && !$0.contains("NVDA") && !$0.contains("SPAXX") })
        #expect(store.ordered.isEmpty)
        store.settleOrder()
        #expect(store.ordered == ["NVDA"])
    }

    @Test("signed out the server computes nothing, so nothing is asked again")
    func storeSignedOut() async {
        let transport = MockTransport()
        transport.stub(op, .json(status: 200, #"{"session_date":"2026-12-24","rows":[{"symbol":"AMZN","status":"not_checked","message":"Checked after today's close."}],"checked":0,"unusual":0}"#))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(), transport: transport)
        for _ in 0..<3 { await session.unusualToday.load(["AMZN"], signedIn: false) }
        #expect(transport.requests.filter { $0.operationID == op }.count == 1)
    }

    @Test("every card is asked for, in requests of at most 60")
    func storeChunks() async {
        let transport = MockTransport()
        transport.stub(op, .json(status: 200, #"{"session_date":"2026-12-24","rows":[],"checked":0,"unusual":0}"#))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(), transport: transport)
        await session.unusualToday.load((1...70).map { "S\($0)" }, signedIn: true)
        let sizes = transport.requests.filter { $0.operationID == op }
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.body.utf8)) as? [String: Any] }
            .map { ($0["symbols"] as? [String])?.count ?? 0 }
        #expect(sizes == [60, 10])
    }

    @Test("a failed read says so once, and is tried once more")
    func storeFailure() async {
        let transport = MockTransport()   // no stub: every call fails
        let session = AppSession(serverURL: server, store: InMemorySessionStore(), transport: transport)
        await session.unusualToday.load(["NVDA"], signedIn: true)
        #expect(session.unusualToday.failed && session.unusualToday.hasRead)
        await session.unusualToday.load(["NVDA"], signedIn: true)
        await session.unusualToday.load(["NVDA"], signedIn: true)
        #expect(transport.requests.filter { $0.operationID == op }.count == 2)
    }
}
