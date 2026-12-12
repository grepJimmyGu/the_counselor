import Foundation
import LivermoreAPI
import Testing

@testable import LivermoreKit

// Revamp I2: "The most it could come to", drawn. Every word and ordering rule.

private let server = URL(string: "https://api.test")!
private let behaviorOp = "snaptrade_behavior_api_snaptrade_behavior_get"
private let en = Locale(identifier: "en_US")

@MainActor
private func record(_ json: String) async throws -> TradingBehavior {
    let transport = MockTransport()
    transport.stub(behaviorOp, .json(status: 200, json))
    let client = Client.livermore(serverURL: server, transport: transport, tokens: TokenBox())
    return try await BrokerageService(client: client).behavior(startDate: "2025-12-11")
}

@MainActor
@Suite("Your trading: the ceiling, drawn (I2)")
struct CeilingBlockTests {
    @Test("the bar's three parts, in order, add to the headline, each with its count")
    func parts() async throws {
        let r = try await record(DemoTrading.year)
        let parts = try #require(CeilingBlock.parts(r))
        #expect(parts.map(\.kind) == [.exits, .fills, .fees])
        #expect(parts.map(\.label) == ["When you sold", "The prices you filled at", "Fees in this range"])
        #expect(parts.map(\.value) == ["$2,140.55", "$201.10", "$41.20"])
        #expect(parts.map(\.count) == ["34 of 39 sales", "80 of 87 fills", "what you paid; not a what-if"])
        #expect(abs(parts.map(\.dollars).reduce(0, +) - 2382.85) < 0.005)
        #expect(abs(parts.map(\.share).reduce(0, +) - 1) < 1e-9)
        #expect(CeilingBlock.partsSpoken(parts, headline: "up to $2,382.85")
                == "The headline, up to $2,382.85, in three parts: when you sold $2,140.55, the prices you filled at $201.10, fees in this range $41.20.")
    }

    @Test("no headline, no bar: the line as now")
    func noCeiling() async throws {
        let r = try await record(DemoTrading.recent)
        #expect(CeilingBlock.parts(r) == nil)
        #expect(WorthChangingText.noCeilingLine(r)?.hasPrefix("No headline figure") == true)
    }

    @Test("the sentence under the headline no longer repeats what the line above it says")
    func sentence() async throws {
        let r = try await record(DemoTrading.year)
        let c = try #require(WorthChangingText.ceiling(r))
        #expect(CeilingBlock.notAnExpectation == "A ceiling, not an expectation")
        #expect(!c.sentence.contains("ceiling"))
        #expect(c.sentence.hasPrefix("In this range, across 3 parts"))
    }

    @Test("sales, two sides, only when both exist, with the close they were priced at")
    func salesSides() async throws {
        let year = try await record(DemoTrading.year)
        let sides = try #require(CeilingBlock.salesSides(year, locale: en))
        #expect(sides.earlyValue == "$4,310.20" && sides.wellValue == "$2,169.65")
        #expect(abs(sides.earlyShare - 4310.2 / (4310.2 + 2169.65)) < 1e-9)
        #expect(sides.pricedAt == "Priced at the close of Dec 10, 2026.")
        #expect(sides.spoken == "Sales that look early, $4,310.20, against sales that look well timed, $2,169.65. Priced at the close of Dec 10, 2026.")
        // One side only: no bar, the sentence as before.
        #expect(CeilingBlock.salesSides(try await record(DemoTrading.recent)) == nil)
    }

    @Test("fills: the average buy and sale on the day's range, with the count")
    func fills() async throws {
        let strip = try #require(CeilingBlock.fillsStrip(try await record(DemoTrading.year)))
        #expect(strip.buy == 0.61 && strip.sell == 0.44 && strip.count == "80 of 87 fills")
        #expect(strip.spoken == "Each day's range from low to high, the midpoint marked: average buy at the 61st percentile, average sale at the 44th. 80 of 87 fills.")
    }

    @Test("by stock: both signs, largest first as sent, summing to the exit figure")
    func byStock() async throws {
        let r = try await record(DemoTrading.year)
        let rows = CeilingBlock.byStock(r)
        #expect(rows.map(\.symbol) == ["NVDA", "AMD", "AAPL", "TSLA", "MSFT", "PLTR", "META", "GOOGL", "INTC", "NFLX"])
        // No plus or minus: the side says which way, in the bar's words.
        #expect(rows.first?.side == .early && rows.first?.value == "$1,702.00")
        #expect(rows[2].side == .well && rows[2].value == "$980.25")
        #expect(CeilingBlock.Side.early.label == "Looks early" && CeilingBlock.Side.well.label == "Well timed")
        #expect(!CeilingBlock.byStockNote.contains("now") && CeilingBlock.byStockNote.contains("A what-if"))
        #expect(rows.first?.sales == "8 sales" && rows[8].sales == "1 sale")
        let signed = (r.exitGap?.bySymbol ?? []).map(\.dollars)
        #expect(abs(signed.reduce(0, +) - (r.exitGap?.dollars ?? 0)) < 0.005)
        #expect(zip(signed, signed.dropFirst()).allSatisfy { abs($0) >= abs($1) })
        #expect(CeilingBlock.byStockShown == 8)
        let recent = CeilingBlock.byStock(try await record(DemoTrading.recent))
        #expect(recent.map(\.value) == ["$50.00", "$24.20", "$10.00"] && recent.allSatisfy { $0.side == .well })
        #expect(CeilingBlock.headlineAmount("up to $2,382.85") == "$2,382.85")
    }

    @Test("nothing measured: no parts, no sides, no strip, no stocks")
    func nothing() async throws {
        let r = try await record(DemoTrading.openOnly)
        #expect(CeilingBlock.parts(r) == nil && CeilingBlock.salesSides(r) == nil)
        #expect(CeilingBlock.fillsStrip(r) == nil && CeilingBlock.byStock(r).isEmpty)
    }
}
