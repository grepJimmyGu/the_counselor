import Foundation
import LivermoreAPI
import Observation

/// The user's own trading record read back to them (revamp G1):
/// `GET /api/snaptrade/behavior`. Every figure in it is the backend's; the app
/// formats and never computes one of its own (R46).
public typealias TradingBehavior = Components.Schemas.TradingBehaviorView
public typealias TradedSymbol = Components.Schemas.SymbolSummaryView

/// How far back the record is read. 1Y first, to match the website's
/// twelve months.
public enum TradingRange: String, CaseIterable, Identifiable, Sendable {
    case year = "1Y", sixMonths = "6M", month = "1M"

    public var id: String { rawValue }

    /// The order the picker shows them in.
    public static let picker: [TradingRange] = [.month, .sixMonths, .year]

    var months: Int {
        switch self {
        case .month: 1
        case .sixMonths: 6
        case .year: 12
        }
    }

    /// "Last 12 months".
    public var label: String { months == 1 ? "Last month" : "Last \(months) months" }

    /// The first day asked for, counted back from `today` in the phone's
    /// calendar: the `start_date` sent to the backend ("2025-12-11").
    public func startDate(from today: Date = .now, calendar: Calendar = .current) -> String {
        Self.isoDay(calendar.date(byAdding: .month, value: -months, to: today) ?? today, calendar: calendar)
    }

    /// A day in the phone's calendar as the backend writes dates: "2026-12-11".
    static func isoDay(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The dates a read asks for: the `start_date` sent and the day it was read.
    public func asked(on today: Date = .now, calendar: Calendar = .current) -> TradingAsk {
        TradingAsk(range: self, start: startDate(from: today, calendar: calendar),
                   end: Self.isoDay(today, calendar: calendar))
    }
}

/// The dates one read was asked with, kept with its answer so the screen and
/// the Plans row print the dates that were sent, not ones worked out again
/// later (R50). ISO days: "2025-12-11".
public struct TradingAsk: Equatable, Sendable {
    public let range: TradingRange
    /// The `start_date` sent.
    public let start: String
    /// The day the record was read; the range runs to it.
    public let end: String

    public init(range: TradingRange, start: String, end: String) {
        self.range = range
        self.start = start
        self.end = end
    }
}

extension BrokerageService {
    /// The record from `startDate` to today. Asks the broker on every call
    /// and saves nothing on the backend; nothing is written.
    public func behavior(startDate: String) async throws(APIFailure) -> TradingBehavior {
        let output = try await APIFailure.perform {
            try await client.snaptradeBehaviorApiSnaptradeBehaviorGet(query: .init(startDate: startDate))
        }
        switch output {
        case .ok(let ok):
            guard case .json(let record) = ok.body else { throw .server(status: 200) }
            return record
        case .unprocessableContent:
            throw .server(status: 422)
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }
}

/// What the screen shows for one range, each with its own plain line (R55).
public enum TradingRecordState: Equatable, Sendable {
    case loading
    /// No trade of any kind in the range.
    case noTrades
    /// Bought in the range and closed nothing in it. Since Slice H a sale is
    /// matched against the broker's whole history (R59), so any sale here was
    /// of shares bought before that history starts.
    case nothingClosed(TradingBehavior)
    /// Sold in the range with nothing closed: every sale was of shares bought
    /// before the broker's history starts, so none has a cost to measure
    /// against.
    case earlierSalesOnly(TradingBehavior)
    case loaded(TradingBehavior)
    /// 502 or 503: the broker could not be read.
    case brokerUnreadable
    /// 429.
    case tooManyReads
    /// Anything else, with its message.
    case failed(String)

    public init(record: TradingBehavior) {
        if record.roundTrips > 0 {
            self = .loaded(record)
        } else if record.totalBuys > 0 {
            self = .nothingClosed(record)
        } else if record.totalSells > 0 {
            self = .earlierSalesOnly(record)
        } else {
            self = .noTrades
        }
    }

    public init(failure: APIFailure) {
        switch failure {
        case .upstream, .turnedOff: self = .brokerUnreadable
        case .server(status: 429): self = .tooManyReads
        default: self = .failed(failure.message)
        }
    }

