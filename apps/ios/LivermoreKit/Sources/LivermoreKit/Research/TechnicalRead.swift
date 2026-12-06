import Foundation

/// One thing the price is doing, stated plainly, and which way it leans.
public struct TechnicalSignal: Identifiable, Equatable, Sendable {
    public enum Lean: Equatable, Sendable { case up, down, neutral }

    public let id: String
    public let title: String
    /// A sentence a person can read without knowing the indicator.
    public let reading: String
    /// The number behind it, formatted: "−23.5%", "below", "18%".
    public let value: String
    /// The same number unformatted: a fraction for the averages, the moves,
    /// the cross and the range position; a fraction of a point for the
    /// market (0.031 is 3.1 points); 0–100 for the RSI. The server's port
    /// (`apps/api/app/services/technical_read.py`) is checked against it.
    public let number: Double
    public let lean: Lean
    /// The sum behind the value, with the real numbers:
    /// "$49.10 ÷ $46.40 − 1 = +5.8%".
    public let arithmetic: String
    /// Where the value sits on the signal's own scale, 0 (far down) to 1
    /// (far up); 0.5 is the middle.
    public let scale: Double
    /// What the term means, how it is worked out, and where it comes from.
    public let method: MethodNote

    public var leanWord: String {
        switch lean {
        case .up: "Up"
        case .down: "Down"
        case .neutral: "Neutral"
        }
    }
}

/// Where a stock's price stands: its trend, how stretched it is, and where it
/// sits in its range — computed from daily closes.
///
/// It describes; it does not recommend. "Downtrend, oversold" is a statement
/// about the last year of prices, and two reasonable people act on it in
/// opposite ways. That is why the app pairs it with strategies rather than a
/// verdict.
public struct TechnicalRead: Equatable, Sendable {
    public enum Trend: Equatable, Sendable { case up, down, mixed }
    public enum Stretch: Equatable, Sendable { case oversold, normal, overbought }

    public let asOf: Date
    public let price: Double
    /// Direction signals, in the order a reader would ask about them.
    ///
    /// These six set `trend` and the tally. The 20-day average, the five-day
    /// move and the RSI are not among them: see `allSignals`.
    public let signals: [TechnicalSignal]
    /// Every signal the Price tab can show: the six in `signals`, and the
    /// 20-day average, the five-day move and the RSI. `weighing(_:)` picks
    /// from these by horizon.
    public let allSignals: [TechnicalSignal]
    public let trend: Trend
    public let stretch: Stretch
    /// 14-day relative strength index, 0–100.
    public let rsi: Double?
    public let average50: Double?
    public let average200: Double?
    public let high52Week: Double
    public let low52Week: Double
    /// Annualised volatility over the last 20 trading days, as a fraction.
    public let volatility: Double?

    public var upCount: Int { signals.filter { $0.lean == .up }.count }
    public var downCount: Int { signals.filter { $0.lean == .down }.count }
    public var neutralCount: Int { signals.count - upCount - downCount }

    /// 0 at the 52-week low, 1 at the high.
    public var rangePosition: Double {
        high52Week > low52Week ? min(max((price - low52Week) / (high52Week - low52Week), 0), 1) : 0.5
    }

    /// How far below the 52-week high, as a negative fraction.
    public var fromHigh: Double { high52Week > 0 ? price / high52Week - 1 : 0 }

    /// "Downtrend, oversold" — the setup in two words.
    public var headline: String {
        let trendWord: String
        switch trend {
        case .up: trendWord = "Uptrend"
        case .down: trendWord = "Downtrend"
        case .mixed: trendWord = "No clear trend"
        }
        switch stretch {
        case .oversold: return "\(trendWord), oversold"
        case .overbought: return "\(trendWord), overbought"
        case .normal: return trendWord
        }
    }

