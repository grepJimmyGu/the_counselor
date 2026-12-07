import Foundation
import Testing

@testable import LivermoreKit

// Slice F1c (R45): a sector row whose own date is earlier than the footer's
// carries that date; a row in step with it shows nothing extra.

private func sectors(_ dates: [String: String?]) throws -> [TodaySector] {
    let rows = dates.sorted { $0.key < $1.key }.map { etf, asOf -> [String: Any] in
        var row: [String: Any] = ["etf": etf, "name": etf, "sector": etf, "weeks": [], "return_5d": 0.053]
        if let asOf { row["as_of"] = asOf }
        return row
    }
    return try JSONDecoder().decode([TodaySector].self, from: JSONSerialization.data(withJSONObject: rows))
}

@Suite struct SectorFreshnessTests {
    @Test func allOnOneDateShowNoMarker() throws {
        let all = try sectors(["XLE": "2026-12-04", "XLK": "2026-12-04", "XLF": "2026-12-04"])
        #expect(SectorFreshness.newest(all) == "2026-12-04")
        #expect(all.allSatisfy { SectorFreshness.behind($0, among: all) == nil })
    }

    @Test func oneOlderSectorCarriesItsOwnDateAndOnlyThatOne() throws {
        let all = try sectors(["XLE": "2026-12-02", "XLK": "2026-12-04", "XLF": "2026-12-04"])
        let marked = all.compactMap { s in SectorFreshness.behind(s, among: all).map { (s.etf, $0) } }
        #expect(marked.count == 1)
        #expect(marked.first?.0 == "XLE")
        #expect(marked.first?.1 == "2026-12-02")
        #expect(SectorFreshness.marker("2026-12-02") == "to Dec 2")
        #expect(SectorFreshness.spoken("2026-12-02") == "to December 2")
    }

    @Test func aSectorWithNoDateShowsNoMarkerAndDoesNotSetTheNewest() throws {
        let all = try sectors(["XLE": nil, "XLK": "2026-12-04", "XLF": "2026-12-03"])
        let none = all.first { $0.etf == "XLE" }!
        #expect(SectorFreshness.behind(none, among: all) == nil)
        // The newest date comes from the sectors that have one.
        #expect(SectorFreshness.newest(all) == "2026-12-04")
        #expect(SectorFreshness.behind(all.first { $0.etf == "XLF" }!, among: all) == "2026-12-03")
    }

    @Test func noDatesAtAllIsQuiet() throws {
        let all = try sectors(["XLE": nil, "XLK": nil])
        #expect(SectorFreshness.newest(all) == nil)
        #expect(all.allSatisfy { SectorFreshness.behind($0, among: all) == nil })
    }

    @Test func aTimestampCountsByItsDay() throws {
        let all = try sectors(["XLE": "2026-12-04T16:00:00", "XLK": "2026-12-04"])
        #expect(all.allSatisfy { SectorFreshness.behind($0, among: all) == nil })
    }
}
