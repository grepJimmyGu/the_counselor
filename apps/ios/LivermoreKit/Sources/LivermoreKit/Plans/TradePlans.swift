import Foundation
import LivermoreAPI
import Observation
import OpenAPIRuntime

/// A trade kept from the trade screen (revamp B4): watched, entered at the
/// broker by the user, or closed. `GET /api/trades`.
public typealias TradePlan = Components.Schemas.TradePlanView
/// A reminder the monitor sent about a trade, as the user received it in the
/// app. Its title already says when ("… around 10:35 ET on Dec 8").
public typealias TradeReminder = Components.Schemas.TradeReminderNotice
/// Whether the backend is sending trade reminders: `GET /api/trades/reminders`.
public typealias ReminderStatus = Components.Schemas.ReminderStatus

// MARK: - What is saved

/// The trade on the trade screen, as it would be kept. Two drafts are the
/// same trade when the symbol, what is bought and the three prices match:
/// changing any of them makes a new one.
public struct TradeDraft: Equatable, Sendable {
    public var symbol: String
    public var instrument: TradeIdea.Instrument
    public var entry: Double
    public var giveUp: Double
    public var target: Double
    public var riskPercent: Double?
    /// Shares, or contracts for a call or put; nil when the trade is not sized.
    public var quantity: Int?
    public var horizon: SignalHorizon
    public var option: TradeOption?
    public var priceAtSave: Double

    public init(
        symbol: String, instrument: TradeIdea.Instrument, entry: Double, giveUp: Double, target: Double,
        riskPercent: Double?, quantity: Int?, horizon: SignalHorizon, option: TradeOption?, priceAtSave: Double
    ) {
        self.symbol = symbol.uppercased()
        self.instrument = instrument
        self.entry = entry
        self.giveUp = giveUp
        self.target = target
        self.riskPercent = riskPercent
        self.quantity = quantity
        self.horizon = horizon
        self.option = option
        self.priceAtSave = priceAtSave
    }

    /// What identifies the trade for "already saved".
    public struct Key: Hashable, Sendable {
        let symbol: String
        let instrument: TradeIdea.Instrument
        let entry: Double
        let giveUp: Double
        let target: Double
    }

    public var key: Key { Key(symbol: symbol, instrument: instrument, entry: entry, giveUp: giveUp, target: target) }

    func body(state: TradePlan.StatePayload, enteredPrice: Double?, quantity: Int?) -> Components.Schemas.TradePlanCreate {
        .init(
            enteredPrice: state == .inTrade ? enteredPrice : nil,
            entry: entry, giveUp: giveUp,
            horizon: horizon == .long ? .long : .short,
            instrument: .init(rawValue: instrument.rawValue) ?? .shares,
            option: option.map {
                .init(contractId: $0.contractID, expiration: $0.expiration, isEstimate: $0.isEstimate,
                      kind: $0.kind == .put ? .put : .call, premium: $0.premium, strike: $0.strike)
            },
            priceAtSave: priceAtSave,
            quantity: quantity ?? self.quantity,
            riskPercent: riskPercent,
            state: .init(rawValue: state.rawValue),
            symbol: symbol, target: target
        )
    }
}

/// How a trade ended, as the user says it.
public enum TradeEnding: String, CaseIterable, Identifiable, Sendable {
    case target, giveUp = "give_up", other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .target: "Reached the target"
        case .giveUp: "Gave up at the give-up price"
        case .other: "Something else"
        }
    }

    /// A trade that was only watched was never in the market: it can only
    /// end as "other".
    public static func choices(for trade: TradePlan) -> [TradeEnding] {
        trade.state == .inTrade ? [.target, .giveUp, .other] : [.other]
    }
}

// MARK: - Whether reminders are being sent

/// What the app may say about reminders: only what the backend reports.
public enum ReminderSending: Equatable, Sendable {
    /// Not asked yet.
    case unknown
    case sending(ReminderStatus)
    case notSending
    /// Asked, and the answer could not be had. Not the same fact as "not
    /// sending", so it is not worded as one.
    case unreadable

    public init(_ status: ReminderStatus) {
        self = status.sending ? .sending(status) : .notSending
    }

    /// The line under Watch and on a trade's page.
    public var line: String? {
        switch self {
        case .unknown: nil
        case .sending(let status):
            "Reminders \(status.channels.joined(separator: " and ")), during regular market hours (\(status.hours)). Prices are about \(status.delayMinutes) minutes behind."
        case .notSending: "Livermore isn't sending trade reminders yet."
        case .unreadable: "Couldn't check whether reminders are being sent."
        }
    }
}

