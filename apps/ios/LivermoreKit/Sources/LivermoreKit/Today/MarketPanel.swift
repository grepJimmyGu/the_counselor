import Foundation
import LivermoreAPI
import Observation
import OpenAPIRuntime

// Revamp E4: the panel under Market today's cards. A chart for a range, a
// date read off it, a range selected and zoomed, and the entry's Top 3 and
// Bottom 3. The arithmetic is here, apart from the views, so it can be tested.

public typealias MarketSeries = Components.Schemas.MarketSeriesView
public typealias MarketPoint = Components.Schemas.SeriesPointView
public typealias MarketMovers = Components.Schemas.MoversView
public typealias MarketMover = Components.Schemas.MoverView

public enum MarketRange: String, CaseIterable, Sendable {
    case d1 = "1D", w1 = "1W", m1 = "1M", m3 = "3M", m6 = "6M", ytd = "YTD", y1 = "1Y", y5 = "5Y", y10 = "10Y"

    /// 1D and 1W are drawn from prices through the day; the rest from closes.
    public var isIntraday: Bool { self == .d1 || self == .w1 }
}

extension MarketTodayService {
    public func series(_ id: String, range: MarketRange) async throws(APIFailure) -> MarketSeries {
        let output = try await APIFailure.perform {
            try await client.marketSeriesApiTodayMarketsEntryIdSeriesGet(
                path: .init(entryId: id), query: .init(range: range.rawValue))
        }
        switch output {
        case .ok(let ok):
            guard case .json(let body) = ok.body else { throw .server(status: 200) }
            return body
        case .unprocessableContent:
            throw .server(status: 422)
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }

    public func movers(_ id: String, start: String?, end: String?) async throws(APIFailure) -> MarketMovers {
        let output = try await APIFailure.perform {
            try await client.marketMoversApiTodayMarketsEntryIdMoversGet(
                path: .init(entryId: id), query: .init(start: start, end: end))
        }
        switch output {
        case .ok(let ok):
            guard case .json(let body) = ok.body else { throw .server(status: 200) }
            return body
        case .unprocessableContent:
            throw .server(status: 422)
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }
}

// MARK: - The arithmetic

public enum MarketPanelMath {
    /// A point's time: a New York trading date ("2026-12-04", read as noon
    /// New York) or a UTC time.
    public static func date(_ t: String) -> Date? {
        if t.count == 10 { return MoveWording.day(t) }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: t) { return d }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso.date(from: t)
    }

    /// last ÷ first − 1 (R28).
    public static func change(from first: Double, to last: Double) -> Double? {
        first > 0 ? last / first - 1 : nil
    }

    /// The New York calendar year of a point's time.
    public static func year(_ t: String) -> Int? {
        date(t).map { Calendar.newYork.component(.year, from: $0) }
    }

    /// Whether the dates of what is shown need their year (R29, R35): the
    /// points span more than one calendar year. A single date outside the
    /// current year gets its year anyway (`label`).
    public static func spansYears(_ points: [MarketPoint]) -> Bool {
        guard let a = points.first.flatMap({ year($0.t) }), let b = points.last.flatMap({ year($0.t) }) else { return false }
        return a != b
    }

    /// "Dec 4" for a trading date, "Dec 4, 3:55 PM" for a time, in New York;
    /// with the year ("Oct 5, 2022") when `withYear`, or when the date isn't
    /// in the current year.
    public static func label(_ t: String, withYear: Bool = false, now: Date = .now) -> String {
        guard let d = date(t) else { return t }
        let showYear = withYear || Calendar.newYork.component(.year, from: d) != Calendar.newYork.component(.year, from: now)
        var day = showYear
            ? Date.FormatStyle.dateTime.month(.abbreviated).day().year().locale(Locale(identifier: "en_US"))
            : Date.FormatStyle.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US"))
        day.timeZone = Calendar.newYork.timeZone
        if t.count == 10 { return d.formatted(day) }
        var time = Date.FormatStyle(date: .omitted, time: .shortened).locale(Locale(identifier: "en_US"))
        time.timeZone = Calendar.newYork.timeZone
        // A plain space before AM/PM, not the narrow one the formatter uses.
        return "\(d.formatted(day)), \(d.formatted(time).replacingOccurrences(of: "\u{202F}", with: " "))"
    }

    public static func percent(_ fraction: Double) -> String {
        PercentText.signed(fraction, decimals: 2)
    }

    /// The read-out for a point: its date or time, its value, and the change
    /// from the first value of what is shown (R29).
    public static func readout(_ point: MarketPoint, from first: MarketPoint, unit: String,
                               withYear: Bool = false, now: Date = .now) -> String {
        var text = "\(label(point.t, withYear: withYear, now: now)) · \(MarketToday.number(point.v, unit: unit))"
        if let c = change(from: first.v, to: point.v) {
            text += " · \(percent(c)) since \(label(first.t, withYear: withYear, now: now))"
        }
        return text
    }

    /// The read-out for a selection: its two dates and the change between them.
    public static func selection(_ a: MarketPoint, _ b: MarketPoint, withYear: Bool = false, now: Date = .now) -> String {
        var text = "\(label(a.t, withYear: withYear, now: now)) – \(label(b.t, withYear: withYear, now: now))"
        if let c = change(from: a.v, to: b.v) { text += " · \(percent(c))" }
        return text
    }

    /// The points between two indexes, both kept (a zoom).
    public static func slice(_ points: [MarketPoint], _ range: ClosedRange<Int>) -> [MarketPoint] {
        let lo = max(0, range.lowerBound), hi = min(points.count - 1, range.upperBound)
        guard lo <= hi else { return [] }
        return Array(points[lo...hi])
    }

    /// The ranges a card offers (R30): those the catalogue says the stored
    /// history reaches, plus 1D and 1W.
    public static func offered(_ entry: MarketEntry) -> Set<MarketRange> {
        Set(entry.ranges.compactMap(MarketRange.init(rawValue:)))
    }

    public static func notOfferedLine(_ entry: MarketEntry) -> String {
        if let starts = entry.historyStarts {
            return "Stored prices for this start on \(label(starts, withYear: true))."
        }
        return "Livermore has no stored daily prices for this yet."
    }

    /// What the movers are asked for (R32):
    /// - a range as shown: from its first point's date (none for 1D), to the latest price;
    /// - inside 1D and 1W a selection doesn't re-rank: the whole day or week;
    /// - a daily range's selection or zoom: from its first date to its last,
    ///   or to the latest price when it ends on the chart's last point.
    public struct MoversQuery: Equatable, Hashable, Sendable {
        public let start: String?
        public let end: String?
        public init(start: String?, end: String?) {
            self.start = start
            self.end = end
        }
    }

    public static func moversQuery(range: MarketRange, series: MarketSeries, span: ClosedRange<Int>?) -> MoversQuery {
        let points = series.points ?? []
        if range == .d1 { return MoversQuery(start: nil, end: nil) }
        if range.isIntraday || span == nil || points.isEmpty {
            // The whole range: from the close it is measured from.
            return MoversQuery(start: series.first.map { String($0.t.prefix(10)) }, end: nil)
        }
        let span = span!
        let lo = max(0, span.lowerBound), hi = min(points.count - 1, span.upperBound)
        let start = String(points[lo].t.prefix(10))
        let last = hi == points.count - 1
        return MoversQuery(start: start, end: last ? nil : String(points[hi].t.prefix(10)))
    }

    /// The panel's method card: what the number is, how a change is worked
    /// out, and where the prices come from (R29).
    public static func method(_ entry: MarketEntry) -> MethodNote {
        MethodNote(
            term: entry.name,
            meaning: entry.numberIs + (entry.tracks.map { ". The fund tracks \($0)." } ?? "."),
            method: "\(entry.basisText) The change for a range is its last value ÷ its first value − 1; for 1D the first value is the previous close. A date read off the chart shows the stored value for that date. Dates are New York trading dates.",
            source: "Livermore's own calculation, from the stored daily closes and the provider's prices through the day."
        )
    }

    /// "Ranked for the whole day" for 1D and 1W, where member prices are daily (R32).
    public static func wholeRangeNote(_ range: MarketRange) -> String? {
        switch range {
        case .d1: "Stocks are ranked for the whole day."
        case .w1: "Stocks are ranked for the whole week."
        default: nil
        }
    }
}

// MARK: - The panel's data for the session

/// Series and movers for the open panel, kept for the session (R37): asked
/// for only when a panel or range opens, and the chart on screen stays
/// until the next one arrives.
@MainActor
@Observable
public final class MarketPanelStore {
    public struct SeriesKey: Hashable, Sendable {
        public let id: String
        public let range: MarketRange
        public init(id: String, range: MarketRange) {
            self.id = id
            self.range = range
        }
    }

