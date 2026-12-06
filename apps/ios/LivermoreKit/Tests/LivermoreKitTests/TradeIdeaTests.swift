import Foundation
import Testing

@testable import LivermoreKit

// Revamp A3: the "Consider a trade" screen's arithmetic (plan §4) and the
// replay its odds and duration come from. Every expected figure here is
// worked by hand in the comment beside it.

private let start = Date(timeIntervalSince1970: 1_700_000_000)

private func bars(_ count: Int, _ close: (Int) -> Double, range: Double = 0) -> [DailyClose] {
    (0..<count).map { day in
        let price = close(day)
        return DailyClose(
            date: start.addingTimeInterval(Double(day) * 86_400), close: price,
            high: price * (1 + range), low: price * (1 - range)
        )
    }
}

private func call(strike: Double = 50, premium: Double = 2.40) -> TradeOption {
    TradeOption(kind: .call, strike: strike, premium: premium, expiration: "2027-01-15", days: 45, isEstimate: true, contractID: "C")
}

private func put(strike: Double = 48, premium: Double = 2.10) -> TradeOption {
    TradeOption(kind: .put, strike: strike, premium: premium, expiration: "2027-01-15", days: 45, isEstimate: true, contractID: "P")
}

@Suite("TradeIdea arithmetic")
struct TradeIdeaArithmeticTests {
    let rise = TradeIdea(instrument: .shares, entry: 50, giveUp: 47.50, target: 55, riskPercent: 1)

    @Test("shares at a size: budget, shares, loss, gain, break-even and ratio")
    func sharesAtSize() throws {
        // $40,000 × 1% = $400. $400 ÷ $2.50 = 160 shares.
        #expect(rise.budget(account: 40_000) == 400)
        #expect(rise.shares(account: 40_000) == 160)
        let payoff = try #require(TradePayoff(idea: rise, account: 40_000, option: nil))
        #expect(payoff.size == .shares(160))
        #expect(payoff.lose == 400)          // 160 × $2.50
        #expect(payoff.make == 800)          // 160 × $5.00
        #expect(payoff.ratio == 2)           // $5.00 ÷ $2.50
        // $2.50 ÷ ($2.50 + $5.00)
        #expect(abs(rise.breakEven - 1.0 / 3) < 1e-12)
    }

    @Test("shares are rounded down, never up past the budget")
    func roundedDown() {
        // $400 ÷ $3.00 = 133.3 → 133; 133 × $3 = $399, under the budget.
        let idea = TradeIdea(instrument: .shares, entry: 50, giveUp: 47, target: 56, riskPercent: 1)
        #expect(idea.shares(account: 40_000) == 133)
    }

    @Test("with no account value the payoff is per share and no size is given")
    func perShare() throws {
        let payoff = try #require(TradePayoff(idea: rise, account: nil, option: nil))
        #expect(payoff.size == .perShare)
        #expect(payoff.lose == 2.5 && payoff.make == 5)
        #expect(payoff.budget == nil)
        // An account value of zero is no account value.
        #expect(TradePayoff(idea: rise, account: 0, option: nil)?.size == .perShare)
    }

    @Test("prices in the wrong order blank the payoff and say what to fix")
    func wrongOrder() {
        let stopAbove = TradeIdea(instrument: .shares, entry: 50, giveUp: 52, target: 55)
        #expect(stopAbove.problem?.contains("For a rise") == true)
        #expect(TradePayoff(idea: stopAbove, account: 40_000, option: nil) == nil)
        #expect(stopAbove.bracket(priceNow: 50) == nil)

        // The same prices are the wrong way round for a put too.
        let asPut = TradeIdea(instrument: .put, entry: 50, giveUp: 47.5, target: 55)
        #expect(asPut.problem?.contains("For a put") == true)
        // A put needs give-up above, target below.
        let put = TradeIdea(instrument: .put, entry: 48.20, giveUp: 50.60, target: 43.40)
        #expect(put.problem == nil)
        #expect(TradeIdea(instrument: .shares, entry: 50, giveUp: 0, target: 55).problem == "Each price has to be above zero.")
    }

