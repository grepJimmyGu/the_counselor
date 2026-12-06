import Foundation

// MARK: - The trade

/// A trade being considered: what is bought, the three prices, and how much
/// of the account it puts at risk.
///
/// Everything here is arithmetic on those inputs (revamp plan §4). The odds
/// and the duration are a record of the past and live in `TradeOdds`.
public struct TradeIdea: Equatable, Sendable {
    public enum Instrument: String, CaseIterable, Identifiable, Sendable {
        case shares, call, put

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .shares: "Shares"
            case .call: "Call"
            case .put: "Put"
            }
        }

        /// Shares and a call need the price to rise; a put needs it to fall.
        /// There is no short-selling.
        public var side: BracketPlan.Side { self == .put ? .fall : .rise }
        public var isOption: Bool { self != .shares }
        public var optionKind: OptionLeg.Kind? {
            switch self {
            case .shares: nil
            case .call: .call
            case .put: .put
            }
        }
    }

    public var instrument: Instrument
    public var entry: Double
    public var giveUp: Double
    public var target: Double
    /// The share of the account lost if the give-up price is hit, in percent.
    public var riskPercent: Double

    /// The risk slider's range and step, in percent of the account.
    public static let riskLimits = 0.1...5.0
    public static let riskStep = 0.05
    public static let defaultRisk = 1.0
    /// Trading days a try is given to reach either price before it counts
    /// as running out of time. Livermore's own choice, for both horizons.
    public static let timeLimit = 60
    /// Trading days an entry away from the price is left to fill.
    public static let fillDays = 10
    /// Odds within this many percentage points of break-even read "about
    /// break-even". Livermore's own choice.
    public static let aboutBreakEvenPoints = 3.0

    public init(instrument: Instrument, entry: Double, giveUp: Double, target: Double, riskPercent: Double = defaultRisk) {
        self.instrument = instrument
        self.entry = entry
        self.giveUp = giveUp
        self.target = target
        self.riskPercent = min(max(riskPercent, Self.riskLimits.lowerBound), Self.riskLimits.upperBound)
    }

    public var rises: Bool { instrument.side == .rise }

    /// What to fix when the three prices are not in the order the trade
    /// needs; nil when they are.
    public var problem: String? {
        guard entry > 0, giveUp > 0, target > 0 else { return "Each price has to be above zero." }
        if rises {
            return giveUp < entry && entry < target ? nil
                : "For a rise, the give-up price must be below the entry and the target above it. For a fall, choose Put."
        }
        return giveUp > entry && entry > target ? nil
            : "For a put, the give-up price must be above the entry and the target below it."
    }

    public var isValid: Bool { problem == nil }

    /// Dollars a share loses if the give-up price is hit.
    public var riskPerShare: Double { abs(entry - giveUp) }
    /// Dollars a share makes if the target is reached.
    public var rewardPerShare: Double { abs(target - entry) }

    /// The share of tries that must reach the target, rather than the
    /// give-up price, for the wins to pay for the losses.
    public var breakEven: Double {
        let total = riskPerShare + rewardPerShare
        return total > 0 ? riskPerShare / total : 0
    }

    public func budget(account: Double) -> Double { account * riskPercent / 100 }

    /// Shares that lose the risk budget, and no more, at the give-up price.
    public func shares(account: Double) -> Int {
        guard riskPerShare > 0 else { return 0 }
        return Int((budget(account: account) / riskPerShare).rounded(.down))
    }

    /// The plan as the replay tries it: the three prices as distances from
    /// the price now, applied to each past day's close.
    public func bracket(priceNow: Double) -> BracketPlan? {
        guard isValid, priceNow > 0 else { return nil }
        var offset = entry / priceNow - 1
        // An entry typed at the price now, give or take rounding to the cent,
        // is an entry at the close.
        if abs(offset) < 0.0005 { offset = 0 }
        return BracketPlan(
            entryDiscount: offset < 0 ? -offset : 0, entryPremium: offset > 0 ? offset : 0,
            stop: riskPerShare / entry, target: rewardPerShare / entry,
            maxDays: Self.timeLimit, fillDays: Self.fillDays, side: instrument.side
        )
    }

    /// How far − and + move a price: half a percent of the price, to the cent.
    public static func step(price: Double) -> Double {
        max(0.01, (price * 0.005 * 100).rounded() / 100)
    }

    static func cents(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    /// How far, in typical days' ranges, a key level may be from the price to
    /// start as the give-up price. Livermore's own choice.
    public static let giveUpBand = 1.0...3.0

    /// Where the three prices start, from the key levels. A starting point
    /// the user moves, not advice; Livermore's own rule:
    ///
    /// - the entry is the price now;
    /// - the give-up price is the nearest key level on the losing side between
    ///   one and three typical days' ranges away, or two ranges away when no
    ///   level sits in that band;
    /// - the target is the nearest key level on the winning side at least
    ///   twice the give-up distance away, or exactly twice when there is none.
    ///
    /// The band keeps a level many days' travel away from becoming the
    /// starting give-up price: past three typical ranges the trade would be
    /// sized on a loss few trades of this kind would take.
    public static func starting(
        _ instrument: Instrument, price: Double, levels: PriceLevels?, riskPercent: Double = defaultRisk
    ) -> TradeIdea {
        let rises = instrument.side == .rise
        let typical = levels.map(\.averageRange).flatMap { $0 > 0 ? $0 : nil } ?? price * 0.02
        let prices = levels?.levels.map(\.price) ?? []
        let band = giveUpBand
        let losing = rises
            ? prices.filter { $0 <= price - band.lowerBound * typical && $0 >= price - band.upperBound * typical }.max()
            : prices.filter { $0 >= price + band.lowerBound * typical && $0 <= price + band.upperBound * typical }.min()
        let giveUp = losing ?? (rises ? price - 2 * typical : price + 2 * typical)
        let distance = abs(price - giveUp)
        let winning = rises
            ? prices.filter { $0 >= price + 2 * distance }.min()
            : prices.filter { $0 <= price - 2 * distance }.max()
        let target = winning ?? (rises ? price + 2 * distance : price - 2 * distance)
        return TradeIdea(
            instrument: instrument, entry: cents(price), giveUp: cents(max(giveUp, 0.01)),
            target: cents(max(target, 0.01)), riskPercent: riskPercent
        )
    }
}

