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
        let start = calendar.date(byAdding: .month, value: -months, to: today) ?? today
        let parts = calendar.dateComponents([.year, .month, .day], from: start)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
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
    /// Bought in the range, sold nothing that closed a position.
    case nothingClosed(TradingBehavior)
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
        } else if record.totalBuys > 0 || record.totalSells > 0 {
            self = .nothingClosed(record)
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
        case .nothingClosed: "You bought in this range but haven't closed a position yet, so there is nothing to measure until you sell."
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
        case .loaded(let record), .nothingClosed(let record): record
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
    /// The range read most recently with a record: what the Plans row shows.
    public private(set) var lastRead: TradingRange?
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

    /// The record the Plans row shows, with the range it was read for.
    public var latest: (range: TradingRange, record: TradingBehavior)? {
        guard let range = lastRead, let record = states[range]?.record else { return nil }
        return (range, record)
    }

    /// Reads `range` once per visit; `force` reads it again (Try again, pull
    /// to refresh).
    public func load(_ range: TradingRange, force: Bool = false) async {
        if !force, let state = states[range], !state.canRetry { return }
        states[range] = .loading
        let started = generation
        do throws(APIFailure) {
            let record = try await service.behavior(startDate: range.startDate(from: today()))
            guard started == generation else { return }
            states[range] = TradingRecordState(record: record)
            if states[range]?.record != nil { lastRead = range }
        } catch {
            guard started == generation else { return }
            if error == .notSignedIn { onSessionExpired?() }
            states[range] = TradingRecordState(failure: error)
        }
    }

    func reset() {
        generation += 1
        states = [:]
        lastRead = nil
    }
}