    @Test("risk is kept between 0.1% and 5%")
    func riskLimits() {
        #expect(TradeIdea(instrument: .shares, entry: 50, giveUp: 47.5, target: 55, riskPercent: 9).riskPercent == 5)
        #expect(TradeIdea(instrument: .shares, entry: 50, giveUp: 47.5, target: 55, riskPercent: 0).riskPercent == 0.1)
    }

    @Test("a call: contracts from the risk budget, the premium is the whole loss")
    func callAtSize() throws {
        let idea = TradeIdea(instrument: .call, entry: 50, giveUp: 47.5, target: 55, riskPercent: 1)
        // One contract costs $2.40 × 100 = $240. $400 ÷ $240 = 1.67 → 1.
        let payoff = try #require(TradePayoff(idea: idea, account: 40_000, option: call()))
        #expect(payoff.size == .contracts(1))
        #expect(abs(payoff.lose - 240) < 1e-9)
        // At $55 at expiry: (55 − 50 − 2.40) × 100 = $260.
        #expect(abs(payoff.make - 260) < 1e-9)
        #expect(abs(payoff.ratio - 260.0 / 240) < 1e-12)
        #expect(payoff.contractOverBudget == nil)

        // $100,000 × 2% = $2,000 ÷ $240 = 8.33 → 8 contracts.
        var bigger = idea
        bigger.riskPercent = 2
        #expect(TradePayoff(idea: bigger, account: 100_000, option: call())?.size == .contracts(8))
    }

    @Test("a contract costing more than the budget says so, and sizes to none")
    func overBudget() throws {
        let idea = TradeIdea(instrument: .call, entry: 50, giveUp: 47.5, target: 55, riskPercent: 1)
        // $10,000 × 1% = $100, under the $240 a contract costs.
        let payoff = try #require(TradePayoff(idea: idea, account: 10_000, option: call()))
        #expect(payoff.size == .contracts(0))
        #expect(abs((payoff.contractOverBudget ?? 0) - 240) < 1e-9)
        #expect(payoff.lose == 0 && payoff.make == 0)
    }

    @Test("a call whose target does not clear the strike and premium still loses, less than all of it")
    func callShortOfBreakEven() throws {
        let idea = TradeIdea(instrument: .call, entry: 50, giveUp: 47.5, target: 51)
        let payoff = try #require(TradePayoff(idea: idea, account: nil, option: call()))
        #expect(payoff.size == .perContract)
        // (51 − 50 − 2.40) × 100 = −$140.
        #expect(abs(payoff.make + 140) < 1e-9)
    }

    @Test("a put pays below the strike")
    func putPayoff() throws {
        let idea = TradeIdea(instrument: .put, entry: 48.20, giveUp: 50.60, target: 43.40)
        let payoff = try #require(TradePayoff(idea: idea, account: nil, option: put()))
        // (48 − 43.40 − 2.10) × 100 = $250; one contract costs $210.
        #expect(abs(payoff.make - 250) < 1e-9)
        #expect(abs(payoff.lose - 210) < 1e-9)
        // An option trade with no contract priced has no payoff yet.
        #expect(TradePayoff(idea: idea, account: nil, option: nil) == nil)
    }

    @Test("the steps are half a percent of the price, to the cent")
    func steps() {
        #expect(TradeIdea.step(price: 50) == 0.25)
        #expect(TradeIdea.step(price: 145.72) == 0.73)
        #expect(TradeIdea.step(price: 1.20) == 0.01)
    }