// MARK: - The option, when the trade is a call or a put

/// The contract a call or put trade is priced on: the strike nearest the
/// price now, at the options builder's default expiry.
public struct TradeOption: Equatable, Sendable {
    public let kind: OptionLeg.Kind
    public let strike: Double
    /// Per share. An estimate for the stock's price now when `isEstimate`.
    public let premium: Double
    /// "2027-01-15".
    public let expiration: String
    public let days: Int
    public let isEstimate: Bool
    public let contractID: String

    public init(kind: OptionLeg.Kind, strike: Double, premium: Double, expiration: String, days: Int, isEstimate: Bool, contractID: String) {
        self.kind = kind
        self.strike = strike
        self.premium = premium
        self.expiration = expiration
        self.days = days
        self.isEstimate = isEstimate
        self.contractID = contractID
    }

    /// One contract's price: 100 shares' worth.
    public var contractCost: Double { premium * 100 }

    /// The contract from `chain` for a call or put trade, or nil when the
    /// chain has none of that kind.
    public init?(_ instrument: TradeIdea.Instrument, chain: OptionChain) {
        let strategy: OptionStrategy
        switch instrument {
        case .shares: return nil
        case .call: strategy = .longCall
        case .put: strategy = .longPut
        }
        guard let draft = OptionPlanDraft(strategy: strategy, chain: chain), draft.quote.mid > 0 else { return nil }
        let quote = draft.quote
        self.init(
            kind: quote.legKind, strike: quote.strike, premium: quote.mid, expiration: chain.expiration,
            days: chain.selected?.days ?? 0, isEstimate: chain.estimatedAt != nil, contractID: quote.contractId
        )
    }

    /// What `contracts` of it make or lose at expiry with the stock at `price`.
    func profit(at price: Double, contracts: Int) -> Double {
        OptionPayoff(legs: [OptionLeg(
            kind: kind, side: .buy, quantity: contracts, price: premium, strike: strike, expiration: expiration
        )]).profit(at: price)
    }
}

// MARK: - Payoff: the headline

/// What is lost at the give-up price and made at the target.
///
/// Arithmetic, known in advance. A gap past the give-up price can make the
/// loss on shares larger; an option's loss is the premium paid.
public struct TradePayoff: Equatable, Sendable {
    public enum Size: Equatable, Sendable {
        /// No account value: the payoff of one share.
        case perShare
        /// No account value: the payoff of one contract.
        case perContract
        case shares(Int)
        case contracts(Int)
    }

