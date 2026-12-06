import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp C2: Today's tiles, wording, list, screenshot reading, and the
// typical day on completed sessions.

private func move(_ symbol: String, ratio: Double? = nil, behind: Bool = false, session: String? = "2026-12-04") -> TodayMove {
    TodayMove(movePct: ratio.map { $0 * 0.02 }, rangeBehind: behind, ratio: ratio, sessionDate: session, symbol: symbol)
}

@MainActor
@Suite("Today")
struct TodayTests {
    // MARK: Tiles

    @Test("the treemap fills the same frame for 1, 6, 12 and 30 stocks, each area in proportion")
    func treemapFillsAFixedFrame() {
        let frame = TileLayout.Rect(x: 0, y: 0, width: 358, height: 281)
        for count in [1, 6, 12, 30] {
            let weights = (0..<count).map { Double($0 % 7) * 0.4 + 0.25 }
            let rects = TileLayout.squarify(weights, in: frame)
            #expect(rects.count == count)
            let total = weights.reduce(0, +)
            for (w, r) in zip(weights, rects) {
                #expect(abs(r.area - frame.area * w / total) < 0.01)
                #expect(r.x >= -0.001 && r.y >= -0.001)
                #expect(r.x + r.width <= frame.width + 0.001 && r.y + r.height <= frame.height + 0.001)
            }
            #expect(abs(rects.reduce(0) { $0 + $1.area } - frame.area) < 0.5)
        }
    }

    @Test("a tile's weight is its ratio, never under the minimum; a stale or unknown one is the minimum")
    func tileWeights() {
        #expect(move("A", ratio: 2.4).style.weight == 2.4)
        #expect(move("B", ratio: -0.1).style.weight == TileStyle.minimumWeight)
        #expect(move("C").style.weight == TileStyle.minimumWeight)
        #expect(move("C").style.strength == 0 && move("C").style.direction == .flat)
        let stale = move("D", ratio: 3.0, behind: true).style
        #expect(stale.weight == TileStyle.minimumWeight && stale.isStale)
        #expect([0.3, 0.7, 1.5, 2.5].map { move("E", ratio: -$0).style.strength } == [1, 2, 3, 4])
        #expect(move("F", ratio: -1.5).style.direction == .down)
        #expect(TileStyle.ratioText(-1.44) == "1.4× a normal day")
    }

    // MARK: Which session

    @Test("closed, the move is named for its session, never today")
    func wording() throws {
        let saturday = try #require(ISO8601DateFormatter().date(from: "2026-12-05T16:00:00Z"))
        #expect(MoveWording.label(marketOpen: true, sessionDate: "2026-12-07", now: saturday) == "Today's move")
        #expect(MoveWording.label(marketOpen: false, sessionDate: "2026-12-04", now: saturday) == "Friday's move")
        #expect(MoveWording.label(marketOpen: false, sessionDate: "2026-11-24", now: saturday) == "Nov 24's move")
        #expect(MoveWording.header(marketOpen: false, sessionDate: "2026-12-04", now: saturday) == "Prices from the close on Friday, Dec 4")
    }

    // MARK: The list

    @Test("the list is chunked by 50 and capped at 100, most recent first")
    func chunking() {
        let fiftyOne = (0..<51).map { "S\($0)" }
        #expect(TodayList.chunks(fiftyOne).map(\.count) == [50, 1])
        let watch = (0..<90).map { "W\($0)" }
        let held = (0..<11).map { "H\($0)" } + ["W0"]
        let combined = TodayList.combine(watchlist: watch, holdings: held)
        #expect(combined.total == 101 && combined.symbols.count == 100)
        #expect(combined.symbols.first == "W0" && combined.symbols.last == "H9")
        #expect(TodayList.chunks(combined.symbols).map(\.count) == [50, 50])
    }