    @Test("the odds are read against break-even, three points either way")
    func reading() {
        #expect(TradeReading(odds: 0.40, breakEven: 1.0 / 3) == .ahead)     // +6.7 points
        #expect(TradeReading(odds: 0.35, breakEven: 1.0 / 3) == .about)     // +1.7
        #expect(TradeReading(odds: 0.30, breakEven: 1.0 / 3) == .behind)    // −3.3
    }
}

@Suite("TradeIdea starting prices")
struct TradeIdeaStartTests {
    @Test("the entry is the price now; give-up and target come from the key levels")
    func fromLevels() throws {
        // A flat 100 with 2% daily ranges: a typical day travels about $4.
        // Levels: the 20-day and 52-week high are 102, the lows 98, the
        // averages 100. None is a full range below, so give-up = 100 − 2 × 4.
        let levels = try #require(PriceLevels(closes: bars(260, { _ in 100 }, range: 0.02)))
        let typical = levels.averageRange
        let idea = TradeIdea.starting(.shares, price: 100, levels: levels)
        #expect(idea.entry == 100)
        #expect(abs(idea.giveUp - TradeIdea.cents(100 - 2 * typical)) < 1e-9)
        // No level is 2 × 8 = 16 above, so the target is exactly twice.
        #expect(abs(idea.target - TradeIdea.cents(100 + 2 * (100 - idea.giveUp))) < 0.011)
        #expect(idea.isValid)

        let putIdea = TradeIdea.starting(.put, price: 100, levels: levels)
        #expect(putIdea.giveUp > 100 && putIdea.target < 100 && putIdea.isValid)
    }

    @Test("a key level a full range away is used as the give-up price")
    func usesALevel() throws {
        // A climb from 60 to 119: the 52-week low (about 60) is far below,
        // and the 50-day average sits several ranges under the price.
        let levels = try #require(PriceLevels(closes: bars(260, { 60 + Double($0) * 0.23 }, range: 0.005)))
        let idea = TradeIdea.starting(.shares, price: levels.price, levels: levels)
        let below = levels.levels.map(\.price).filter { $0 <= levels.price - levels.averageRange }
        #expect(abs(idea.giveUp - TradeIdea.cents(below.max()!)) < 1e-9)
    }
}

