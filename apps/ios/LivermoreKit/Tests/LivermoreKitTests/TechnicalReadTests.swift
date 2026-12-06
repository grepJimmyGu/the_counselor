import Foundation
import Testing

@testable import LivermoreKit

private let start = Date(timeIntervalSince1970: 1_700_000_000)

/// `count` daily closes produced by `price(dayIndex)`.
private func series(_ count: Int, _ price: (Int) -> Double) -> [DailyClose] {
    (0..<count).map { DailyClose(date: start.addingTimeInterval(Double($0) * 86_400), close: price($0)) }
}

private func signal(_ read: TechnicalRead, _ id: String) -> TechnicalSignal? {
    read.signals.first { $0.id == id }
}

@Suite("TechnicalRead")
struct TechnicalReadTests {
    @Test("a steady climb reads as an uptrend on every signal")
    func uptrend() throws {
        let rising = series(300) { 100 * pow(1.002, Double($0)) }
        let flatMarket = series(300) { _ in 400 }
        let read = try #require(TechnicalRead(closes: rising, benchmark: flatMarket))

        #expect(read.trend == .up)
        #expect(read.signals.map(\.id) == ["trend200", "trend50", "cross", "momentum", "relative", "range"])
        #expect(read.signals.allSatisfy { $0.lean == .up })
        #expect(read.upCount == 6 && read.downCount == 0)
        #expect(read.rangePosition == 1)
        #expect(read.fromHigh == 0)
        // Every day up: the index is pinned at 100, which is overbought.
        #expect(read.rsi == 100)
        #expect(read.stretch == .overbought)
        #expect(read.headline == "Uptrend, overbought")
        #expect(signal(read, "cross")?.reading == "The 50-day average is above the 200-day, and has been for at least three months.")
    }

    @Test("a steady fall reads as a downtrend, oversold")
    func downtrend() throws {
        let falling = series(300) { 300 * pow(0.998, Double($0)) }
        let read = try #require(TechnicalRead(closes: falling, benchmark: series(300) { _ in 400 }))
        #expect(read.trend == .down)
        #expect(read.signals.allSatisfy { $0.lean == .down })
        #expect(read.stretch == .oversold)
        #expect(read.headline == "Downtrend, oversold")
        #expect(read.rangePosition == 0)
        #expect(read.summary.contains("0 of 6 signals lean up, 6 lean down."))
        // The sentence states the reading; it does not say what tends to
        // happen next.
        #expect(read.summary.contains("the 14-day RSI is"))
        #expect(read.summary.contains("under the 30 line"))
        #expect(!read.summary.contains("common"))
        #expect(signal(read, "trend200")?.reading.contains("below its 200-day average") == true)
    }

    @Test("a flat price has no trend and normal stretch")
    func flat() throws {
        let read = try #require(TechnicalRead(closes: series(300) { 100 + ($0 % 2 == 0 ? 0.05 : -0.05) }))
        #expect(read.trend == .mixed)
        #expect(read.stretch == .normal)
        #expect(read.headline == "No clear trend")
        #expect(signal(read, "trend200")?.lean == .neutral)
        #expect(signal(read, "trend200")?.reading == "The price is right at its 200-day average.")
        #expect(signal(read, "momentum")?.lean == .neutral)
        // No benchmark supplied: that signal is absent, not guessed.
        #expect(signal(read, "relative") == nil)
    }

    @Test("a recent turn is dated: the averages crossed N days ago")
    func recentCross() throws {
        // A long decline, then a rally sharp enough to lift the 50-day
        // average through the 200-day near the end.
        let closes = series(330) { day in day < 250 ? 200 - Double(day) * 0.2 : 150 + Double(day - 250) * 1.6 }
        let read = try #require(TechnicalRead(closes: closes))
        let cross = try #require(signal(read, "cross"))
        #expect(cross.lean == .up)
        // The crossing is named only because it is recent.
        #expect(cross.reading.contains("a golden cross"))
        #expect(cross.reading.contains("trading day"))
    }

