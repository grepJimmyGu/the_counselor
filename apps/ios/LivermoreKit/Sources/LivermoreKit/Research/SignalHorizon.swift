import Foundation

// MARK: - Method and source

/// What a term means, how it is worked out, and where the method comes from.
///
/// Where there is no outside source the note says so, and where a number is
/// Livermore's own choice (a threshold, a window) it says that too.
public struct MethodNote: Equatable, Sendable, Identifiable {
    public let term: String
    public let meaning: String
    public let method: String
    public let source: String

    public var id: String { term }

    public static func average(days: Int) -> MethodNote {
        MethodNote(
            term: "Price against the \(days)-day average",
            meaning: "How far the price is above or below its own average over the last \(days) trading days.",
            method: "Price now ÷ the simple average of the last \(days) daily closes − 1. More than 1% above leans up; more than 1% below leans down.",
            source: "Simple moving average: a standard definition with no single source. The 20, 50 and 200-day lengths are market convention. The 1% line is Livermore's own choice."
        )
    }

    public static let cross = MethodNote(
        term: "50-day against 200-day",
        meaning: "Whether the last 50 trading days have been priced above or below the last 200.",
        method: "50-day simple average ÷ 200-day simple average − 1. Above leans up; below leans down.",
        source: "Simple moving averages: a standard definition with no single source. The 50 and 200-day lengths are market convention."
    )

    public static func move(sessions: Int) -> MethodNote {
        let isWeek = sessions <= 5
        return MethodNote(
            term: isWeek ? "Five-day move" : "Three-month momentum",
            meaning: "How much the price has changed over the last \(sessions) trading days.",
            method: "Price now ÷ the close \(sessions) sessions ago − 1. More than \(isWeek ? "2%" : "5%") either way counts as a lean.",
            source: "Rate of change: a standard definition with no single source. The \(sessions) sessions and the \(isWeek ? "2%" : "5%") line are Livermore's own choice."
        )
    }

    public static let rsi = MethodNote(
        term: "RSI",
        meaning: "How one-sided the recent daily price changes have been, on a scale from 0 to 100. Above 70 is called overbought and below 30 oversold.",
        method: "100 − 100 ÷ (1 + average gain ÷ average loss), over 14 trading days. Each day's average is 13 parts the day before's average and 1 part that day's change (Wilder's smoothing). Above 70 is counted as leaning up and below 30 as leaning down; 30 to 70 is neutral.",
        source: "Relative Strength Index: J. Welles Wilder Jr., New Concepts in Technical Trading Systems (Trend Research, 1978). The 14 days and the 70 and 30 lines are Wilder's. Counting them as a lean is Livermore's own choice."
    )

    public static let relative = MethodNote(
        term: "Against the market",
        meaning: "Whether the stock has done better or worse than the market as a whole.",
        method: "The stock's change over the last 63 trading days minus the S&P 500's change over the same days, in percentage points. The S&P 500 is measured by the SPY fund. More than 3 points either way counts as a lean.",
        source: "Relative strength against a benchmark: a standard comparison with no single source. The 63 sessions and the 3-point line are Livermore's own choice."
    )

    public static let range = MethodNote(
        term: "52-week range",
        meaning: "Where the price sits between its lowest and highest daily close of the past year.",
        method: "(Price − lowest close) ÷ (highest close − lowest close), over the last 252 trading days. 70% or higher leans up; 30% or lower leans down.",
        source: "Arithmetic on the past year of daily closes; no outside source. The 70% and 30% lines are Livermore's own choice."
    )

    public static let levels = MethodNote(
        term: "Key levels",
        meaning: "Prices where this stock has turned or stalled. They are what an entry, a give-up price or a target is usually set against.",
        method: "The 50-day and 200-day averages of the close; the highest high and lowest low of the 20 trading days before today, and of the last 252; and the most recent turning points, a high or low not passed for five days either side. A typical day's range is the plain average of the last 14 true ranges.",
        source: "Standard chart definitions with no single source. True range is from J. Welles Wilder Jr., New Concepts in Technical Trading Systems (Trend Research, 1978); Wilder smooths the average, Livermore takes the plain average of 14 days. The use named beside each level is trading convention, not something measured on this stock."
    )
}

// MARK: - Weighting by horizon