@Suite("BracketTest, extended for the trade screen")
struct BracketTestExtensionTests {
    @Test("a put in a steady fall reaches its target every time, and in a climb its give-up price")
    func putMirrored() throws {
        let fall = try #require(BracketTest.run(
            closes: bars(600) { 1000 * exp(-0.004 * Double($0)) },
            plan: BracketPlan(stop: 0.05, target: 0.10, side: .fall)
        ))
        #expect(fall.all.targetRate == 1)
        // A 10% fall at 0.4% a day: ln(0.9) ÷ −0.004 = 26.3 → day 27.
        #expect(fall.all.medianDays == 27)

        let climb = try #require(BracketTest.run(
            closes: bars(600) { 100 * exp(0.004 * Double($0)) },
            plan: BracketPlan(stop: 0.05, target: 0.10, side: .fall)
        ))
        #expect(climb.all.stopRate == 1)
        #expect(abs(climb.all.averageReturn + 0.05) < 1e-9)
    }

    @Test("for a put, a day touching both prices also counts as the give-up price")
    func putConservative() throws {
        let outcome = try #require(BracketTest.run(
            closes: bars(400, { _ in 100 }, range: 0.2), plan: BracketPlan(stop: 0.05, target: 0.10, side: .fall)
        ))
        #expect(outcome.all.stopRate == 1)
    }

    @Test("an entry above the close fills when a day's high reaches it, at the entry price")
    func entryAbove() throws {
        // Flat at 100, never above it: a 3% entry above never fills.
        let flat = try #require(BracketTest.run(
            closes: bars(400) { _ in 100 }, plan: BracketPlan(entryPremium: 0.03, stop: 0.05, target: 0.10)
        ))
        #expect(flat.all.entered == 0 && flat.all.tried > 0)

        // Daily highs 4% over a flat 100: entered next day at 103. Target
        // 103 × 1.02 = 105.06 is above the 104 high; the stop 103 × 0.9 =
        // 92.7 is below the 96 low; neither, so every entered try runs out.
        let ranging = try #require(BracketTest.run(
            closes: bars(400, { _ in 100 }, range: 0.04),
            plan: BracketPlan(entryPremium: 0.03, stop: 0.10, target: 0.02, maxDays: 20)
        ))
        #expect(ranging.all.fillRate == 1)
        #expect(ranging.all.timeoutRate == 1)
        // Valued at the close of 100 against an entry of 103.
        #expect(abs(ranging.all.averageReturn - (100.0 / 103 - 1)) < 1e-9)
        let first = try #require(ranging.tries.first)
        #expect(first.entryPrice.map { abs($0 - 103) < 1e-9 } == true)
        #expect(first.entered == bars(400) { _ in 100 }[1].date)
    }

    @Test("every try is listed, and the list agrees with the counts")
    func triesAgree() throws {
        let closes = bars(500) { 100 + 5 * sin(Double($0) / 6) }
        let plan = BracketPlan(stop: 0.03, target: 0.04, maxDays: 60)
        let outcome = try #require(BracketTest.run(closes: closes, plan: plan, period: .oneYear))
        let recentTried = outcome.recent?.tried ?? 0
        #expect(outcome.tries.count == outcome.all.tried + recentTried)
        let finishedPart = outcome.tries.prefix(outcome.all.tried)
        #expect(finishedPart.filter { $0.result == .target }.count == outcome.all.reachedTarget)
        #expect(finishedPart.filter { $0.result == .stop }.count == outcome.all.stopped)
        #expect(finishedPart.filter { $0.result == .timeout }.count == outcome.all.timedOut)
        // The tries are oldest first, one a day.
        #expect(outcome.tries.map(\.start) == outcome.tries.map(\.start).sorted())
    }
}

@Suite("TradeOdds")
struct TradeOddsTests {
    private func attempt(_ day: Int, _ result: BracketTry.Result, days: Int? = nil) -> BracketTry {
        let date = start.addingTimeInterval(Double(day) * 86_400)
        let entered = result == .unfilled ? nil : date
        return BracketTry(
            start: date, entered: entered, ended: days.map { date.addingTimeInterval(Double($0) * 86_400) },
            entryPrice: entered == nil ? nil : 100, result: result, days: days
        )
    }

    @Test("odds count finished tries only; open and unfilled tries are left out and counted")
    func counts() {
        let odds = TradeOdds(tries: [
            attempt(0, .target, days: 2), attempt(1, .target, days: 5), attempt(2, .stop, days: 1),
            attempt(3, .timeout, days: 60), attempt(4, .unfilled), attempt(5, .open), attempt(6, .open),
        ])
        #expect(odds.tried == 7)
        #expect(odds.entered == 6)
        #expect(odds.finished == 4)
        #expect(odds.stillOpen == 2)
        // 2 targets ÷ 4 finished.
        #expect(odds.odds == 0.5)
        #expect(!odds.entryAlwaysReached)
        // Median of the settled 2, 5, 1 (sorted 1, 2, 5) is 2: the timeout's
        // 60 days are not in it.
        #expect(odds.medianDays == 2)
        #expect(odds.binCounts == [2, 1, 0, 0, 0])
        #expect(odds.latestWin?.start == attempt(1, .target).start)
        #expect(odds.lastFinished == [.target, .target, .stop, .timeout])
        #expect(odds.from == attempt(0, .target).start && odds.to == attempt(6, .open).start)
    }

    @Test("with nothing finished there are no odds and no duration")
    func nothingFinished() {
        let odds = TradeOdds(tries: [attempt(0, .open), attempt(1, .unfilled)])
        #expect(odds.odds == nil)
        #expect(odds.medianDays == nil)
    }

