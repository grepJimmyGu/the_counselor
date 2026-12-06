import LivermoreKit
import SwiftUI

/// "Trade now" (revamp A3b, plan §3.5, R21): the considered trade as the
/// order to enter at the user's own broker, with the hand-off the options
/// ticket already uses.
///
/// Livermore sends nothing from here: there is no order request, only text
/// to copy and the broker's app to open. Recording "I placed it" is B4.
struct TradeNowView: View {
    @Environment(AppSession.self) private var session
    let ticket: TradeTicket
    let priceNow: Double
    let isLive: Bool
    /// The trade as it would be kept, for "I placed it" (revamp B4).
    var draft: TradeDraft?

    @State private var placing = false
    @State private var placed: TradePlan?

    @State private var copied = false
    /// Said when the broker's app could not be brought forward.
    @State private var openNote: String?

    /// The app of the first linked broker Livermore knows how to open.
    private var brokerApp: BrokerApp? {
        session.brokerageLink.accounts.lazy
            .compactMap { BrokerApp(institution: $0.institutionName, symbol: ticket.symbol) }
            .first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                Text("\(ticket.symbol) \(Fmt.price(priceNow)) \(isLive ? "now" : "at the last close") · \(Date.now.formatted(date: .abbreviated, time: .shortened))")
                    .eyebrowStyle()
                    .padding(.horizontal, 4)
                Card("Your order") {
                    ForEach(ticket.rows) { row in
                        DetailRow(row.label, row.value)
                    }
                    if let note = ticket.entryNote {
                        Notice(text: note, systemImage: "arrow.up.and.down")
                    }
                    if ticket.isEstimate {
                        Notice(text: "The option price is an estimate for the stock's price now, not a quote. Set your limit from the price your broker shows.", systemImage: "function")
                    }
                    #if os(iOS)
                    if let app = brokerApp {
                        Button {
                            UIPasteboard.general.string = ticket.text
                            copied = true
                            open(app)
                        } label: {
                            Label("Copy and open \(app.name)", systemImage: "arrow.up.forward.app")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("trade-open-broker")
                        if let openNote {
                            Text(openNote).font(.footnote).foregroundStyle(.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Button {
                        UIPasteboard.general.string = ticket.text
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy the order", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("trade-copy")
                    #endif
                }
                placedSection
                Text(brokerApp == nil
                     ? "Livermore has not sent anything. Open your broker's app and enter the order there; its order screen shows today's prices."
                     : "Livermore has not sent anything. This is where the app hands you to your broker; its order screen shows today's prices.")
                    .font(.footnote).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            .padding(Metrics.screenPadding)
        }
        .screenBackground()
        .sheet(isPresented: $placing) {
            if let draft {
                NavigationStack { PlacedItForm(mode: .new(draft)) { placed = $0 } }
                    .presentationDetents([.medium])
            }
        }
        .navigationTitle("Take it to your broker")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// After the order is in at the broker: record it, so Plans keeps the
    /// trade in a trade. A trade already watched on these prices is the
    /// one that is entered; no second trade is made.
    @ViewBuilder private var placedSection: some View {
        // Entered already, here or before: say so rather than offer it again.
        if let placed = placed ?? draft.flatMap({ session.plans.saved($0) }).flatMap({ $0.state == .inTrade ? $0 : nil }) {
            NavigationLink {
                TradeDetailView(tradeID: placed.id)
            } label: {
                Label("Saved to Plans: \(placed.stateTitle.lowercased())", systemImage: "checkmark.circle.fill")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("trade-placed-saved")
            if let line = session.plans.sending.line {
                Text(line).font(.footnote).foregroundStyle(.inkSecondary).padding(.horizontal, 4)
            }
        } else if draft != nil {
            Button {
                placing = true
            } label: {
                Label("I placed it", systemImage: "checkmark.seal")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("trade-placed")
        }
    }

    #if os(iOS)
    /// Brings the broker's own app forward. Only its app: if the phone would
    /// open a web page instead, nothing opens and the note says so.
    private func open(_ app: BrokerApp) {
        openNote = nil
        Task {
            let opened = await UIApplication.shared.open(app.url, options: [.universalLinksOnly: true])
            if !opened {
                openNote = "Couldn't open \(app.name) from here. The order is copied; open \(app.name) yourself."
            }
        }
    }
    #endif
}
