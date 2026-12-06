import Foundation
import Observation

/// The symbols a user keeps an eye on, and the ones they looked at last.
///
/// Kept on the device, so it works without an account. It is not the
/// website's community watchlist and does not sync with it.
@MainActor
@Observable
public final class Watchlist {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public let symbol: String
        public var name: String

        public var id: String { symbol }

        public init(symbol: String, name: String) {
            self.symbol = symbol
            self.name = name
        }
    }

    public private(set) var entries: [Entry]
    public private(set) var recents: [Entry]

    /// What a new install starts with, so the first screen is not empty.
    public static let starters: [Entry] = [
        .init(symbol: "AAPL", name: "Apple"), .init(symbol: "MSFT", name: "Microsoft"),
        .init(symbol: "NVDA", name: "NVIDIA"), .init(symbol: "GOOGL", name: "Alphabet"),
        .init(symbol: "AMZN", name: "Amazon"), .init(symbol: "META", name: "Meta Platforms"),
        .init(symbol: "TSLA", name: "Tesla"),
    ]

    static let maxRecents = 8
    private static let entriesKey = "watchlist.entries.v1"
    private static let recentsKey = "watchlist.recents.v1"
    private static let editedKey = "watchlist.edited.v1"
    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = Self.load(Self.entriesKey, from: defaults) ?? Self.starters
        recents = Self.load(Self.recentsKey, from: defaults) ?? []
        #if DEBUG
        // `-demoWatchCount N`: a list of N large names, as if the user had
        // built it, to see Today with 1, 6, 12 or 30 stocks. Debug builds only.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demoWatchCount"), i + 1 < args.count, let n = Int(args[i + 1]) {
            let names = ["AAPL", "MSFT", "NVDA", "AMZN", "META", "GOOG", "TSLA", "AVGO", "JPM", "LLY",
                         "V", "XOM", "UNH", "MA", "COST", "HD", "PG", "JNJ", "ORCL", "NFLX",
                         "ABBV", "BAC", "CRM", "KO", "AMD", "PEP", "CVX", "WMT", "MRK", "ADBE"]
            // In memory only: nothing is saved, so a later launch without the
            // argument is a new user again.
            entries = names.prefix(max(0, min(n, names.count))).map { Entry(symbol: $0, name: $0) }
        }
        #endif
    }

    private static func load(_ key: String, from defaults: UserDefaults) -> [Entry]? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode([Entry].self, from: data)
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(entries), forKey: Self.entriesKey)
        defaults.set(try? JSONEncoder().encode(recents), forKey: Self.recentsKey)
    }

    public var symbols: [String] { entries.map(\.symbol) }

    /// The list is still the starters a new install begins with, never
    /// edited: the user has no stocks of their own yet (revamp C2; Today then
    /// shows the largest companies, decided 2026-12-05).
    public var isUntouchedStarter: Bool {
        !defaults.bool(forKey: Self.editedKey) && entries == Self.starters
    }

    private func edited() { defaults.set(true, forKey: Self.editedKey) }

    /// Adds several at the top, in order, skipping ones already here (the
    /// screenshot import). Returns how many were added.
    @discardableResult
    public func add(_ new: [Entry]) -> Int {
        let fresh = new.filter { !contains($0.symbol) }
            .map { Entry(symbol: $0.symbol.uppercased(), name: $0.name) }
        guard !fresh.isEmpty else { return 0 }
        entries.insert(contentsOf: fresh, at: 0)
        edited()
        save()
        return fresh.count
    }

    public func contains(_ symbol: String) -> Bool {
        entries.contains { $0.symbol == symbol.uppercased() }
    }

    /// Adds to the top, or removes if it is already there.
    public func toggle(_ symbol: String, name: String) {
        let symbol = symbol.uppercased()
        if contains(symbol) {
            entries.removeAll { $0.symbol == symbol }
        } else {
            entries.insert(Entry(symbol: symbol, name: name), at: 0)
        }
        edited()
        save()
    }

    public func remove(atOffsets offsets: IndexSet) {
        for index in offsets.sorted(by: >) where entries.indices.contains(index) { entries.remove(at: index) }
        edited()
        save()
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.sorted().map { entries[$0] }
        var remaining = entries
        for index in source.sorted(by: >) { remaining.remove(at: index) }
        let insertAt = destination - source.filter { $0 < destination }.count
        remaining.insert(contentsOf: moving, at: min(max(insertAt, 0), remaining.count))
        entries = remaining
        edited()
        save()
    }

    /// Records that a company page was opened: newest first, no repeats.
    public func viewed(_ symbol: String, name: String) {
        let symbol = symbol.uppercased()
        recents.removeAll { $0.symbol == symbol }
        recents.insert(Entry(symbol: symbol, name: name), at: 0)
        if recents.count > Self.maxRecents { recents.removeLast(recents.count - Self.maxRecents) }
        save()
    }
}
