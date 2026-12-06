import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp E4: the panel's arithmetic, what it asks for, and what it keeps.

private let server = URL(string: "https://api.test")!

private func point(_ t: String, _ v: Double) -> MarketPoint { MarketPoint(t: t, v: v) }

/// A daily series of 1M: Nov 6 (275) … Dec 4 (330), five points.
private let dailyPoints = [point("2026-11-06", 275), point("2026-11-13", 280), point("2026-11-20", 290),
                           point("2026-11-27", 300), point("2026-12-04", 330)]

private func series(_ range: String, _ points: [MarketPoint], first: MarketPoint? = nil, covered: Bool = true) -> MarketSeries {
    MarketSeries(asOf: Date(timeIntervalSince1970: 1_796_500_000), basis: "split_adjusted_close", basisText: "x",
                 changePct: nil, covered: covered, first: first ?? points.first, firstLabel: nil, historyStarts: nil,
                 id: "gld", interval: nil, last: points.last, lastAt: nil, lastIsLive: nil, points: points, range: range,
                 reason: nil, symbol: "GLD", through: nil, warnings: nil)
}

private let seriesJSON = """
{"id":"gld","symbol":"GLD","range":"1M","covered":true,"basis":"split_adjusted_close","basis_text":"x",
 "as_of":"2026-12-07T15:00:00Z","points":[{"t":"2026-11-06","v":275.0},{"t":"2026-12-04","v":330.0}],
 "first":{"t":"2026-11-06","v":275.0},"last":{"t":"2026-12-04","v":330.0},"change_pct":0.2,"warnings":[]}
"""

private let moversJSON = """
{"id":"sp500","members":"large_company_list","member_count":522,"ranked":484,"prices_pending":true,
 "top":[{"symbol":"S","start_close":10,"end_close":12,"change_pct":0.2}],"bottom":[],"warnings":[]}
"""

@MainActor
@Suite("Market today panel (E4)")
struct MarketPanelTests {
    // MARK: Arithmetic (R28, R29)