    /// What that means, in a sentence, without telling anyone what to do.
    public var summary: String {
        let tally = "\(upCount) of \(signals.count) signals lean up, \(downCount) lean down."
        // The reading itself, not what tends to follow it: that is a
        // forecast, and the entry and exit test measures it instead.
        let strength = rsi.map { String(format: "%.0f", $0) } ?? "–"
        let oversold = "the 14-day RSI is \(strength), under the 30 line that marks oversold"
        let overbought = "the 14-day RSI is \(strength), over the 70 line that marks overbought"
        switch (trend, stretch) {
        case (.up, .overbought):
            return "\(tally) The trend is up, and \(overbought)."
        case (.up, _):
            return "\(tally) Price, averages and momentum agree: the trend is up."
        case (.down, .oversold):
            return "\(tally) The trend is down, and \(oversold)."
        case (.down, _):
            return "\(tally) Price, averages and momentum agree: the trend is down."
        case (.mixed, .oversold):
            return "\(tally) The signals disagree, and \(oversold)."
        case (.mixed, .overbought):
            return "\(tally) The signals disagree, and \(overbought)."
        case (.mixed, .normal):
            return "\(tally) The signals disagree: neither direction has the majority."
        }
    }

    // MARK: Building it

    static let tradingDaysPerYear = 252
    static let quarter = 63
    static let week = 5

