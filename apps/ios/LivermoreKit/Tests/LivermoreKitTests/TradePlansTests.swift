import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp B4: trades kept from the trade screen (Watch, "I placed it"), Plans
// with "Needs you", and what the app says about reminders.

private let server = URL(string: "https://api.test")!

private enum Op {
    static let list = "list_trades_api_trades_get"
    static let status = "reminder_status_api_trades_reminders_get"
    static let create = "create_trade_api_trades_post"
    static let move = "update_trade_api_trades__trade_id__patch"
    static let entered = "record_entry_api_trades__trade_id__entered_post"
    static let close = "close_trade_api_trades__trade_id__close_post"
    static let delete = "delete_trade_api_trades__trade_id__delete"
    static let read = "mark_notices_read_api_me_notices_read_post"
    static let exits = "list_unresolved_exits_api_saved_strategies_unresolved_exits_get"
    static let notices = "notice_inbox_view_api_me_notices_get"
}

/// A trade as the server sends it: its own times naive UTC, `fired` and the
/// reminders' times with an offset.
private func tradeJSON(
    id: String = "t1", symbol: String = "NVDA", state: String = "watching", unread: Bool = true,
    reminders: Bool = true
) -> String {
    let reminder = #"{"id":41,"title":"\#(symbol) reached your entry, $138.81, around 10:35 ET on Dec 8","body":"Your plan: 27 shares, entering at $138.81. Livermore has placed nothing.","created_at":"2026-12-08T15:55:00+00:00","read":\#(!unread)}"#
    return #"""
    {"id":"\#(id)","symbol":"\#(symbol)","instrument":"shares","entry":138.81,"give_up":124.3,"target":171.22,
     "risk_percent":1.0,"quantity":27,"horizon":"short","option":null,"price_at_save":141.2,"state":"\#(state)",
     "entered_price":null,"entered_at":null,"closed_at":null,"closed_reason":null,"closed_price":null,
     "fired":{"entry":{"at":"2026-12-08T15:35:00Z","sent":"2026-12-08T15:55:00+00:00"}},
     "reminders":[\#(reminders ? reminder : "")],
     "created_at":"2026-12-07T15:02:00","updated_at":"2026-12-07T15:02:00.123456"}
    """#
}

private let sending = #"{"sending":true,"hours":"9:30 am–4:00 pm ET, weekdays","opens":"09:30","closes":"16:00","time_zone":"America/New_York","delay_minutes":15,"channels":["in the app","by email"]}"#

@MainActor
private func session(trades: String = "[\(tradeJSON())]", status: MockTransport.Reply = .json(status: 200, sending)) -> (AppSession, MockTransport) {
    let transport = MockTransport()
    transport.stub(Op.list, .json(status: 200, trades))
    transport.stub(Op.status, status)
    let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
    return (session, transport)
}

/// A request's JSON body as a dictionary.
private func json(_ body: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
}

private let draft = TradeDraft(
    symbol: "nvda", instrument: .shares, entry: 138.81, giveUp: 124.30, target: 171.22,
    riskPercent: 1.0, quantity: 27, horizon: .short, option: nil, priceAtSave: 141.20
)

@MainActor
@Suite("Trades and Plans")
struct TradePlansTests {
    @Test("a trade's naive-UTC times and its offset-carrying reminder times are both read as UTC")
    func times() async throws {
        let (session, _) = session()
        await session.plans.refresh()
        let trade = try #require(session.plans.trades.first)
        // 2026-12-07 15:02:00 UTC, from "2026-12-07T15:02:00" with no zone.
        #expect(trade.createdAt.timeIntervalSince1970 == 1_796_655_720)
        #expect(abs(trade.updatedAt.timeIntervalSince1970 - 1_796_655_720.123) < 0.001)
        let fired = try #require(trade.fired?.additionalProperties["entry"])
        #expect(fired.at.timeIntervalSince1970 == 1_796_744_100)    // 15:35 Z
        #expect(fired.sent.timeIntervalSince1970 == 1_796_745_300)  // 15:55 +00:00
        #expect(trade.allReminders.first?.createdAt.timeIntervalSince1970 == 1_796_745_300)
    }

    @Test("the app says only what the backend reports about reminders")
    func sendingStatus() async {
        let (on, _) = session()
        await on.plans.refresh()
        #expect(on.plans.sending.line == "Reminders in the app and by email, during regular market hours (9:30 am–4:00 pm ET, weekdays). Prices are about 15 minutes behind.")

        let (off, _) = session(status: .json(status: 200, sending.replacingOccurrences(of: #""sending":true"#, with: #""sending":false"#)))
        await off.plans.refresh()
        #expect(off.plans.sending == .notSending)
        #expect(off.plans.sending.line == "Livermore isn't sending trade reminders yet.")

        // Can't be read: a different fact, said differently.
        let (unknown, _) = session(status: .json(status: 500, #"{"detail":"Internal Server Error"}"#))
        await unknown.plans.refresh()
        #expect(unknown.plans.sending == .unreadable)
        #expect(unknown.plans.sending.line == "Couldn't check whether reminders are being sent.")
        #expect(unknown.plans.trades.count == 1)  // the trades still load
    }

    @Test("Needs you counts trades with unread reminders, on the badge, from the launch load")
    func badgeFromLaunch() async {
        let trades = "[\(tradeJSON(id: "t1")), \(tradeJSON(id: "t2", symbol: "AAPL", unread: false)), \(tradeJSON(id: "t3", symbol: "AMD", reminders: false))]"
        let (session, transport) = session(trades: trades)
        transport.stub(Op.exits, .json(status: 200, "[]"))
        transport.stub(Op.notices, .json(status: 200, #"{"groups":[],"muted":[]}"#))
        await session.refreshWaiting()
        #expect(session.plans.needsYou.map(\.id) == ["t1"])
        #expect(session.actionsBadge == 1)
        // Loading the list reads nothing: reading is the user's act.
        #expect(!transport.requests.contains { $0.operationID == Op.read })
    }

    @Test("opening a trade marks its reminders read through the notices route, and the badge drops")
    func reading() async throws {
        let (session, transport) = session()
        transport.stub(Op.read, .json(status: 200, #"{"marked":1}"#))
        await session.plans.refresh()
        let trade = try #require(session.plans.trades.first)
        try await session.plans.markRead(trade)
        let read = try #require(transport.requests.first { $0.operationID == Op.read })
        #expect(json(read.body)["source_id"] as? String == "t1")
        #expect(session.plans.waitingCount == 0)
        #expect(session.plans.trades.first?.allReminders.allSatisfy(\.read) == true)
        // Nothing unread: nothing sent.
        try await session.plans.markRead(try #require(session.plans.trades.first))
        #expect(transport.requests.filter { $0.operationID == Op.read }.count == 1)
    }

    @Test("Watch tapped twice saves one trade")
    func noDoubleSave() async throws {
        let (session, transport) = session(trades: "[]")
        transport.stub(Op.create, .json(status: 201, tradeJSON(id: "new", reminders: false)))
        async let first = try session.plans.save(draft, as: .watching)
        async let second = try session.plans.save(draft, as: .watching)
        let results = try await [first, second]
        #expect(transport.requests.filter { $0.operationID == Op.create }.count == 1)
        #expect(results.compactMap { $0 }.count >= 1)
        // Saved: a third tap answers with the trade, and sends nothing.
        let again = try await session.plans.save(draft, as: .watching)
        #expect(again?.id == "new")
        #expect(transport.requests.filter { $0.operationID == Op.create }.count == 1)
        #expect(session.plans.saved(draft)?.id == "new")
        // A different price is a different trade.
        var moved = draft
        moved.target = 175
        #expect(session.plans.saved(moved) == nil)
    }

    @Test("Watch, then I placed it on the same prices, is one trade: one create and one entry")
    func oneTradePerDecision() async throws {
        let (session, transport) = session(trades: "[]")
        transport.stub(Op.create, .json(status: 201, tradeJSON(id: "w", reminders: false)))
        transport.stub(Op.entered, .json(status: 200, tradeJSON(id: "w", state: "in_trade", reminders: false)))
        _ = try await session.plans.save(draft, as: .watching)
        let placed = try await session.plans.place(draft, enteredPrice: 139.05, quantity: 27)
        #expect(placed?.id == "w" && placed?.state == .inTrade)
        let ops = transport.requests.map(\.operationID)
        #expect(ops.filter { $0 == Op.create }.count == 1)
        #expect(ops.filter { $0 == Op.entered }.count == 1)
        let entered = try #require(transport.requests.first { $0.operationID == Op.entered })
        #expect(entered.path.contains("/api/trades/w/entered"))
        #expect(json(entered.body)["price"] as? Double == 139.05)
        #expect(session.plans.trades.count == 1)
    }

    @Test("an open trade already in the list on the same prices is the draft's trade, wherever it was saved")
    func savedFromTheList() async throws {
        // Saved in an earlier run (or on another device): same symbol,
        // instrument and three prices as the draft.
        let (app, transport) = session(trades: "[\(tradeJSON(id: "earlier", reminders: false))]")
        await app.plans.refresh()
        #expect(app.plans.saved(draft)?.id == "earlier")
        let again = try await app.plans.save(draft, as: .watching)
        #expect(again?.id == "earlier")
        #expect(!transport.requests.contains { $0.operationID == Op.create })
        // A closed one is not "saved"; nor is another price.
        let (closed, _) = session(trades: "[\(tradeJSON(id: "old", state: "closed", reminders: false))]")
        await closed.plans.refresh()
        #expect(closed.plans.saved(draft) == nil)
        var other = draft
        other.giveUp = 120
        #expect(app.plans.saved(other) == nil)
    }

    @Test("I placed it saves the trade in a trade, with the price and quantity typed")
    func placed() async throws {
        let (session, transport) = session(trades: "[]")
        transport.stub(Op.create, .json(status: 201, tradeJSON(id: "new", state: "in_trade", reminders: false)))
        _ = try await session.plans.save(draft, as: .inTrade, enteredPrice: 139.05, quantity: 30)
        let sent = json(try #require(transport.requests.first { $0.operationID == Op.create }).body)
        #expect(sent["state"] as? String == "in_trade")
        #expect(sent["entered_price"] as? Double == 139.05)
        #expect(sent["quantity"] as? Int == 30)
        #expect(sent["symbol"] as? String == "NVDA" && sent["horizon"] as? String == "short")
    }

    @Test("a refusal is shown in the server's own words, and a wrong order never leaves the phone")
    func refusals() async throws {
        let (session, transport) = session(trades: "[\(tradeJSON(state: "closed"))]")
        transport.stub(Op.move, .json(status: 409, #"{"detail":"This trade is closed; its prices can't change."}"#))
        await session.plans.refresh()
        let trade = try #require(session.plans.trades.first)
        await #expect(throws: APIFailure.rejected("This trade is closed; its prices can't change.")) {
            try await session.plans.move(trade, entry: nil, giveUp: 125, target: nil)
        }
        let before = transport.requests.count
        await #expect(throws: APIFailure.rejected("For a rise, the give-up price must be below the entry and the target above it. For a fall, choose Put.")) {
            try await session.plans.move(trade, entry: nil, giveUp: 150, target: nil)
        }
        #expect(transport.requests.count == before)
    }

    @Test("signed out, a save says so and ends the session")
    func signedOut() async {
        let (session, transport) = session(trades: "[]")
        transport.stub(Op.create, .json(status: 401, #"{"detail":"Authentication required."}"#))
        await #expect(throws: APIFailure.notSignedIn) { try await session.plans.save(draft, as: .watching) }
        #expect(!session.isSignedIn)
    }

    @Test("a trade that was only watched can end only as other")
    func endings() async throws {
        let (session, _) = session(trades: "[\(tradeJSON(id: "w")), \(tradeJSON(id: "i", state: "in_trade"))]")
        await session.plans.refresh()
        #expect(TradeEnding.choices(for: try #require(session.plans.trade(id: "w"))) == [.other])
        #expect(TradeEnding.choices(for: try #require(session.plans.trade(id: "i"))) == [.target, .giveUp, .other])
    }

    @Test("close and delete send only the trade routes")
    func closeAndDelete() async throws {
        let (session, transport) = session(trades: "[\(tradeJSON(id: "i", state: "in_trade"))]")
        transport.stub(Op.close, .json(status: 200, tradeJSON(id: "i", state: "closed")))
        transport.stub(Op.delete, .json(status: 204, ""))
        await session.plans.refresh()
        try await session.plans.close(try #require(session.plans.trade(id: "i")), ending: .target, price: 171.5)
        #expect(session.plans.trade(id: "i")?.state == .closed)
        try await session.plans.delete(try #require(session.plans.trade(id: "i")))
        #expect(session.plans.trades.isEmpty)
        // R21: no request but the trade routes; nothing that places an order.
        let ops = Set(transport.requests.map(\.operationID))
        #expect(ops.isSubset(of: [Op.list, Op.status, Op.close, Op.delete]))
        #expect(!transport.requests.contains { $0.path.contains("/orders") })
    }

    @Test("the sample account's trades come through the real decoder, and reading one reads it")
    func sample() async throws {
        let session = AppSession.demo()
        await session.plans.refresh()
        #expect(session.plans.trades.map(\.symbol) == ["NVDA", "AAPL", "AMD"])
        #expect(session.plans.trades.map(\.state) == [.watching, .inTrade, .closed])
        #expect(session.plans.waitingCount == 1)
        if case .sending = session.plans.sending {} else { Issue.record("the sample account sends reminders") }
        try await session.plans.markRead(try #require(session.plans.trade(id: "sample-nvda")))
        await session.plans.refresh()
        #expect(session.plans.waitingCount == 0)
    }

    @Test("sizing: reading before the link loads, and no size across currencies")
    func sizing() async {
        let (session, _) = session()
        #expect(session.tradeSizing == .loading)
        let account = SizingAccount(total: 40_000, currency: "CAD", asOf: nil, note: nil)
        #expect(TradeSizing.sized(account).pricing("NVDA") == .unsized(
            reason: "Your account is valued in CAD and NVDA trades in USD, so Livermore doesn't size this trade."))
        let usd = SizingAccount(total: 40_000, currency: "USD", asOf: nil, note: nil)
        #expect(TradeSizing.sized(usd).pricing("NVDA") == .sized(usd))
        session.signOut()
        #expect(session.tradeSizing == .notLinked)
    }
}