    public struct MoversKey: Hashable, Sendable {
        public let id: String
        public let query: MarketPanelMath.MoversQuery
        public init(id: String, query: MarketPanelMath.MoversQuery) {
            self.id = id
            self.query = query
        }
    }

    public private(set) var series: [SeriesKey: MarketSeries] = [:]
    public private(set) var seriesReadAt: [SeriesKey: Date] = [:]
    public private(set) var loadingSeries: Set<SeriesKey> = []
    public private(set) var seriesFailure: [SeriesKey: APIFailure] = [:]
    public private(set) var movers: [MoversKey: MarketMovers] = [:]
    public private(set) var loadingMovers: Set<MoversKey> = []
    public private(set) var moversFailure: [MoversKey: APIFailure] = [:]
    /// "× a normal day" per symbol for 1D, nil when /api/today/moves has none.
    public private(set) var ratios: [String: Double?] = [:]

    /// Prices through the day are read again after this long.
    public static let intradayAge: TimeInterval = 60

    private let service: MarketTodayService
    private let today: TodayService
    private let now: @Sendable () -> Date

    init(service: MarketTodayService, today: TodayService, now: @escaping @Sendable () -> Date = { .now }) {
        self.service = service
        self.today = today
        self.now = now
    }

    /// Loads a range unless kept (intraday kept a minute, daily for the session).
    public func load(_ id: String, _ range: MarketRange) async {
        let key = SeriesKey(id: id, range: range)
        if let read = seriesReadAt[key], series[key] != nil {
            guard range.isIntraday, now().timeIntervalSince(read) >= Self.intradayAge else { return }
        }
        guard !loadingSeries.contains(key) else { return }
        loadingSeries.insert(key)
        defer { loadingSeries.remove(key) }
        do throws(APIFailure) {
            let body = try await service.series(id, range: range)
            series[key] = body
            seriesReadAt[key] = now()
            seriesFailure[key] = nil
        } catch {
            seriesFailure[key] = error
        }
    }

    /// The movers for a query, once per query for the session. Never asked
    /// again on its own.
    public func loadMovers(_ id: String, _ query: MarketPanelMath.MoversQuery) async {
        let key = MoversKey(id: id, query: query)
        guard movers[key] == nil, !loadingMovers.contains(key) else { return }
        loadingMovers.insert(key)
        defer { loadingMovers.remove(key) }
        do throws(APIFailure) {
            movers[key] = try await service.movers(id, start: query.start, end: query.end)
            moversFailure[key] = nil
        } catch {
            moversFailure[key] = error
        }
    }

    /// The 1D "× a normal day", once per symbol for the session.
    public func loadRatio(_ symbol: String) async {
        guard ratios[symbol] == nil else { return }
        ratios[symbol] = .some(nil)
        let body = try? await today.moves([symbol])
        ratios[symbol] = .some(body?.moves.first?.ratio)
    }
}
