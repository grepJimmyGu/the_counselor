import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp E3: Market today's cards, the catalogue kept on the device, watched
// prices, the order of Prices you care about, month lines and Today's loading.

private func defaults() -> UserDefaults {
    let name = "market-today-tests-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

private let server = URL(string: "https://api.test")!

private let catalogueJSON = """
{"checked_on":"2026-12-06","entries":[
{"id":"sp500","symbol":"^GSPC","name":"S&P 500","short_name":"S&P 500","kind":"index","group":"broad","number_is":"S&P 500 index level","unit":"points","default_on":true,"basis_text":"Index level at each close.","ranges":["1D"],"not_covered":[]},
{"id":"nasdaq","symbol":"^IXIC","name":"Nasdaq Composite","short_name":"Nasdaq","kind":"index","group":"broad","number_is":"Nasdaq Composite index level","unit":"points","default_on":true,"basis_text":"Index level at each close.","ranges":["1D"],"not_covered":[]},
{"id":"dow","symbol":"^DJI","name":"Dow Jones Industrial Average","short_name":"Dow","kind":"index","group":"broad","number_is":"Dow Jones Industrial Average index level","unit":"points","default_on":true,"basis_text":"Index level at each close.","ranges":["1D"],"not_covered":[]},
{"id":"russell2000","symbol":"^RUT","name":"Russell 2000","short_name":"Russell 2000","kind":"index","group":"broad","number_is":"Russell 2000 index level","unit":"points","default_on":true,"basis_text":"Index level at each close.","ranges":["1D"],"not_covered":[]},
{"id":"gld","symbol":"GLD","name":"SPDR Gold Shares","short_name":"GLD · gold fund","kind":"fund","group":"commodity","number_is":"GLD fund price, in dollars","unit":"usd","tracks":"the price of gold bullion","default_on":false,"basis_text":"Closing prices as traded, adjusted for splits. Dividends are not included.","ranges":["1D"],"not_covered":[]}
]}
"""

@MainActor
private func store(_ transport: MockTransport = MockTransport(), _ d: UserDefaults = defaults()) -> MarketTodayStore {
    let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
    return MarketTodayStore(service: MarketTodayService(client: client), defaults: d)
}

private func quote(_ symbol: String, _ price: Double, _ pct: Double, at: Double = 1_796_500_000) -> LiveQuote {
    LiveQuote(asOf: at, change: 0, changePercent: pct, fetchedAt: 0, price: price, symbol: symbol)
}

private func move(_ symbol: String, price: Double?, ratio: Double?) -> TodayMove {
    TodayMove(price: price, ratio: ratio, symbol: symbol)
}

@MainActor
@Suite("Market today and Prices you care about (E3)")
struct MarketTodayTests {
    // MARK: Cards

    @Test("a new install shows the four broad indexes before the catalogue is read")
    func starters() {
        let s = store()
        #expect(s.catalogue == nil)
        #expect(s.shown.map(\.id) == ["sp500", "nasdaq", "dow", "russell2000"])
        #expect(s.shownSymbols == ["^GSPC", "^IXIC", "^DJI", "^RUT"])
    }

    @Test("the chosen set is kept on the device and at least one stays on")
    func chosenSet() async {
        let transport = MockTransport()
        transport.stub("markets_api_today_markets_get", .json(status: 200, catalogueJSON))
        let d = defaults()
        let s = store(transport, d)
        await s.refreshCatalogue()
        #expect(s.setShown("gld", true))
        #expect(s.shown.map(\.id) == ["sp500", "nasdaq", "dow", "russell2000", "gld"])
        for id in ["sp500", "nasdaq", "dow", "russell2000"] { #expect(s.setShown(id, false)) }
        #expect(s.shown.map(\.id) == ["gld"])
        #expect(!s.setShown("gld", false))   // the last one stays
        #expect(s.shown.map(\.id) == ["gld"])
        // A new launch reads both from the device, with no request.
        let again = store(MockTransport(), d)
        #expect(again.shown.map(\.id) == ["gld"])
        #expect(again.catalogue?.count == 5)
    }

    @Test("the catalogue is re-read only when over a day old, or when asked")
    func catalogueAge() async {
        let transport = MockTransport()
        transport.stub("markets_api_today_markets_get", .json(status: 200, catalogueJSON))
        let s = store(transport)
        let t0 = Date(timeIntervalSince1970: 1_796_500_000)
        await s.refreshCatalogue(now: t0)
        await s.refreshCatalogue(now: t0.addingTimeInterval(3600))
        #expect(transport.requests.count == 1)
        await s.refreshCatalogue(force: true, now: t0.addingTimeInterval(7200))
        #expect(transport.requests.count == 2)
        await s.refreshCatalogue(now: t0.addingTimeInterval(7200 + MarketToday.catalogueAge + 1))
        #expect(transport.requests.count == 3)
    }

    @Test("the cards' last numbers are kept with their time and drawn at the next launch")
    func lastNumbers() {
        let d = defaults()
        let s = store(MockTransport(), d)
        s.remember(["^GSPC": quote("^GSPC", 7297.07, -1.47), "AAPL": quote("AAPL", 230, 1)])
        let again = store(MockTransport(), d)
        #expect(again.lastQuotes.keys.sorted() == ["^GSPC"])   // only cards are kept
        #expect(again.lastQuotes["^GSPC"]?.price == 7297.07)
        #expect(again.newestQuoteTime(live: [:]) == Date(timeIntervalSince1970: 1_796_500_000))
    }

    @Test("R27: an index in points with separators and no currency sign; a fund in dollars")
    func numbers() {
        #expect(MarketToday.number(7297.07, unit: "points") == "7,297.07")
        #expect(MarketToday.number(50760.7, unit: "points") == "50,760.70")
        #expect(MarketToday.number(346.91, unit: "usd") == "$346.91")
        #expect(MarketToday.move(quote("^GSPC", 7297.07, -1.47)) == -0.0147)
    }

    @Test("one time line: the time during a session, the close's day after it")
    func timeLine() throws {
        let friClose = try #require(ISO8601DateFormatter().date(from: "2026-12-04T21:00:00Z"))
        let monday = try #require(ISO8601DateFormatter().date(from: "2026-12-07T15:00:00Z"))
        #expect(MarketToday.timeLine(friClose, marketOpen: true, now: monday) == "Closing prices, Fri, Dec 4")
        let mondayQuote = try #require(ISO8601DateFormatter().date(from: "2026-12-07T16:24:00Z"))
        #expect(MarketToday.timeLine(mondayQuote, marketOpen: true, now: monday)?.hasPrefix("Prices at ") == true)
        #expect(MarketToday.timeLine(nil, marketOpen: true) == nil)
    }

    // MARK: Watched prices

    @Test("a watched price is kept on the device; zero is refused; removing it leaves the stock")
    func watched() {
        let d = defaults()
        let w = WatchedPrices(defaults: d)
        #expect(w.set("nvda", level: 150))
        #expect(!w.set("AAPL", level: 0))
        #expect(WatchedPrices(defaults: d).level(for: "NVDA")?.level == 150)
        w.remove("NVDA")
        #expect(WatchedPrices(defaults: d).levels.isEmpty)
    }

    @Test("nothing here promises a reminder (R33)")
    func noReminderWords() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        for file in ["LivermoreKit/Today/PricesYouCareAbout.swift", "LivermoreUI/Today/AddStockSheet.swift",
                     "LivermoreUI/Today/MarketTodayViews.swift"] {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
                .components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n").lowercased()
            for word in ["alert", "notify", "notification", "we'll tell you", "we will tell you"] {
                #expect(!text.contains(word), "\(file) says \(word)")
            }
        }
    }

    // MARK: Prices you care about

    @Test("level rows nearest first, then followed stocks most unusual first, unknown last")
    func order() {
        let moves = [
            "NVDA": move("NVDA", price: 140, ratio: 0.5), "AAPL": move("AAPL", price: 230, ratio: -2.1),
            "MSFT": move("MSFT", price: 500, ratio: 1.2), "TSLA": move("TSLA", price: 400, ratio: nil),
            "AMD": move("AMD", price: 200, ratio: 0.1), "IBM": move("IBM", price: 300, ratio: 3.0),
        ]
        let trades = [
            PricesYouCareAbout.LevelRow(symbol: "AMD", source: .trade(id: "t1", name: "Entry"), level: 230),  // 15%
            PricesYouCareAbout.LevelRow(symbol: "IBM", source: .trade(id: "t2", name: "Target"), level: 303), // 1%
        ]
        let rows = PricesYouCareAbout.rows(
            trades: trades, watchlist: ["nvda", "AAPL", "MSFT", "TSLA"], holdings: ["MSFT", "META"],
            watched: ["NVDA": WatchedPrice(level: 147)], moves: moves  // 5% away
        )
        #expect(rows.levels.map(\.symbol) == ["IBM", "NVDA", "AMD"])
        #expect(rows.levels[1].source == .watched)
        // NVDA has a level row, so it isn't repeated; META is a holding with no move yet.
        #expect(rows.plain.map(\.symbol) == ["AAPL", "MSFT", "META", "TSLA"])
        #expect(rows.plain.first { $0.symbol == "META" }?.follow == .holding)
    }

    @Test("a holding can have a watched price")
    func holdingWatched() {
        let rows = PricesYouCareAbout.rows(trades: [], watchlist: [], holdings: ["META"],
                                           watched: ["META": WatchedPrice(level: 700)], moves: [:])
        #expect(rows.levels.map(\.symbol) == ["META"] && rows.plain.isEmpty)
    }

    @Test("following and unfollowing: both sections, and the watched price goes with the stock")
    func followUnfollow() {
        let session = AppSession(serverURL: server, store: InMemorySessionStore(), transport: MockTransport())
        session.follow("ZZZT", name: "Test Co", watch: 12.5)
        #expect(session.watchlist.contains("ZZZT"))
        #expect(session.watchedPrices.level(for: "ZZZT")?.level == 12.5)
        session.unfollow("ZZZT")
        #expect(!session.watchlist.contains("ZZZT"))
        #expect(session.watchedPrices.level(for: "ZZZT") == nil)
    }

    // MARK: Month lines

    @Test("month lines: asked once a day per symbol, only for ones not kept, never past the time limit")
    func monthLines() async {
        let counter = Counter()
        let lines = MonthLines(limit: .milliseconds(50), today: { "2026-12-07" }) { symbols in
            await counter.add(symbols)
            if symbols.contains("SLOW") { try await Task.sleep(for: .seconds(5)) }
            return Dictionary(uniqueKeysWithValues: symbols.map { ($0, [1, 2, 3]) })
        }
        await lines.load(["AAPL", "MSFT"])
        await lines.load(["AAPL", "MSFT", "NVDA"])
        #expect(await counter.asked == [["AAPL", "MSFT"], ["NVDA"]])
        let started = Date()
        await lines.load(["SLOW"])
        #expect(Date().timeIntervalSince(started) < 1)
        #expect(lines.lines["SLOW"] == nil)
        await lines.load(["SLOW"])   // not asked again today
        #expect(await counter.asked.count == 3)
    }

    // MARK: Loading

    @Test("a second refresh while one is running joins it: one request each")
    func singleFlight() async {
        let transport = MockTransport()
        transport.stub("moves_api_today_moves_get", .json(status: 200, #"{"market_open":false,"moves":[]}"#))
        transport.stub("sectors_api_today_sectors_get", .json(status: 200, "[]"))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(), transport: transport)
        async let a: Void = session.today.refreshMoves(["AAPL", "MSFT"])
        async let b: Void = session.today.refreshMoves(["AAPL", "MSFT"])
        async let c: Void = session.today.refreshSectors()
        async let d: Void = session.today.refreshSectors()
        _ = await (a, b, c, d)
        #expect(transport.requests.filter { $0.operationID == "moves_api_today_moves_get" }.count == 1)
        #expect(transport.requests.filter { $0.operationID == "sectors_api_today_sectors_get" }.count == 1)
        // Once finished, the next refresh asks again.
        await session.today.refreshSectors()
        #expect(transport.requests.filter { $0.operationID == "sectors_api_today_sectors_get" }.count == 2)
    }
}

private actor Counter {
    var asked: [[String]] = []
    func add(_ symbols: [String]) { asked.append(symbols) }
}