    @Test("beating a rising market counts; merely rising with it does not")
    func relativeStrength() throws {
        let stock = series(300) { 100 * pow(1.001, Double($0)) }
        let sameMarket = series(300) { 400 * pow(1.001, Double($0)) }
        let weakMarket = series(300) { 400 * pow(1.0002, Double($0)) }
        #expect(signal(try #require(TechnicalRead(closes: stock, benchmark: sameMarket)), "relative")?.lean == .neutral)
        #expect(signal(try #require(TechnicalRead(closes: stock, benchmark: weakMarket)), "relative")?.lean == .up)
        let reading = signal(try #require(TechnicalRead(closes: stock, benchmark: weakMarket)), "relative")?.reading ?? ""
        #expect(reading.contains("points over three months"))
        #expect(!reading.contains("% points"))
    }

    @Test("short histories drop the signals they can't support")
    func shortHistory() throws {
        #expect(TechnicalRead(closes: series(49) { _ in 10 }) == nil)
        let young = try #require(TechnicalRead(closes: series(80) { 50 + Double($0) * 0.5 }))
        #expect(young.average200 == nil)
        #expect(young.signals.map(\.id) == ["trend50", "momentum"])
        #expect(young.average50 != nil)
    }

    // Regression: with exactly 200 closes there is a 200-day average but no
    // earlier one to compare it with, and the look-back range was 1...0.
    @Test("exactly 200 closes has a cross signal and does not crash looking back")
    func exactlyTwoHundred() throws {
        let read = try #require(TechnicalRead(closes: series(200) { 100 + Double($0) * 0.3 }))
        let cross = try #require(signal(read, "cross"))
        #expect(cross.lean == .up)
        #expect(cross.reading == "The 50-day average is above the 200-day.")
        _ = try #require(TechnicalRead(closes: series(201) { 100 + Double($0) * 0.3 }))
    }

    @Test("RSI matches a hand-worked example")
    func rsi() throws {
        // Seven gains of 1 and seven losses of 1 over 14 changes: RS = 1.
        var prices = [100.0]
        for step in 0..<14 { prices.append(prices.last! + (step % 2 == 0 ? 1 : -1)) }
        #expect(TechnicalRead.rsi(prices, period: 14) == 50)
        #expect(TechnicalRead.rsi([1, 2, 3], period: 14) == nil)
        // All gains: 100. No movement: 50.
        #expect(TechnicalRead.rsi((0...20).map { 10 + Double($0) }, period: 14) == 100)
        #expect(TechnicalRead.rsi(Array(repeating: 5.0, count: 20), period: 14) == 50)
    }

    @Test("volatility is annualised from the last 20 days")
    func volatility() throws {
        // Alternating ±1% log moves: daily sd ≈ 1.03%, ≈ 16% a year.
        let closes = series(100) { 100 * exp($0 % 2 == 0 ? 0.005 : -0.005) }
        let vol = try #require(TechnicalRead(closes: closes)?.volatility)
        #expect(vol > 0.14 && vol < 0.18)
    }
}

@Suite("StrategyAdvisor")
struct StrategyAdvisorTests {
    private func read(_ price: (Int) -> Double) -> TechnicalRead? {
        TechnicalRead(closes: series(300, price), benchmark: series(300) { _ in 400 })
    }

    @Test("an uptrend leads with the trend rule; a washed-out downtrend with the reversion rule")
    func ordering() {
        let up = StrategyAdvisor.suggestions(for: read { 100 + Double($0) * 0.1 + ($0 % 3 == 0 ? -1.5 : 0) }, symbol: "aapl", peers: [])
        #expect(up.first?.template.id == "trend-following")
        #expect(up.first?.tickers == ["AAPL"])

        let down = StrategyAdvisor.suggestions(for: read { 300 * pow(0.998, Double($0)) }, symbol: "NVDA", peers: [])
        #expect(down.map(\.template.id) == ["bollinger-mean-reversion", "trend-following"])
        #expect(down[0].why.contains("oversold"))
        #expect(down[1].why.contains("in cash"))
    }