    /// Needs at least 50 closes; signals that need more history are left out
    /// rather than estimated.
    public init?(closes: [DailyClose], benchmark: [DailyClose] = []) {
        let bars = closes.filter { $0.close > 0 }
        guard bars.count >= 50, let last = bars.last else { return nil }
        let prices = bars.map(\.close)
        let price = last.close
        asOf = last.date
        self.price = price

        // Prefix sums make every moving average an O(1) lookup.
        var prefix = [0.0]
        prefix.reserveCapacity(prices.count + 1)
        for value in prices { prefix.append(prefix[prefix.count - 1] + value) }
        func average(_ window: Int, endingAt end: Int) -> Double? {
            guard end + 1 >= window else { return nil }
            return (prefix[end + 1] - prefix[end + 1 - window]) / Double(window)
        }
        let lastIndex = prices.count - 1
        let ma50 = average(50, endingAt: lastIndex)
        let ma200 = average(200, endingAt: lastIndex)
        average50 = ma50
        average200 = ma200

        let yearWindow = prices.suffix(Self.tradingDaysPerYear)
        high52Week = yearWindow.max() ?? price
        low52Week = yearWindow.min() ?? price
        let position = high52Week > low52Week ? (price - low52Week) / (high52Week - low52Week) : 0.5

        var signals: [TechnicalSignal] = []

        func againstAverage(_ id: String, _ days: Int, _ average: Double?, fullScale: Double) -> TechnicalSignal? {
            guard let average, average > 0 else { return nil }
            let gap = price / average - 1
            let lean: TechnicalSignal.Lean = gap > 0.01 ? .up : gap < -0.01 ? .down : .neutral
            let where_ = lean == .neutral ? "right at" : "\(Self.percent(abs(gap))) \(gap > 0 ? "above" : "below")"
            return .init(
                id: id, title: "Price against the \(days)-day average",
                reading: "The price is \(where_) its \(days)-day average.",
                value: Self.signedPercent(gap), number: gap, lean: lean,
                arithmetic: "\(Self.money(price)) ÷ \(Self.money(average)) − 1 = \(Self.signedPercent(gap))",
                scale: Self.scale(gap, fullScale: fullScale), method: .average(days: days)
            )
        }
        if let signal = againstAverage("trend200", 200, ma200, fullScale: 0.20) { signals.append(signal) }
        if let signal = againstAverage("trend50", 50, ma50, fullScale: 0.10) { signals.append(signal) }

        if let ma50, let ma200 {
            let above = ma50 > ma200
            // How long ago the two averages last crossed, if recently.
            var crossedAgo: Int?
            var back = 1
            while crossedAgo == nil, back <= 60,
                  let then50 = average(50, endingAt: lastIndex - back),
                  let then200 = average(200, endingAt: lastIndex - back) {
                if (then50 > then200) != above { crossedAgo = back }
                back += 1
            }
            let relation = "The 50-day average is \(above ? "above" : "below") the 200-day"
            // "Golden cross" and "death cross" name the crossing itself, so
            // the words are used only when it happened recently.
            let reading: String
            if let crossedAgo {
                reading = "\(relation): a \(above ? "golden" : "death") cross \(crossedAgo) trading day\(crossedAgo == 1 ? "" : "s") ago."
            } else if back > 60 {
                reading = "\(relation), and has been for at least three months."
            } else {
                reading = "\(relation)."
            }
            let gap = ma50 / ma200 - 1
            signals.append(.init(
                id: "cross", title: "50-day against 200-day",
                reading: reading, value: Self.signedPercent(gap), number: gap, lean: above ? .up : .down,
                arithmetic: "50-day \(Self.money(ma50)) ÷ 200-day \(Self.money(ma200)) − 1 = \(Self.signedPercent(gap))",
                scale: Self.scale(gap, fullScale: 0.10), method: .cross
            ))
        }

        if prices.count > Self.quarter {
            let then = prices[lastIndex - Self.quarter]
            let change = price / then - 1
            let lean: TechnicalSignal.Lean = change > 0.05 ? .up : change < -0.05 ? .down : .neutral
            signals.append(.init(
                id: "momentum", title: "Three-month momentum",
                reading: "It is \(change >= 0 ? "up" : "down") \(Self.percent(abs(change))) over the last three months.",
                value: Self.signedPercent(change), number: change, lean: lean,
                arithmetic: "\(Self.money(price)) now ÷ \(Self.money(then)) \(Self.quarter) sessions ago − 1 = \(Self.signedPercent(change))",
                scale: Self.scale(change, fullScale: 0.15), method: .move(sessions: Self.quarter)
            ))

            // Against the S&P 500 over the same days.
            let start = bars[lastIndex - Self.quarter].date
            let market = benchmark.filter { $0.close > 0 }
            if let base = market.last(where: { $0.date <= start }), let now = market.last(where: { $0.date <= last.date }),
               now.date > base.date {
                let marketChange = now.close / base.close - 1
                let excess = change - marketChange
                let lean: TechnicalSignal.Lean = excess > 0.03 ? .up : excess < -0.03 ? .down : .neutral
                signals.append(.init(
                    id: "relative", title: "Against the market",
                    reading: lean == .neutral
                        ? "It has moved in line with the S&P 500 over three months."
                        : "It has \(excess > 0 ? "beaten" : "lagged") the S&P 500 by \(String(format: "%.1f", abs(excess) * 100)) points over three months.",
                    value: String(format: "%+.1f pts", excess * 100), number: excess, lean: lean,
                    arithmetic: "\(Self.signedPercent(change)) for the stock − (\(Self.signedPercent(marketChange))) for the S&P 500 = \(String(format: "%+.1f", excess * 100)) points",
                    scale: Self.scale(excess, fullScale: 0.12), method: .relative
                ))
            }
        }

        if bars.count >= 120 {
            let lean: TechnicalSignal.Lean = position >= 0.7 ? .up : position <= 0.3 ? .down : .neutral
            let place = position >= 0.7 ? "near the top" : position <= 0.3 ? "near the bottom" : "in the middle"
            signals.append(.init(
                id: "range", title: "52-week range",
                reading: "It is \(place) of its range for the past year, \(Self.percent(abs(price / high52Week - 1))) below the high.",
                value: "\(Int((position * 100).rounded()))%", number: position, lean: lean,
                arithmetic: "(\(Self.money(price)) − low \(Self.money(low52Week))) ÷ (high \(Self.money(high52Week)) − low \(Self.money(low52Week))) = \(Int((position * 100).rounded()))%",
                scale: min(max(position, 0), 1), method: .range
            ))
        }
        self.signals = signals

        let net = signals.filter { $0.lean == .up }.count - signals.filter { $0.lean == .down }.count
        let needed = Int((Double(signals.count) / 2).rounded(.up))
        trend = signals.isEmpty ? .mixed : net >= needed ? .up : net <= -needed ? .down : .mixed

        let strength = Self.rsiAverages(prices, period: 14).last ?? nil
        let rsi = strength.map(Self.rsi(gain:loss:))
        self.rsi = rsi
        let stretch: Stretch = rsi.map { $0 < 30 ? .oversold : $0 > 70 ? .overbought : .normal } ?? .normal
        self.stretch = stretch

        // The short-term three. They sit outside `signals`, so the tally and
        // the trend above are what they were before these existed.
        var short: [TechnicalSignal] = []
        if let signal = againstAverage("trend20", 20, average(20, endingAt: lastIndex), fullScale: 0.06) { short.append(signal) }
        if prices.count > Self.week {
            let then = prices[lastIndex - Self.week]
            let change = price / then - 1
            let lean: TechnicalSignal.Lean = change > 0.02 ? .up : change < -0.02 ? .down : .neutral
            short.append(.init(
                id: "move5", title: "Five-day move",
                reading: "It is \(change >= 0 ? "up" : "down") \(Self.percent(abs(change))) over the last five sessions.",
                value: Self.signedPercent(change), number: change, lean: lean,
                arithmetic: "\(Self.money(price)) now ÷ \(Self.money(then)) five sessions ago − 1 = \(Self.signedPercent(change))",
                scale: Self.scale(change, fullScale: 0.08), method: .move(sessions: Self.week)
            ))
        }
        if let rsi, let strength {
            let reading: String
            switch stretch {
            case .oversold: reading = "Below 30: it has fallen fast enough to count as oversold."
            case .overbought: reading = "Above 70: it has risen fast enough to count as overbought."
            case .normal: reading = "Between 30 and 70: neither oversold nor overbought."
            }
            let sum: String
            if strength.loss == 0 {
                sum = strength.gain == 0
                    ? "No change on any of the last 14 days, which is read as 50."
                    : "No falling day in the average, which is read as 100."
            } else {
                let ratio = strength.gain / strength.loss
                sum = "Average gain \(Self.money(strength.gain)) ÷ average loss \(Self.money(strength.loss)) = \(String(format: "%.2f", ratio)). "
                    + "100 − 100 ÷ (1 + \(String(format: "%.2f", ratio))) = \(String(format: "%.0f", rsi))"
            }
            short.append(.init(
                id: "rsi", title: "How stretched · RSI", reading: reading,
                value: String(format: "%.0f", rsi), number: rsi,
                lean: stretch == .overbought ? .up : stretch == .oversold ? .down : .neutral,
                arithmetic: sum, scale: min(max(rsi / 100, 0), 1), method: .rsi
            ))
        }
        allSignals = short + signals

        if prices.count > 20 {
            let recent = Array(prices.suffix(21))
            let returns = zip(recent.dropFirst(), recent).map { log($0 / $1) }
            let mean = returns.reduce(0, +) / Double(returns.count)
            let variance = returns.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(returns.count - 1)
            volatility = sqrt(variance * Double(Self.tradingDaysPerYear))
        } else {
            volatility = nil
        }
    }