/// How long a trade is meant to last, which decides the signals that matter.
public enum SignalHorizon: String, CaseIterable, Identifiable, Sendable {
    case short, long

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .short: "Short-term"
        case .long: "Long-term"
        }
    }

    /// "a short-term trade", for "Weigh these most for …".
    public var phrase: String {
        switch self {
        case .short: "a short-term trade"
        case .long: "a long-term trade"
        }
    }

    /// The three weighed most, in reading order.
    public var weightedIDs: [String] {
        switch self {
        case .short: ["trend20", "move5", "rsi"]
        case .long: ["trend200", "cross", "relative"]
        }
    }

    /// The rest, as background.
    public var backgroundIDs: [String] {
        switch self {
        case .short: ["trend50", "momentum", "range"]
        case .long: ["momentum", "trend50", "range"]
        }
    }
}

/// A read's signals arranged for one horizon.
public struct HorizonRead: Equatable, Sendable {
    public let horizon: SignalHorizon
    /// Up to three. A signal the history cannot support is absent, not
    /// replaced by another.
    public let weighted: [TechnicalSignal]
    public let background: [TechnicalSignal]

    public var upCount: Int { weighted.filter { $0.lean == .up }.count }
    public var downCount: Int { weighted.filter { $0.lean == .down }.count }

    /// Which way most of the weighted signals lean; neutral on a tie.
    public var lean: TechnicalSignal.Lean {
        upCount > downCount ? .up : downCount > upCount ? .down : .neutral
    }

    /// "2 of 3 lean up": a count, not a verdict.
    public var headline: String {
        let total = weighted.count
        guard total > 0 else { return "Not enough price history" }
        switch lean {
        case .up: return "\(upCount) of \(total) lean up"
        case .down: return "\(downCount) of \(total) lean down"
        case .neutral:
            return upCount == 0 ? "None of \(total) lean up or down" : "\(upCount) of \(total) lean up, \(downCount) lean down"
        }
    }
}

extension TechnicalRead {
    public func weighing(_ horizon: SignalHorizon) -> HorizonRead {
        func pick(_ ids: [String]) -> [TechnicalSignal] {
            ids.compactMap { id in allSignals.first { $0.id == id } }
        }
        return HorizonRead(horizon: horizon, weighted: pick(horizon.weightedIDs), background: pick(horizon.backgroundIDs))
    }
}

// MARK: - The chart behind a signal

/// The price, and what one signal measures it against, as lines to draw.
public struct SignalChart: Equatable, Sendable {
    public struct Point: Equatable, Sendable, Identifiable {
        public let date: Date
        public let value: Double
        public var id: Date { date }
    }

    public struct Line: Equatable, Sendable, Identifiable {
        public let name: String
        public let points: [Point]
        public var id: String { name }
    }

    public let price: [Point]
    /// What the price is measured against: an average, an earlier price,
    /// the edges of a range, the market.
    public let references: [Line]
    /// A second panel under the price, for a signal that is not itself a
    /// price: the RSI, with `lowerMarks` at 30 and 70.
    public let lower: [Point]
    public let lowerMarks: [Double]
    /// "On the chart: the price, and its 20-day average as the dashed line."
    public let caption: String

