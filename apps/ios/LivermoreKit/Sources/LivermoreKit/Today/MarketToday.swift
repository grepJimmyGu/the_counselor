import Foundation
import LivermoreAPI
import Observation
import OpenAPIRuntime

// Revamp E3: Market today, the row of short cards at the top of Today.

public typealias MarketEntry = Components.Schemas.MarketEntryView
public typealias MarketCatalogue = Components.Schemas.MarketsView

/// The catalogue route (revamp E1), public.
public struct MarketTodayService: Sendable {
    let client: Client

    public init(client: Client) {
        self.client = client
    }

    public func catalogue() async throws(APIFailure) -> MarketCatalogue {
        let output = try await APIFailure.perform { try await client.marketsApiTodayMarketsGet() }
        switch output {
        case .ok(let ok):
            guard case .json(let body) = ok.body else { throw .server(status: 200) }
            return body
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }
}

public enum MarketToday {
    /// Re-read the catalogue at most this often (R37).
    public static let catalogueAge: TimeInterval = 24 * 3600

    /// The card's number (R27): an index level in points, with thousands
    /// separators and two decimals and no currency sign; a fund's price in dollars.
    public static func number(_ value: Double, unit: String) -> String {
        if unit == "usd" {
            return value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
        }
        return value.formatted(.number.precision(.fractionLength(2)).grouping(.automatic).locale(Locale(identifier: "en_US")))
    }

    /// The day's move as the quote gives it (percent points), as a fraction.
    public static func move(_ quote: LiveQuote?) -> Double? {
        quote.map { $0.changePercent / 100 }
    }

    /// The four a new install starts with, until the catalogue is read: the
    /// same entries the server marks `default_on`, so the row can draw before
    /// the first answer (R36).
    public static let starters: [MarketEntry] = [
        starter("sp500", "^GSPC", "S&P 500", "S&P 500"),
        starter("nasdaq", "^IXIC", "Nasdaq Composite", "Nasdaq"),
        starter("dow", "^DJI", "Dow Jones Industrial Average", "Dow"),
        starter("russell2000", "^RUT", "Russell 2000", "Russell 2000"),
    ]

    private static func starter(_ id: String, _ symbol: String, _ name: String, _ short: String) -> MarketEntry {
        MarketEntry(
            basisText: "Index level at each close.", defaultOn: true, group: "broad", id: id, kind: "index",
            name: name, notCovered: [], numberIs: "\(name) index level", ranges: ["1D", "1W"],
            shortName: short, symbol: symbol, unit: "points"
        )
    }

    /// "Prices at 11:24 AM" while a session is under way; "Closing prices,
    /// Fri Dec 4" after it. From the newest quote's own time.
    public static func timeLine(_ asOf: Date?, marketOpen: Bool, now: Date = .now) -> String? {
        guard let asOf else { return nil }
        let ny = Calendar.newYork
        if marketOpen, ny.isDate(asOf, inSameDayAs: now) {
            return "Prices at \(asOf.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Locale(identifier: "en_US"))))"
        }
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
            .locale(Locale(identifier: "en_US"))
        var nyStyle = style
        nyStyle.timeZone = ny.timeZone
        return "Closing prices, \(asOf.formatted(nyStyle))"
    }
}

/// The catalogue, the cards the user chose, and the last numbers each card
/// showed, all kept on this device so the row draws at once (R36, R37).
@MainActor
@Observable
public final class MarketTodayStore {
    /// The catalogue as last read, or nil before the first answer.
    public private(set) var catalogue: [MarketEntry]?
    public private(set) var catalogueReadAt: Date?
    /// The ids shown, in catalogue order.
    public private(set) var shownIDs: [String]
    /// Each shown symbol's last quote, kept so a launch can draw it at once.
    public private(set) var lastQuotes: [String: LiveQuote]

    private let service: MarketTodayService
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var reading: Task<Void, Never>?

