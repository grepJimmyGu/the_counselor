import Foundation
import LivermoreAPI
import Observation
import OpenAPIRuntime

/// The Today routes (revamp C1), public: they work signed out.
public struct TodayService: Sendable {
    let client: Client

    public init(client: Client) {
        self.client = client
    }

    /// Moves for up to `TodayList.perRequest` symbols.
    public func moves(_ symbols: [String]) async throws(APIFailure) -> Components.Schemas.MovesView {
        let output = try await APIFailure.perform {
            try await client.movesApiTodayMovesGet(query: .init(symbols: symbols.joined(separator: ",")))
        }
        switch output {
        case .ok(let ok):
            guard case .json(let body) = ok.body else { throw .server(status: 200) }
            return body
        case .unprocessableContent:
            throw .rejected("Those aren't ticker symbols Livermore can look up.")
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }

    public func sectors() async throws(APIFailure) -> [TodaySector] {
        let output = try await APIFailure.perform { try await client.sectorsApiTodaySectorsGet() }
        switch output {
        case .ok(let ok):
            guard case .json(let body) = ok.body else { throw .server(status: 200) }
            return body
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }

    public func sectorStocks(_ etf: String, limit: Int = 20) async throws(APIFailure) -> SectorStocks {
        let output = try await APIFailure.perform {
            try await client.sectorStocksApiTodaySectorsEtfStocksGet(path: .init(etf: etf), query: .init(limit: limit))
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

    public func largest(limit: Int = 12) async throws(APIFailure) -> LargestCompanies {
        let output = try await APIFailure.perform {
            try await client.largestApiTodayLargestGet(query: .init(limit: limit))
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

/// What Today shows, loaded once and shared.
@MainActor
@Observable
public final class TodayStore {
    public private(set) var moves: [String: TodayMove] = [:]
    public private(set) var marketOpen = false
    public private(set) var largest: LargestCompanies?
    public private(set) var sectors: [TodaySector] = []
    public private(set) var movesFailure: APIFailure?
    public private(set) var sectorsFailure: APIFailure?
    /// When the moves were last read.
    public private(set) var checkedAt: Date?

    private let service: TodayService
    /// Refreshes under way, by what they ask for. A second refresh while one
    /// is running joins it (revamp E3): Today's launch used to ask for every
    /// call twice, once from opening and once from the app becoming active.
    @ObservationIgnored private var running: [String: Task<Void, Never>] = [:]

    init(service: TodayService) {
        self.service = service
    }

    private func once(_ key: String, _ work: @escaping @MainActor () async -> Void) async {
        if let task = running[key] {
            await task.value
            return
        }
        let task = Task { await work() }
        running[key] = task
        await task.value
        running[key] = nil
    }

    /// Moves for `symbols`, in requests of at most 50 (up to 100 symbols).
    public func refreshMoves(_ symbols: [String]) async {
        let wanted = Array(symbols.prefix(TodayList.most))
        guard !wanted.isEmpty else { return }
        await once("moves:" + wanted.joined(separator: ",")) { await self.readMoves(wanted) }
    }

    private func readMoves(_ wanted: [String]) async {
        var found: [String: TodayMove] = [:]
        var open = false
        var failure: APIFailure?
        for chunk in TodayList.chunks(wanted) {
            do throws(APIFailure) {
                let body = try await service.moves(chunk)
                for move in body.moves { found[move.symbol] = move }
                open = open || body.marketOpen
            } catch {
                failure = error
            }
        }
        if !found.isEmpty {
            moves.merge(found) { _, new in new }
            marketOpen = open
            checkedAt = .now
        }
        movesFailure = found.isEmpty ? failure : nil
    }

    /// The largest companies, for someone with no stocks of their own yet.
    public func refreshLargest() async {
        await once("largest") { await self.readLargest() }
    }

    private func readLargest() async {
        do throws(APIFailure) {
            let body = try await service.largest()
            largest = body
            marketOpen = body.marketOpen
            for company in body.companies { moves[company.symbol] = company.move }
            checkedAt = .now
            movesFailure = nil
        } catch {
            movesFailure = error
        }
    }

    public func refreshSectors() async {
        await once("sectors") { await self.readSectors() }
    }

    private func readSectors() async {
        do throws(APIFailure) {
            sectors = try await service.sectors()
            sectorsFailure = nil
        } catch {
            sectorsFailure = error
        }
    }

    public func stocks(in etf: String) async throws(APIFailure) -> SectorStocks {
        try await service.sectorStocks(etf)
    }

    /// The session the prices are from: the newest `session_date` among them.
    public var sessionDate: String? {
        moves.values.compactMap(\.sessionDate).max()
    }
}

extension Components.Schemas.MoveView {
    public var style: TileStyle { TileStyle(move: self) }
}

extension Components.Schemas.LargestView {
    /// "Oct 2 – Dec 6": the oldest and newest dates the market values were
    /// read on. The order is only as exact as those dates.
    public var readRange: String? {
        let dates = companies.compactMap(\.marketCapAsOf)
        guard let oldest = dates.min(), let newest = dates.max() else { return nil }
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US"))
        let a = oldest.formatted(style), b = newest.formatted(style)
        return a == b ? a : "\(a) – \(b)"
    }
}
