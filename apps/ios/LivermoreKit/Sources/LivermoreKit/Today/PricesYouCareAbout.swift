import Foundation
import Observation

// Revamp E3: Prices you care about lists every followed stock. Rows with a
// level (an open trade's entry, give-up or target, or a price the user chose
// to watch) come first, nearest to their level; then the rest, most unusual
// move first.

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
    /// Plain rows shown before "Show all".
    public static let shown = 3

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

        /// How far the price is from the level, as a share of the price.
        public func distance(price: Double?) -> Double? {
            guard let price, price > 0 else { return nil }
            return abs(level - price) / price
        }
    }

    public enum Follow: Equatable, Sendable {
        case watchlist
        case holding
    }

    public struct PlainRow: Equatable, Identifiable, Sendable {
        public let symbol: String
        public let follow: Follow
        public var id: String { symbol }
    }

    public struct Rows: Equatable, Sendable {
        public var levels: [LevelRow] = []
        public var plain: [PlainRow] = []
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

    /// The rows in order. `trades` are open trades' levels; `watchlist` and
    /// `holdings` the followed stocks (an untouched starter list is not the
    /// user's and is not passed); `watched` the prices to watch; `moves` the
    /// latest price and ratio per symbol.
    ///
    /// Level rows: nearest to their level first (the distance the row shows),
    /// rows with no price last. Plain rows: every followed stock without a
    /// level row, most unusual move first (|ratio|), then those whose normal
    /// day is under the floor, unknown last, then by symbol.
    public static func rows(
        trades: [LevelRow], watchlist: [String], holdings: [String],
        watched: [String: WatchedPrice], moves: [String: TodayMove]
    ) -> Rows {
        var followed: [(String, Follow)] = []
        var seen = Set<String>()
        for symbol in watchlist where seen.insert(symbol.uppercased()).inserted {
            followed.append((symbol.uppercased(), .watchlist))
        }
        for symbol in holdings where seen.insert(symbol.uppercased()).inserted {
            followed.append((symbol.uppercased(), .holding))
        }
        var levels = trades
        for (symbol, _) in followed {
            if let watch = watched[symbol] { levels.append(LevelRow(symbol: symbol, source: .watched, level: watch.level)) }
        }
        let price = { (symbol: String) in moves[symbol]?.price }
        levels.sort { a, b in
            switch (a.distance(price: price(a.symbol)), b.distance(price: price(b.symbol))) {
            case let (x?, y?): return x == y ? a.symbol < b.symbol : x < y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.symbol < b.symbol
            }
        }
        let withLevel = Set(levels.map(\.symbol))
        let plain = followed.filter { !withLevel.contains($0.0) }.map { PlainRow(symbol: $0.0, follow: $0.1) }
            .sorted { a, b in
                // Rated first (largest |ratio|), then a normal day under the
                // floor, then no reading.
                func rank(_ symbol: String) -> Int {
                    guard let move = moves[symbol] else { return 2 }
                    if move.rangeBelowFloor == true { return 1 }
                    return move.ratio == nil ? 2 : 0
                }
                let (ra, rb) = (rank(a.symbol), rank(b.symbol))
                if ra != rb { return ra < rb }
                let x = moves[a.symbol]?.ratio.map(abs), y = moves[b.symbol]?.ratio.map(abs)
                if let x, let y, x != y { return x > y }
                return a.symbol < b.symbol
            }
        return Rows(levels: levels, plain: plain)
    }
}

/// Month lines for Prices you care about's rows: market/overview, the one
/// call on Today that can fetch and write on the server (it once took 39 s).
/// Asked only for rows on screen whose line isn't kept yet, after the tiles
/// and sectors, with a time limit, and never twice for a symbol on one day:
/// a row without its line is fine; a spinner that never ends is not.
@MainActor
@Observable
public final class MonthLines {
    public typealias Fetch = @Sendable ([String]) async throws -> [String: [Double]]

    public private(set) var lines: [String: [Double]] = [:]
    /// Symbols asked for today, answered or not.
    @ObservationIgnored private var asked: Set<String> = []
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

    /// Asks once for those of `symbols` not kept and not asked today.
    public func load(_ symbols: [String]) async {
        let now = today()
        if now != day {
            day = now
            asked = []
            lines = [:]
        }
        let wanted = symbols.map { $0.uppercased() }.filter { lines[$0] == nil && !asked.contains($0) }
        guard !wanted.isEmpty else { return }
        asked.formUnion(wanted)
        let fetch = fetch, limit = limit
        let found: [String: [Double]]? = await withTaskGroup(of: [String: [Double]]?.self) { group in
            group.addTask { try? await fetch(wanted) }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        if let found { lines.merge(found) { _, new in new } }
    }
}
