import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp A2b: the account value the trade screen sizes against, read once
// when the brokerage link loads.

private let server = URL(string: "https://api.test")!

private enum Op {
    static let status = "snaptrade_status_api_snaptrade_status_get"
    static let accounts = "snaptrade_accounts_api_snaptrade_accounts_get"
    static let positions = "snaptrade_positions_api_snaptrade_positions_get"
    static let value = "snaptrade_account_value_api_snaptrade_account_value_get"
}

private let linkedStatus = #"{"configured":true,"registered":true,"connected_accounts":1,"trading_enabled":false}"#

private func reading(total: String = "40000.0", note: String = "null", asOf: String = #""2026-12-04T21:05:00.123456+00:00""#, linked: Bool = true) -> String {
    #"{"linked":\#(linked),"reason":null,"accounts":[{"account_id":"a1","name":"Individual","institution_name":"Schwab","number":"****4821","value":40000.0,"currency":"USD","as_of":"2026-12-04T21:05:00Z","counted":true,"not_counted_because":null}],"total":\#(total),"currency":"USD","as_of":\#(asOf),"read_at":"2026-12-05T15:00:00+00:00","note":\#(note)}"#
}

@MainActor
private func linked(value: MockTransport.Reply) -> (AppSession, MockTransport) {
    let transport = MockTransport()
    transport.stub(Op.status, .json(status: 200, linkedStatus))
    transport.stub(Op.accounts, .json(status: 200, #"[{"id":"a1","name":"Individual","number":"****4821","institution_name":"Schwab"}]"#))
    transport.stub(Op.positions, .json(status: 200, "[]"))
    transport.stub(Op.value, value)
    let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
    return (session, transport)
}

@MainActor
@Suite("Account value for sizing")
struct AccountValueTests {
    @Test("the link reads the value with the accounts, and the trade is sized against the total")
    func sized() async throws {
        let (session, transport) = linked(value: .json(status: 200, reading()))
        await session.brokerageLink.refresh()
        let account = try #require(session.tradeSizing.account)
        #expect(account.total == 40_000)
        #expect(account.currency == "USD")
        #expect(account.note == nil)
        // Six-digit fractional seconds, as Python sends them, are read.
        let asOf = try #require(account.asOf)
        #expect(abs(asOf.timeIntervalSince1970 - 1_796_418_300.123) < 0.01)
        // Read once per load.
        #expect(transport.requests.filter { $0.operationID == Op.value }.count == 1)
    }

    @Test("a partial total keeps its note beside the size")
    func partial() async throws {
        let (session, _) = linked(value: .json(status: 200, reading(note: #""1 account had no value from the broker.""#)))
        await session.brokerageLink.refresh()
        let account = try #require(session.tradeSizing.account)
        #expect(account.total == 40_000)
        #expect(account.note == "1 account had no value from the broker.")
    }

    @Test("linked with no total: no size, and the note says why")
    func noTotal() async {
        let (session, _) = linked(value: .json(status: 200, reading(total: "null", note: #""Accounts are in CAD and USD; there is no single total.""#, asOf: "null")))
        await session.brokerageLink.refresh()
        #expect(session.tradeSizing == .unsized(reason: "Accounts are in CAD and USD; there is no single total."))
    }

    @Test("a failed value read costs the size, not the link")
    func failedRead() async {
        let (session, _) = linked(value: .json(status: 502, #"{"detail":"Couldn't read your account value."}"#))
        await session.brokerageLink.refresh()
        #expect(session.brokerageLink.failure == nil)
        #expect(session.brokerageLink.accounts.count == 1)
        guard case .unsized(let reason) = session.tradeSizing else {
            Issue.record("expected no size")
            return
        }
        #expect(reason.contains("Couldn't read your account value"))
    }

    @Test("not linked: no value is asked for and no size is given")
    func notLinked() async {
        let transport = MockTransport()
        transport.stub(Op.status, .json(status: 200, #"{"configured":true,"registered":true,"connected_accounts":0}"#))
        let session = AppSession(serverURL: server, store: InMemorySessionStore(DemoData.session), transport: transport)
        await session.brokerageLink.refresh()
        #expect(session.tradeSizing == .notLinked)
        #expect(!transport.requests.contains { $0.operationID == Op.value })
    }

    @Test("the backend saying not linked is not linked, whatever the status said")
    func readingNotLinked() async {
        let (session, _) = linked(value: .json(status: 200, reading(total: "null", asOf: "null", linked: false)))
        await session.brokerageLink.refresh()
        #expect(session.tradeSizing == .notLinked)
    }

    @Test("a zero total is no size, never a size of zero")
    func zeroTotal() async {
        let (session, _) = linked(value: .json(status: 200, reading(total: "0.0")))
        await session.brokerageLink.refresh()
        #expect(session.tradeSizing.account == nil)
    }

    @Test("the sample account answers through the real decoder")
    func sample() async throws {
        let session = AppSession.demo(serverURL: server)
        await session.brokerageLink.refresh()
        let account = try #require(session.tradeSizing.account)
        #expect(account.total == 40_000 && account.asOf != nil)
    }

    @Test("the dates the backend sends are read")
    func dates() throws {
        let plain = try #require(SizingAccount.date(from: "2026-12-04T21:05:00Z"))
        let offset = try #require(SizingAccount.date(from: "2026-12-04T21:05:00+00:00"))
        let micro = try #require(SizingAccount.date(from: "2026-12-04T21:05:00.123456+00:00"))
        #expect(plain == offset)
        #expect(abs(micro.timeIntervalSince(plain) - 0.123) < 0.001)
        #expect(SizingAccount.date(from: "yesterday") == nil)
    }
}
