import Foundation
import Testing

@testable import LivermoreKit

/// The device is the reference for the weighted signals; the server computes
/// them too, so its trade monitor can tell when they turn (revamp B3).
///
/// `Fixtures/signal_parity.json` holds real adjusted closes for five stocks
/// and the S&P 500 fund. This test reads them as the app does and checks what
/// `TechnicalRead` makes of them against `Fixtures/signal_parity_expected.json`.
/// The backend's `tests/test_technical_read_parity.py` checks its port
/// against the same expected file. Change the arithmetic here and this test
/// fails until the expected file is rewritten; rewrite it and the backend's
/// fails until the server matches.
///
/// To rewrite the expected file after a deliberate change:
///   REGENERATE_SIGNAL_PARITY=1 swift test --filter SignalParity
@Suite("Signal parity with the server")
struct SignalParityTests {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")

    struct Fixture: Decodable {
        struct Case: Decodable {
            let name: String
            let symbol: String
            let last: Int
        }

        let benchmark: String
        let cases: [Case]
        /// [["2025-05-07", 117.06], …] per symbol, oldest first.
        let closes: [String: [[Value]]]

        enum Value: Decodable {
            case date(String), close(Double)
            init(from decoder: Decoder) throws {
                let one = try decoder.singleValueContainer()
                if let text = try? one.decode(String.self) { self = .date(text) } else { self = .close(try one.decode(Double.self)) }
            }
        }

        func daily(_ symbol: String) -> [DailyClose] {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyy-MM-dd"
            return (closes[symbol] ?? []).compactMap { pair in
                guard pair.count == 2, case .date(let day) = pair[0], case .close(let close) = pair[1],
                      let date = formatter.date(from: day) else { return nil }
                return DailyClose(date: date, close: close)
            }
        }
    }

    struct Expected: Codable, Equatable {
        struct Signal: Codable, Equatable {
            let id: String
            let number: Double
            let lean: String
        }

        struct Horizon: Codable, Equatable {
            let weighted: [String]
            let up: Int
            let down: Int
        }

        struct Case: Codable, Equatable {
            let name: String
            let asOf: String
            let signals: [Signal]
            let short: Horizon
            let long: Horizon
        }

        let cases: [Case]
    }

    static func lean(_ lean: TechnicalSignal.Lean) -> String {
        switch lean {
        case .up: "up"
        case .down: "down"
        case .neutral: "neutral"
        }
    }

    static func computed() throws -> Expected {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("signal_parity.json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: data)
        let market = fixture.daily(fixture.benchmark)
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        return Expected(cases: try fixture.cases.map { item in
            let closes = Array(fixture.daily(item.symbol).suffix(item.last))
            let read = try #require(TechnicalRead(closes: closes, benchmark: market), "\(item.name) gave no read")
            func horizon(_ h: SignalHorizon) -> Expected.Horizon {
                let weighed = read.weighing(h)
                return .init(weighted: weighed.weighted.map(\.id), up: weighed.upCount, down: weighed.downCount)
            }
            return Expected.Case(
                name: item.name, asOf: day.string(from: read.asOf),
                signals: read.allSignals.map { .init(id: $0.id, number: $0.number, lean: lean($0.lean)) },
                short: horizon(.short), long: horizon(.long)
            )
        })
    }

    @Test("the app's reading of the shared prices is the one the server is checked against")
    func matchesTheExpectedFile() throws {
        let computed = try Self.computed()
        let url = Self.fixtures.appendingPathComponent("signal_parity_expected.json")
        if ProcessInfo.processInfo.environment["REGENERATE_SIGNAL_PARITY"] == "1" {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(computed).write(to: url)
        }
        let expected = try JSONDecoder().decode(Expected.self, from: Data(contentsOf: url))
        #expect(expected.cases.map(\.name) == computed.cases.map(\.name))
        for (want, got) in zip(expected.cases, computed.cases) {
            #expect(want.asOf == got.asOf, "\(got.name)")
            #expect(want.signals.map(\.id) == got.signals.map(\.id), "\(got.name)")
            #expect(want.signals.map(\.lean) == got.signals.map(\.lean), "\(got.name)")
            for (a, b) in zip(want.signals, got.signals) {
                #expect(abs(a.number - b.number) <= 1e-9, "\(got.name) \(b.id): \(a.number) vs \(b.number)")
            }
            #expect(want.short == got.short && want.long == got.long, "\(got.name)")
        }
    }

    @Test("the short histories leave out what they cannot support")
    func shortHistories() throws {
        let cases = Dictionary(uniqueKeysWithValues: try Self.computed().cases.map { ($0.name, $0) })
        let hundred = try #require(cases["NVDA, last 100 sessions"])
        #expect(!hundred.signals.map(\.id).contains("trend200"))
        #expect(!hundred.signals.map(\.id).contains("range"))
        #expect(hundred.long.weighted == ["relative"])
        let range = try #require(cases["AMD, last 130 sessions"])
        #expect(range.signals.map(\.id).contains("range"))
        #expect(!range.signals.map(\.id).contains("cross"))
    }
}
