import LivermoreKit
import SwiftUI

/// The user's brokerage link: connect one, see the accounts and what they
/// hold.
struct BrokerageView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.openURL) private var openURL

    @State private var browser: BrowserDestination?
    @State private var isOpeningLink = false
    @State private var linkFailure: APIFailure?

    private var link: BrokerageLink { session.brokerageLink }

    var body: some View {
        List {
            Group {
                if session.isDemo { SampleDataNotice() }

                if let status = link.status {
                    if !status.configured {
                        Section {
                            Label("Brokerage links aren't available right now.", systemImage: "wrench.and.screwdriver")
                                .foregroundStyle(.inkSecondary)
                        }
                    } else if !status.isLinked {
                        connectSection(isFirst: true)
                    } else {
                        linkedSections(status)
                        connectSection(isFirst: false)
                    }
                } else if let failure = link.failure {
                    Section {
                        Text(failure.message).foregroundStyle(.inkSecondary)
                        Button("Try again") { Task { await link.refresh() } }
                    }
                } else {
                    Section { HStack { ProgressView(); Text("Checking your brokerage link…").foregroundStyle(.inkSecondary) } }
                }
            }
            // Every card on the app's own surface (F4; finishes K12).
            .listRowBackground(Color.surface)
        }
        .screenBackground()
        .navigationTitle("Brokerage")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $browser, onDismiss: { Task { await link.refresh() } }) { destination in
            SafariSheet(url: destination.url).ignoresSafeArea()
        }
        #endif
        .refreshable { await link.refresh() }
        .task { await link.refresh() }
    }

    private func connectSection(isFirst: Bool) -> some View {
        Section {
            Button(action: startLink) {
                HStack {
                    Label(isFirst ? "Link a brokerage" : "Link another brokerage", systemImage: "link")
                    Spacer()
                    if isOpeningLink { ProgressView() }
                }
            }
            .disabled(isOpeningLink)
            .accessibilityIdentifier("link-brokerage")
        } header: {
            Group {
                if isFirst { Text("Connect your own broker") }
            }
            .sectionByline() // F4: a section header is a byline
        } footer: {
            Group {
                VStack(alignment: .leading, spacing: 6) {
                    if let linkFailure { Text(linkFailure.message).foregroundStyle(.loss) }
                    if isFirst {
                        Text("You sign in on your broker's own page, through SnapTrade — Robinhood, Charles Schwab and the other brokers it supports. Livermore never sees your brokerage password and cannot withdraw or move money.")
                        Text("Once linked, Livermore can show what you hold and size a trade against your account. It places no orders.")
                    } else {
                        Text("When you finish on your broker's page, tap Done to come back here.")
                    }
                }
            }
            .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
        }
    }

    @ViewBuilder
    private func linkedSections(_ status: BrokerageStatus) -> some View {
        Section {
            ForEach(link.accounts, id: \.id) { account in
                Label(account.displayName, systemImage: "building.columns")
            }
        } header: {
            Group {
                Text(link.accounts.count == 1 ? "Linked account" : "Linked accounts")
            }
            .sectionByline() // F4: a section header is a byline
        } footer: {
            Group {
                VStack(alignment: .leading, spacing: 4) {
                    if let loaded = link.loadedAt {
                        // When this was read, in plain view next to the numbers.
                        Text("READ FROM YOUR BROKER \(loaded.formatted(date: .abbreviated, time: .shortened).uppercased())")
                            .font(.caption2.weight(.semibold)).tracking(0.6)
                    }
                    if let failure = link.failure { Text(failure.message).foregroundStyle(.caution) }
                }
            }
            .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
        }

        let invested = link.holdings.filter { $0.cashEquivalent != true }
        let cash = link.holdings.filter { $0.cashEquivalent == true }
        if !invested.isEmpty {
            Section {
                HoldingsSummary(holdings: invested, cash: cash, quotes: session.quotes.quotes)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }
        Section {
            if invested.isEmpty {
                Text("No stock or fund holdings in the linked accounts.").foregroundStyle(.inkSecondary)
            }
            ForEach(Array(invested.enumerated()), id: \.offset) { _, holding in
                HoldingRow(holding: holding, quote: session.quotes.quotes[holding.symbol.uppercased()])
            }
            if !invested.isEmpty { QuoteFreshnessLabel() }
        } header: {
            Text("Holdings").sectionByline() // F4
        }
        .liveQuotes(invested.map(\.symbol))

        if !cash.isEmpty {
            Section {
                ForEach(Array(cash.enumerated()), id: \.offset) { _, holding in
                    LabeledContent(holding.symbol, value: Fmt.price(holding.marketValue ?? holding.units))
                }
            } header: {
                Group {
                    Text("Cash and sweep funds")
                }
                .sectionByline() // F4: a section header is a byline
            } footer: {
                Group {
                    Text("Your broker classifies these as cash. They are your money, not positions you chose.")
                }
                .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
            }
        }
    }

    private func startLink() {
        isOpeningLink = true
        linkFailure = nil
        Task {
            do throws(APIFailure) {
                let url = try await session.brokerage.connectionURL()
                #if os(iOS)
                browser = BrowserDestination(url: url)
                #else
                openURL(url)
                #endif
            } catch {
                if error == .notSignedIn { session.signOut() }
                linkFailure = error
            }
            isOpeningLink = false
        }
    }
}

/// The linked accounts in one figure: what the holdings are worth now.
private struct HoldingsSummary: View {
    let holdings: [BrokerHolding]
    let cash: [BrokerHolding]
    let quotes: [String: LiveQuote]

    var body: some View {
        var value = 0.0
        var cost = 0.0
        var hasCost = false
        for holding in holdings {
            let price = quotes[holding.symbol.uppercased()]?.price ?? holding.lastPrice ?? 0
            value += price * holding.units
            if let basis = holding.averagePurchasePrice {
                cost += basis * holding.units
                hasCost = true
            } else {
                cost += price * holding.units
            }
        }
        let cashValue = cash.reduce(0) { $0 + ($1.marketValue ?? $1.units) }
        let profit = value - cost

        return Card {
            Text("Holdings at your broker").eyebrowStyle()
            Text(Fmt.price(value)).heroFont().contentTransition(.numericText(value: value))
            if hasCost {
                HStack(spacing: 8) {
                    ChangePill(fraction: cost > 0 ? profit / cost : nil)
                    Text("\(Fmt.signedMoney(profit)) against cost")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(profit.changeColor)
                }
            }
            HStack(spacing: 8) {
                StatTile(label: "Positions", value: "\(holdings.count)")
                StatTile(label: "Cash", value: Fmt.price(cashValue))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One holding as the broker reports it, revalued on the live quote.
struct HoldingRow: View {
    let holding: BrokerHolding
    let quote: LiveQuote?

    private var price: Double? { quote?.price ?? holding.lastPrice }

    /// Gain on the live quote when there is a cost basis; otherwise the
    /// broker's own figure.
    private var openProfit: Double? {
        if let price, let cost = holding.averagePurchasePrice { return (price - cost) * holding.units }
        return holding.openPnl
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(holding.symbol).font(.headline.monospaced())
                Text("\(Fmt.shares(holding.units)) shares" + (holding.averagePurchasePrice.map { " · cost \(Fmt.price($0))" } ?? ""))
                    .font(.caption).foregroundStyle(.inkSecondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let price {
                    Text(Fmt.price(price * holding.units)).font(.subheadline.monospacedDigit())
                }
                if let openProfit {
                    Text(Fmt.signedMoney(openProfit)).font(.caption.monospacedDigit()).foregroundStyle(openProfit.changeColor)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
