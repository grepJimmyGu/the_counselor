import Foundation
import Testing

@testable import LivermoreKit

// Revamp C3 (R26): two tabs, Today and Plans, and an Account button. The
// template gallery, the Agent tab, the Actions tab, the order tickets and
// the strategies screens cannot be reached. The files stay compiled; this
// checks they are unlinked.

/// A lexical map of LivermoreUI: which view or sheet type constructs which.
private struct ViewGraph {
    static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/LivermoreUI")

    /// Each top-level struct or enum (and its extensions), and its text.
    var bodies: [String: String] = [:]

    init() throws {
        let files = FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        let header = try NSRegularExpression(pattern: #"^(?:private |fileprivate |public )?(?:struct|enum|final class|class|extension) (\w+)"#, options: .anchorsMatchLines)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let ns = text as NSString
            let marks = header.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for (i, mark) in marks.enumerated() {
                let name = ns.substring(with: mark.range(at: 1))
                let end = i + 1 < marks.count ? marks[i + 1].range.location : ns.length
                let body = ns.substring(with: NSRange(location: mark.range.location, length: end - mark.range.location))
                bodies[name, default: ""] += body
            }
        }
    }

    /// Types reachable from `root` by construction (`Name(` or `Name {`).
    func reachable(from root: String) -> Set<String> {
        var seen: Set<String> = [root]
        var queue = [root]
        while let current = queue.popLast() {
            let body = bodies[current] ?? ""
            for name in bodies.keys where !seen.contains(name) && name != current {
                if body.range(of: #"\b\#(name)\s*[\({]"#, options: .regularExpression) != nil {
                    seen.insert(name)
                    queue.append(name)
                }
            }
        }
        return seen
    }
}

@Suite("Two tabs (R26)")
struct TwoTabsTests {
    static let removed = [
        "StrategiesView", "StrategyDetailView", "DeclarePositionView",
        "TemplateGalleryView", "TemplateSetupView",
        "AgentView", "AgentChatView", "AgentSettingsView",
        "ActionsView", "ExitDecisionView", "NoticeSourceView", "MutedSourcesView",
        "OrderTicketView", "OptionTicketView", "SavedOptionPlanView", "OptionPlanView", "OptionGoalView",
    ]

    @Test("none of the removed screens can be reached from the app's root, though they still compile")
    func removedScreensAreUnreachable() throws {
        let graph = try ViewGraph()
        // They exist: unlinked, not deleted.
        for name in Self.removed where name != "MutedSourcesView" {
            #expect(graph.bodies[name] != nil, "\(name) should still be in the source")
        }
        let reach = graph.reachable(from: "RootView")
        #expect(reach.contains("MainTabView") && reach.contains("ResearchView") && reach.contains("PlansTab"))
        #expect(reach.contains("AccountView") && reach.contains("CompanyView") && reach.contains("ConsiderTradeView"))
        #expect(reach.contains("TradeNowView") && reach.contains("BrokerageView") && reach.contains("TradeDetailView"))
        // Ask (revamp D2) is reached from Today.
        #expect(reach.contains("AskBar") && reach.contains("AskView"))
        // Market today and the Add sheet (revamp E3), and the screenshot import
        // the Watchlist section used to hold (R34).
        #expect(reach.contains("MarketTodaySection"))
        // A card's panel (revamp E4).
        #expect(reach.contains("MarketPanelView"))
        // Today's sheets are TodaySheet's cases (named, not constructed, so
        // the lexical graph doesn't follow them): ResearchView presents them.
        #expect(graph.bodies["ResearchView"]?.contains("TodaySheet?") == true)
        let sheets = graph.reachable(from: "TodaySheet")
        #expect(sheets.contains("MarketSearchSheet") && sheets.contains("AddStockSheet"))
        #expect(sheets.contains("ScreenshotImportView"))
        for name in Self.removed {
            #expect(!reach.contains(name), "\(name) is reachable from RootView")
        }
    }

    @Test("the tab bar is exactly Today and Plans")
    func twoTabs() throws {
        let text = try String(contentsOf: ViewGraph.sources.appendingPathComponent("MainTabView.swift"), encoding: .utf8)
        let tabs = text.components(separatedBy: ".tabItem").count - 1
        #expect(tabs == 2)
        #expect(text.contains(#"Label("Today""#) && text.contains(#"Label("Plans""#))
        #expect(text.contains("case today, plans"))
    }

    @Test("nothing a user can still see names a removed tab")
    func noRemovedTabNamed() throws {
        let graph = try ViewGraph()
        let reach = graph.reachable(from: "RootView")
        let words = [#""[^"]*\bActions\b[^"]*""#, #""[^"]*\bAgent tab\b[^"]*""#, #""[^"]*\bStrategies\b[^"]*""#,
                     #""[^"]*in Actions[^"]*""#]
        for name in reach {
            let body = graph.bodies[name] ?? ""
            // Skip comments; look only at string literals.
            let code = body.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            for pattern in words {
                #expect(code.range(of: pattern, options: .regularExpression) == nil, "\(name) names a removed tab")
            }
        }
    }
}

@MainActor
@Suite("Account after C3")
struct AccountAfterTwoTabsTests {
    private func session(enabled: Bool) -> (AppSession, MockTransport) {
        let transport = MockTransport()
        transport.stub("get_profile_api_agent_profile_get", .json(status: 200, """
        {"enabled":\(enabled),"watchlist":[],"move_alert_pct":4.0,"max_position_pct":25.0,"notes":"","email_alerts":true,"last_scan_at":null,"chat_available":false}
        """))
        transport.stub("update_profile_api_agent_profile_put", .json(status: 200, """
        {"enabled":false,"watchlist":[],"move_alert_pct":4.0,"max_position_pct":25.0,"notes":"","email_alerts":true,"last_scan_at":null,"chat_available":false}
        """))
        let s = AppSession(serverURL: URL(string: "https://api.test")!, store: InMemorySessionStore(DemoData.session), transport: transport)
        return (s, transport)
    }

    @Test("the agent's on/off state is read without its findings, and turning it off sends only that")
    func agentRow() async throws {
        let (on, transport) = session(enabled: true)
        await on.agent.loadProfile()
        #expect(on.agent.profile?.enabled == true)            // the row shows
        #expect(!transport.requests.contains { $0.operationID == "list_insights_api_agent_insights_get" })
        await on.agent.update(enabled: false)
        #expect(on.agent.profile?.enabled == false)           // the row goes
        let put = try #require(transport.requests.first { $0.operationID == "update_profile_api_agent_profile_put" })
        let body = try #require(JSONSerialization.jsonObject(with: Data(put.body.utf8)) as? [String: Any])
        #expect(body["enabled"] as? Bool == false)

        let (off, _) = session(enabled: false)
        await off.agent.loadProfile()
        #expect(off.agent.profile?.enabled == false)          // no row
    }

    @Test("the watchlist lives on the device and survives signing out and in")
    func watchlistSurvives() async throws {
        let defaults = try #require(UserDefaults(suiteName: "c3-\(UUID().uuidString)"))
        let first = Watchlist(defaults: defaults)
        first.toggle("PLTR", name: "Palantir")
        let (s, _) = session(enabled: false)
        s.signOut()
        // A new launch, signed in again, reads the same device storage.
        let again = Watchlist(defaults: defaults)
        #expect(again.symbols.first == "PLTR")
    }
}