    /// Wilder's relative strength index.
    static func rsi(_ prices: [Double], period: Int) -> Double? {
        (rsiAverages(prices, period: period).last ?? nil).map(rsi(gain:loss:))
    }

    static func rsi(gain: Double, loss: Double) -> Double {
        if loss == 0 { return gain == 0 ? 50 : 100 }
        return 100 - 100 / (1 + gain / loss)
    }

    /// Wilder's smoothed average gain and average loss for each day, nil
    /// until `period` changes have been seen.
    static func rsiAverages(_ prices: [Double], period: Int) -> [(gain: Double, loss: Double)?] {
        guard prices.count > period else { return Array(repeating: nil, count: prices.count) }
        var result: [(gain: Double, loss: Double)?] = Array(repeating: nil, count: period)
        var gain = 0.0, loss = 0.0
        for index in 1...period {
            let change = prices[index] - prices[index - 1]
            if change > 0 { gain += change } else { loss -= change }
        }
        gain /= Double(period)
        loss /= Double(period)
        result.append((gain, loss))
        if prices.count > period + 1 {
            for index in (period + 1)..<prices.count {
                let change = prices[index] - prices[index - 1]
                gain = (gain * Double(period - 1) + max(change, 0)) / Double(period)
                loss = (loss * Double(period - 1) + max(-change, 0)) / Double(period)
                result.append((gain, loss))
            }
        }
        return result
    }

    /// A signed fraction placed on a scale that runs from −fullScale (0) to
    /// +fullScale (1).
    private static func scale(_ value: Double, fullScale: Double) -> Double {
        min(max(0.5 + value / fullScale / 2, 0), 1)
    }

    private static func money(_ value: Double) -> String {
        String(format: "$%.2f", value)
    }

    private static func percent(_ fraction: Double) -> String {
        String(format: "%.1f%%", fraction * 100)
    }

    private static func signedPercent(_ fraction: Double) -> String {
        String(format: "%+.1f%%", fraction * 100)
    }
}
