import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Slice L2 on the phone (L1b part 2): Today's "unusual today" marks and the
// summary line, Ask's samples, and how often the route is called.

private let server = URL(string: "https://api.test")!
private let op = "unusual_today_api_unusual_today_post"

private func checked(_ symbol: String, session: String = "2026-12-24", finding: Bool? = false, label: String? = nil,
                     scan: Bool? = false, labels: [String] = []) -> UnusualTodayRow {
    UnusualTodayRow(findingLabel: label, findingUnusual: finding, scanLabels: labels, scanUnusual: scan,
                    sessionDate: session, status: .checked, symbol: symbol,
                    unusual: finding == true || scan == true)
}

private func notChecked(_ symbol: String, _ message: String = "Checked after today's close.") -> UnusualTodayRow {
    UnusualTodayRow(message: message, status: .notChecked, symbol: symbol)
}

private func byID(_ rows: [UnusualTodayRow]) -> [String: UnusualTodayRow] {
    Dictionary(uniqueKeysWithValues: rows.map { ($0.symbol, $0) })
}

private func rowJSON(_ symbol: String, unusual: Bool = false, finding: Bool = false, scan: Bool = false,
                     session: String = "2026-12-24") -> String {
    #"{"symbol":"\#(symbol)","status":"checked","session_date":"\#(session)","unusual":\#(unusual),"finding_unusual":\#(finding),"scan_unusual":\#(scan),"scan_labels":[]}"#
}

@MainActor
@Suite("Unusual today (L2 on the phone)")
struct UnusualTodayTests {
    // MARK: The mark

    @Test("the mark names what is unusual, as the row gives it; no mark when nothing is")
    func mark() {
        #expect(UnusualToday.mark(checked("NVDA", finding: true, label: "Gross margin", scan: true, labels: ["RSI (14 days)"]))
                == "Unusual · Gross margin in its latest filing · RSI (14 days)")
        #expect(UnusualToday.mark(checked("TSLA", scan: true, labels: ["21-day volatility", "PPO"]))
                == "Unusual · 21-day volatility, PPO")
        #expect(UnusualToday.mark(checked("AAPL")) == nil)
        #expect(UnusualToday.mark(notChecked("AMZN")) == nil)
        #expect(UnusualToday.mark(nil) == nil)
    }

    @Test("the mark opens the matching questions: the filing's, the price's, or both")
    func markQuestions() {
        #expect(UnusualToday.questions(checked("A", finding: true)) == [.filing])
        #expect(UnusualToday.questions(checked("B", scan: true)) == [.price])
        #expect(UnusualToday.questions(checked("C", finding: true, scan: true)) == [.filing, .price])
        #expect(UnusualToday.questions(checked("D")).isEmpty)
    }

    // MARK: The summary line

    @Test("the line counts the user's unusual stocks, with the close they are for")
    func summaryUnusual() {
        let rows = byID([checked("NVDA", finding: true), checked("AAPL"), checked("MSFT", scan: true)])
        #expect(UnusualToday.summary(symbols: ["NVDA", "AAPL", "MSFT"], rows: rows, own: true, signedIn: true)
                == "2 of your 3 stocks have something unusual at the close on Dec 24.")
    }

    @Test("when nothing is unusual it says so, with the date")
    func summaryNothing() {
        let rows = byID([checked("AAPL"), checked("MSFT")])
        #expect(UnusualToday.summary(symbols: ["AAPL", "MSFT"], rows: rows, own: true, signedIn: true)
                == "Nothing unusual in your 2 stocks at the close on Dec 24.")
        #expect(UnusualToday.summary(symbols: ["AAPL"], rows: rows, own: false, signedIn: false)
                == "Nothing unusual in these 1 stock at the close on Dec 24.")
    }

    @Test("not checked: the route's own words signed in; signed out it says signing in checks them")
    func summaryNotChecked() {
        let rows = byID([checked("NVDA", finding: true), notChecked("AMZN"),
                         notChecked("SPAXX", UnusualToday.notCovered)])
        #expect(UnusualToday.summary(symbols: ["NVDA", "AMZN", "SPAXX"], rows: rows, own: true, signedIn: true)
                == "1 of your 1 stock has something unusual at the close on Dec 24. 1 other: checked after today's close. 1 Livermore doesn't check.")
        #expect(UnusualToday.summary(symbols: ["NVDA", "AMZN"], rows: rows, own: true, signedIn: false)
                == "1 of your 1 stock has something unusual at the close on Dec 24. 1 other not checked: sign in so Livermore can check them now.")
        let none = byID([notChecked("AMZN"), notChecked("TSLA")])
        #expect(UnusualToday.summary(symbols: ["AMZN", "TSLA"], rows: none, own: true, signedIn: true)
                == "None of your stocks has been checked yet: checked after today's close.")
        #expect(UnusualToday.summary(symbols: ["AMZN"], rows: none, own: true, signedIn: false)?.contains("Sign in") == true)
        #expect(UnusualToday.summary(symbols: ["AMZN"], rows: [:], own: true, signedIn: true) == nil)
    }

    @Test("rows from two sessions name both closes, never pretending they are one")
    func summaryTwoSessions() {
        let rows = byID([checked("NVDA", session: "2026-12-23"), checked("AAPL", session: "2026-12-24")])
        #expect(UnusualToday.summary(symbols: ["NVDA", "AAPL"], rows: rows, own: true, signedIn: true)
                == "Nothing unusual in your 2 stocks at the closes on Dec 23 and Dec 24.")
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

    @Test("rows are read once a session; a 'not checked' one is asked once more, never a third time")
    func storeCalls() async {
        let transport = MockTransport()
        transport.stub(op, .json(status: 200, #"{"session_date":"2026-12-24","rows":[\#(rowJSON("NVDA", unusual: true, finding: true)),{"symbol":"AMZN","status":"not_checked","message":"Checked after today's close."},{"symbol":"SPAXX","status":"not_checked","message":"Livermore doesn't check this stock."}],"checked":1,"unusual":1}"#))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(), transport: transport)
        let store = session.unusualToday
        await store.load(["NVDA", "AMZN", "SPAXX"])
        #expect(store.rows["NVDA"]?.unusual == true && store.hasRead)
        await store.load(["NVDA", "AMZN", "SPAXX"])
        await store.load(["NVDA", "AMZN", "SPAXX"])
        let sent = transport.requests.filter { $0.operationID == op }.map(\.body)
        #expect(sent.count == 2)
        // The second asks for AMZN only: answered rows and an uncovered fund are not asked again.
        #expect(sent.last?.contains("AMZN") == true && sent.last?.contains("NVDA") == false && sent.last?.contains("SPAXX") == false)
        #expect(store.ordered.isEmpty)
        store.settleOrder()
        #expect(store.ordered == ["NVDA"])
    }

    @Test("a failed read says so once, and is tried once more")
    func storeFailure() async {
        let transport = MockTransport()   // no stub: every call fails
        let session = AppSession(serverURL: server, store: InMemorySessionStore(), transport: transport)
        await session.unusualToday.load(["NVDA"])
        #expect(session.unusualToday.failed && session.unusualToday.hasRead)
        await session.unusualToday.load(["NVDA"])
        await session.unusualToday.load(["NVDA"])
        #expect(transport.requests.filter { $0.operationID == op }.count == 2)
    }
}