    /// The line for a state with no figures.
    public var line: String? {
        switch self {
        case .loading, .loaded: nil
        case .noTrades: "No trades in this range."
        case .nothingClosed(let record) where record.totalSells > 0:
            "You bought in this range, and your sales in it were of shares bought before your broker's history starts, so no trade closed in this range has a cost to measure against."
        case .nothingClosed: "You bought in this range but haven't closed a position yet, so there is nothing to measure until you sell."
        case .earlierSalesOnly: "You sold in this range, but the shares were bought before your broker's history starts, so there is no cost to measure the sales against."
        case .brokerUnreadable: "Your broker couldn't be read just now."
        case .tooManyReads: "Your trading has been read too many times in the last hour. Try again later."
        case .failed(let message): message
        }
    }

    /// Whether the screen offers "Try again".
    public var canRetry: Bool {
        switch self {
        case .brokerUnreadable, .tooManyReads, .failed: true
        default: false
        }
    }

    public var record: TradingBehavior? {
        switch self {
        case .loaded(let record), .nothingClosed(let record), .earlierSalesOnly(let record): record
        default: nil
        }
    }
}

/// The record as read during this visit, one answer per range. Nothing is
/// read until the screen asks (R54): opening Plans reads nothing, and the
/// row on Plans shows only what the screen already read. Cleared at sign-out.
@MainActor
@Observable
public final class TradingRecordStore {
    public private(set) var states: [TradingRange: TradingRecordState] = [:]
    /// The dates each range was last asked with (R50).
    public private(set) var asked: [TradingRange: TradingAsk] = [:]
    /// The range most recently read with closed trades: what the Plans row shows.
    public private(set) var lastRead: TradingRange?
    /// The timing block (G2): one read per visit, apart from the ranges. Its
    /// route answers 429 past 30 reads an hour.
    public private(set) var timing: TradingTimingState?
    /// The broker's own figures (G3b): one read per visit since H2a
    /// (`/broker-figures`), with each refused figure named per account.
    public private(set) var returns: BrokerReturnsState?
    public private(set) var values: BrokerValuesState?
    public private(set) var refusals: [BrokerFigureRefusal] = []
    /// The trade list per range (H2a): read only when the list is opened.
    public private(set) var trades: [TradingRange: TradeListState] = [:]
    /// "What to change" order per range (H2b): an item on screen keeps its
    /// place when timing arrives later; a new one is added below.
    public private(set) var changeOrder: [TradingRange: [ChangePrice]] = [:]
    /// Account names as Brokerage shows them, keyed by account id.
    public private(set) var accountNames: [String: String] = [:]
    /// Bumped at sign-out, so an answer still on its way is dropped.
    private var generation = 0

    @ObservationIgnored var onSessionExpired: (@MainActor () -> Void)?
    private let service: BrokerageService
    private let today: @Sendable () -> Date

    init(service: BrokerageService, today: @escaping @Sendable () -> Date = { .now }) {
        self.service = service
        self.today = today
    }

    public func state(_ range: TradingRange) -> TradingRecordState? { states[range] }

    /// The record the Plans row shows, with the dates it was asked with.
    /// Only a range with closed trades: with nothing closed the realised
    /// figure is not a measure of anything.
    public var latest: (asked: TradingAsk, record: TradingBehavior)? {
        guard let range = lastRead, case .loaded(let record) = states[range], let asked = asked[range] else { return nil }
        return (asked, record)
    }

    /// Reads `range` once per visit; `force` reads it again (Try again, pull
    /// to refresh).
    public func load(_ range: TradingRange, force: Bool = false) async {
        if !force, let state = states[range], !state.canRetry { return }
        states[range] = .loading
        let started = generation
        let ask = range.asked(on: today())
        do throws(APIFailure) {
            let record = try await service.behavior(startDate: ask.start)
            guard started == generation else { return }
            asked[range] = ask
            states[range] = TradingRecordState(record: record)
            if case .loaded = states[range] { lastRead = range }
            refreshChangeOrder()
        } catch {
            guard started == generation else { return }
            if error == .notSignedIn { onSessionExpired?() }
            states[range] = TradingRecordState(failure: error)
        }
    }