    static let catalogueKey = "marketToday.catalogue.v1"
    static let catalogueReadKey = "marketToday.catalogueReadAt.v1"
    static let shownKey = "marketToday.shown.v1"
    static let quotesKey = "marketToday.lastQuotes.v1"

    init(service: MarketTodayService, defaults: UserDefaults = .standard) {
        self.service = service
        self.defaults = defaults
        catalogue = defaults.data(forKey: Self.catalogueKey).flatMap { try? JSONDecoder().decode([MarketEntry].self, from: $0) }
        catalogueReadAt = defaults.object(forKey: Self.catalogueReadKey) as? Date
        shownIDs = defaults.stringArray(forKey: Self.shownKey) ?? MarketToday.starters.map(\.id)
        lastQuotes = defaults.data(forKey: Self.quotesKey)
            .flatMap { try? JSONDecoder().decode([String: LiveQuote].self, from: $0) } ?? [:]
    }

    /// Every entry the search can offer: the catalogue, or the starters
    /// before it has been read.
    public var entries: [MarketEntry] { catalogue ?? MarketToday.starters }

    /// The cards, in catalogue order.
    public var shown: [MarketEntry] {
        let all = entries
        let picked = all.filter { shownIDs.contains($0.id) }
        return picked.isEmpty ? all.filter(\.defaultOn) : picked
    }

    public var shownSymbols: [String] { shown.map(\.symbol) }

    public func isShown(_ id: String) -> Bool { shown.contains { $0.id == id } }

    /// Shows or hides a card. Hiding the last one is refused: at least one
    /// stays on. Returns whether it changed.
    @discardableResult
    public func setShown(_ id: String, _ on: Bool) -> Bool {
        var ids = shown.map(\.id)
        if on {
            guard !ids.contains(id), entries.contains(where: { $0.id == id }) else { return false }
            ids.append(id)
        } else {
            guard ids.contains(id), ids.count > 1 else { return false }
            ids.removeAll { $0 == id }
        }
        let order = entries.map(\.id)
        shownIDs = ids.sorted { (order.firstIndex(of: $0) ?? .max) < (order.firstIndex(of: $1) ?? .max) }
        defaults.set(shownIDs, forKey: Self.shownKey)
        return true
    }

    /// Reads the catalogue when the device copy is missing or older than a
    /// day, or when `force` (pull to refresh). One read at a time.
    public func refreshCatalogue(force: Bool = false, now: Date = .now) async {
        if !force, catalogue != nil, let read = catalogueReadAt, now.timeIntervalSince(read) < MarketToday.catalogueAge {
            return
        }
        if let reading {
            await reading.value
            return
        }
        let task = Task { [service] in
            guard let body = try? await service.catalogue() else { return }
            self.catalogue = body.entries
            self.catalogueReadAt = now
            self.defaults.set(try? JSONEncoder().encode(body.entries), forKey: Self.catalogueKey)
            self.defaults.set(now, forKey: Self.catalogueReadKey)
            // Entries the server no longer lists drop out of the shown set.
            let known = Set(body.entries.map(\.id))
            let kept = self.shownIDs.filter(known.contains)
            if kept != self.shownIDs {
                self.shownIDs = kept
                self.defaults.set(kept, forKey: Self.shownKey)
            }
        }
        reading = task
        await task.value
        reading = nil
    }

    /// Keeps the shown cards' latest quotes on the device.
    public func remember(_ quotes: [String: LiveQuote]) {
        let wanted = Set(shownSymbols)
        var changed = false
        for (symbol, quote) in quotes where wanted.contains(symbol) && lastQuotes[symbol] != quote {
            lastQuotes[symbol] = quote
            changed = true
        }
        if changed { defaults.set(try? JSONEncoder().encode(lastQuotes), forKey: Self.quotesKey) }
    }

    /// The newest time among the shown cards' quotes.
    public func newestQuoteTime(live: [String: LiveQuote]) -> Date? {
        shownSymbols.compactMap { (live[$0] ?? lastQuotes[$0])?.asOf }
            .max()
            .map { Date(timeIntervalSince1970: $0) }
    }
}