    public let size: Size
    /// Dollars, as a positive number.
    public let lose: Double
    /// Dollars. Negative for an option whose target does not clear the
    /// strike and the premium: it still loses, just less than all of it.
    public let make: Double
    /// Make ÷ lose, per share or per contract.
    public let ratio: Double
    /// The risk budget, when there is an account value.
    public let budget: Double?
    /// One contract's price, when it is more than the risk budget.
    public let contractOverBudget: Double?

    /// Nil when the prices are in the wrong order, or the trade is an option
    /// with no contract priced yet.
    public init?(idea: TradeIdea, account: Double?, option: TradeOption?) {
        guard idea.isValid else { return nil }
        let account = account.flatMap { $0 > 0 ? $0 : nil }
        budget = account.map(idea.budget(account:))

        if idea.instrument.isOption {
            guard let option, option.premium > 0 else { return nil }
            let perContractMake = option.profit(at: idea.target, contracts: 1)
            ratio = perContractMake / option.contractCost
            if let budget {
                let contracts = Int((budget / option.contractCost).rounded(.down))
                size = .contracts(contracts)
                lose = Double(contracts) * option.contractCost
                make = option.profit(at: idea.target, contracts: contracts)
                contractOverBudget = contracts == 0 ? option.contractCost : nil
            } else {
                size = .perContract
                lose = option.contractCost
                make = perContractMake
                contractOverBudget = nil
            }
            return
        }

        ratio = idea.riskPerShare > 0 ? idea.rewardPerShare / idea.riskPerShare : 0
        contractOverBudget = nil
        if let account {
            let shares = idea.shares(account: account)
            size = .shares(shares)
            lose = Double(shares) * idea.riskPerShare
            make = Double(shares) * idea.rewardPerShare
        } else {
            size = .perShare
            lose = idea.riskPerShare
            make = idea.rewardPerShare
        }
    }
}

// MARK: - Odds and duration: the record

/// How the three prices did when tried from each past day of a range.
///
/// A record of the past, not a forecast. Built on `BracketTest`, so the
/// rules are its rules: a day that touches both prices counts as reaching
/// the give-up price, and an entry away from the close fills at the entry.
public struct TradeOdds: Equatable, Sendable {
    /// Days in the range that started a try.
    public let tried: Int
    /// Tries whose entry price was reached.
    public let entered: Int
    public let reachedTarget: Int
    public let gaveUp: Int
    /// Entered, and neither price was reached within the time limit.
    public let ranOut: Int
    /// Entered, and too recent to know: neither price reached yet and the
    /// time limit not yet up. Left out of the odds.
    public let stillOpen: Int
    /// The first and last day a try started.
    public let from: Date?
    public let to: Date?
    /// Trading days from entry to the target or the give-up price, one per
    /// try that reached either, in the order the tries started.
    public let settledDays: [Int]
    /// The most recent try that reached the target.
    public let latestWin: BracketTry?
    /// The outcomes of the most recent finished tries, up to 30, oldest first.
    public let lastFinished: [BracketTry.Result]

    public static let dots = 30

    public init(tries: [BracketTry]) {
        tried = tries.count
        let enteredTries = tries.filter { $0.result != .unfilled }
        entered = enteredTries.count
        reachedTarget = tries.filter { $0.result == .target }.count
        gaveUp = tries.filter { $0.result == .stop }.count
        ranOut = tries.filter { $0.result == .timeout }.count
        stillOpen = tries.filter { $0.result == .open }.count
        from = tries.first?.start
        to = tries.last?.start
        settledDays = tries.filter(\.settled).compactMap(\.days)
        latestWin = tries.last { $0.result == .target }
        lastFinished = tries.filter(\.finished).suffix(Self.dots).map(\.result)
    }

    /// Entered tries whose outcome is known: one of the two prices, or out of
    /// time.
    public var finished: Int { reachedTarget + gaveUp + ranOut }

    /// Tries that reached the target or the give-up price.
    public var settled: Int { reachedTarget + gaveUp }

    /// The share of settled tries that reached the target first. Nil with
    /// none settled.
    ///
    /// Break-even is worked out on tries that end at one price or the other,
    /// so the odds are too; the tries that ran out of time are a separate
    /// number (`ranOut` of `finished`). Counting them in, as A3 first did,
    /// read NVDA as "1% … needs 33%" when 167 of 240 had simply run out
    /// (revamp review, 2026-12-06).
    public var odds: Double? { settled > 0 ? Double(reachedTarget) / Double(settled) : nil }

