import Foundation
import LivermoreAPI

/// The backend's reading of the linked accounts' value (revamp A2):
/// `GET /api/snaptrade/account-value`.
public typealias AccountValueReading = Components.Schemas.AccountValueView

/// What a trade on the trade screen is sized against.
///
/// Three cases, and the screen shows each differently: no broker linked
/// (no size, a line to link one); linked with a total (size, with the date it
/// is from and any note); linked with no usable total (no size, and the note
/// or the failure saying why). Sizing is never done against a zero.
public enum TradeSizing: Equatable, Sendable {
    case notLinked
    case sized(SizingAccount)
    case unsized(reason: String)

    /// `failed` is set when the link loaded but its value could not be read.
    public init(isLinked: Bool, reading: AccountValueReading?, failed: Bool) {
        guard isLinked else { self = .notLinked; return }
        if let reading, reading.linked == false {
            self = .notLinked
            return
        }
        if let reading, let total = reading.total, total > 0 {
            self = .sized(SizingAccount(
                total: total, currency: reading.currency,
                asOf: reading.asOf.flatMap(SizingAccount.date(from:)), note: reading.note
            ))
            return
        }
        if let reading {
            self = .unsized(reason: reading.note ?? "Your broker gave no account value, so the trade can't be sized.")
        } else if failed {
            self = .unsized(reason: "Couldn't read your account value, so the trade can't be sized.")
        } else {
            // Still loading: no size rather than a guess.
            self = .unsized(reason: "Reading your account value…")
        }
    }

    public var account: SizingAccount? {
        if case .sized(let account) = self { return account }
        return nil
    }
}

/// The total a trade is sized against, and what the user should see beside it.
public struct SizingAccount: Equatable, Sendable {
    public let total: Double
    /// "USD". Nil only if the broker sent none.
    public let currency: String?
    /// The stalest account sync behind the total.
    public let asOf: Date?
    /// Set when the total leaves something out ("1 account had no value from
    /// the broker."). Shown beside the size, not only when there is none.
    public let note: String?

    public init(total: Double, currency: String?, asOf: Date?, note: String?) {
        self.total = total
        self.currency = currency
        self.asOf = asOf
        self.note = note
    }

    /// An ISO 8601 time as the backend sends it: with or without fractional
    /// seconds (Python sends six digits), `Z` or an offset.
    static func date(from text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        // Fractional seconds: keep three digits, which the formatter reads.
        let pattern = #"\.(\d{1,3})\d*"#
        let trimmed = text.replacingOccurrences(of: pattern, with: ".$1", options: .regularExpression)
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: trimmed)
    }
}