    @MainActor
    @Test("101 symbols ask for 100, in two requests")
    func storeChunks() async {
        let transport = MockTransport()
        transport.stub("moves_api_today_moves_get", .json(status: 200, #"{"market_open":false,"moves":[]}"#))
        let session = AppSession(serverURL: URL(string: "https://api.test")!, store: InMemorySessionStore(), transport: transport)
        await session.today.refreshMoves((0..<101).map { "S\($0)" })
        let calls = transport.requests.filter { $0.operationID == "moves_api_today_moves_get" }
        #expect(calls.count == 2)
        #expect(calls[0].path.components(separatedBy: "%2C").count == 50 || calls[0].path.components(separatedBy: ",").count == 50)
        await session.today.refreshMoves((0..<51).map { "T\($0)" })
        #expect(transport.requests.filter { $0.operationID == "moves_api_today_moves_get" }.count == 4)
    }

    // MARK: A screenshot

    @Test("only tickers with a price on their row, below the status bar, count")
    func screenshotParser() {
        typealias P = ScreenshotTickers.Piece
        let pieces: [P] = [
            P(text: "9:41 AM", top: 0.015, left: 0.06),          // the status bar
            P(text: "Stocks", top: 0.05, left: 0.05),             // the title, top strip
            P(text: "Watchlist", top: 0.12, left: 0.05),          // a header: not ticker-shaped
            P(text: "NOW", top: 0.16, left: 0.05),                // ticker-shaped, no price on its row
            P(text: "Business news", top: 0.16, left: 0.40),
            P(text: "A", top: 0.22, left: 0.05),                  // Agilent, a real one-letter ticker
            P(text: "142.31", top: 0.222, left: 0.78),
            P(text: "Agilent Technologies", top: 0.245, left: 0.05),
            P(text: "AAPL", top: 0.30, left: 0.05),
            P(text: "$345.87", top: 0.301, left: 0.78),
            P(text: "-0.28%", top: 0.303, left: 0.90),
            P(text: "Apple Inc.", top: 0.325, left: 0.05),
            P(text: "BRK.B", top: 0.38, left: 0.05),
            P(text: "1,012.40", top: 0.381, left: 0.78),
            P(text: "AAPL", top: 0.45, left: 0.05),               // a repeat
            P(text: "345.87", top: 0.451, left: 0.78),
            P(text: "IT", top: 0.52, left: 0.05),                 // a word on a row with a time, not a price
            P(text: "10:30", top: 0.521, left: 0.78),
        ]
        #expect(ScreenshotTickers.candidates(pieces) == ["A", "AAPL", "BRK.B"])
    }

    // MARK: No stocks yet

    @Test("the starter list counts as no stocks until it is edited, even if edited back")
    func starterRule() throws {
        let defaults = try #require(UserDefaults(suiteName: "today-tests-\(UUID().uuidString)"))
        let watchlist = Watchlist(defaults: defaults)
        #expect(watchlist.isUntouchedStarter)
        watchlist.toggle("PLTR", name: "Palantir")
        #expect(!watchlist.isUntouchedStarter)
        watchlist.toggle("PLTR", name: "Palantir")  // back to the starters
        #expect(!watchlist.isUntouchedStarter)
        let fresh = try #require(UserDefaults(suiteName: "today-tests-\(UUID().uuidString)"))
        let other = Watchlist(defaults: fresh)
        #expect(other.add([.init(symbol: "aapl", name: "Apple"), .init(symbol: "pltr", name: "Palantir")]) == 1)
        #expect(other.symbols.first == "PLTR" && !other.isUntouchedStarter)
    }

    // MARK: The typical day

    @Test("the typical day uses completed sessions; a session under way is left out")
    func typicalDayOnCompletedSessions() throws {
        let utc = PerformanceSeries.utc
        let start = try #require(utc.date(from: DateComponents(year: 2026, month: 9, day: 1)))
        var closes: [DailyClose] = []
        var day = start
        while closes.count < 40 {
            if ![1, 7].contains(utc.component(.weekday, from: day)) {
                closes.append(DailyClose(date: day, close: 100, high: 102, low: 99))
            }
            day = utc.date(byAdding: .day, value: 1, to: day) ?? day
        }
        // Wednesday 2026-12-09, 11:00 New York: Dec 8 is the last completed session.
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-09T16:00:00Z"))
        let lastDay = try #require(utc.date(from: DateComponents(year: 2026, month: 12, day: 8)))
        let shifted = closes.enumerated().map { i, c in
            DailyClose(date: utc.date(byAdding: .day, value: -(closes.count - 1 - i), to: lastDay) ?? lastDay,
                       close: c.close, high: c.high, low: c.low)
        }
        let liveDay = try #require(utc.date(from: DateComponents(year: 2026, month: 12, day: 9)))
        // The session under way, from the live quote: a wide day so far.
        let withLive = shifted + [DailyClose(date: liveDay, close: 92, high: 101, low: 90)]
        let after = try #require(PriceLevels(closes: withLive, price: 92, now: now))
        #expect(abs(after.averageRange - 3.0) < 1e-9)   // 14 completed days of 3
        // Before C2 the live bar was in: (13 × 3 + 11) ÷ 14 = 3.5714.
        let before = (13 * 3.0 + 11) / 14
        #expect(abs(before - 3.5714) < 0.001 && after.averageRange < before)
    }
}
