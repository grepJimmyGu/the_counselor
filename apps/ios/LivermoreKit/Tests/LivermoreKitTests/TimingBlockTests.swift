import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp I3: Timing, drawn. Every word, every ordering rule, and the one place
// the exit profile's sign is turned back.

private let en = Locale(identifier: "en_US")

@MainActor
@Suite("Your trading: timing, drawn (I3)")
struct TimingBlockTests {
    @Test("every closed position as a line, newest first as sent; same-day ones listed apart")
    func positions() async throws {
        let timing = try await decodeTiming(DemoTrading.timing)
        let p = try #require(TimingBlock.positions(timing, locale: en))
        #expect(p.lines.count == 28 && p.sameDay.count == 3 && p.undrawn == 0)
        let firstDrawn = try #require(timing.episodes?.first { $0.closedOn != nil && $0.sameDay != true })
        #expect(p.lines.first?.symbol == firstDrawn.symbol && p.capped == nil)
        // Still-held positions have no sale or ring: left out, and said so.
        #expect(p.lines.allSatisfy { $0.episode.closedOn != nil } && p.stillHeld == "2 still held: an open position has no sale or ring yet, so they aren't drawn.")
        #expect(TimingBlock.stillHeldLine(1) == "1 still held: an open position has no sale or ring yet, so it isn't drawn." && TimingBlock.stillHeldLine(0) == nil)
        #expect(p.low < 0 && p.high > 0)        // entry (0) always on the scale
        #expect(p.lines.allSatisfy { $0.low <= 0 && $0.high >= 0 && $0.low >= p.low && $0.high <= p.high })
        #expect(TimingBlock.positionsShown == 12)
        let first = try #require(p.lines.first)
        #expect(first.spoken.hasPrefix("\(firstDrawn.symbol), "))
        #expect(first.spoken.contains("deepest fall") && first.spoken.contains("sold at"))
        // A position with no ring says nothing about 20 days after.
        let json = #"{"episodes":[{"symbol":"A","opened_on":"2026-01-02","closed_on":"2026-01-09","mae":-0.02,"mfe":0.03,"realised_return":0.01,"same_day":false}],"episodes_count":1,"coverage":{"episodes_total":1,"episodes_analysed":1,"symbols_measured":1}}"#
        let lone = try #require(TimingBlock.positions(try await decodeTiming(json), locale: en)?.lines.first)
        #expect(lone.ring == nil && !lone.spoken.contains("20 trading days later"))
        #expect(lone.spoken == "A, Jan 2, 2026 to Jan 9, 2026: deepest fall -2.0%, best point +3.0%, sold at +1.0%.")
        #expect(TimingBlock.sameDayWhy.hasPrefix("Opened and closed the same day"))
    }

    @Test("capped: says how many of how many are drawn")
    func capped() async throws {
        let json = #"{"episodes":[{"symbol":"A","opened_on":"2026-01-02","closed_on":"2026-01-09","mae":-0.02,"mfe":0.03,"realised_return":0.01,"same_day":false}],"episodes_count":240,"coverage":{"episodes_total":240,"episodes_analysed":240,"symbols_measured":1}}"#
        let p = try #require(TimingBlock.positions(try await decodeTiming(json)))
        #expect(p.capped == "The 1 newest of 240 measured positions.")
    }

    @Test("after you buy reads as sent; after you sell is turned back on the phone")
    func profiles() async throws {
        let timing = try await decodeTiming(DemoTrading.timing)
        let buy = try #require(TimingBlock.afterBuy(timing))
        #expect(buy.points.map(\.horizon) == [1, 3, 5, 10, 20] && buy.consistent)
        #expect(buy.points.last?.median == 0.041)
        let sell = try #require(TimingBlock.afterSell(timing))
        // Wire: median −0.045, q1 −0.063, q3 −0.027 at 20 days (negated).
        let twenty = try #require(sell.points.last)
        #expect(twenty.median == 0.045)
        #expect(abs((twenty.q1 ?? 0) - 0.027) < 1e-12 && abs((twenty.q3 ?? 0) - 0.063) < 1e-12)
        #expect(sell.title == "The stock after you sell" && sell.subtitle.contains("last sale"))
        #expect(sell.spoken.hasPrefix("The stock after you sell. 1 day: middle value"))
    }

    @Test("REGRESSION: a still-held position filed under a buy test keeps the rows adding up to the measured total")
    func REGRESSION_heldPositionUnderBuyTest() async throws {
        // Symptom (da328c8): "None of the tests" was measured − still held −
        // counted, but a held position can be filed under early_entry
        // (classify.py reads entry markouts only), so the rows summed to
        // less than the positions measured. Case built by the planner: bought
        // at 100, 95 the next week, 110 twenty days on, never sold.
        let json = #"{"leaks":[],"setups":[],"outcomes":{"early_entry":1,"panic_exit":1},"excursions":{"winner_n":0,"loser_n":0},"episodes_open":1,"coverage":{"episodes_total":4,"episodes_analysed":4,"symbols_measured":2,"excluded":[]}}"#
        let timing = try await decodeTiming(json)
        let rows = try #require(TimingBlock.outcomes(timing))
        #expect(rows.map(\.count).reduce(0, +) == 4)
        #expect(rows.first { $0.key == "early_entry" }?.count == 1 && rows.last?.count == 2)
        #expect(TimingBlock.outcomesCounted(timing)?.hasPrefix("Every measured position is counted: 4, of which 1 is still held.") == true)
    }

