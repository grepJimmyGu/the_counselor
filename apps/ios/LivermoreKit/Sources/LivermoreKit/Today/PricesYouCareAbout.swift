import Foundation
import Observation

// Revamp E3: Prices you care about listed every followed stock. Slice L (L4)
// folded it into Today's "Your stocks" (`YourStocks`, below): the levels (an
// open trade's entry, give-up or target, or a price the user chose to watch)
// are kept here; a card carries the nearest.

/// A price the user chose to watch, kept on this device. Nothing reminds
/// anyone of it (R33): the row shows how far the price is.
public struct WatchedPrice: Codable, Equatable, Sendable {
    public let level: Double
    public let setAt: Date

    public init(level: Double, setAt: Date = .now) {
        self.level = level
        self.setAt = setAt
    }
}

@MainActor
@Observable
public final class WatchedPrices {
    public private(set) var levels: [String: WatchedPrice]

    @ObservationIgnored private let defaults: UserDefaults
    static let key = "today.watchedPrices.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        levels = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([String: WatchedPrice].self, from: $0) } ?? [:]
    }

    public func level(for symbol: String) -> WatchedPrice? { levels[symbol.uppercased()] }

    /// Sets (or replaces) the price to watch. A level of zero or less is refused.
    @discardableResult
    public func set(_ symbol: String, level: Double, now: Date = .now) -> Bool {
        guard level > 0, level.isFinite else { return false }
        levels[symbol.uppercased()] = WatchedPrice(level: level, setAt: now)
        save()
        return true
    }

    public func remove(_ symbol: String) {
        guard levels.removeValue(forKey: symbol.uppercased()) != nil else { return }
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(levels), forKey: Self.key)
    }
}

public enum PricesYouCareAbout {
    public enum Source: Equatable, Sendable {
        /// An open trade's level ("Entry", "Give-up price", "Target").
        case trade(id: String, name: String)
        /// A price the user chose to watch.
        case watched
    }

    public struct LevelRow: Equatable, Identifiable, Sendable {
        public let symbol: String
        public let source: Source
        public let level: Double
        public var id: String {
            switch source {
            case .trade(let id, let name): "trade-\(id)-\(name)"
            case .watched: "watch-\(symbol)"
            }
        }

        public init(symbol: String, source: Source, level: Double) {
            self.symbol = symbol
            self.source = source
            self.level = level
        }

        /// What the price is: "Entry", "Give-up price", "Target", "Watching".
        public var name: String {
            switch source {
            case .trade(_, let name): name
            case .watched: "Watching"
            }
        }

        /// How far the price is from the level, as a share of the price.
        public func distance(price: Double?) -> Double? {
            guard let price, price > 0 else { return nil }
            return abs(level - price) / price
        }
    }

    /// Open trades' levels: the entry while watching, the give-up price and
    /// target once in.
    public static func tradeLevels(_ trades: [TradePlan]) -> [LevelRow] {
        trades.flatMap { trade -> [LevelRow] in
            func row(_ name: String, _ price: Double) -> LevelRow {
                LevelRow(symbol: trade.symbol, source: .trade(id: trade.id, name: name), level: price)
            }
            switch trade.state {
            case .watching: return [row("Entry", trade.entry)]
            case .inTrade: return [row("Give-up price", trade.giveUp), row("Target", trade.target)]
            case .closed: return []
            }
        }
    }
}

// Slice L, L4 (2026-12-28): Today's tiles and its "Prices you care about"
// section became one list. Each stock appears once; a price the user cares
// about is a line inside that stock's card.

/// Today's "Your stocks": one card per followed, held or planned stock.
public enum YourStocks {
    /// Cards shown before "Show all".
    public static let shown = 6

    /// Why the stock is on the list, for its swipe actions.
    public enum Follow: Equatable, Sendable {
        /// On the watchlist: it can be removed here.
        case watchlist
        /// A broker holding: the broker's, not removable here.
        case holding
        /// Neither followed nor held, but a kept plan is open on it.
        case plan
        /// A new user's stand-in: one of the largest companies, not theirs.
        case largest
    }

    public struct Card: Equatable, Identifiable, Sendable {
        public let symbol: String
        public let follow: Follow
        /// The price the user cares about nearest to today's price; nil when
        /// there is none, so the card has no price line.
        public let nearest: PricesYouCareAbout.LevelRow?
        /// How many plans keep a price on this stock (an open trade's
        /// give-up price and target are one plan).
        public let plans: Int
        /// Whether a price to watch is set on it.
        public let watched: Bool
        public var id: String { symbol }

        /// Plans plus a watched price.
        public var prices: Int { plans + (watched ? 1 : 0) }

        /// "· 2 plans", "· 2 prices", or nil for one.
        public var countText: String? {
            guard prices > 1 else { return nil }
            return watched ? "\(prices) prices" : "\(prices) plans"
        }
    }

