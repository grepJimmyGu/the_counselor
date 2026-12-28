import LivermoreKit
import SwiftUI

/// "This stock and you" (Slice K5b): what the signed-in user holds of this
/// stock, at what cost, the prices they set, and their record with it. Facts
/// only, each with its source and date. Absent unless the stock is held or in
/// the record. It has no share action, and its figures are never logged.
struct YourPositionCard: View {
    let position: YourPosition
    /// The price now: the live quote, else the broker's last price.
    let now: HoldingPriceNow?

    /// Whether the company page reads the record (`/api/mirror/timing`)
    /// itself, once per app session through the store "Your trading" uses.
    /// Off: the record shows only once "Your trading" has read it.
    static let loadsRecord = true

    var body: some View {
        Card {
            Text("You and \(position.symbol)").eyebrowStyle()
            ForEach(Array(position.held.enumerated()), id: \.offset) { index, held in
                WordFlowText(YourPositionText.held(held))
                    .font(index == 0 ? .title3.weight(.semibold) : .body.weight(.semibold))
                    .accessibilityIdentifier("your-position-held")
            }
            if let cost = YourPositionText.cost(position, now: now) {
                WordFlowText(cost).font(.subheadline)
                    .accessibilityIdentifier("your-position-cost")
            }
            ForEach(Array(position.plans.enumerated()), id: \.element.id) { index, trade in
                // A divider only below something: never under the heading.
                if index > 0 || !position.held.isEmpty { Divider() }
                NavigationLink { TradeDetailView(tradeID: trade.id) } label: {
                    linkRow {
                        WordFlowText(YourPositionText.plan(trade)).font(.subheadline.weight(.medium))
                        ForEach(YourPositionText.levels(trade, price: now?.price), id: \.self) { line in
                            WordFlowText(line).font(.footnote).foregroundStyle(.inkSecondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens your plan.")
                .accessibilityIdentifier("your-position-plan")
            }
            let record = YourPositionText.record(position)
            if !record.isEmpty {
                if !position.held.isEmpty || !position.plans.isEmpty { Divider() }
                NavigationLink { YourTradingView() } label: {
                    linkRow {
                        Text("Your record with \(position.symbol)").font(.caption.weight(.semibold)).foregroundStyle(.inkSecondary)
                        ForEach(record, id: \.self) { line in
                            WordFlowText(line).font(.subheadline)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Your trading.")
                .accessibilityIdentifier("your-position-record")
            }
            ForEach(YourPositionText.source(position), id: \.self) { line in
                Text(line).font(.caption).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("your-position")
    }

    /// A tappable group: its lines, and a chevron.
    private func linkRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) { content() }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold)).foregroundStyle(.inkSecondary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}