    /// Whether every try's entry was reached: true when the entry is the
    /// price on the day.
    public var entryAlwaysReached: Bool { entered == tried }

    /// The middle number of trading days to the target or the give-up price.
    public var medianDays: Int? {
        guard !settledDays.isEmpty else { return nil }
        return settledDays.sorted()[settledDays.count / 2]
    }

    /// The duration histogram's bins, in trading days.
    public static let bins: [ClosedRange<Int>] = [1...3, 4...7, 8...14, 15...30, 31...TradeIdea.timeLimit]

    public var binCounts: [Int] {
        Self.bins.map { bin in settledDays.filter { bin.contains($0) }.count }
    }

    /// Tries the three prices on every trading day of `history` up to `today`.
    public static func run(
        _ idea: TradeIdea, closes: [DailyClose], priceNow: Double, history: TradeHistory, today: Date
    ) -> TradeOdds? {
        guard let plan = idea.bracket(priceNow: priceNow),
              let outcome = BracketTest.run(closes: closes, plan: plan, from: history.start(today: today), through: today)
        else { return nil }
        return TradeOdds(tries: outcome.tries)
    }
}

/// How the odds compare with break-even.
public enum TradeReading: String, Sendable {
    case ahead, about, behind

    public init(odds: Double, breakEven: Double) {
        let points = (odds - breakEven) * 100
        self = points >= TradeIdea.aboutBreakEvenPoints ? .ahead : points <= -TradeIdea.aboutBreakEvenPoints ? .behind : .about
    }

    public var title: String {
        switch self {
        case .ahead: "Ahead of break-even"
        case .about: "About break-even"
        case .behind: "Behind break-even"
        }
    }
}

/// The range of past days the odds and duration are drawn from.
public enum TradeHistory: Int, CaseIterable, Identifiable, Sendable {
    case oneMonth = 1, threeMonths = 3, sixMonths = 6, oneYear = 12, twoYears = 24, threeYears = 36

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .oneMonth: "1M"
        case .threeMonths: "3M"
        case .sixMonths: "6M"
        case .oneYear: "1Y"
        case .twoYears: "2Y"
        case .threeYears: "3Y"
        }
    }

    /// The first day: this many months before `today`, on the same day of
    /// the month.
    public func start(today: Date) -> Date {
        PerformanceSeries.utc.date(byAdding: .month, value: -rawValue, to: today) ?? today
    }
}

// MARK: - Timing and wind

/// Where the entry sits against the price now and the key levels.
public struct TradeTiming: Equatable, Sendable {
    /// Entry ÷ price now − 1.
    public let gap: Double
    /// A key level within 0.4% of the entry, if there is one.
    public let levelAtEntry: PriceLevel?
    /// Where the price now and the entry sit between the give-up price (0)
    /// and the target (1), for the small bar.
    public let pricePosition: Double
    public let entryPosition: Double

    public init(idea: TradeIdea, priceNow: Double, levels: PriceLevels?) {
        gap = priceNow > 0 ? idea.entry / priceNow - 1 : 0
        levelAtEntry = levels?.levels.first { idea.entry > 0 && abs($0.price / idea.entry - 1) < 0.004 }
        let span = idea.target - idea.giveUp
        func position(_ price: Double) -> Double {
            span != 0 ? min(max((price - idea.giveUp) / span, 0), 1) : 0.5
        }
        pricePosition = position(priceNow)
        entryPosition = position(idea.entry)
    }

    /// Within half a cent in a thousand dollars: the entry is the price now.
    public var isAtPriceNow: Bool { abs(gap) < 0.0005 }
}

/// Whether the signals weighted for the horizon lean the way the trade needs.
public struct TradeWind: Equatable, Sendable {
    public enum Stance: String, Sendable { case with, against, neutral }

    public struct Row: Equatable, Sendable, Identifiable {
        public let signal: TechnicalSignal
        public let stance: Stance
        public var id: String { signal.id }
    }

    public let horizon: SignalHorizon
    public let rows: [Row]

    public init(read: HorizonRead, side: BracketPlan.Side) {
        horizon = read.horizon
        rows = read.weighted.map { signal in
            let needed: TechnicalSignal.Lean = side == .rise ? .up : .down
            let stance: Stance = signal.lean == .neutral ? .neutral : signal.lean == needed ? .with : .against
            return Row(signal: signal, stance: stance)
        }
    }