    /// The cards in order. `own` is the followed stocks (watchlist first,
    /// then holdings; an untouched starter list is not passed); `largest` the
    /// stand-in for a new user with none; `trades` open trades' levels;
    /// `watched` the prices to watch; `moves` the latest price and move.
    ///
    /// Order: cards in `unusual` first (L2: the filing or the scan found
    /// something), in the order below; then cards with a price, nearest first
    /// (no price today, last among them); then the rest in Today's unusual-
    /// move order (`TodayOrder`).
    /// A stock with a plan but not followed still gets a card. A watched
    /// price counts only on a followed or held stock, as before.
    public static func cards(
        watchlist: [String], holdings: [String], largest: [String] = [],
        trades: [PricesYouCareAbout.LevelRow], watched: [String: WatchedPrice], moves: [String: TodayMove],
        unusual: Set<String> = []
    ) -> [Card] {
        var listed: [(String, Follow)] = []
        var seen = Set<String>()
        func add(_ symbol: String, _ follow: Follow) {
            let s = symbol.uppercased()
            if seen.insert(s).inserted { listed.append((s, follow)) }
        }
        for s in watchlist { add(s, .watchlist) }
        for s in holdings { add(s, .holding) }
        for t in trades { add(t.symbol, .plan) }
        // The largest companies stand in only while the user has none.
        if listed.isEmpty { for s in largest { add(s, .largest) } }

        let price = { (symbol: String) in moves[symbol]?.price }
        let cards: [Card] = listed.map { symbol, follow in
            var levels = trades.filter { $0.symbol.uppercased() == symbol }
            let watch = follow == .watchlist || follow == .holding ? watched[symbol] : nil
            if let watch { levels.append(.init(symbol: symbol, source: .watched, level: watch.level)) }
            let nearest = levels.min { a, b in
                switch (a.distance(price: price(symbol)), b.distance(price: price(symbol))) {
                case let (x?, y?): return x < y
                default: return false
                }
            }
            let plans = Set(levels.compactMap { level -> String? in
                if case .trade(let id, _) = level.source { return id }
                return nil
            }).count
            return Card(symbol: symbol, follow: follow, nearest: nearest, plans: plans, watched: watch != nil)
        }

        let withPrice = cards.filter { $0.nearest != nil }.sorted { a, b in
            switch (a.nearest?.distance(price: price(a.symbol)), b.nearest?.distance(price: price(b.symbol))) {
            case let (x?, y?): return x == y ? a.symbol < b.symbol : x < y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.symbol < b.symbol
            }
        }
        let rest = cards.filter { $0.nearest == nil }
        let byCard = Dictionary(uniqueKeysWithValues: rest.map { ($0.symbol, $0) })
        let ranked = TodayOrder.rank(rest.map { moves[$0.symbol] ?? TodayMove(symbol: $0.symbol) })
        let ordered = withPrice + ranked.compactMap { byCard[$0.symbol] }
        return ordered.filter { unusual.contains($0.symbol) } + ordered.filter { !unusual.contains($0.symbol) }
    }

    /// "Entry $138.81 · $0.24 below the price": the level, and how far
    /// today's price is from it. Without a price today, the level alone.
    public static func priceLine(_ level: PricesYouCareAbout.LevelRow, price: Double?) -> String {
        let head = "\(level.name) \(OptionText.price(level.level))"
        guard let price, price > 0 else { return head }
        let gap = level.level - price
        if abs(gap) < 0.005 { return "\(head) · at the price" }
        return "\(head) · \(OptionText.price(abs(gap))) \(gap > 0 ? "above" : "below") the price"
    }
}

/// Month lines for Your stocks' cards: market/overview, the one call on Today
/// that can fetch and write on the server (it once took 39 s). Asked only for
/// cards on screen whose line isn't kept yet, after the prices and sectors,
/// with a time limit: a card without its line is fine; a spinner that never
/// ends is not.
///
/// A symbol is asked at most twice a day. A request that was answered, or
/// failed, is not asked again that day. One that ran out of time is asked
/// once more at the next load (Today's next refresh), because the server goes
/// on reading after the phone stops waiting and usually has the lines by then
/// (Slice L, L4: on a first launch no card ever drew a line). There is never
/// a third try and never a loop.
@MainActor
@Observable
public final class MonthLines {
    public typealias Fetch = @Sendable ([String]) async throws -> [String: [Double]]

    public private(set) var lines: [String: [Double]] = [:]
    /// Symbols not to ask again today: answered, failed, or out of time twice.
    @ObservationIgnored private var asked: Set<String> = []
    /// Symbols whose first request ran out of time: they get one more.
    @ObservationIgnored private var timedOut: Set<String> = []
    @ObservationIgnored private var day: String = ""
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let limit: Duration
    @ObservationIgnored private let today: @Sendable () -> String

    public init(
        limit: Duration = .seconds(6),
        today: @escaping @Sendable () -> String = { ISO8601DateFormatter.string(from: .now, timeZone: .gmt, formatOptions: [.withFullDate]) },
        fetch: @escaping Fetch
    ) {
        self.limit = limit
        self.today = today
        self.fetch = fetch
    }

    private enum Outcome {
        case answered([String: [Double]])
        case failed
        case outOfTime
    }

    /// Asks once for those of `symbols` not kept and not to be asked again.
    public func load(_ symbols: [String]) async {
        let now = today()
        if now != day {
            day = now
            asked = []
            timedOut = []
            lines = [:]
        }
        let wanted = symbols.map { $0.uppercased() }.filter { lines[$0] == nil && !asked.contains($0) }
        guard !wanted.isEmpty else { return }
        asked.formUnion(wanted)
        let fetch = fetch, limit = limit
        let outcome: Outcome = await withTaskGroup(of: Outcome.self) { group in
            group.addTask {
                do { return .answered(try await fetch(wanted)) } catch { return .failed }
            }
            group.addTask {
                try? await Task.sleep(for: limit)
                return .outOfTime
            }
            let first = await group.next() ?? .failed
            group.cancelAll()
            return first
        }
        switch outcome {
        case .answered(let found):
            lines.merge(found) { _, new in new }
        case .failed:
            break
        case .outOfTime:
            // A first time out may be asked once more; a second may not.
            let again = wanted.filter { !timedOut.contains($0) }
            timedOut.formUnion(again)
            asked.subtract(again)
        }
    }
}