    /// Nil when the history cannot support the signal, as the signal itself is.
    public init?(signalID: String, closes: [DailyClose], benchmark: [DailyClose] = []) {
        let bars = closes.filter { $0.close > 0 }
        guard bars.count >= 50, let last = bars.last else { return nil }
        let prices = bars.map(\.close)
        let lastIndex = prices.count - 1

        var prefix = [0.0]
        prefix.reserveCapacity(prices.count + 1)
        for value in prices { prefix.append(prefix[prefix.count - 1] + value) }
        func window(_ sessions: Int) -> Range<Int> { max(0, prices.count - sessions)..<prices.count }
        func points(_ range: Range<Int>) -> [Point] { range.map { Point(date: bars[$0].date, value: prices[$0]) } }
        /// The rolling average on each day of the range that has one.
        func rolling(_ days: Int, _ range: Range<Int>) -> [Point] {
            range.compactMap { end in
                end + 1 >= days ? Point(date: bars[end].date, value: (prefix[end + 1] - prefix[end + 1 - days]) / Double(days)) : nil
            }
        }
        func flat(_ value: Double, _ range: Range<Int>) -> [Point] {
            [Point(date: bars[range.lowerBound].date, value: value), Point(date: last.date, value: value)]
        }

        var lower: [Point] = []
        var lowerMarks: [Double] = []
        switch signalID {
        case "trend20", "trend50", "trend200":
            let days = signalID == "trend20" ? 20 : signalID == "trend50" ? 50 : 200
            guard prices.count >= days else { return nil }
            let range = window(days == 20 ? 63 : days == 50 ? 126 : 252)
            price = points(range)
            references = [Line(name: "\(days)-day average", points: rolling(days, range))]
            caption = "On the chart: the price, and its \(days)-day average as the dashed line."
        case "cross":
            guard prices.count >= 200 else { return nil }
            let range = window(252)
            price = points(range)
            references = [
                Line(name: "50-day average", points: rolling(50, range)),
                Line(name: "200-day average", points: rolling(200, range)),
            ]
            caption = "On the chart: the price, the 50-day average as the dashed line and the 200-day average as the dotted line."
        case "move5", "momentum":
            let sessions = signalID == "move5" ? TechnicalRead.week : TechnicalRead.quarter
            guard prices.count > sessions else { return nil }
            let range = window(signalID == "move5" ? 21 : 126)
            price = points(range)
            let then = lastIndex - sessions
            references = [Line(
                name: signalID == "move5" ? "Close five sessions ago" : "Close \(sessions) sessions ago",
                points: [Point(date: bars[then].date, value: prices[then]), Point(date: last.date, value: prices[then])]
            )]
            caption = "On the chart: the price, and the close \(signalID == "move5" ? "five" : "\(sessions)") sessions ago carried forward as the dashed line."
        case "relative":
            guard prices.count > TechnicalRead.quarter else { return nil }
            let range = (lastIndex - TechnicalRead.quarter)..<prices.count
            let market = benchmark.filter { $0.close > 0 }
            guard let base = market.last(where: { $0.date <= bars[range.lowerBound].date }) else { return nil }
            price = points(range)
            // The market drawn from the stock's own starting price, so the
            // gap between the lines is the gap in their returns.
            let start = prices[range.lowerBound]
            let line = range.compactMap { index -> Point? in
                market.last(where: { $0.date <= bars[index].date }).map {
                    Point(date: bars[index].date, value: start * $0.close / base.close)
                }
            }
            guard line.count > 1 else { return nil }
            references = [Line(name: "S&P 500, from the same start", points: line)]
            caption = "On the chart: the price, and the S&P 500 started from the same price 63 sessions ago as the dashed line."
        case "range":
            guard bars.count >= 120 else { return nil }
            let range = window(TechnicalRead.tradingDaysPerYear)
            price = points(range)
            let year = prices[range]
            references = [
                Line(name: "52-week high", points: flat(year.max() ?? last.close, range)),
                Line(name: "52-week low", points: flat(year.min() ?? last.close, range)),
            ]
            caption = "On the chart: the price, with its highest close of the past year as the dashed line and its lowest as the dotted line."
        case "rsi":
            let range = window(63)
            price = points(range)
            references = []
            let averages = TechnicalRead.rsiAverages(prices, period: 14)
            lower = range.compactMap { index in
                averages[index].map { Point(date: bars[index].date, value: TechnicalRead.rsi(gain: $0.gain, loss: $0.loss)) }
            }
            guard !lower.isEmpty else { return nil }
            lowerMarks = [30, 70]
            caption = "On the chart: the price above, and the 14-day RSI below with the 30 and 70 lines dashed."
        default:
            return nil
        }
        self.lower = lower
        self.lowerMarks = lowerMarks
    }
}

// MARK: - What a level is commonly used for

extension PriceLevel {
    /// The common use of this level, by trading convention. It is not a
    /// measurement of how this stock has behaved at it.
    public var use: String {
        // Two names for one price are one level; the first name leads.
        let first = name.components(separatedBy: " · ").first ?? name
        switch first {
        case "200-day average":
            return isAbove
                ? "A common line between a long-term uptrend and a downtrend. The price is below it."
                : "A common line between a long-term uptrend and a downtrend. The price is above it."
        case "50-day average":
            return isAbove
                ? "A common target for a bounce in a downtrend, and a give-up price for a fall."
                : "A common entry on a pullback in an uptrend, and a give-up price for a rise."
        case "52-week high":
            return "A common first target for a rise. A close above it is a common entry."
        case "52-week low":
            return "A common first target for a fall. A close below it is a common give-up price."
        case "20-day high":
            return "A close above it is a common entry for a rise, and a common give-up price for a fall."
        case "20-day low":
            return "A close below it is a common entry for a fall, and a common give-up price for a rise."
        case "Last swing high":
            return "Where the last rise turned back. A common target for a rise, and a give-up price for a fall."
        case "Last swing low":
            return "Where the last fall turned back. A common give-up price for a rise, and a target for a fall."
        default:
            return ""
        }
    }
}
