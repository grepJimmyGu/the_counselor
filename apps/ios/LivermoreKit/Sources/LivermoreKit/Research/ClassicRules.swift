import Foundation
import LivermoreAPI
import Observation
import OpenAPIRuntime

// Slice L5 (phone): "Would a simple rule have beaten holding {S}?" answers
// with every published rule, run over the same stored prices, beside holding
// the stock: the server's rows in its fixed order, losers included, never
// sorted by result, with its count line. There is no "best".

public typealias ClassicRulesView = Components.Schemas.ClassicRulesView
public typealias ClassicRuleRow = Components.Schemas.ClassicRuleRow

public struct ClassicRulesService: Sendable {
    let client: Client

    public init(client: Client) {
        self.client = client
    }

    /// The table for `symbol`. Signed in the server computes it when it has
    /// none for the last close (about a second); signed out it serves a
    /// stored one or says `not_run`.
    /// `period`: one of the ids the server offers ("18m"); nil asks for the
    /// server's default (18 months).
    public func table(_ symbol: String, period: String? = nil) async throws(APIFailure) -> ClassicRulesView {
        // A plain string (an open enum, see refresh_openapi.py): any period
        // the server offers can be asked for, even one this build has not seen.
        let output = try await APIFailure.perform {
            try await client.classicRulesApiClassicRulesPost(body: .json(.init(period: period, symbol: symbol)))
        }
        switch output {
        case .ok(let ok):
            guard case .json(let body) = ok.body else { throw .server(status: 200) }
            return body
        case .unprocessableContent:
            throw .rejected("That isn't a ticker symbol Livermore can look up.")
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }
}

/// The tables read this app session. A ready one is kept for its close (the
/// server keeps it until the next); anything else is asked again next time.
@MainActor
@Observable
public final class ClassicRulesStore {
    @ObservationIgnored private var kept: [String: ClassicRulesView] = [:]
    private let service: ClassicRulesService

    init(service: ClassicRulesService) {
        self.service = service
    }

    /// The table for `symbol` over `period` (nil: the server's default). A
    /// ready table is kept per stock and period.
    public func table(_ symbol: String, period: String? = nil) async throws(APIFailure) -> ClassicRulesView {
        let key = "\(symbol.uppercased())|\(period ?? "")"
        if let view = kept[key] { return view }
        let view = try await service.table(symbol.uppercased(), period: period)
        if view.status == .ready { kept[key] = view }
        return view
    }

    public func reset() { kept = [:] }
}

public enum ClassicRulesText {
    private static let us = Locale(identifier: "en_US")

    /// The period's id and label as the table was run ("18m", "18 months"),
    /// and the periods the server offers, in its order.
    /// A table from a server before M2a carries no period: those tables ran
    /// ten years, so it is "10y", and the rule test it opens says so.
    public static func periodID(_ view: ClassicRulesView) -> String? { view.period ?? "10y" }

    public static func offered(_ view: ClassicRulesView) -> [(id: String, label: String)] {
        (view.periods ?? []).map { ($0.id, $0.label) }
    }

    /// "Starting with $10,000 in each." The period itself is in the server's
    /// count line, so it is not said twice.
    public static func starting(_ view: ClassicRulesView) -> String {
        "Starting with \(OptionText.dollars(view.startingValue ?? 10_000)) in each."
    }

    /// The table's first and last days, for the rule test a row opens, so it
    /// runs over the same days as the row (midnight UTC, as the rule test's
    /// own period is).
    public static func period(_ view: ClassicRulesView) -> ClosedRange<Date>? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        guard let a = view.firstDate.flatMap({ f.date(from: String($0.prefix(10))) }),
              let b = view.lastDate.flatMap({ f.date(from: String($0.prefix(10))) }), a <= b else { return nil }
        return a...b
    }

    /// "Costs: 5 basis points a trade, and 5 of slippage." Nil when unknown.
    public static func costs(_ view: ClassicRulesView) -> String? {
        guard let cost = view.transactionCostBps else { return nil }
        var line = "Costs: \(bps(cost)) basis points a trade"
        if let slip = view.slippageBps { line += ", and \(bps(slip)) of slippage" }
        return line + ". Taxes are not counted. A past result says nothing about what happens next."
    }

    /// "$23,410 · holding: $41,200". Nil for a rule with no trade in the
    /// period: its value is the cash, and the row says "No trade in this period."
    public static func ending(_ row: ClassicRuleRow) -> String? {
        guard row.noTrade != true, let value = row.endingValue, let held = row.heldEndingValue else { return nil }
        return "\(OptionText.dollars(value)) · holding: \(OptionText.dollars(held))"
    }

    /// "−34% · holding: −66%"
    public static func fall(_ row: ClassicRuleRow) -> String? {
        guard let fall = row.largestFall, let held = row.heldLargestFall else { return nil }
        return "\(percent(fall)) · holding: \(percent(held))"
    }

    /// "18 trades · in the stock 62% of days"
    public static func activity(_ row: ClassicRuleRow) -> String? {
        var parts: [String] = []
        if let trades = row.trades { parts.append(trades == 1 ? "1 trade" : "\(trades) trades") }
        if let share = row.shareOfDaysInStock { parts.append("in the stock \(PercentText.plain(share, decimals: 0)) of days") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Ended above holding" / "below" / "level with": the server's word, not a ranking.
    public static func against(_ row: ClassicRuleRow) -> String? {
        switch row.againstHolding {
        case .above: "Ended above holding"
        case .below: "Ended below holding"
        case .level: "Ended level with holding"
        case nil: nil
        }
    }

    /// A negative fraction as "−34%".
    static func percent(_ fraction: Double) -> String {
        "−" + PercentText.plain(abs(fraction), decimals: 0)
    }

    static func bps(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    static func day(_ iso: String) -> String? {
        MoveWording.day(iso).map { $0.formatted(.dateTime.month(.abbreviated).day().year().locale(us)) }
    }

    /// The rule-test screen's rule for a row that names one of its four
    /// templates, with the row's own numbers. Nil for a rule the screen
    /// cannot run (the three built from indicator primitives).
    public static func ruleTest(_ row: ClassicRuleRow) -> RuleTest.Rule? {
        guard let template = row.ruleTest.template,
              let kind = RuleTest.Kind.allCases.first(where: { $0.templateID == template }) else { return nil }
        var rule = RuleTest.Rule.standard(kind)
        let params = row.ruleTest.rules.first?.additionalProperties.value ?? [:]
        func int(_ key: String) -> Int? {
            switch params[key] {
            case let v as Int: v
            case let v as Double: Int(v)
            default: nil
            }
        }
        switch kind {
        case .aboveAverage: if let n = int("lookback_days") { rule.first = n }
        case .averageCross:
            if let f = int("fast_window") { rule.first = f }
            if let s = int("slow_window") { rule.second = s }
        case .rsi, .breakout: break
        }
        return rule
    }
}