    @Test("with no read at all it still offers both approaches")
    func noRead() {
        let ideas = StrategyAdvisor.suggestions(for: nil, symbol: "AAPL", peers: [])
        #expect(Set(ideas.map(\.template.id)) == ["trend-following", "bollinger-mean-reversion"])
    }

    @Test("rivals make a group for the ranking strategy, without duplicates")
    func peers() throws {
        let ideas = StrategyAdvisor.suggestions(for: nil, symbol: "NVDA", peers: ["amd", "AVGO", "NVDA", "INTC", "QCOM", "MRVL"])
        let ranking = try #require(ideas.last)
        #expect(ranking.template.id == "cross-sectional-momentum")
        #expect(ranking.tickers == ["NVDA", "AMD", "AVGO", "INTC", "QCOM"])
        // One rival is not a group.
        #expect(StrategyAdvisor.suggestions(for: nil, symbol: "NVDA", peers: ["AMD"]).count == 2)
    }

    @Test("every suggestion names a strategy the app can actually run")
    func runnable() {
        let ids = Set(TemplateCatalog.runnable.map(\.id))
        for id in ["trend-following", "bollinger-mean-reversion", "cross-sectional-momentum"] {
            #expect(ids.contains(id), "\(id) is no longer runnable")
        }
    }
}

// MARK: - Horizon weighting (revamp PR A1)

@Suite("Signals by horizon")
struct SignalHorizonTests {
    /// 60 closes rising a dollar a day, 100 … 159: sums a person can check.
    private let ramp = series(60) { 100 + Double($0) }

    @Test("price against the 20-day average matches a hand calculation")
    func twentyDayAverage() throws {
        let read = try #require(TechnicalRead(closes: ramp))
        let signal = try #require(read.allSignals.first { $0.id == "trend20" })
        // The last 20 closes are 140 … 159: mean 149.5. 159 ÷ 149.5 − 1 = 6.35%.
        #expect(signal.title == "Price against the 20-day average")
        #expect(signal.value == "+6.4%")
        #expect(signal.arithmetic == "$159.00 ÷ $149.50 − 1 = +6.4%")
        #expect(signal.reading == "The price is 6.4% above its 20-day average.")
        #expect(signal.lean == .up)
        // 6.35% on a ±6% scale is off the top.
        #expect(signal.scale == 1)
    }

    @Test("the five-day move matches a hand calculation")
    func fiveDayMove() throws {
        let read = try #require(TechnicalRead(closes: ramp))
        let signal = try #require(read.allSignals.first { $0.id == "move5" })
        // Five sessions before 159 is 154. 159 ÷ 154 − 1 = 3.25%.
        #expect(signal.value == "+3.2%")
        #expect(signal.arithmetic == "$159.00 now ÷ $154.00 five sessions ago − 1 = +3.2%")
        #expect(signal.lean == .up)
        #expect(abs(signal.scale - (0.5 + (159.0 / 154 - 1) / 0.08 / 2)) < 1e-12)
    }

    @Test("the new signals lean only past their lines: 1% for the average, 2% for the move")
    func thresholds() throws {
        // Flat at 100, then one last close.
        func last(_ price: Double) throws -> TechnicalRead {
            try #require(TechnicalRead(closes: series(60) { $0 == 59 ? price : 100 }))
        }
        func lean(_ read: TechnicalRead, _ id: String) -> TechnicalSignal.Lean? {
            read.allSignals.first { $0.id == id }?.lean
        }
        // +1.5%: the 20-day average is 100.075, so the gap is 1.42%.
        #expect(lean(try last(101.5), "trend20") == .up)
        #expect(lean(try last(101.5), "move5") == .neutral)
        #expect(lean(try last(102.5), "move5") == .up)
        #expect(lean(try last(100.5), "trend20") == .neutral)
        #expect(lean(try last(98.5), "trend20") == .down)
        #expect(lean(try last(97.5), "move5") == .down)
    }