    @Test("change is last ÷ first − 1, and the read-out carries the date and the change since the first")
    func changeAndReadout() {
        #expect(MarketPanelMath.change(from: 275, to: 330) == 0.19999999999999996)
        #expect(MarketPanelMath.change(from: 0, to: 330) == nil)
        #expect(MarketPanelMath.readout(point("2026-11-20", 290), from: point("2026-11-06", 275), unit: "usd")
                == "Nov 20 · $290.00 · +5.45% since Nov 6")
        #expect(MarketPanelMath.readout(point("2026-12-04T20:55:00+00:00", 7297.07), from: point("2026-12-03", 7405.98),
                                         unit: "points")
                == "Dec 4, 3:55 PM · 7,297.07 · -1.47% since Dec 3")
        #expect(MarketPanelMath.selection(point("2026-11-13", 280), point("2026-11-27", 300)) == "Nov 13 – Nov 27 · +7.14%")
    }

    @Test("dates carry their year when what is shown spans years or isn't this year (R29, R35)")
    func years() throws {
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-06T18:00:00Z"))
        // 1M inside one year: no year.
        let month = [point("2026-11-04", 7688.62), point("2026-11-20", 6910.39), point("2026-12-04", 7297.07)]
        #expect(!MarketPanelMath.spansYears(month))
        #expect(MarketPanelMath.readout(month[1], from: month[0], unit: "points", withYear: false, now: now)
                == "Nov 20 · 6,910.39 · -10.12% since Nov 4")
        // 1Y crosses a year: every date carries it.
        let year = [point("2025-12-04", 6800.0), point("2026-03-02", 7000.0), point("2026-12-04", 7297.07)]
        #expect(MarketPanelMath.spansYears(year))
        #expect(MarketPanelMath.readout(year[1], from: year[0], unit: "points", withYear: true, now: now)
                == "Mar 2, 2026 · 7,000.00 · +2.94% since Dec 4, 2025")
        #expect(MarketPanelMath.selection(year[0], year[2], withYear: true, now: now)
                == "Dec 4, 2025 – Dec 4, 2026 · +7.31%")
        // 10Y: the reviewer's read-out.
        let tenYears = [point("2016-12-02", 2191.95), point("2022-10-05", 3783.28), point("2026-12-04", 7297.07)]
        #expect(MarketPanelMath.spansYears(tenYears))
        #expect(MarketPanelMath.readout(tenYears[1], from: tenYears[0], unit: "points", withYear: true, now: now)
                == "Oct 5, 2022 · 3,783.28 · +72.60% since Dec 2, 2016")
        // A lone date outside the current year carries its year anyway.
        #expect(MarketPanelMath.label("2025-11-03", now: now) == "Nov 3, 2025")
        #expect(MarketPanelMath.label("2026-11-03", now: now) == "Nov 3")
    }

    @Test("a zoom is the points between two indexes, both kept, and its change uses them")
    func zoom() {
        let zoomed = MarketPanelMath.slice(dailyPoints, 1...3)
        #expect(zoomed.map(\.t) == ["2026-11-13", "2026-11-20", "2026-11-27"])
        #expect(MarketPanelMath.change(from: zoomed.first!.v, to: zoomed.last!.v)! - (300.0 / 280 - 1) == 0)
        #expect(MarketPanelMath.slice(dailyPoints, 3...99).count == 2)
    }

    // MARK: Ranges (R30)

    @Test("a range the stored history doesn't reach is not offered, and says where it starts")
    func offered() {
        var entry = MarketToday.starters[0]
        entry.ranges = ["1D", "1W", "1M", "3M"]
        entry.historyStarts = "2025-11-03"
        #expect(MarketPanelMath.offered(entry) == [.d1, .w1, .m1, .m3])
        #expect(MarketPanelMath.notOfferedLine(entry) == "Stored prices for this start on Nov 3, 2025.")
        entry.historyStarts = nil
        #expect(MarketPanelMath.notOfferedLine(entry) == "Livermore has no stored daily prices for this yet.")
    }

    // MARK: What the stocks are asked for (R32)

    @Test("1D asks for the day; a range from its first date to the latest price")
    func moversWholeRange() {
        let day = series("1D", [point("2026-12-04T14:30:00+00:00", 1), point("2026-12-04T15:00:00+00:00", 2)],
                         first: point("2026-12-03", 1))
        #expect(MarketPanelMath.moversQuery(range: .d1, series: day, span: 0...1) == .init(start: nil, end: nil))
        let week = series("1W", [point("2026-11-30T14:30:00+00:00", 1), point("2026-12-04T20:30:00+00:00", 2)],
                          first: point("2026-11-27", 1))
        // Inside 1W a selection doesn't re-rank: the whole week.
        #expect(MarketPanelMath.moversQuery(range: .w1, series: week, span: 0...1) == .init(start: "2026-11-27", end: nil))
        #expect(MarketPanelMath.moversQuery(range: .m1, series: series("1M", dailyPoints), span: nil)
                == .init(start: "2026-11-06", end: nil))
        #expect(MarketPanelMath.wholeRangeNote(.d1) == "Stocks are ranked for the whole day.")
        #expect(MarketPanelMath.wholeRangeNote(.w1) == "Stocks are ranked for the whole week.")
        #expect(MarketPanelMath.wholeRangeNote(.m1) == nil)
    }

    @Test("a daily selection asks for its two dates, or the latest price when it ends on the last point")
    func moversSelection() {
        let month = series("1M", dailyPoints)
        #expect(MarketPanelMath.moversQuery(range: .m1, series: month, span: 1...3) == .init(start: "2026-11-13", end: "2026-11-27"))
        #expect(MarketPanelMath.moversQuery(range: .m1, series: month, span: 2...4) == .init(start: "2026-11-20", end: nil))
    }

    // MARK: What is kept (R37)

    @Test("a daily range is asked for once a session; prices through the day again after a minute")
    func seriesCache() async {
        let transport = MockTransport()
        transport.stub("market_series_api_today_markets__entry_id__series_get", .json(status: 200, seriesJSON))
        let clock = Clock(Date(timeIntervalSince1970: 1_796_500_000))
        let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
        let store = MarketPanelStore(service: MarketTodayService(client: client), today: TodayService(client: client),
                                     now: { clock.now })
        await store.load("gld", .m1)
        await store.load("gld", .m1)
        #expect(transport.requests.count == 1)
        #expect(store.series[.init(id: "gld", range: .m1)]?.changePct == 0.2)
        await store.load("gld", .d1)
        clock.now += 30
        await store.load("gld", .d1)
        #expect(transport.requests.count == 2)
        clock.now += 31
        await store.load("gld", .d1)
        #expect(transport.requests.count == 3)
        // The kept chart stays while a new one is asked for, and after a failure.
        transport.stub("market_series_api_today_markets__entry_id__series_get", .failure)
        clock.now += 61
        await store.load("gld", .d1)
        #expect(store.series[.init(id: "gld", range: .d1)] != nil)
    }

    @Test("the stocks are asked for once per query and never again on their own, even with prices pending")
    func moversOnce() async {
        let transport = MockTransport()
        transport.stub("market_movers_api_today_markets__entry_id__movers_get", .json(status: 200, moversJSON))
        let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
        let store = MarketPanelStore(service: MarketTodayService(client: client), today: TodayService(client: client))
        let query = MarketPanelMath.MoversQuery(start: "2026-11-06", end: nil)
        await store.loadMovers("sp500", query)
        await store.loadMovers("sp500", query)
        #expect(transport.requests.count == 1)
        #expect(transport.requests[0].path.contains("start=2026-11-06"))
        #expect(!transport.requests[0].path.contains("end="))
        let got = store.movers[.init(id: "sp500", query: query)]
        #expect(got?.ranked == 484 && got?.top?.first?.symbol == "S")
    }

    @Test("a backend that switches the stocks off is shown as it says, with no app change")
    func moversSwitchedOff() async {
        let transport = MockTransport()
        transport.stub("market_movers_api_today_markets__entry_id__movers_get", .json(status: 200,
            #"{"id":"sp500","members":null,"reason":"Livermore has no member list for this index."}"#))
        let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
        let store = MarketPanelStore(service: MarketTodayService(client: client), today: TodayService(client: client))
        let query = MarketPanelMath.MoversQuery(start: nil, end: nil)
        await store.loadMovers("sp500", query)
        let got = store.movers[.init(id: "sp500", query: query)]
        #expect(got?.members == nil && got?.reason == "Livermore has no member list for this index.")
        #expect((got?.top ?? []).isEmpty)
    }

    @Test("1D's × a normal day is read once per symbol")
    func ratioOnce() async {
        let transport = MockTransport()
        transport.stub("moves_api_today_moves_get", .json(status: 200,
            #"{"market_open":false,"moves":[{"symbol":"^GSPC","ratio":-1.2,"range_sessions":14,"range_behind":false}]}"#))
        let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
        let store = MarketPanelStore(service: MarketTodayService(client: client), today: TodayService(client: client))
        await store.loadRatio("^GSPC")
        await store.loadRatio("^GSPC")
        #expect(transport.requests.count == 1)
        #expect(store.ratios["^GSPC"] == .some(-1.2))
    }
}

private final class Clock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}
