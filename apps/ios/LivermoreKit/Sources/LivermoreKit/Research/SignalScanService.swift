import Foundation
import LivermoreAPI
import OpenAPIRuntime

public typealias SignalScan = Components.Schemas.SignalScanResponse
public typealias SignalReading = Components.Schemas.SignalScanReading
public typealias SignalRun = Components.Schemas.SignalScanRun
public typealias SignalFollowed = Components.Schemas.SignalScanFollowed

extension ResearchService {
    /// What is unusual about a stock's trend and indicators at its last
    /// stored close, against its own history (Slice K4). The backend reads
    /// stored prices only, so this is quick and never fetches.
    public func signalScan(_ symbol: String) async throws(ResearchError) -> SignalScan {
        let output = try await APIFailure.perform {
            try await client.getSignalScanApiCompanySymbolSignalScanGet(path: .init(symbol: symbol))
        }
        switch output {
        case .ok(let ok):
            guard case .json(let scan) = ok.body else { throw .server(status: 200) }
            return scan
        case .unprocessableContent:
            throw .server(status: 422)
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }
}

/// Figures in the scan, written the way the rest of the app writes them:
/// one minus sign (−), dates as "Dec 15, 2026".
public enum SignalScanFormat {
    private static let minus = "\u{2212}"

    /// "Dec 15, 2026" from the backend's "2026-12-15".
    public static func day(_ iso: String) -> String {
        let reader = DateFormatter()
        reader.calendar = Calendar(identifier: .gregorian)
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.timeZone = TimeZone(identifier: "UTC")
        reader.dateFormat = "yyyy-MM-dd"
        guard let date = reader.date(from: String(iso.prefix(10))) else { return iso }
        let writer = DateFormatter()
        writer.calendar = reader.calendar
        writer.locale = reader.locale
        writer.timeZone = reader.timeZone
        writer.dateFormat = "MMM d, yyyy"
        return writer.string(from: date)
    }

    /// "4.3%" for a share of days; "0.02%" when it is that small.
    public static func share(_ fraction: Double) -> String {
        let pct = fraction * 100
        if pct >= 10 { return String(format: "%.0f%%", pct) }
        if pct >= 0.1 { return String(format: "%.1f%%", pct) }
        return String(format: "%.2f%%", pct)
    }

    /// "+2.6%" / "−4.1%" for a change; "—" when not yet known.
    public static func change(_ fraction: Double?) -> String {
        guard let fraction else { return "—" }
        let text = String(format: "%.1f%%", abs(fraction) * 100)
        return (fraction < 0 ? minus : "+") + text
    }

    /// A close, in dollars.
    public static func close(_ value: Double) -> String {
        String(format: "$%.2f", value)
    }

    /// An indicator's value in its own unit, for its record.
    public static func value(key: String, _ value: Double) -> String {
        let signed: (Double, Int) -> String = { v, places in
            let text = String(format: "%.\(places)f%%", abs(v))
            return (v < 0 ? minus : v > 0 ? "+" : "") + text
        }
        switch key {
        // Fractions of the price.
        case "distance_200", "distance_50", "tsmom": return signed(value * 100, 1)
        case "bb_bandwidth": return String(format: "%.1f%%", value * 100)
        case "realized_vol": return String(format: "%.0f%% a year", value * 100)
        // Already in percent.
        case "roc", "ppo", "distance_52w_high", "distance_52w_low": return signed(value, 1)
        case "natr": return String(format: "%.1f%%", value)
        case "rvol": return String(format: "%.1f×", value)
        case "rsi", "mfi", "adx": return String(format: "%.0f", value)
        default: return String(format: "%.2f", value).replacingOccurrences(of: "-", with: minus)
        }
    }

    /// "Last unusual at the close on Dec 23, 2026."
    public static func lastUnusual(_ iso: String) -> String {
        "Last unusual at the close on \(day(iso))."
    }

    /// "As of the close on Dec 15, 2026"
    public static func asOf(_ iso: String) -> String {
        "As of the close on \(day(iso))"
    }
}

extension Components.Schemas.SignalScanReading {
    /// "10 earlier runs", "1 earlier run", "no earlier run".
    public var runsText: String {
        switch earlierRuns {
        case 0: return "no earlier run"
        case 1: return "1 earlier run"
        default: return "\(earlierRuns) earlier runs"
        }
    }

    /// Which way the days are counted, in the server's words: against the
    /// indicator's own median, so with no sign assumed. "at or below this"
    /// for a reading on its low side (which can still be "above its average").
    public var counted: String {
        side == "high" ? "at or above this" : "at or below this"
    }

    /// Whether VoiceOver and the detail screen can compare what followed:
    /// the backend withholds that judgement below five earlier runs.
    public var canCompare: Bool {
        !(tooFewCases ?? false) && followed != nil && baseline != nil
    }
}

extension Components.Schemas.SignalScanResponse {
    /// The card has something to say: unusual readings, the plain line, or
    /// the two distances. A stock without enough history says why instead.
    public var isEmpty: Bool {
        (items ?? []).isEmpty && nothingUnusual == nil && (always ?? []).isEmpty && message == nil
    }
}
