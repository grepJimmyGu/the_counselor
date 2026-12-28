import LivermoreKit
import SwiftUI

/// Plans as its own tab (revamp C3): "Your trading" (G1), then "Needs you",
/// then every trade.
struct PlansTab: View {
    @Environment(AppSession.self) private var session
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Group {
                    if session.isDemo { SampleDataNotice() }
                    // Your trading (revamp G1): reads nothing until opened (R54).
                    Section { YourTradingRow() }
                    if session.isSignedIn {
                        PlansSection(standalone: true)
                        // K3b: under the real trades, never among them.
                        PaperBotsSection()
                    } else {
                        Section {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Trades you watch or place appear here.", systemImage: "binoculars")
                                Text("Sign in with the button at the top right to keep them.")
                            }
                            .font(.subheadline).foregroundStyle(.inkSecondary)
                            .accessibilityIdentifier("plans-signed-out")
                        }
                    }
                }
                // Every card on the app's own surface (F4; finishes K12).
                .listRowBackground(Color.surface)
            }
            .screenBackground()
            .navigationTitle("Plans")
            .navigationDestination(for: PlanRoute.self) { TradeDetailView(tradeID: $0.id) }
            .navigationDestination(for: PaperBotRoute.self) { PaperBotView(id: $0.id) }
            .navigationDestination(for: YourTradingRoute.self) { _ in YourTradingView() }
            .navigationDestination(for: UncoveredHoldingsRoute.self) { _ in UncoveredHoldingsView() }
            .navigationDestination(for: HoldingRoute.self) { HoldingPricesView(symbol: $0.symbol) }
            .navigationDestination(for: String.self) { CompanyView(symbol: $0) }
            .navigationDestination(for: RuleTestRoute.self) { RuleTestView(symbol: $0.symbol, historyStart: $0.historyStart) }
            .toolbar { ToolbarItem(placement: .primaryAction) { AccountButton() } }
            .refreshable {
                async let plans: Void = session.plans.refresh()
                async let bots: Void = session.paperBots.refresh()
                _ = await (plans, bots)
            }
            #if DEBUG
            // `-demoYourTrading`: open "Your trading" at launch, for screenshots.
            .onAppear {
                let args = ProcessInfo.processInfo.arguments
                // `-demoRuleTestOpen` (K2): NVDA's page, then "Test a rule".
                if path.isEmpty, args.contains("-demoRuleTestOpen") {
                    path.append("NVDA")
                    // `-demoRuleTestYoung`: as if its prices began four months ago.
                    let young = args.contains("-demoRuleTestYoung") ? Date().addingTimeInterval(-120 * 86_400) : nil
                    path.append(RuleTestRoute(symbol: "NVDA", historyStart: young))
                }
                // `-demoPaperBot <id>` (K3b): that sample bot's page, for screenshots.
                if path.isEmpty, let index = args.firstIndex(of: "-demoPaperBot"), index + 1 < args.count {
                    path.append(PaperBotRoute(id: args[index + 1]))
                }
                // `-demoCompany <SYMBOL>` (K4): that company's page.
                if path.isEmpty, let index = args.firstIndex(of: "-demoCompany"), index + 1 < args.count {
                    path.append(args[index + 1].uppercased())
                }
                if path.isEmpty, args.contains("-demoYourTrading") {
                    path.append(YourTradingRoute())
                    // `-demoHoldings` (H3b): on to the holdings with no kept
                    // trade; `-demoHolding <SYMBOL>`: on to that holding.
                    if args.contains("-demoHoldings") { path.append(UncoveredHoldingsRoute()) }
                    if let index = args.firstIndex(of: "-demoHolding"), index + 1 < args.count {
                        path.append(HoldingRoute(symbol: args[index + 1].uppercased()))
                    }
                }
            }
            #endif
            .task(id: session.isSignedIn) {
                if session.isSignedIn {
                    async let plans: Void = session.plans.refresh()
                    async let bots: Void = session.paperBots.refresh()
                    _ = await (plans, bots)
                }
            }
        }
    }
}