    @Test("the six signals behind the tally are what they were; the new three sit apart")
    func tallyUnchanged() throws {
        let rising = series(300) { 100 * pow(1.002, Double($0)) }
        let read = try #require(TechnicalRead(closes: rising, benchmark: series(300) { _ in 400 }))
        #expect(read.signals.map(\.id) == ["trend200", "trend50", "cross", "momentum", "relative", "range"])
        #expect(read.allSignals.map(\.id) == ["trend20", "move5", "rsi", "trend200", "trend50", "cross", "momentum", "relative", "range"])
        #expect(read.summary.contains("6 of 6 signals lean up"))
    }

    @Test("switching horizon changes which three are weighed most")
    func weighting() throws {
        let rising = series(300) { 100 * pow(1.002, Double($0)) }
        let read = try #require(TechnicalRead(closes: rising, benchmark: series(300) { _ in 400 }))
        let short = read.weighing(.short)
        #expect(short.weighted.map(\.id) == ["trend20", "move5", "rsi"])
        #expect(short.background.map(\.id) == ["trend50", "momentum", "range"])
        let long = read.weighing(.long)
        #expect(long.weighted.map(\.id) == ["trend200", "cross", "relative"])
        #expect(long.background.map(\.id) == ["momentum", "trend50", "range"])
        #expect(Set(short.weighted.map(\.id)).isDisjoint(with: long.weighted.map(\.id)))
        #expect(long.headline == "3 of 3 lean up")
    }

    @Test("the headline counts the three, and says so when they disagree")
    func headline() throws {
        // A 0.2% daily climb: 20-day gap +1.9% (up), five-day +1.0% (neutral),
        // every day up so RSI is 100 (up).
        let rising = try #require(TechnicalRead(closes: series(300) { 100 * pow(1.002, Double($0)) }))
        #expect(rising.weighing(.short).headline == "2 of 3 lean up")
        #expect(rising.weighing(.short).lean == .up)

        let falling = try #require(TechnicalRead(closes: series(300) { 300 * pow(0.99, Double($0)) }))
        #expect(falling.weighing(.short).headline == "3 of 3 lean down")

        let flat = try #require(TechnicalRead(closes: series(300) { 100 + ($0 % 2 == 0 ? 0.05 : -0.05) }))
        #expect(flat.weighing(.short).headline == "None of 3 lean up or down")
        #expect(flat.weighing(.short).lean == .neutral)
    }

    @Test("short history leaves a weighted signal out instead of filling the slot")
    func shortHistory() throws {
        let young = try #require(TechnicalRead(closes: series(80) { 50 + Double($0) * 0.5 }))
        // No 200-day average, no cross, no benchmark.
        #expect(young.weighing(.long).weighted.isEmpty)
        #expect(young.weighing(.long).headline == "Not enough price history")
        #expect(young.weighing(.short).weighted.count == 3)
    }

    @Test("RSI leans with the move only past 70 or 30, and shows its sum")
    func rsiSignal() throws {
        let flat = try #require(TechnicalRead(closes: series(300) { 100 + ($0 % 2 == 0 ? 0.05 : -0.05) }))
        let neutral = try #require(flat.allSignals.first { $0.id == "rsi" })
        #expect(neutral.lean == .neutral)
        #expect(neutral.arithmetic.contains("100 − 100 ÷ (1 + "))
        #expect(abs(neutral.scale - (flat.rsi ?? 0) / 100) < 1e-12)

        let falling = try #require(TechnicalRead(closes: series(300) { 300 * pow(0.998, Double($0)) }))
        #expect(falling.allSignals.first { $0.id == "rsi" }?.lean == .down)
        let rising = try #require(TechnicalRead(closes: series(300) { 100 * pow(1.002, Double($0)) }))
        let up = try #require(rising.allSignals.first { $0.id == "rsi" })
        #expect(up.lean == .up)
        #expect(up.value == "100")
        #expect(up.arithmetic == "No falling day in the average, which is read as 100.")
    }

