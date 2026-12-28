import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Today: a normal day under the floor is not rated, and an ex-dividend day
// says so (2026-12-12; Jimmy: "SGOV always shows as the biggest improvement").

private func move(
    _ symbol: String, ratio: Double? = nil, movePct: Double? = 0.001, behind: Bool = false,
    floor: Bool = false, exDividend: Double? = nil
) -> TodayMove {
    TodayMove(exDividend: exDividend, movePct: movePct, rangeBehind: behind, rangeBelowFloor: floor,
              ratio: ratio, symbol: symbol)
}

@Suite("Today: the floor on a normal day")
struct TodayFloorTests {
    @Test("a holding under the floor: smallest tile, its own caption, no dashed border even if behind")
    func style() {
        let style = TileStyle(move: move("SGOV", movePct: 0.0005, behind: true, floor: true))
        #expect(style.isBelowFloor && !style.isStale)
        #expect(style.weight == TileStyle.minimumWeight && style.strength == 0)
        #expect(TileStyle.caption(move("SGOV", floor: true)) == "normal day under 0.10%")
        #expect(TileStyle.caption(move("KO", ratio: -0.55)) == "0.6× a normal day")
        #expect(TileStyle.caption(move("NEW")) == nil)
    }

    @Test("tiles: rated first by how unusual, then out of date, then under the floor, then no reading")
    func tileOrder() {
        let order = TodayOrder.rank([
            move("SGOV", floor: true), move("NEW"), move("SPY", ratio: 0.14),
            move("KO", ratio: -0.55), move("OLD", ratio: 3.0, behind: true), move("NVDA", ratio: 0.18),
        ]).map(\.symbol)
        #expect(order == ["KO", "NVDA", "SPY", "OLD", "SGOV", "NEW"])
    }

    /// Was a test of `PricesYouCareAbout.rows`' plain rows; Slice L (L4)
    /// moved the same order onto Today's one list of cards.
    @Test("Your stocks: a floored holding after every rated one, before no reading")
    func rowOrder() {
        let moves: [String: TodayMove] = [
            "SGOV": move("SGOV", floor: true), "AAPL": move("AAPL", ratio: -0.39),
            "KO": move("KO", ratio: -0.55), "SPY": move("SPY", ratio: 0.14),
        ]
        let cards = YourStocks.cards(
            watchlist: ["SGOV", "AAPL"], holdings: ["KO", "SPY", "NEW"], trades: [], watched: [:], moves: moves
        )
        #expect(cards.map(\.symbol) == ["KO", "AAPL", "SPY", "SGOV", "NEW"])
    }

    @Test("the ex-dividend line: with the rating clause on a rated row, without it on a floored one")
    func exDividend() {
        #expect(TileStyle.exDividendText(move("KO", ratio: 0.3, exDividend: 0.51))
                == "ex-dividend, $0.51 a share; rated with it added back")
        #expect(TileStyle.exDividendText(move("SGOV", floor: true, exDividend: 0.38)) == "ex-dividend, $0.38 a share")
        #expect(TileStyle.exDividendText(move("KO", ratio: 0.3)) == nil)
        #expect(TileStyle.exDividendText(nil) == nil)
    }

    @Test("the Unusual today note names the floor and the dividend")
    func methodNote() {
        #expect(MethodNote.unusualToday.method.contains("under 0.10% of its price is not rated"))
        #expect(MethodNote.unusualToday.method.contains("the rating is measured with the dividend added back; the move shown is still the price's own"))
        #expect(TodayFloor.fraction == 0.001)
    }
}