    /// The timing answer, when one has arrived.
    public var timingView: TradingTimingView? {
        switch timing {
        case .loaded(let view), .nothingMeasured(let view): view
        default: nil
        }
    }

    /// "What to change" for a range, in the order it was first shown (H2b).
    public func whatToChange(_ range: TradingRange, locale: Locale = .current) -> [ChangeItem] {
        guard let record = states[range]?.record, let ask = asked[range] else { return [] }
        let items = WhatToChangeText.items(record: record, timing: timingView, asked: ask, locale: locale)
        return WhatToChangeText.arranged(items, by: changeOrder[range] ?? [])
    }

    private func refreshChangeOrder() {
        for (range, state) in states {
            guard let record = state.record, let ask = asked[range] else { continue }
            let items = WhatToChangeText.items(record: record, timing: timingView, asked: ask)
            changeOrder[range] = WhatToChangeText.order(items, keeping: changeOrder[range] ?? [])
        }
    }

    /// Reads timing once per visit; `force` reads it again (Try again).
    public func loadTiming(force: Bool = false) async {
        // A failed read is not retried on its own: each retry costs one of
        // the 30 reads an hour.
        if !force, timing != nil { return }
        timing = .loading
        let started = generation
        do throws(APIFailure) {
            let view = try await service.timing()
            guard started == generation else { return }
            timing = TradingTimingState(timing: view)
            refreshChangeOrder()
        } catch {
            guard started == generation else { return }
            if error == .notSignedIn { onSessionExpired?() }
            timing = TradingTimingState(failure: error)
        }
    }

    /// Names the accounts from what the Brokerage link already read; only
    /// with none known does it read `/api/snaptrade/accounts` itself. A
    /// failed name read is not an error: the blocks number the accounts.
    public func nameAccounts(known: [BrokerAccount]) async {
        if !known.isEmpty {
            accountNames = Dictionary(known.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
            return
        }
        guard accountNames.isEmpty else { return }
        let started = generation
        do throws(APIFailure) {
            let accounts = try await service.accounts()
            guard started == generation else { return }
            accountNames = Dictionary(accounts.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        } catch {
            if error == .notSignedIn, started == generation { onSessionExpired?() }
        }
    }

    /// Reads the broker's figures once per visit; `force` reads again. One
    /// answer feeds both blocks; a refusal is kept with its account (R63).
    public func loadFigures(force: Bool = false) async {
        if !force, returns != nil, values != nil { return }
        returns = .loading
        values = .loading
        let started = generation
        do throws(APIFailure) {
            let answer = try await service.brokerFigures()
            guard started == generation else { return }
            let refused = answer.refused ?? []
            refusals = refused
            returns = BrokerReturnsState(rates: answer.returns ?? [], refused: refused.contains { $0.figure == "returns" })
            values = BrokerValuesState(points: answer.values ?? [], refused: refused.contains { $0.figure == "values" })
        } catch {
            guard started == generation else { return }
            if error == .notSignedIn { onSessionExpired?() }
            refusals = []
            returns = BrokerReturnsState(failure: error)
            values = BrokerValuesState(failure: error)
        }
    }

    /// Reads the trade list for `range` once per visit; `force` reads again.
    /// The list is asked with the dates the record was asked with, so the
    /// two always describe the same range (R50).
    public func loadTrades(_ range: TradingRange, force: Bool = false) async {
        if !force, let state = trades[range], !state.canRetry { return }
        trades[range] = .loading
        let started = generation
        let ask = asked[range] ?? range.asked(on: today())
        do throws(APIFailure) {
            let list = try await service.trades(startDate: ask.start)
            guard started == generation else { return }
            trades[range] = .loaded(list)
        } catch {
            guard started == generation else { return }
            if error == .notSignedIn { onSessionExpired?() }
            trades[range] = TradeListState(failure: error)
        }
    }

    func reset() {
        generation += 1
        timing = nil
        returns = nil
        values = nil
        refusals = []
        trades = [:]
        changeOrder = [:]
        accountNames = [:]
        states = [:]
        asked = [:]
        lastRead = nil
    }
}
