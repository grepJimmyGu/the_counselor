import Foundation

/// A considered trade written out as the order to enter at the user's own
/// broker (revamp plan §3.5, R21). Livermore sends nothing; this is text.
///
/// The order type follows where the entry sits against the price, the same
/// way the replay fills it: at the price now, a limit about there; below it,
/// a limit that waits for the price to come down; above it, a stop order that
/// fills when the price rises to it (for a put, the mirror image).
public struct TradeTicket: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public let label: String
        public let value: String
        public var id: String { label }
    }

    public let symbol: String
    public let rows: [Row]
    /// A sentence on how the entry order behaves, or nil for one at the price.
    public let entryNote: String?
    public let isEstimate: Bool

    /// Nil when the trade cannot be entered as it stands: prices in the wrong
    /// order, an option not yet priced, or no contract within the budget.
    public init?(idea: TradeIdea, symbol: String, priceNow: Double, account: Double?, option: TradeOption?) {
        guard let payoff = TradePayoff(idea: idea, account: account, option: option),
              payoff.contractOverBudget == nil
        else { return nil }
        self.symbol = symbol
        let ticker = symbol.uppercased()

        if idea.instrument.isOption, let option {
            let kind = option.kind == .call ? "call" : "put"
            let contract = "\(ticker) \(OptionText.strike(option.strike)) \(kind), \(OptionText.shortDay(option.expiration))"
            var rows: [Row] = []
            if case .contracts(let count) = payoff.size {
                rows.append(Row(label: "Buy", value: "\(count) × \(contract)"))
                rows.append(Row(label: "Limit, about", value: "\(Self.price(option.premium)) a share"))
                rows.append(Row(label: "Most you can lose", value: Self.whole(payoff.lose)))
            } else {
                rows.append(Row(label: "Buy", value: contract))
                rows.append(Row(label: "Limit, about", value: "\(Self.price(option.premium)) a share"))
                rows.append(Row(label: "Most you can lose", value: "\(Self.whole(option.contractCost)) a contract"))
            }
            rows.append(Row(label: "Sell it if \(ticker) reaches", value: Self.price(idea.giveUp)))
            rows.append(Row(label: "Target for \(ticker)", value: Self.price(idea.target)))
            self.rows = rows
            entryNote = nil
            isEstimate = option.isEstimate
            return
        }

        let gap = priceNow > 0 ? idea.entry / priceNow - 1 : 0
        let order: Row
        if abs(gap) < 0.0005 {
            order = Row(label: "Limit, about", value: Self.price(idea.entry))
            entryNote = nil
        } else if gap < 0 {
            order = Row(label: "Limit at", value: Self.price(idea.entry))
            entryNote = "Your entry is below the price now: a limit order waits for the price to come down to it."
        } else {
            order = Row(label: "Stop order at", value: Self.price(idea.entry))
            entryNote = "Your entry is above the price now: a buy stop order fills only once the price rises to it. A limit there would fill at once."
        }
        var rows: [Row] = []
        if case .shares(let count) = payoff.size {
            rows.append(Row(label: "Buy", value: "\(count) \(ticker)"))
        } else {
            rows.append(Row(label: "Buy", value: ticker))
        }
        rows.append(order)
        rows.append(Row(label: "Then set a stop at", value: Self.price(idea.giveUp)))
        rows.append(Row(label: "Target", value: Self.price(idea.target)))
        if case .shares = payoff.size {
            rows.append(Row(label: "At risk", value: Self.whole(payoff.lose)))
        } else {
            rows.append(Row(label: "At risk", value: "\(Self.price(idea.riskPerShare)) a share"))
        }
        self.rows = rows
        isEstimate = false
    }

    /// The order as plain text, for the clipboard.
    public var text: String {
        rows.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
    }

    static func price(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    static func whole(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }
}
