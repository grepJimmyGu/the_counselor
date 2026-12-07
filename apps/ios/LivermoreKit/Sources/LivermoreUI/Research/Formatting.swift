import Foundation
import LivermoreKit
import SwiftUI

enum Fmt {
    /// "$5.1T", "$43.8B", "$920M" — the web's `fmtMoney`.
    static func money(_ v: Double?) -> String {
        guard let v else { return "—" }
        let a = abs(v)
        if a >= 1e12 { return String(format: "$%.1fT", v / 1e12) }
        if a >= 1e9 { return String(format: "$%.1fB", v / 1e9) }
        if a >= 1e6 { return String(format: "$%.0fM", v / 1e6) }
        return String(format: "$%.0f", v)
    }

    /// Axis labels: "$12.5K", "$1.2M", "$850".
    static func compactMoney(_ v: Double) -> String {
        let a = abs(v)
        if a >= 1e6 { return String(format: "$%.1fM", v / 1e6) }
        if a >= 1e3 { return String(format: "$%.1fK", v / 1e3) }
        return String(format: "$%.0f", v)
    }

    /// A whole-dollar amount in full: "$25,000".
    static func wholeMoney(_ v: Double) -> String {
        v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }

    /// Chart axis prices: "$352", "$1.2K", "$0.85".
    static func axisPrice(_ v: Double) -> String {
        let a = abs(v)
        if a >= 10_000 { return String(format: "$%.1fK", v / 1e3) }
        if a >= 100 { return String(format: "$%.0f", v) }
        if a >= 10 { return String(format: "$%.1f", v) }
        return String(format: "$%.2f", v)
    }

    /// A difference between two percentages, in points: "+12.3 pts".
    static func points(_ fraction: Double) -> String {
        PercentText.signedPts(fraction, decimals: 1)
    }

    /// A trading day: "Nov 16, 2026".
    ///
    /// Trading dates are parsed as midnight UTC, so they must be printed in
    /// UTC too — in the device's own zone, anyone west of Greenwich sees the
    /// day before.
    /// A trading day's date as an axis or title label: "Nov 19". Trading
    /// days are stored as midnight UTC, so they are formatted in UTC; in the
    /// phone's own zone anyone west of Greenwich would see the day before.
    static func shortTradingDay(_ date: Date) -> String {
        date.formatted(utc(.dateTime.month(.abbreviated).day()))
    }

    static func utc(_ style: Date.FormatStyle) -> Date.FormatStyle {
        var style = style
        style.timeZone = TimeZone(identifier: "UTC")!
        return style
    }

    /// A time of day in the market's own zone: "11:35 AM". The 1D and 1W
    /// charts label their times "ET", so they read the same anywhere.
    static func marketTime(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = TimeZone(identifier: "America/New_York")!
        return date.formatted(style)
    }

    /// A trading day with its weekday: "Wed, Nov 18" (midnight UTC, as above).
    static func weekdayTradingDay(_ date: Date) -> String {
        date.formatted(utc(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
    }

    static func tradingDay(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
        style.timeZone = TimeZone(identifier: "UTC")!
        return date.formatted(style)
    }

    static func price(_ v: Double?) -> String {
        guard let v else { return "—" }
        return v.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    /// A fraction as a percentage: 0.151 → "15.1%".
    /// A figure that rounds to zero prints "0.0%", with no sign (F1, P-b).
    static func percent(_ v: Double?, signed: Bool = false) -> String {
        guard let v else { return "—" }
        return signed ? PercentText.signed(v, decimals: 1) : PercentText.plain(v, decimals: 1)
    }

    /// A fraction as a whole percentage: 0.333 → "33%".
    static func wholePercent(_ v: Double) -> String {
        "\(Int((v * 100).rounded()))%"
    }

    /// A value that is already in percent units: -0.98 → "-0.98%".
    static func percentPoints(_ v: Double?) -> String {
        guard let v else { return "—" }
        return PercentText.signedPoints(v, decimals: 2)
    }

    /// Share counts: whole numbers without a decimal, fractions as typed.
    static func shares(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.4g", v)
    }

    /// A dollar gain or loss: "+$412.50", "-$88.10".
    static func signedMoney(_ v: Double) -> String {
        (v < 0 ? "-" : "+") + abs(v).formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    static func multiple(_ v: Double?) -> String {
        guard let v else { return "—" }
        return String(format: "%.1fx", v)
    }
}
