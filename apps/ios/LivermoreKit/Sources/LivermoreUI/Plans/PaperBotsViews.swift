import Charts
import LivermoreKit
import SwiftUI

/// Opens a paper bot's page (a navigation value).
struct PaperBotRoute: Hashable {
    let id: String
}

// MARK: - The section on Plans

/// "Paper bots · made-up money" (K3b), under the user's real trades. Absent
/// when the user has no bots. Never counted with real trades or in any total,
/// and its unseen trades are on each row, never on the Plans badge.
struct PaperBotsSection: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        let bots = session.paperBots.bots
        if !bots.isEmpty {
            Section {
                ForEach(bots, id: \.id) { bot in
                    NavigationLink(value: PaperBotRoute(id: bot.id)) { PaperBotRow(bot: bot) }
                        .accessibilityIdentifier("paper-bot-row")
                }
            } header: {
                Text(PaperBotText.sectionTitle).sectionByline()
                    .accessibilityIdentifier("paper-bots-section")
            }
        }
    }
}

struct PaperBotRow: View {
    let bot: PaperBotSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            AdaptiveRow(alignment: .firstTextBaseline, spacing: 8) {
                Text(bot.symbol).font(.body.weight(.semibold))
                Text(PaperBotText.shortRule(bot.rule, params: bot.params.additionalProperties))
                    .font(.subheadline).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if bot.unseenFills > 0 {
                    Tag("\(bot.unseenFills) new", tint: .brand, systemImage: "circle.fill")
                }
            }
            Text("Paper bot: \(PaperBotText.money(bot.value)) (\(PaperBotText.change(bot.change)))"
                 + (bot.holding.rawValue == "in" ? " · in \(bot.symbol)" : " · in cash"))
                .font(.subheadline.monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
            if let held = bot.heldValue, let change = bot.heldChange {
                Text("Held: \(PaperBotText.money(held)) (\(PaperBotText.change(change)))")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.inkSecondary)
            }
            if let line = PaperBotText.state(bot) {
                Text(line).font(.caption).foregroundStyle(bot.status == .paused ? Color.caution : .inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let last = bot.lastJudgedSession {
                Text("Last close judged: \(PaperBotText.day(last))").font(.caption).foregroundStyle(.inkSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The bot's page

struct PaperBotView: View {
    let id: String
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var bot: PaperBotDetail?
    @State private var failure: APIFailure?
    @State private var confirmStop = false
    @State private var confirmDelete = false
    @State private var acting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                if session.isDemo { SampleDataNotice() }
                Text(PaperBotText.sectionTitle).eyebrowStyle()
                if let bot {
                    content(bot)
                } else if let failure {
                    Card { Notice(text: failure.message, tint: .caution) }
                } else {
                    Card { SkeletonBlock(height: 28); SkeletonBlock(height: 180); SkeletonBlock(height: 120) }
                }
            }
            .padding(Metrics.screenPadding)
        }
        .screenBackground()
        .navigationTitle(bot.map { "\($0.symbol) paper bot" } ?? "Paper bot")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: id) { await load() }
        .refreshable { await load() }
        .confirmationDialog("Stop this paper bot?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop it", role: .destructive) { act { () async throws(APIFailure) in try await session.paperBots.stop(id) } }
        } message: { Text("It keeps its record and judges no more.") }
        .confirmationDialog("Delete this paper bot?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete it and its record", role: .destructive) {
                act { () async throws(APIFailure) in try await session.paperBots.delete(id); dismiss() }
            }
        } message: { Text("Its simulated trades and every day of its record are deleted.") }
    }

    private func load() async {
        do throws(APIFailure) {
            bot = try await session.paperBots.detail(id)
            failure = nil
            // Opening the page marks its trades seen.
            await session.paperBots.markSeen(id)
        } catch {
            failure = error
        }
    }

    private func act(_ work: @escaping () async throws(APIFailure) -> Void) {
        guard !acting else { return }
        acting = true
        Task {
            do throws(APIFailure) {
                try await work()
                await load()
            } catch {
                failure = error
            }
            acting = false
        }
    }

    @ViewBuilder
    private func content(_ bot: PaperBotDetail) -> some View {
        // 1. A line of fact, or the state it is in.
        Card {
            if let fact = PaperBotText.factLine(bot) {
                Text(fact).font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("paper-bot-fact")
            }
            if let state = PaperBotText.state(bot) {
                Notice(text: state, systemImage: bot.status == .paused ? "pause.circle" : "clock",
                       tint: bot.status == .paused ? .caution : .inkSecondary)
                    .accessibilityIdentifier("paper-bot-state")
            }
        }
        .accessibilityElement(children: .combine)

        // 2. The two lines.
        if bot.days.count >= 2 {
            Card("The paper bot and simply holding") { chart(bot.days) }
        }

        // 3. What it holds now.
        Card("What it holds now") {
            if let last = bot.days.last {
                DetailRow("Shares of \(bot.symbol)", PaperBotText.shares(last.shares))
                DetailRow("Cash", PaperBotText.money(last.cash, cents: true))
                DetailRow("At the close on \(PaperBotText.day(last.sessionDate))", PaperBotText.money(last.value, cents: true))
            } else {
                DetailRow("Cash", PaperBotText.money(bot.startingCash, cents: true))
            }
        }

        // 4. Every simulated trade.
        Card("Simulated trades") {
            if bot.fills.isEmpty {
                Text("No simulated trades yet.").font(.subheadline).foregroundStyle(.inkSecondary)
            }
            ForEach(Array(bot.fills.reversed().enumerated()), id: \.offset) { index, fill in
                if index > 0 { Divider() }
                VStack(alignment: .leading, spacing: 3) {
                    Text(PaperBotText.fillLine(fill)).font(.subheadline.monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                    Text(PaperBotText.nextOpenLine(fill)).font(.caption).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("paper-bot-trade")
            }
            if bot.costsPaid > 0 {
                Text("Costs paid: \(PaperBotText.money(bot.costsPaid, cents: true))").font(.caption).foregroundStyle(.inkSecondary)
            }
        }

        // 5. The server's comparison with the backtest and its notes, verbatim.
        Card("Against the backtest of the same rule") {
            if let comparison = bot.comparison {
                Text(comparison.note).font(.footnote).fixedSize(horizontal: false, vertical: true)
            } else if let unavailable = bot.comparisonUnavailable {
                Text(unavailable).font(.footnote).foregroundStyle(.inkSecondary)
            }
            Text(bot.fillBasis).font(.footnote).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        // 6. The rule in words.
        Card("The rule") {
            Text(bot.ruleInWords).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Text("Started with \(PaperBotText.money(bot.startingCash)) of made-up money; first close judged \(PaperBotText.day(bot.firstSession)).")
                .font(.caption).foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
        }

        Card { Text(PaperBotText.note).font(.footnote).foregroundStyle(.inkSecondary)
            .fixedSize(horizontal: false, vertical: true) }

        // 7. Stop and Delete, each confirmed.
        VStack(spacing: 10) {
            if bot.status != .stopped {
                Button("Stop this paper bot") { confirmStop = true }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("paper-bot-stop")
            }
            Button("Delete this paper bot", role: .destructive) { confirmDelete = true }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("paper-bot-delete")
        }
        .disabled(acting)
    }

    private struct Point: Identifiable {
        let date: Date
        let value: Double
        let line: String
        var id: String { "\(line)-\(date.timeIntervalSince1970)" }
    }

    private func chart(_ days: [PaperBotDay]) -> some View {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
        let points = days.flatMap { day -> [Point] in
            guard let date = f.date(from: day.sessionDate) else { return [] }
            return [Point(date: date, value: day.value, line: "Paper bot"), Point(date: date, value: day.heldValue, line: "Held")]
        }
        return Chart(points) { point in
            LineMark(x: .value("Day", point.date), y: .value("Value", point.value))
                .foregroundStyle(by: .value("Line", point.line))
                .lineStyle(ChartStyle.line)
        }
        .chartForegroundStyleScale(["Paper bot": Color.brand, "Held": Color.inkSecondary])
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(height: 190)
        .accessibilityLabel("The paper bot's value and the held value, each close")
    }
}

// MARK: - Deploying, from the rule test's result

struct PaperBotDeploySheet: View {
    let symbol: String
    let rule: RuleTest.Rule
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var amount = "10,000"
    @State private var phase: Phase = .editing

    enum Phase {
        case editing, deploying
        case deployed(PaperBotSummary)
        case failed(APIFailure)
    }

    private var cash: Double? { PaperBotDraft.startingCash(amount) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                    Text(PaperBotText.sectionTitle).eyebrowStyle()
                    Card {
                        Text(rule.sentence(symbol)).font(.title3.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(PaperBotText.deployFacts(symbol: symbol), id: \.self) { fact in
                            Label(fact, systemImage: "circle.fill").labelStyle(Bullet())
                        }
                    }
                    if case .deployed(let bot) = phase {
                        Card {
                            Notice(text: "Deployed. " + (PaperBotText.state(bot) ?? "It is judged after each close."),
                                   systemImage: "checkmark.circle", tint: .gain)
                                .accessibilityIdentifier("paper-bot-deployed")
                            Text("It is in Plans, under \(PaperBotText.sectionTitle).").font(.footnote).foregroundStyle(.inkSecondary)
                        }
                    } else {
                        Card {
                            LabeledField(label: "Starting amount of made-up money") {
                                TextField("Starting amount", text: $amount)
                                    #if os(iOS)
                                    .keyboardType(.numberPad)
                                    #endif
                                    .font(.title3.monospacedDigit())
                                    .accessibilityIdentifier("paper-bot-amount")
                            }
                            Text(cash == nil ? "Between $1,000 and $1,000,000." : "From \(PaperBotText.money(cash!)).")
                                .font(.caption).foregroundStyle(cash == nil ? Color.caution : .inkSecondary)
                        }
                        if case .failed(let failure) = phase {
                            Card { Notice(text: failure.message, tint: .caution).accessibilityIdentifier("paper-bot-refused") }
                        }
                    }
                }
                .padding(Metrics.screenPadding)
            }
            .screenBackground()
            .navigationTitle("Run as a paper bot")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isDeployed ? "Done" : "Cancel") { dismiss() }
                }
            }
            .bottomBar {
                if !isDeployed {
                    Button(action: deploy) {
                        HStack(spacing: 8) {
                            if case .deploying = phase { ProgressView().tint(.white) }
                            Text("Deploy the paper bot")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(cash == nil || isDeploying)
                    .accessibilityIdentifier("paper-bot-deploy")
                }
            }
        }
    }

    private var isDeployed: Bool { if case .deployed = phase { true } else { false } }
    private var isDeploying: Bool { if case .deploying = phase { true } else { false } }

    private func deploy() {
        guard let cash, !isDeploying else { return }
        phase = .deploying
        Task {
            do throws(APIFailure) {
                phase = .deployed(try await session.paperBots.deploy(rule: rule, symbol: symbol, startingCash: cash))
            } catch {
                phase = .failed(error)
            }
        }
    }

    private struct Bullet: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                configuration.icon.font(.system(size: 5)).foregroundStyle(.inkSecondary)
                configuration.title.font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// "Run this rule as a paper bot", after the rule test's fixed note. Signed
/// out, the app's sign-in, saying why.
struct PaperBotDeployControl: View {
    let symbol: String
    let rule: RuleTest.Rule
    @Environment(AppSession.self) private var session
    @State private var deploying = false
    @State private var signingIn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                if session.isSignedIn { deploying = true } else { signingIn = true }
            } label: {
                Label("Run this rule as a paper bot", systemImage: "play.circle").labelStyle(AdaptiveLabelStyle())
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("rule-test-paper-bot")
            Text(session.isSignedIn
                 ? "Made-up money, judged after each market close. No order is placed."
                 : "Sign in to run this rule forward with made-up money; the paper bot is kept with your account.")
                .font(.caption).foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $deploying) { PaperBotDeploySheet(symbol: symbol, rule: rule) }
        .sheet(isPresented: $signingIn) { SignInView() }
        .onChange(of: session.isSignedIn) { _, signedIn in if signedIn { signingIn = false } }
    }
}
