import Foundation
import Testing
@testable import LivermoreKit

/// The indicator scan (Slice K4): the backend's real answers decode, and its
/// figures are written the app's way.
@Suite("Indicator scan (K4)")
@MainActor
struct SignalScanTests {
    /// The demo answers are the backend's own output on IBM's real prices, so
    /// the tests read the same files the sample account serves.
    private func demo(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/LivermoreKit/Demo/\(name).json")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func load(_ name: String) async throws -> SignalScan {
        let transport = MockTransport()
        let session = AppSession(serverURL: URL(string: "https://api.test")!, store: InMemorySessionStore(), transport: transport)
        transport.stub("get_signal_scan_api_company__symbol__signal_scan_get", .json(status: 200, try demo(name)))
        return try await session.research.signalScan("IBM")
    }

    @Test("an unusual day: one reading per family, rarest first, the other family members named under it")
    func unusual() async throws {
        let scan = try await load("signal-scan-ibm")
        #expect(scan.status == "ok" && scan.asOf == "2026-12-15")
        let items = scan.items ?? []
        #expect(items.map(\.key) == ["realized_vol", "ppo"])
        #expect(Set(items.compactMap(\.family)).count == items.count)
        #expect(items[0].also == ["Width of its 20-day band"])
        #expect(items[0].sentence.hasPrefix("IBM's 21-day volatility was 51% a year on Dec 15, 2026."))
        #expect(items[1].sentence.hasPrefix("IBM's 12-day average was 3.5% above its 26-day average"))
        #expect((scan.always ?? []).map(\.key) == ["distance_200", "distance_50"])
        #expect(scan.nothingUnusual == nil && !scan.isEmpty)
    }

    @Test("each earlier run carries its start, close and later changes; ten runs is enough to compare")
    func runs() async throws {
        let reading = try #require(try await load("signal-scan-ibm").items?.first)
        #expect(reading.earlierRuns == 10 && reading.runs?.count == 10 && reading.runsText == "10 earlier runs")
        #expect(reading.canCompare)
        let first = try #require(reading.runs?.first)
        #expect(first.start == "2000-11-09" && first.close > 0 && first.change20 != nil)
        #expect(reading.followed!.days < reading.baseline!.days)
    }

    @Test("a quiet day says so, with the as-of date and the last unusual day")
    func quiet() async throws {
        let scan = try await load("signal-scan-ibm-quiet")
        #expect((scan.items ?? []).isEmpty)
        #expect(scan.nothingUnusual == "Nothing in its trend or indicators was unusual at the close on Dec 24, 2026.")
        #expect(scan.lastUnusual.map(SignalScanFormat.lastUnusual) == "Last unusual at the close on Dec 23, 2026.")
    }

    @Test("too little history says why, and nothing else")
    func young() async throws {
        let scan = try await load("signal-scan-ibm-young")
        #expect(scan.status == "too_little_history")
        #expect(scan.message?.contains("too little history") == true)
        #expect((scan.items ?? []).isEmpty && (scan.always ?? []).isEmpty && !scan.isEmpty)
    }

    @Test("below five earlier runs the phone does not compare what followed")
    func tooFew() async throws {
        var reading = try #require(try await load("signal-scan-ibm").items?.first)
        reading.tooFewCases = true
        reading.tooFewNote = "Too few earlier cases to say anything about what followed."
        #expect(!reading.canCompare)
        reading.earlierRuns = 1
        #expect(reading.runsText == "1 earlier run")
        reading.earlierRuns = 0
        #expect(reading.runsText == "no earlier run")
        // The side words assume no sign: the low side of a stock that is
        // usually far above its average can still be above it.
        reading.side = "low"
        #expect(reading.counted == "at or below this")
        reading.side = "high"
        #expect(reading.counted == "at or above this")
    }

    @Test("figures: one minus sign, shares by size, each indicator in its own unit")
    func format() {
        #expect(SignalScanFormat.change(-0.0412) == "\u{2212}4.1%")
        #expect(SignalScanFormat.change(0.026) == "+2.6%")
        #expect(SignalScanFormat.change(nil) == "—")
        #expect(SignalScanFormat.share(0.043) == "4.3%")
        #expect(SignalScanFormat.share(0.0002) == "0.02%")
        #expect(SignalScanFormat.share(0.24) == "24%")
        #expect(SignalScanFormat.value(key: "distance_200", -0.282) == "\u{2212}28.2%")
        #expect(SignalScanFormat.value(key: "ppo", -10.4) == "\u{2212}10.4%")
        #expect(SignalScanFormat.value(key: "realized_vol", 1.016) == "102% a year")
        #expect(SignalScanFormat.value(key: "rsi", 23.4) == "23")
        #expect(SignalScanFormat.value(key: "rvol", 3.21) == "3.2×")
        #expect(SignalScanFormat.day("2020-04-06") == "Apr 6, 2020")
        #expect(SignalScanFormat.asOf("2026-12-15") == "As of the close on Dec 15, 2026")
    }
}
