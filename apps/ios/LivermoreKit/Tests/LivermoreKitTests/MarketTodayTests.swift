import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp E3: Market today's cards, the catalogue kept on the device, watched
// prices, the order of Your stocks (L4), month lines and Today's loading.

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
@Suite("Market today and Your stocks (E3, L4)")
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

    // MARK: Your stocks (Slice L, L4)
    //
    // These replace the E3 tests of `PricesYouCareAbout.rows`, which pinned two
    // lists: level rows, one per price (a stock with two plans was two rows),
    // then the followed stocks without one. L4 (Jimmy, 2026-12-28): each stock
    // appears once, a price is a line inside its card, so the contract changed.

    @Test("one card per stock: cards with a price first, nearest first, then the most unusual moves")
    func cardOrder() {
        let moves = [
            "NVDA": move("NVDA", price: 140, ratio: 0.5), "AAPL": move("AAPL", price: 230, ratio: -2.1),
            "MSFT": move("MSFT", price: 500, ratio: 1.2), "TSLA": move("TSLA", price: 400, ratio: nil),
            "AMD": move("AMD", price: 200, ratio: 0.1), "IBM": move("IBM", price: 300, ratio: 3.0),
        ]
        let trades = [
            PricesYouCareAbout.LevelRow(symbol: "AMD", source: .trade(id: "t1", name: "Entry"), level: 230),  // 15%
            PricesYouCareAbout.LevelRow(symbol: "IBM", source: .trade(id: "t2", name: "Target"), level: 303), // 1%
        ]
        let cards = YourStocks.cards(
            watchlist: ["nvda", "AAPL", "MSFT", "TSLA"], holdings: ["MSFT", "META"],
            trades: trades, watched: ["NVDA": WatchedPrice(level: 147)], moves: moves  // 5% away
        )
        // IBM and AMD have plans but aren't followed: they still get a card.
        #expect(cards.map(\.symbol) == ["IBM", "NVDA", "AMD", "AAPL", "MSFT", "META", "TSLA"])
        #expect(Set(cards.map(\.symbol)).count == cards.count)
        #expect(cards[1].nearest?.source == .watched && cards[1].follow == .watchlist)
        #expect(cards[0].follow == .plan)
        #expect(cards.first { $0.symbol == "META" }?.follow == .holding)
        #expect(cards.first { $0.symbol == "AAPL" }?.nearest == nil)
    }

    @Test("REGRESSION: a stock with two plans is one card, its nearest price shown, \"2 plans\"")
    func twoPlansOneCard() {
        let trades = [
            PricesYouCareAbout.LevelRow(symbol: "NVDA", source: .trade(id: "a", name: "Entry"), level: 130),   // $10 away
            PricesYouCareAbout.LevelRow(symbol: "NVDA", source: .trade(id: "b", name: "Entry"), level: 138.81), // $1.19
        ]
        let cards = YourStocks.cards(watchlist: ["NVDA"], holdings: [], trades: trades, watched: [:],
                                     moves: ["NVDA": move("NVDA", price: 140, ratio: 0.5)])
        #expect(cards.count == 1)
        #expect(cards[0].nearest?.level == 138.81)
        #expect(cards[0].countText == "2 plans")
        #expect(YourStocks.priceLine(cards[0].nearest!, price: 140) == "Entry $138.81 · $1.19 below the price")
    }

    @Test("an open trade's give-up price and target are one plan; with a watched price, \"2 prices\"")
    func countsPlansNotLevels() {
        let trades = [
            PricesYouCareAbout.LevelRow(symbol: "MSFT", source: .trade(id: "t", name: "Give-up price"), level: 480),
            PricesYouCareAbout.LevelRow(symbol: "MSFT", source: .trade(id: "t", name: "Target"), level: 520),
        ]
        let moves = ["MSFT": move("MSFT", price: 515, ratio: 1)]
        let one = YourStocks.cards(watchlist: ["MSFT"], holdings: [], trades: trades, watched: [:], moves: moves)
        #expect(one[0].plans == 1 && one[0].countText == nil)
        #expect(one[0].nearest?.name == "Target")
        #expect(YourStocks.priceLine(one[0].nearest!, price: 515) == "Target $520.00 · $5.00 above the price")
        let two = YourStocks.cards(watchlist: ["MSFT"], holdings: [], trades: trades,
                                   watched: ["MSFT": WatchedPrice(level: 600)], moves: moves)
        #expect(two[0].countText == "2 prices" && two[0].watched)
    }

    @Test("a holding can have a watched price; with no price today the card says the level alone")
    func holdingWatched() {
        let cards = YourStocks.cards(watchlist: [], holdings: ["META"], trades: [],
                                     watched: ["META": WatchedPrice(level: 700)], moves: [:])
        #expect(cards.map(\.symbol) == ["META"] && cards[0].watched)
        #expect(YourStocks.priceLine(cards[0].nearest!, price: nil) == "Watching $700.00")
    }

    @Test("the largest companies stand in only while the user has no stocks and no plans")
    func largestStandIn() {
        let none = YourStocks.cards(watchlist: [], holdings: [], largest: ["AAPL", "MSFT"], trades: [], watched: [:], moves: [:])
        #expect(none.map(\.follow) == [.largest, .largest])
        let plan = [PricesYouCareAbout.LevelRow(symbol: "IBM", source: .trade(id: "t", name: "Entry"), level: 300)]
        let withPlan = YourStocks.cards(watchlist: [], holdings: [], largest: ["AAPL"], trades: plan, watched: [:], moves: [:])
        #expect(withPlan.map(\.symbol) == ["IBM"])
    }

    @Test("REGRESSION: Today's wait for the trades joins the tab's read and sends no second one")
    func plansLoadIfNeeded() async {
        let transport = MockTransport()
        transport.stub("list_trades_api_trades_get", .json(status: 200, "[]"))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
        // The tab view's read starts first, as at launch; Today waits beside it.
        let tab = Task { await session.plans.refresh() }
        await session.plans.loadIfNeeded()
        await tab.value
        await session.plans.loadIfNeeded()
        let reads = transport.requests.filter { $0.operationID == "list_trades_api_trades_get" }
        #expect(reads.count == 1)
        #expect(session.plans.loadedAt != nil)
    }

    @Test("a watched price on a stock no longer followed is not shown")
    func watchedNeedsFollow() {
        let cards = YourStocks.cards(watchlist: ["AAPL"], holdings: [], trades: [],
                                     watched: ["TSLA": WatchedPrice(level: 1)], moves: [:])
        #expect(cards.map(\.symbol) == ["AAPL"] && cards[0].nearest == nil)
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
        // Changed in Slice L (L4): this used to pin "never asked again today"
        // after a time out, which left a first launch with no lines at all.
        // A time out now gets exactly one more try; a second time out none.
        await lines.load(["SLOW"])
        #expect(await counter.asked.count == 4)
        await lines.load(["SLOW"])
        #expect(await counter.asked.count == 4)
    }

    @Test("REGRESSION: lines that ran out of time on a cold server arrive at the next load")
    func monthLinesAfterATimeOut() async {
        let counter = Counter()
        let lines = MonthLines(limit: .milliseconds(50), today: { "2026-12-28" }) { symbols in
            await counter.add(symbols)
            // The first request is slow (the server is cold); the next is not.
            if await counter.asked.count == 1 { try await Task.sleep(for: .seconds(5)) }
            return Dictionary(uniqueKeysWithValues: symbols.map { ($0, [1, 2, 3]) })
        }
        await lines.load(["NVDA", "AAPL"])
        #expect(lines.lines.isEmpty)
        await lines.load(["NVDA", "AAPL", "TSLA"])
        #expect(await counter.asked == [["NVDA", "AAPL"], ["NVDA", "AAPL", "TSLA"]])
        #expect(lines.lines.keys.sorted() == ["AAPL", "NVDA", "TSLA"])
        await lines.load(["NVDA", "AAPL", "TSLA"])   // all kept: nothing asked
        #expect(await counter.asked.count == 2)
    }

    @Test("a month-lines request that failed is not asked again that day")
    func monthLinesFailure() async {
        struct Down: Error {}
        let counter = Counter()
        let lines = MonthLines(limit: .seconds(5), today: { "2026-12-28" }) { symbols in
            await counter.add(symbols)
            throw Down()
        }
        await lines.load(["NVDA"])
        await lines.load(["NVDA"])
        #expect(await counter.asked.count == 1)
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