    @Test("the numbers under a profile chart: headed columns, or worded out")
    func profileTable() async throws {
        let timing = try await decodeTiming(DemoTrading.timing)
        let buy = try #require(TimingBlock.afterBuy(timing))
        let first = try #require(buy.points.first)
        #expect(TimingBlock.profileColumns(consistent: true) == ["Trading days after", "Middle value", "Middle half", "Positions"])
        #expect(TimingBlock.profileCells(first, consistent: true) == ["1", "-0.6%", "-2.6% to +1.4%", "28"])
        #expect(TimingBlock.profileLine(first, consistent: true) == "1 trading day after: middle value -0.6%, middle half -2.6% to +1.4%, 28 positions")
        // No consistent pattern: no middle value column, as the chart draws no line.
        #expect(TimingBlock.profileColumns(consistent: false) == ["Trading days after", "Middle half", "Positions"])
        #expect(TimingBlock.profileCells(first, consistent: false) == ["1", "-2.6% to +1.4%", "28"])
    }

    @Test("turned back: median to minus median, q1 to minus q3, q3 to minus q1")
    func turnedBack() {
        let h = Components.Schemas.HorizonView(horizon: 5, median: -0.02, n: 9, q1: -0.05, q3: 0.01)
        let p = TimingBlock.turnedBack(h)
        #expect(p.median == 0.02 && p.q1 == -0.01 && p.q3 == 0.05 && p.n == 9 && p.horizon == 5)
    }

    @Test("no consistent pattern: band only, and the words say so")
    func noPattern() async throws {
        let timing = try await decodeTiming(DemoTrading.timingNoPattern)
        let buy = try #require(TimingBlock.afterBuy(timing))
        #expect(!buy.consistent && !buy.spoken.contains("middle value"))
        #expect(buy.spoken.hasSuffix(TimingBlock.noPattern))
        #expect(TimingBlock.noPattern == "No consistent pattern: at every horizon the middle half of these moves spans zero.")
    }

    @Test("which test each position met: every test in order, none last, counts and what-ifs")
    func outcomes() async throws {
        let rows = try #require(TimingBlock.outcomes(try await decodeTiming(DemoTrading.timing)))
        #expect(rows.map(\.key) == ["chased", "early_entry", "panic_exit", "premature_exit", "giveback",
                                    "trend_exhaustion_exit", "efficient_stop", "none"])
        // Changed openly in the I3 review: every measured position is counted,
        // still held included (a buy-side test can be met before a sale), so
        // "none" is 33 measured − 22 counted = 11, of which 2 are still held.
        #expect(rows.map(\.count) == [1, 2, 7, 3, 4, 2, 3, 11])
        #expect(TimingBlock.outcomesTitle == "Which test each position met")
        let timing = try await decodeTiming(DemoTrading.timing)
        #expect(TimingBlock.outcomesCounted(timing) == "Every measured position is counted: 33, of which 2 are still held. A position still held can meet a buy-side test; until it is sold it meets none of the sale-side ones.")
        #expect(TimingBlock.outcomesCounted(try await decodeTiming(DemoTrading.timingNoPattern)) == nil)
        #expect(rows.filter(\.costly).map(\.key) == ["chased", "early_entry", "panic_exit", "premature_exit", "giveback"])
        #expect(rows[2].whatIf == "A what-if: $960.20 on 7 trades" && rows[2].countText == "7 positions")
        #expect(rows[0].countText == "1 position" && rows[0].whatIf == "A what-if: $95.00 on 1 trade")
        #expect(rows[5].whatIf == nil && rows[7].title == "None of the tests")
        #expect(rows[5].title == "You sell after the position was 10% or more ahead at its best, and the stock falls in the days after")
        #expect(rows[6].title == "You sell at a loss, and the stock is 3% or more lower 20 trading days on")
        #expect(TimingBlock.outcomeTitles["giveback"] == "You get well ahead, then keep less than half of it")
    }

    @Test("a costly test's what-if says it is one")
    func whatIf() {
        for key in ["premature_exit", "panic_exit", "giveback", "early_entry", "chased", "other"] {
            #expect(TimingBlock.whatIf(key).hasPrefix("A what-if:"))
        }
    }

    @Test("kept of the best gain, with its count")
    func kept() async throws {
        let k = try #require(TimingBlock.kept(try await decodeTiming(DemoTrading.timing)))
        #expect(k.value == "46%" && k.share == 0.46)
        #expect(k.line == "Of the best gain while you held, you kept 46%, the middle value of 14 winning trades.")
    }

    @Test("by setup: worded as the test at the buy, in classify.py's order, unclassified last")
    func setups() async throws {
        let rows = try #require(TimingBlock.setups(try await decodeTiming(DemoTrading.timing)))
        #expect(rows.map(\.key) == ["extended_momentum", "breakout", "pullback", "oversold", "trend_continuation", "unclassified"])
        let em = rows[0]
        #expect(em.test == "RSI 70 or more, 10% or more above the 20-day average, and up 5% or more in 5 days")
        // Changed openly in the I1 review: positions include any still held;
        // the win rate is over those with a result, shown when they differ.
        #expect(em.positions == "6" && em.withResult == "5" && em.wins == "1 of 5" && em.result == "-2.7%" && em.deepest == "-6.8%" && em.kept == "18%")
        #expect(rows.last?.test == "None of these" && rows.last?.positions == "5" && rows.last?.withResult == nil && rows.last?.wins == "2 of 5")
        #expect(TimingBlock.setupColumns == ["Positions", "With a result", "Wins", "Middle result", "Middle deepest fall", "Middle share kept"])
    }

    @Test("nothing measured draws nothing")
    func nothing() async throws {
        let t = try await decodeTiming(DemoTrading.timingNone)
        #expect(TimingBlock.positions(t) == nil && TimingBlock.outcomes(t) == nil && TimingBlock.setups(t) == nil)
        #expect(TimingBlock.afterBuy(t) == nil && TimingBlock.kept(t) == nil)
    }
}
