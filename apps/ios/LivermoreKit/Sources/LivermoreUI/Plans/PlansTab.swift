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
            .navigationDestination(for: YourTradingRoute.self) { _ in YourTradingView() }
            .navigationDestination(for: String.self) { CompanyView(symbol: $0) }
            .toolbar { ToolbarItem(placement: .primaryAction) { AccountButton() } }
            .refreshable { await session.plans.refresh() }
            #if DEBUG
            // `-demoYourTrading`: open "Your trading" at launch, for screenshots.
            .onAppear {
                if path.isEmpty, ProcessInfo.processInfo.arguments.contains("-demoYourTrading") {
                    path.append(YourTradingRoute())
                }
            }
            #endif
            .task(id: session.isSignedIn) {
                if session.isSignedIn { await session.plans.refresh() }
            }
        }
    }
}
