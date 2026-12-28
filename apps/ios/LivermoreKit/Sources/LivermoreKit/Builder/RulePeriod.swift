import Foundation

/// The periods a rule is tested over (Slice M2b; Jimmy, 2026-12-28: ten years
/// of a stock price is mostly a rise, so look at the recent past first). The
/// classic-rules table shows the periods its server offers; the rule test,
/// which has no such list, uses these, mirroring the server's
/// (`services/classic_rules.PERIODS`): same ids, labels and months, and the
/// same default, 18 months.
public struct RulePeriod: Hashable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let months: Int

    public static let all: [RulePeriod] = [
        RulePeriod(id: "6m", label: "6 months", months: 6),
        RulePeriod(id: "1y", label: "1 year", months: 12),
        RulePeriod(id: "18m", label: "18 months", months: 18),
        RulePeriod(id: "3y", label: "3 years", months: 36),
        RulePeriod(id: "5y", label: "5 years", months: 60),
        RulePeriod(id: "10y", label: "10 years", months: 120),
    ]

    public static let standardID = "18m"
    public static var standard: RulePeriod { all.first { $0.id == standardID }! }

    public static func with(id: String?) -> RulePeriod? {
        all.first { $0.id == id }
    }
}