    @Test("the smoothed averages give the same RSI as before")
    func rsiAverages() throws {
        var prices = [100.0]
        for step in 0..<40 { prices.append(prices.last! + (step % 3 == 0 ? 1.5 : -0.6)) }
        let averages = TechnicalRead.rsiAverages(prices, period: 14)
        #expect(averages.count == prices.count)
        #expect(averages[13] == nil && averages[14] != nil)
        let last = try #require(averages.last ?? nil)
        #expect(TechnicalRead.rsi(gain: last.gain, loss: last.loss) == TechnicalRead.rsi(prices, period: 14))
    }

    @Test("every signal carries its arithmetic, a place on its scale and a method with a source")
    func everySignalOpens() throws {
        let stock = series(300) { 100 * pow(1.001, Double($0)) + Double($0 % 7) }
        let market = series(300) { 400 * pow(1.0002, Double($0)) }
        let read = try #require(TechnicalRead(closes: stock, benchmark: market))
        #expect(read.allSignals.count == 9)
        for signal in read.allSignals {
            #expect(!signal.arithmetic.isEmpty, "\(signal.id) has no arithmetic")
            #expect((0...1).contains(signal.scale), "\(signal.id) is off its scale")
            #expect(!signal.method.meaning.isEmpty && !signal.method.method.isEmpty && !signal.method.source.isEmpty)
            let chart = try #require(SignalChart(signalID: signal.id, closes: stock, benchmark: market), "\(signal.id) has no chart")
            #expect(chart.price.last?.value == read.price)
            #expect(!chart.references.isEmpty || !chart.lower.isEmpty, "\(signal.id) draws no reference")
        }
        // The cross is a percentage now, from the two averages.
        let cross = try #require(read.allSignals.first { $0.id == "cross" })
        let gap = try #require(read.average50) / (try #require(read.average200)) - 1
        #expect(cross.value == String(format: "%+.1f%%", gap * 100))
    }

    @Test("the chart draws the number the signal used")
    func chartReferences() throws {
        let twenty = try #require(SignalChart(signalID: "trend20", closes: ramp))
        #expect(twenty.references.first?.points.last?.value == 149.5)
        let move = try #require(SignalChart(signalID: "move5", closes: ramp))
        #expect(move.references.first?.points.map(\.value) == [154, 154])
        #expect(move.references.first?.points.first?.date == ramp[54].date)
        // No 200 closes: no 200-day chart, as there is no 200-day signal.
        #expect(SignalChart(signalID: "trend200", closes: ramp) == nil)
        #expect(SignalChart(signalID: "relative", closes: ramp) == nil)
        let rsi = try #require(SignalChart(signalID: "rsi", closes: ramp))
        #expect(rsi.lowerMarks == [30, 70])
        #expect(rsi.lower.last?.value == 100)
    }

    @Test("a method that has an outside source names it; the rest say there is none")
    func sources() {
        #expect(MethodNote.rsi.source.contains("J. Welles Wilder Jr., New Concepts in Technical Trading Systems"))
        #expect(MethodNote.levels.source.contains("Wilder"))
        for note in [MethodNote.average(days: 20), .cross, .move(sessions: 5), .move(sessions: 63), .relative] {
            #expect(note.source.contains("no single source"), "\(note.term)")
        }
        #expect(MethodNote.range.source.contains("no outside source"))
        #expect(MethodNote.move(sessions: 5).term == "Five-day move")
        #expect(MethodNote.move(sessions: 63).method.contains("5%"))
    }

    @Test("every key level says what it is commonly used for")
    func levelUses() throws {
        let closes = (0..<300).map { day -> DailyClose in
            let price = 100 + 20 * sin(Double(day) / 9) + Double(day) * 0.05
            return DailyClose(date: start.addingTimeInterval(Double(day) * 86_400), close: price, high: price + 1, low: price - 1)
        }
        let levels = try #require(PriceLevels(closes: closes))
        #expect(levels.levels.count >= 6)
        for level in levels.levels { #expect(!level.use.isEmpty, "\(level.name) has no use") }
    }
}