// MARK: - Calls

/// The trade routes. Needs a signed-in session.
public struct TradeService: Sendable {
    let client: Client

    public init(client: Client) {
        self.client = client
    }

    public func trades() async throws(APIFailure) -> [TradePlan] {
        let output = try await APIFailure.perform { try await client.listTradesApiTradesGet() }
        switch output {
        case .ok(let ok):
            guard case .json(let rows) = ok.body else { throw .server(status: 200) }
            return rows
        case .unprocessableContent:
            throw .server(status: 422)
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }

    public func reminderStatus() async throws(APIFailure) -> ReminderStatus {
        let output = try await APIFailure.perform { try await client.reminderStatusApiTradesRemindersGet() }
        switch output {
        case .ok(let ok):
            guard case .json(let status) = ok.body else { throw .server(status: 200) }
            return status
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }

    public func create(_ body: Components.Schemas.TradePlanCreate) async throws(APIFailure) -> TradePlan {
        let output = try await APIFailure.perform { try await client.createTradeApiTradesPost(body: .json(body)) }
        switch output {
        case .created(let created):
            guard case .json(let trade) = created.body else { throw .server(status: 201) }
            return trade
        case .unprocessableContent:
            throw .rejected(Self.refused)
        case .undocumented(let status, let payload):
            throw await Self.failure(status, payload)
        }
    }

    public func move(
        _ id: String, entry: Double?, giveUp: Double?, target: Double?, priceNow: Double? = nil
    ) async throws(APIFailure) -> TradePlan {
        let output = try await APIFailure.perform {
            try await client.updateTradeApiTradesTradeIdPatch(
                path: .init(tradeId: id),
                body: .json(.init(entry: entry, giveUp: giveUp, priceNow: priceNow, target: target))
            )
        }
        switch output {
        case .ok(let ok):
            guard case .json(let trade) = ok.body else { throw .server(status: 200) }
            return trade
        case .unprocessableContent:
            throw .rejected(Self.refused)
        case .undocumented(let status, let payload):
            throw await Self.failure(status, payload)
        }
    }

    public func recordEntry(_ id: String, price: Double, quantity: Int?) async throws(APIFailure) -> TradePlan {
        let output = try await APIFailure.perform {
            try await client.recordEntryApiTradesTradeIdEnteredPost(
                path: .init(tradeId: id), body: .json(.init(price: price, quantity: quantity))
            )
        }
        switch output {
        case .ok(let ok):
            guard case .json(let trade) = ok.body else { throw .server(status: 200) }
            return trade
        case .unprocessableContent:
            throw .rejected(Self.refused)
        case .undocumented(let status, let payload):
            throw await Self.failure(status, payload)
        }
    }

    public func close(_ id: String, ending: TradeEnding, price: Double?) async throws(APIFailure) -> TradePlan {
        let output = try await APIFailure.perform {
            try await client.closeTradeApiTradesTradeIdClosePost(
                path: .init(tradeId: id),
                body: .json(.init(price: price, reason: .init(rawValue: ending.rawValue) ?? .other))
            )
        }
        switch output {
        case .ok(let ok):
            guard case .json(let trade) = ok.body else { throw .server(status: 200) }
            return trade
        case .unprocessableContent:
            throw .rejected(Self.refused)
        case .undocumented(let status, let payload):
            throw await Self.failure(status, payload)
        }
    }

    public func delete(_ id: String) async throws(APIFailure) {
        let output = try await APIFailure.perform {
            try await client.deleteTradeApiTradesTradeIdDelete(path: .init(tradeId: id))
        }
        switch output {
        case .noContent:
            return
        case .unprocessableContent:
            throw .rejected(Self.refused)
        case .undocumented(let status, let payload):
            throw await Self.failure(status, payload)
        }
    }

    static let refused = "Livermore couldn't keep this trade as it stands. Check the three prices and try again."

    /// The trade routes' own refusals carry their reason: a 409 ("This trade
    /// is closed; its prices can't change.") is shown as the server wrote it,
    /// not as the brokerage's read-only message the shared mapping gives 409.
    static func failure(_ status: Int, _ payload: UndocumentedPayload) async -> APIFailure {
        if status == 409 {
            var detail: String?
            if let body = payload.body, let data = try? await Data(collecting: body, upTo: 1 << 20) {
                detail = APIFailure.detail(in: data)
            }
            return .rejected(detail ?? "This trade has changed since it was loaded. Pull to refresh.")
        }
        return await APIFailure.from(status: status, payload: payload)
    }
}

// MARK: - The user's trades, shared

/// The user's trades, loaded once and shared: Plans in the Actions tab shows
/// them, the tab's badge counts the ones with unread reminders, and the trade
/// screen knows what it has already saved.
@MainActor
@Observable
public final class TradePlans {
    public private(set) var trades: [TradePlan] = []
    public private(set) var sending: ReminderSending = .unknown
    public private(set) var failure: APIFailure?
    public private(set) var loadedAt: Date?
    /// Drafts being saved right now: a second tap while one is out is ignored.
    public private(set) var saving: Set<TradeDraft.Key> = []
    /// The trade each draft became, so the screen can say it is saved.
    private var savedDrafts: [TradeDraft.Key: String] = [:]

    @ObservationIgnored var onSessionExpired: (@MainActor () -> Void)?
    private let service: TradeService
    private let notices: ActionService

    init(service: TradeService, notices: ActionService) {
        self.service = service
        self.notices = notices
    }

    // MARK: Reading

    /// Trades with a reminder the user has not read, the newest reminder first.
    public var needsYou: [TradePlan] {
        trades
            .filter { $0.unreadReminders.isEmpty == false }
            .sorted { ($0.unreadReminders.first?.createdAt ?? .distantPast) > ($1.unreadReminders.first?.createdAt ?? .distantPast) }
    }

    /// Counted on the Actions tab.
    public var waitingCount: Int { needsYou.count }

    public func trade(id: String) -> TradePlan? { trades.first { $0.id == id } }

    /// The open trade this draft already is: the one it was saved as in
    /// this run, or any open trade in the list with the same symbol, the
    /// same instrument and the same three prices, wherever it was saved.
    public func saved(_ draft: TradeDraft) -> TradePlan? {
        if let id = savedDrafts[draft.key], let trade = trade(id: id), trade.state != .closed { return trade }
        return trades.first { trade in
            trade.state != .closed && trade.symbol.uppercased() == draft.symbol
                && trade.instrument.rawValue == draft.instrument.rawValue
                && abs(trade.entry - draft.entry) < 0.005 && abs(trade.giveUp - draft.giveUp) < 0.005
                && abs(trade.target - draft.target) < 0.005
        }
    }

    /// "I placed it" from the trade screen: one trade per decision. A draft
    /// already kept and still watched has its entry recorded; otherwise it
    /// is saved in a trade.
    @discardableResult
    public func place(_ draft: TradeDraft, enteredPrice: Double, quantity: Int?) async throws(APIFailure) -> TradePlan? {
        if let existing = saved(draft) {
            guard existing.state == .watching else { return existing }
            try await recordEntry(existing, price: enteredPrice, quantity: quantity)
            return trade(id: existing.id)
        }
        return try await save(draft, as: .inTrade, enteredPrice: enteredPrice, quantity: quantity)
    }

    public func isSaving(_ draft: TradeDraft) -> Bool { saving.contains(draft.key) }

    /// The read under way: a second refresh while it runs joins it, as
    /// Today's reads do (`TodayStore`). At launch the tab view and Today both
    /// want the trades; which asks first is not fixed, and one read serves both.
    @ObservationIgnored private var reading: Task<Void, Never>?

    /// Reads the trades unless they have been read (or joins the read under
    /// way). Today waits on this so its first price request includes the
    /// stocks with a plan (Slice L, L4).
    public func loadIfNeeded() async {
        if loadedAt != nil, reading == nil { return }
        await refresh()
    }

    public func refresh() async {
        if let reading {
            await reading.value
            return
        }
        let task = Task { await read() }
        reading = task
        await task.value
        if reading == task { reading = nil }
    }

    private func read() async {
        async let rows = Result<[TradePlan], APIFailure>.capture { [service] () async throws(APIFailure) in
            try await service.trades()
        }
        async let status = Result<ReminderStatus, APIFailure>.capture { [service] () async throws(APIFailure) in
            try await service.reminderStatus()
        }
        switch await rows {
        case .success(let list):
            trades = list
            failure = nil
            loadedAt = .now
        case .failure(let error):
            if error == .notSignedIn { onSessionExpired?() }
            failure = error
        }
        switch await status {
        case .success(let value): sending = ReminderSending(value)
        case .failure: sending = .unreadable
        }
    }

    // MARK: Changing

    /// Keeps the trade: watching, or entered at the broker. A draft already
    /// saved returns the trade it became; one being saved returns nil.
    @discardableResult
    public func save(
        _ draft: TradeDraft, as state: TradePlan.StatePayload, enteredPrice: Double? = nil, quantity: Int? = nil
    ) async throws(APIFailure) -> TradePlan? {
        if state == .watching, let existing = saved(draft) { return existing }
        guard !saving.contains(draft.key) else { return nil }
        saving.insert(draft.key)
        defer { saving.remove(draft.key) }
        do {
            let trade = try await service.create(draft.body(state: state, enteredPrice: enteredPrice, quantity: quantity))
            put(trade)
            savedDrafts[draft.key] = trade.id
            return trade
        } catch {
            if error == .notSignedIn { onSessionExpired?() }
            throw error
        }
    }

    public func move(_ trade: TradePlan, entry: Double?, giveUp: Double?, target: Double?) async throws(APIFailure) {
        // The server's rule, checked first so the reason is the app's words.
        let idea = TradeIdea(
            instrument: TradeIdea.Instrument(rawValue: trade.instrument.rawValue) ?? .shares,
            entry: entry ?? trade.entry, giveUp: giveUp ?? trade.giveUp, target: target ?? trade.target
        )
        if let problem = idea.problem { throw .rejected(problem) }
        put(try await service.move(trade.id, entry: entry, giveUp: giveUp, target: target))
    }

    public func recordEntry(_ trade: TradePlan, price: Double, quantity: Int?) async throws(APIFailure) {
        put(try await service.recordEntry(trade.id, price: price, quantity: quantity))
    }

    /// Saves a body built elsewhere (a holding, H3b) and puts it in the list.
    func keep(_ body: Components.Schemas.TradePlanCreate) async throws(APIFailure) -> TradePlan {
        do {
            let trade = try await service.create(body)
            put(trade)
            return trade
        } catch {
            if error == .notSignedIn { onSessionExpired?() }
            throw error
        }
    }

    /// A holding's move: the price now goes with it and becomes its entry.
    func moveWithPriceNow(_ trade: TradePlan, giveUp: Double?, target: Double?, priceNow: Double) async throws(APIFailure) {
        put(try await service.move(trade.id, entry: nil, giveUp: giveUp, target: target, priceNow: priceNow))
    }

    public func close(_ trade: TradePlan, ending: TradeEnding, price: Double?) async throws(APIFailure) {
        put(try await service.close(trade.id, ending: ending, price: price))
    }

    public func delete(_ trade: TradePlan) async throws(APIFailure) {
        try await service.delete(trade.id)
        trades.removeAll { $0.id == trade.id }
        savedDrafts = savedDrafts.filter { $0.value != trade.id }
    }

    /// The user opened the trade: its reminders are read, here and on the
    /// server (`POST /api/me/notices/read` with the trade as the source).
    public func markRead(_ trade: TradePlan) async throws(APIFailure) {
        guard !trade.unreadReminders.isEmpty else { return }
        try await notices.markNoticesRead(sourceID: trade.id)
        guard let index = trades.firstIndex(where: { $0.id == trade.id }) else { return }
        trades[index].reminders = trades[index].reminders?.map { var r = $0; r.read = true; return r }
    }

    private func put(_ trade: TradePlan) {
        if let index = trades.firstIndex(where: { $0.id == trade.id }) {
            trades[index] = trade
        } else {
            trades.insert(trade, at: 0)
        }
    }

    func reset() {
        trades = []
        sending = .unknown
        failure = nil
        loadedAt = nil
        saving = []
        savedDrafts = [:]
        // A read started before sign-out is not joined by the next account's.
        reading = nil
    }
}

// MARK: - How a trade reads

extension Components.Schemas.TradePlanView {
    /// Newest first, as the server sends them.
    public var allReminders: [TradeReminder] { reminders ?? [] }
    public var unreadReminders: [TradeReminder] { allReminders.filter { !$0.read } }

    public var stateTitle: String {
        switch state {
        case .watching: "Watching"
        case .inTrade: "In a trade"
        case .closed: "Closed"
        }
    }

    /// "Shares", "$125 call, Jan 15", "$125 put, Jan 15".
    public var whatIsBought: String {
        guard let option else { return "Shares" }
        return "\(OptionText.strike(option.strike)) \(option.kind.rawValue), \(OptionText.shortDay(option.expiration))"
    }

    /// "27 shares" / "2 contracts", or nil when not sized.
    public var sizeText: String? {
        guard let quantity else { return nil }
        if option == nil { return "\(quantity) share\(quantity == 1 ? "" : "s")" }
        return OptionText.contracts(quantity)
    }

    /// How it ended, for a closed trade.
    public var endingTitle: String? {
        guard let closedReason else { return nil }
        return TradeEnding(rawValue: closedReason.rawValue)?.title
    }
}