    public var with: Int { rows.filter { $0.stance == .with }.count }
    public var against: Int { rows.filter { $0.stance == .against }.count }
}

// MARK: - Method and source

extension MethodNote {
    /// Van K. Tharp's book, as cited on the cards that draw on it. Checked
    /// 2026-12-06: McGraw-Hill, first edition 1998, second edition 2006.
    static let tharp = "Van K. Tharp, Trade Your Way to Financial Freedom (McGraw-Hill, 1998; second edition 2006)"

    public static let breakEven = MethodNote(
        term: "Break-even",
        meaning: "How often the trade has to reach its target, rather than its give-up price, for the wins to pay for the losses.",
        method: "Give-up distance ÷ (give-up distance + target distance). Risking $2.50 a share to make $5.00 needs 2.50 ÷ 7.50 = 33%. The odds are read against it: \(Int(TradeIdea.aboutBreakEvenPoints)) points or more above is \"ahead\", \(Int(TradeIdea.aboutBreakEvenPoints)) or more below is \"behind\".",
        source: "Arithmetic. Judging a trade by how often it wins together with how much it wins against what it risks is set out in \(tharp). The \(Int(TradeIdea.aboutBreakEvenPoints))-point line is Livermore's own choice."
    )

    public static let risk = MethodNote(
        term: "Risk on this trade",
        meaning: "The share of your account you lose if the give-up price is hit. It sets how many shares or contracts the trade is.",
        method: "Account value × risk % = risk budget. Shares: risk budget ÷ (entry − give-up price), rounded down. A call or put: risk budget ÷ (premium × 100), rounded down, because the premium paid is the most a contract can lose.",
        source: "Sizing a position by a fixed share of the account at risk: \(tharp). A gap past the give-up price can make a loss on shares larger than the budget."
    )

    public static let timing = MethodNote(
        term: "Timing",
        meaning: "Where your entry, give-up price and target sit against the price now and the key levels.",
        method: "Entry ÷ price now − 1. The prices start from the key levels: the entry at the price now; the give-up price at the nearest key level on the losing side between one and three typical days' ranges away (two ranges when no level is in that band); the target at the nearest key level on the winning side at least twice the give-up distance away (exactly twice when there is none).",
        source: "Arithmetic on today's prices; no outside source. The one-to-three-range band and the twice-the-distance target are Livermore's own choices. Each key level's own method is on the Price tab."
    )

    public static let odds = MethodNote(
        term: "Odds",
        meaning: "How often this trade reached its target before its give-up price when tried from past days.",
        method: "Your three prices, as distances from the price now, are tried from every trading day in the range you choose. Each try ends at the target, at the give-up price, or when \(TradeIdea.timeLimit) trading days run out. An entry away from the price waits up to \(TradeIdea.fillDays) trading days to be reached, and fills at the entry price: a day that opens past it would really fill worse. A day that touches both the give-up price and the target counts as the give-up price. The odds are the tries that reached the target ÷ the tries that reached the target or the give-up price, because break-even is worked out on trades that end at one price or the other. Tries that ran out of time are not in the odds; how many did is shown beside them. Tries too recent to have finished are left out and counted separately; the ones that are left in finished quickly, so a short range leans towards quick outcomes.",
        source: "Livermore's own replay on this stock's daily prices; no outside source. The \(TradeIdea.timeLimit)-day limit is Livermore's own choice. The tries overlap, since each day starts one, so the count says how often, not how reliably. A record of the past, not a forecast."
    )

    public static let duration = MethodNote(
        term: "Duration",
        meaning: "How long this trade has usually taken to end, one way or the other.",
        method: "The middle value (median) of trading days from the entry until the target or the give-up price was reached, over the same tries as the odds. Tries that ran out of time are not in it.",
        source: "Livermore's own replay on this stock's daily prices; no outside source."
    )

    public static let wind = MethodNote(
        term: "Wind",
        meaning: "Whether the stock's momentum is with this trade or against it.",
        method: "The three signals weighted most for the horizon chosen on the Price tab, each read as leaning up, down or neutral, and counted against the direction this trade needs: up for shares or a call, down for a put.",
        source: "A count of the Price tab's signals; no outside source. Each signal has its own method and source there."
    )
}