    @Test("the dots are the 30 most recent finished tries")
    func dots() {
        let many = (0..<40).map { attempt($0, $0 < 10 ? .stop : .target, days: 3) }
        let odds = TradeOdds(tries: many)
        #expect(odds.lastFinished.count == 30)
        #expect(odds.lastFinished.allSatisfy { $0 == .target })
    }

    @Test("a short range ending today counts the tries that already finished")
    func shortRange() throws {
        // A steady climb of 0.4% a day: every try reaches +4% on day 10.
        let closes = bars(400) { 100 * exp(0.004 * Double($0)) }
        let today = try #require(closes.last?.date)
        let idea = TradeIdea(instrument: .shares, entry: try #require(closes.last?.close), giveUp: 0, target: 0)
        var real = idea
        real.giveUp = idea.entry * 0.95
        real.target = idea.entry * 1.04
        let odds = try #require(TradeOdds.run(real, closes: closes, priceNow: real.entry, history: .oneMonth, today: today))
        // Days 369 to 399 are the month: 31 tries. The last 10 have not
        // had the 10 days a +4% move takes, so they are still open.
        #expect(odds.tried == 31)
        #expect(odds.reachedTarget == 21)
        #expect(odds.stillOpen == 10)
        #expect(odds.odds == 1)
        #expect(odds.medianDays == 10)
    }

    @Test("entry at the price now is an entry at the close; away from it, a fill")
    func bracketMapping() throws {
        let atPrice = try #require(TradeIdea(instrument: .shares, entry: 100, giveUp: 95, target: 110).bracket(priceNow: 100.02))
        #expect(atPrice.entryDiscount == 0 && atPrice.entryPremium == 0)
        #expect(abs(atPrice.stop - 0.05) < 1e-12 && abs(atPrice.target - 0.10) < 1e-12)

        let above = try #require(TradeIdea(instrument: .shares, entry: 103, giveUp: 98, target: 110).bracket(priceNow: 100))
        #expect(abs(above.entryPremium - 0.03) < 1e-12 && above.entryDiscount == 0)

        let put = try #require(TradeIdea(instrument: .put, entry: 97, giveUp: 102, target: 90).bracket(priceNow: 100))
        #expect(put.side == .fall)
        #expect(abs(put.entryDiscount - 0.03) < 1e-12)
        #expect(abs(put.stop - 5.0 / 97) < 1e-12)
    }
}

@Suite("Timing and wind")
struct TradeTimingWindTests {
    @Test("timing: the gap to the price now, and the small bar's two marks")
    func timing() {
        let idea = TradeIdea(instrument: .shares, entry: 50, giveUp: 47.5, target: 55)
        let timing = TradeTiming(idea: idea, priceNow: 49.10, levels: nil)
        // 50 ÷ 49.10 − 1 = +1.83%.
        #expect(abs(timing.gap - (50 / 49.10 - 1)) < 1e-12)
        #expect(!timing.isAtPriceNow)
        // (49.10 − 47.50) ÷ 7.50 and (50 − 47.50) ÷ 7.50.
        #expect(abs(timing.pricePosition - 1.6 / 7.5) < 1e-12)
        #expect(abs(timing.entryPosition - 2.5 / 7.5) < 1e-12)
    }

    @Test("wind counts the weighted signals leaning the way the trade needs")
    func wind() throws {
        // A steady climb: every trend signal leans up.
        let closes = bars(300) { 100 * exp(0.002 * Double($0)) }
        let read = try #require(TechnicalRead(closes: closes, benchmark: []))
        let horizon = read.weighing(.long)
        let forShares = TradeWind(read: horizon, side: .rise)
        let forPut = TradeWind(read: horizon, side: .fall)
        #expect(forShares.with == horizon.upCount)
        #expect(forPut.against == horizon.upCount)
        #expect(forShares.with + forShares.against + forShares.rows.filter { $0.stance == .neutral }.count == horizon.weighted.count)
    }
}
