import LivermoreKit
import SwiftUI

/// Plans as its own tab (revamp C3): "Needs you" on top, then every trade.
struct PlansTab: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if session.isDemo { SampleDataNotice() }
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
            .navigationDestination(for: String.self) { CompanyView(symbol: $0) }
            .toolbar { ToolbarItem(placement: .primaryAction) { AccountButton() } }
            .refreshable { await session.plans.refresh() }
            .task(id: session.isSignedIn) {
                if session.isSignedIn { await session.plans.refresh() }
            }
        }
    }
}
