import LivermoreKit
import Observation
import SwiftUI

/// The two tabs (revamp C3): Today and Plans. Account opens from a button at
/// the top right of both.
enum AppTab: Hashable {
    case today, plans
}

/// Which tab is showing. Shared so that one screen can send the user to
/// another tab, as "Watching" on the trade screen does for Plans.
@MainActor
@Observable
final class TabRouter {
    var tab: AppTab = .today
}

/// The app's two areas. The Strategies, Agent and Actions tabs and the
/// Account tab of before C3 are gone; Account is a sheet from either tab.
struct MainTabView: View {
    @Environment(AppSession.self) private var session
    @State private var router = TabRouter()

    var body: some View {
        TabView(selection: $router.tab) {
            ResearchView()
                .tabItem { Label("Today", systemImage: "sun.max") }
                .tag(AppTab.today)

            PlansTab()
                .tabItem { Label("Plans", systemImage: "binoculars") }
                // Trades with a reminder the user has not read.
                .badge(session.plans.waitingCount)
                .tag(AppTab.plans)
        }
        .environment(router)
        #if DEBUG
        // `-demoPlans` / `-demoYourTrading`: start on Plans, for screenshots.
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-demoPlans") || args.contains("-demoYourTrading") || args.contains("-demoRuleTestOpen")
                || args.contains("-demoCompany") || args.contains("-demoPaperBot") {
                router.tab = .plans
            }
        }
        #endif
        // What the two tabs and Account need, before either is opened: the
        // trades (Plans' badge) and whether the agent is on (Account's row).
        .task(id: session.isSignedIn) {
            if session.isSignedIn {
                await session.plans.refresh()
                await session.agent.loadProfile()
            }
        }
    }
}

/// The person button at the top right of both tabs: the name's initial when
/// signed in, a plain person when not. Opens Account, or Sign in.
struct AccountButton: View {
    @Environment(AppSession.self) private var session
    @State private var open = false

    private var initial: String? {
        guard case .signedIn(let user) = session.state else { return nil }
        let name = user.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? user.email
        return name.first.map { String($0).uppercased() }
    }

    var body: some View {
        Button { open = true } label: {
            if let initial {
                Text(initial)
                    .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Color.brandFill, in: Circle())
            } else {
                Image(systemName: "person.crop.circle").font(.title3)
            }
        }
        .accessibilityLabel(session.isSignedIn ? "Account" : "Sign in")
        .accessibilityIdentifier("account-button")
        // Signing in from the sheet returns to the tab it was opened from.
        .onChange(of: session.isSignedIn) { _, signedIn in if signedIn { open = false } }
        .sheet(isPresented: $open) {
            Group {
                if session.isSignedIn {
                    AccountView(asSheet: true)
                } else {
                    SignInView()
                }
            }
        }
    }
}
