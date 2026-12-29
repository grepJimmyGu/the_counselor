import LivermoreKit
import SwiftUI

/// Ask (revamp D2): a question about a stock or the market, answered only
/// from the news and market data Livermore collected, with what it used.
/// This visit's questions stay in memory; nothing is kept on the phone.
///
/// Slice L, L1b: Ask opens on four prepared questions about one stock, the
/// one the user came from or, from Today's Ask bar, the first of their own
/// stocks (switchable above the questions). Two are answered at once by
/// Livermore's computed findings, one opens the rule test, and one goes to
/// the language model. Typing stays, below them, as "Ask something else".
struct AskView: View {
    @Environment(AppSession.self) private var session
    /// The stock the user came from; nil from Today's Ask bar.
    var startSymbol: String? = nil
    /// Questions to open at once (from a card's "unusual" mark on Today).
    var startOpen: [PreparedQuestion] = []

    @State private var draft = ""
    @State private var sheet: TodaySheet?
    /// The stock chosen in the row above the questions.
    @State private var chosen: String?
    /// The computed answers open under their question, by stock.
    @State private var open: Set<OpenAnswer> = []
    @State private var filings: [String: FilingsState] = [:]
    @State private var scans: [String: SignalScanState] = [:]
    @State private var tables: [String: ClassicRulesState] = [:]
    /// M3: the answer opened last shows its hook; the others fold to one line.
    @State private var focus: OpenAnswer?
    /// M3: answers whose full card is open under their hook.
    @State private var details: Set<OpenAnswer> = []
    /// M3: earlier model answers opened again from their one line.
    @State private var reopened: Set<UUID> = []
    /// M2b: the rules table's period per stock; nil is the server's default.
    @State private var tablePeriods: [String: String] = [:]
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    struct OpenAnswer: Hashable {
        let symbol: String
        let question: PreparedQuestion
    }

    private var ask: AskStore { session.ask }
    private var state: AskBarState { ask.barState(signedIn: session.isSignedIn) }
    private var canType: Bool {
        if case .ready = state { return true }
        return false
    }

    /// The user's own stocks, in Today's order (the largest companies for a
    /// new user), with the stock they came from first when it is not one.
    private var choices: [String] {
        var list = TodaySections.cards(session).map(\.symbol)
        if let startSymbol {
            let s = startSymbol.uppercased()
            list.removeAll { $0 == s }
            list.insert(s, at: 0)
        }
        return list
    }

    private var symbol: String? { chosen ?? startSymbol?.uppercased() ?? choices.first }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if startSymbol == nil, choices.count > 1 { stockRow }
                    if let symbol {
                        PreparedQuestionsView(
                            symbol: symbol, canAsk: canType, moveNote: moveNote,
                            isOpen: { open.contains(OpenAnswer(symbol: symbol, question: $0)) },
                            focus: focus?.symbol == symbol ? focus?.question : nil,
                            detailsOpen: { details.contains(OpenAnswer(symbol: symbol, question: $0)) },
                            toggleDetails: { q in
                                let key = OpenAnswer(symbol: symbol, question: q)
                                withMotion(reduceMotion) { if details.contains(key) { details.remove(key) } else { details.insert(key) } }
                            },
                            refocus: { q in withMotion(reduceMotion) { focus = OpenAnswer(symbol: symbol, question: q) } },
                            askFollowUp: { question in
                                guard canType, !ask.isAsking else { return }
                                focused = false
                                Task { await ask.ask(question, symbol: symbol) }
                            },
                            filings: filings[symbol] ?? .loading, scan: scans[symbol] ?? .loading,
                            rules: tables[symbol] ?? .loading,
                            signIn: { sheet = .signIn },
                            retryRules: { Task { await load(.rule, symbol) } },
                            choosePeriod: { id in
                                tablePeriods[symbol] = id
                                Task { await load(.rule, symbol, force: true) }
                            },
                            samples: session.unusualToday.samples,
                            choose: { choose($0, for: symbol) },
                            openSample: { question, stock in
                                chosen = stock
                                if !open.contains(OpenAnswer(symbol: stock, question: question)) { choose(question, for: stock) }
                            }
                        )
                        .id("prepared")
                    } else {
                        Text("Add a stock on Today to see questions about it here, or ask something else below.")
                            .font(.subheadline).foregroundStyle(.inkSecondary)
                    }
                    ForEach(ask.exchanges) { exchange in
                        // M3: earlier answers fold to one line each.
                        if exchange.id != ask.exchanges.last?.id, !reopened.contains(exchange.id),
                           let line = Self.oneLine(exchange) {
                            OneLineAnswer(text: line) { withMotion(reduceMotion) { _ = reopened.insert(exchange.id) } }
                                .id(exchange.id)
                        } else {
                        ExchangeView(exchange: exchange, sheet: $sheet, retry: { Task { await ask.retry(exchange) } },
                                     canAsk: canType, notYetAsked: notYetAsked,
                                     prepared: { question, stock in
                                         chosen = stock
                                         choose(question, for: stock)
                                         withMotion(reduceMotion) { proxy.scrollTo("prepared", anchor: .top) }
                                     })
                            .id(exchange.id)
                        }
                    }
                    // The model's privacy line, under the questions it covers.
                    privacyNote
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: ask.exchanges.count) { _, _ in
                if let last = ask.exchanges.last { withMotion(reduceMotion) { proxy.scrollTo(last.id, anchor: .top) } }
            }
            .onChange(of: ask.exchanges.last?.isWaiting) { _, waiting in
                // A question the server refused for its length stays in the field.
                if waiting == false, let last = ask.exchanges.last, case .rejected = last.failure, draft.isEmpty {
                    draft = last.question
                }
            }
        }
        .safeAreaInset(edge: .bottom) { inputBar }
        .screenBackground()
        .navigationTitle("Ask")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $sheet) { $0.content(present: { sheet = $0 }) }
        .task {
            // From a mark: its answers open at once, already being read.
            if let start = startSymbol?.uppercased() {
                for question in startOpen where !open.contains(OpenAnswer(symbol: start, question: question)) {
                    choose(question, for: start)
                }
            }
            async let samples: Void = session.unusualToday.loadSamples()
            if session.isSignedIn, ask.status == nil { await ask.refreshStatus() }
            await samples
            #if DEBUG
            // `-demoAskDraft <question>`: fills the field, for screenshots.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-demoAskDraft"), i + 1 < args.count, ask.exchanges.isEmpty {
                draft = args[i + 1]
            }
            #endif
        }
    }

    /// A stock's prepared questions not asked yet in this visit, in order.
    private func notYetAsked(_ stock: String) -> [PreparedQuestion] {
        PreparedQuestion.allCases.filter { q in
            q.isComputed
                ? !open.contains(OpenAnswer(symbol: stock, question: q))
                : !ask.exchanges.contains { $0.question == q.question(stock) }
        }
    }

    /// An earlier exchange as one line: the question and its answer's first
    /// sentence. Nil while it is waiting or failed (it stays as it is).
    static func oneLine(_ exchange: AskExchange) -> String? {
        guard let answer = exchange.answer else { return nil }
        let head = AnswerHooks.headline(answer) ?? answer.message
        return head.map { "\(exchange.question) — \($0)" }
    }

    private var privacyNote: some View {
        Text(Ask.privacyLine(providerHost: ask.status?.providerHost))
            .font(.footnote).foregroundStyle(.inkSecondary)
            .accessibilityIdentifier("ask-privacy")
    }

    // MARK: Which stock

    /// The user's stocks, one tap each; the questions below follow.
    private var stockRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your stocks").sectionByline() // F4
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(choices, id: \.self) { stock in
                        let selected = stock == symbol
                        Button { chosen = stock } label: {
                            Text(stock)
                                .font(.subheadline.weight(.semibold).monospaced())
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .background(selected ? Color.brand : Color.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.hairline.opacity(selected ? 0 : 0.8), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("ask-stock-\(stock)")
                    }
                }
            }
        }
    }

    // MARK: A prepared question

    private func choose(_ question: PreparedQuestion, for symbol: String) {
        switch question {
        case .filing, .price, .rule:
            let key = OpenAnswer(symbol: symbol, question: question)
            withMotion(reduceMotion) {
                // An open answer folded to one line comes back first; the
                // answer showing its hook closes.
                if open.contains(key), focus == key {
                    open.remove(key)
                    focus = nil
                } else {
                    open.insert(key)
                    focus = key
                }
            }
            Task { await load(question, symbol) }
        case .move:
            if !session.isSignedIn {
                sheet = .signIn
            } else if canType, !ask.isAsking {
                focused = false
                Task { await ask.ask(question.question(symbol), symbol: symbol) }
            }
        }
    }

    /// Reads a computed answer once per visit; its card shows a skeleton
    /// meanwhile and never blocks the screen.
    private func load(_ question: PreparedQuestion, _ symbol: String, force: Bool = false) async {
        switch question {
        case .filing:
            if case .loaded = filings[symbol] { return }
            filings[symbol] = .loading
            filings[symbol] = await FindingsLoader.filings(session, symbol)
        case .price:
            if case .loaded = scans[symbol] { return }
            scans[symbol] = .loading
            scans[symbol] = await FindingsLoader.signalScan(session, symbol)
        case .rule:
            if !force, case .loaded(let view) = tables[symbol], view.status == .ready { return }
            tables[symbol] = .loading
            do throws(APIFailure) {
                tables[symbol] = .loaded(try await session.classicRules.table(symbol, period: tablePeriods[symbol]))
            } catch {
                tables[symbol] = .failed(error)
            }
        case .move:
            break
        }
    }

    // MARK: The field

    @ViewBuilder private var inputBar: some View {
        VStack(spacing: 4) {
            Divider()
            if canType {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Ask something else", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($focused)
                        .submitLabel(.send)
                        .onSubmit(send)
                        .onChange(of: draft) { _, new in
                            if new.count > Ask.maxLength { draft = String(new.prefix(Ask.maxLength)) }
                        }
                        .padding(.vertical, 8).padding(.horizontal, 12)
                        .background(Color.well, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .accessibilityIdentifier("ask-field")
                    Button(action: send) {
                        Image(systemName: "arrow.up.circle.fill").font(.title)
                            .touchTarget(width: 28, height: 28) // F3, A1
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ask.isAsking)
                    .accessibilityLabel("Send")
                    .accessibilityIdentifier("ask-send")
                }
                if draft.count >= Ask.maxLength - 100 {
                    Text("\(draft.count) of \(Ask.maxLength)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(draft.count >= Ask.maxLength ? Color.caution : Color.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            } else if !session.isSignedIn {
                Button("Sign in to ask something else") { sheet = .signIn }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("ask-sign-in")
            } else {
                Text(closedReason)
                    .font(.subheadline).foregroundStyle(.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("ask-closed")
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
        .background(.bar)
    }

    /// Why "Why did {S} move today?" can't be asked right now, under it.
    private var moveNote: String {
        switch state {
        case .signedOut: "Sign in to ask this one. It uses one of your questions."
        case .off: "This one needs Ask, which isn't switched on yet."
        case .noModel: "This one needs Ask's language model, which isn't set up on this server."
        case .used(let resetsAt): "This one needs a question; you have more after \(AskTime.short(resetsAt))."
        case .loading, .unknown: "Checking whether Ask can answer this one."
        case .ready: PreparedQuestion.move.source
        }
    }

    /// Why a question can't be typed or sent to the model right now.
    private var closedReason: String {
        switch state {
        case .used(let resetsAt): "You've used today's questions. Ask again after \(AskTime.short(resetsAt))."
        case .signedOut: "Sign in to ask."
        case .off: "Typed questions aren't switched on yet."
        case .noModel: "Typed questions have no language model on this server."
        default: AskBar.title(state)
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !ask.isAsking else { return }
        draft = ""
        focused = false
        Task { await ask.ask(text) }
    }
}

// MARK: - The prepared questions

/// The four questions about one stock, each with where its answer comes
/// from. The computed answers open under their question.
private struct PreparedQuestionsView: View {
    let symbol: String
    let canAsk: Bool
    /// Under the model's question when it can't be asked now.
    let moveNote: String
    let isOpen: (PreparedQuestion) -> Bool
    /// The answer showing its hook; the other open ones are one line each.
    let focus: PreparedQuestion?
    let detailsOpen: (PreparedQuestion) -> Bool
    let toggleDetails: (PreparedQuestion) -> Void
    let refocus: (PreparedQuestion) -> Void
    /// Sends a follow-up to Ask, for this stock.
    let askFollowUp: (String) -> Void
    let filings: FilingsState
    let scan: SignalScanState
    /// The classic-rules table (L5), for the third question.
    let rules: ClassicRulesState
    let signIn: () -> Void
    let retryRules: () -> Void
    let choosePeriod: (String) -> Void
    /// One real, dated sample per computed question, from the nightly rows.
    let samples: [PreparedQuestion: UnusualTodayRow]
    let choose: (PreparedQuestion) -> Void
    /// Opens a sample's own answer, for its stock.
    let openSample: (PreparedQuestion, String) -> Void
    @Environment(AppSession.self) private var session
    private var signedIn: Bool { session.isSignedIn }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ask about \(symbol)").sectionByline() // F4
            // M3: said once for the group, not under every row.
            Text(AnswerHooks.groupNote).font(.caption).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ask-group-note")
            ForEach(PreparedQuestion.allCases) { question in
                VStack(alignment: .leading, spacing: 10) {
                    row(question)
                    if isOpen(question) {
                        answer(question)
                    } else if let sample = samples[question], sample.symbol != symbol,
                              let text = SampleText.text(question, sample) {
                        Button { openSample(question, sample.symbol) } label: { SampleLine(text: text) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens this answer for \(sample.symbol).")
                            .accessibilityIdentifier("ask-sample-\(question.rawValue)")
                    }
                }
            }
            NavigationLink(value: symbol) {
                Label("Open \(symbol)", systemImage: "building.columns")
                    .font(.subheadline.weight(.semibold))
            }
            .accessibilityIdentifier("ask-open-stock")
        }
    }

    @ViewBuilder private func row(_ question: PreparedQuestion) -> some View {
        let label = QuestionLabel(question: question, symbol: symbol, open: isOpen(question),
                                  note: question == .move && !canAsk ? moveNote : nil)
        Button { choose(question) } label: { label }
            .buttonStyle(.plain)
            // Signed out it opens sign-in; otherwise it waits for Ask.
            .disabled(question == .move && !canAsk && signedIn)
            .accessibilityIdentifier("ask-prepared-\(question.rawValue)")
    }

    @ViewBuilder private func answer(_ question: PreparedQuestion) -> some View {
        switch question {
        case .filing:
            switch filings {
            case .loading:
                HookSkeleton()
            case .loaded(let analysis):
                if let hook = AnswerHooks.filing(analysis) {
                    hooked(question, hook, followUps: AnswerHooks.filingFollowUps(analysis, symbol: symbol)) {
                        UnusualLeadCard(analysis: analysis)
                    }
                } else {
                    Card { Notice(text: "\(symbol)'s latest filing has too few quarters to compare against its last eight.") }
                }
            case .unavailable(let reason):
                Card {
                    Notice(text: reason ?? "There is no quarter-by-quarter reading of \(symbol)'s filings right now.",
                           systemImage: "doc.text.magnifyingglass")
                }
            }
        case .price:
            switch scan {
            case .loading:
                HookSkeleton()
            case .loaded(let found) where found.isEmpty:
                Card { Notice(text: "The indicator scan has nothing to show for \(symbol).") }
            case .loaded(let found):
                if let hook = AnswerHooks.price(found) {
                    hooked(question, hook, followUps: AnswerHooks.priceFollowUps(found, symbol: symbol)) {
                        SignalScanCard(state: scan, symbol: symbol, historyStart: nil)
                    }
                } else {
                    SignalScanCard(state: scan, symbol: symbol, historyStart: nil)
                }
            case .unavailable:
                Card {
                    Notice(text: "\(symbol)'s indicator scan isn't available right now.", systemImage: "waveform.path.ecg")
                }
            }
        case .rule:
            switch rules {
            case .loading:
                HookSkeleton()
            case .loaded(let view):
                if let hook = AnswerHooks.rules(view) {
                    hooked(question, hook, followUps: AnswerHooks.rulesFollowUps(view)) {
                        ClassicRulesCard(state: rules, symbol: symbol, signIn: signIn, retry: retryRules, choosePeriod: choosePeriod)
                    }
                } else {
                    ClassicRulesCard(state: rules, symbol: symbol, signIn: signIn, retry: retryRules, choosePeriod: choosePeriod)
                }
            case .failed:
                ClassicRulesCard(state: rules, symbol: symbol, signIn: signIn, retry: retryRules, choosePeriod: choosePeriod)
            }
        case .move:
            EmptyView()
        }
    }

    /// An answer with a hook: the hook and its actions when it is the answer
    /// opened last, with the full card under it when asked; otherwise one line.
    @ViewBuilder private func hooked<Details: View>(
        _ question: PreparedQuestion, _ hook: AnswerHook, followUps: [FollowUp], @ViewBuilder details: () -> Details
    ) -> some View {
        if focus == question {
            HookCard(hook: hook, detailsOpen: detailsOpen(question), toggleDetails: { toggleDetails(question) }) {
                ForEach(followUps.prefix(3), id: \.self) { followUp in followUpRow(followUp, question) }
            }
            if detailsOpen(question) { details() }
        } else {
            OneLineAnswer(text: hook.headline) { refocus(question) }
        }
    }

    /// A follow-up, doing only what the server can do. A question for Ask is
    /// offered only while Ask can take one.
    @ViewBuilder private func followUpRow(_ followUp: FollowUp, _ question: PreparedQuestion) -> some View {
        switch followUp {
        case .ask(let text):
            if canAsk {
                Button { askFollowUp(text) } label: { FollowUpLabel(followUp: followUp) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ask-follow-up-ask")
            }
        case .openFiling(let url):
            Link(destination: url) { FollowUpLabel(followUp: followUp) }
                .accessibilityIdentifier("ask-follow-up-filing")
        case .howRare:
            if case .loaded(let found) = scan, let top = found.items?.first {
                NavigationLink { SignalReadingView(reading: top, symbol: symbol, historyStart: nil) } label: {
                    FollowUpLabel(followUp: followUp)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ask-follow-up-rare")
            }
        case .seeAllRules:
            Button { toggleDetails(question) } label: { FollowUpLabel(followUp: followUp) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ask-follow-up-all-rules")
        case .anotherPeriod:
            // The whole table opens, with its row of periods at the top.
            Button { if !detailsOpen(question) { toggleDetails(question) } } label: { FollowUpLabel(followUp: followUp) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ask-follow-up-period")
        case .prepared:
            EmptyView()
        case .changeNumbers:
            if case .loaded(let view) = rules,
               let row = (view.rows ?? []).first(where: { ClassicRulesText.ruleTest($0) != nil }),
               let rule = ClassicRulesText.ruleTest(row) {
                NavigationLink {
                    RuleTestView(symbol: symbol, historyStart: nil, rule: rule, period: ClassicRulesText.period(view))
                } label: { FollowUpLabel(followUp: followUp) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ask-follow-up-numbers")
            }
        }
    }
}

/// A sample's words: the stock, the date, and the route's own sentence.
enum SampleText {
    static func text(_ question: PreparedQuestion, _ row: UnusualTodayRow) -> String? {
        switch question {
        case .filing:
            guard let lead = row.finding?.lead else { return nil }
            let date = UnusualLeadCard.dateLine(label: lead.quarterLabel, periodEnd: lead.periodEnd, form: lead.form, filed: lead.filed)
            return "For example, \(row.symbol): \(lead.sentence) (\(date))"
        case .price:
            guard let item = row.scan?.items?.first, let asOf = row.scan?.asOf ?? row.scanAsOf else { return nil }
            return "For example, \(row.symbol): \(item.sentence) (\(SignalScanFormat.asOf(asOf)))"
        case .rule, .move:
            return nil
        }
    }
}

private struct SampleLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "text.quote").foregroundStyle(.inkSecondary).accessibilityHidden(true)
            // M3: one line; tapping opens the whole answer.
            Text(text).font(.footnote).foregroundStyle(.inkSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
    }
}

private struct QuestionLabel: View {
    let question: PreparedQuestion
    let symbol: String
    let open: Bool
    /// Why the model's question can't be asked now, under it.
    let note: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            // At the accessibility sizes the icon grew over the words: the
            // question needs the width more than the icon does.
            if !typeSize.isAccessibilitySize {
                Image(systemName: Self.icon(question)).foregroundStyle(Color.brand).frame(width: 22)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(question.question(symbol)).font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                // M3: the rows are plain; where each answer comes from is said
                // once for the group. Only a reason it can't be asked shows.
                if let note {
                    Text(note).font(.caption).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: open ? "chevron.up" : question.isComputed ? "chevron.down" : "arrow.up.circle")
                .font(.footnote.weight(.semibold)).foregroundStyle(.inkSecondary)
                .accessibilityHidden(true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .strokeBorder(Color.hairline.opacity(0.6), lineWidth: 0.5)
        )
        .opacity(note == nil ? 1 : 0.6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(question.isComputed ? (open ? "open" : "closed") : "")
    }

    static func icon(_ q: PreparedQuestion) -> String {
        switch q {
        case .filing: "doc.text"
        case .price: "waveform.path.ecg"
        case .rule: "clock.arrow.circlepath"
        case .move: "newspaper"
        }
    }
}

// MARK: - One question and its answer

private struct ExchangeView: View {
    @Environment(AppSession.self) private var session
    let exchange: AskExchange
    @Binding var sheet: TodaySheet?
    let retry: () -> Void
    let canAsk: Bool
    let notYetAsked: (String) -> [PreparedQuestion]
    /// Opens a prepared question about a stock, from a reply that found nothing.
    let prepared: (PreparedQuestion, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(exchange.question)
                .font(.subheadline)
                .padding(.vertical, 8).padding(.horizontal, 12)
                .background(Color.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
            Group {
                if let answer = exchange.answer {
                    AnswerView(answer: answer, hint: exchange.symbol, sheet: $sheet, retry: retry, prepared: prepared,
                               canAsk: canAsk, notYetAsked: notYetAsked)
                } else if let failure = exchange.failure {
                    AskNotice(text: failure.message, retry: failure.isRetryable ? retry : nil)
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Reading the news and prices…").font(.subheadline).foregroundStyle(.inkSecondary)
                    }
                    .accessibilityIdentifier("ask-waiting")
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

private struct AskNotice: View {
    let text: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.subheadline).foregroundStyle(.inkSecondary)
            if let retry {
                Button("Try again", action: retry).font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("ask-retry")
            }
        }
        .accessibilityIdentifier("ask-notice")
    }
}

private struct AnswerView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.openURL) private var openURL
    let answer: AskAnswer
    /// The stock the question was asked about, when it had one.
    let hint: String?
    @Binding var sheet: TodaySheet?
    let retry: () -> Void
    let prepared: (PreparedQuestion, String) -> Void
    let canAsk: Bool
    let notYetAsked: (String) -> [PreparedQuestion]
    /// M3: the paragraph, picture and sources, under the headline on a tap.
    @State private var detailsOpen = false

    var body: some View {
        switch answer.status {
        case .answered: answered
        case .nothingFound: nothingFound
        case .noModel:
            AskNotice(text: "Ask has no language model configured on this server.")
        case .turnedOff:
            AskNotice(text: "Ask isn't switched on yet.")
        case .dailyCap:
            AskNotice(text: "You've used today's questions. Ask again after \(AskTime.short(answer.resetsAt)).")
        case .busy:
            AskNotice(text: "Ask is busy right now.", retry: retry)
        case .providerFailed:
            AskNotice(text: "The language model didn't answer. This didn't count against your questions.", retry: retry)
        case .rejected:
            // The paragraph is never shown: it could not be checked.
            AskNotice(text: "This answer was withheld because Livermore couldn't check it against its sources. It counted as a question.")
        }
    }

    /// M3: the hook first. The headline (M1's, or the first sentence), when
    /// it was answered, "Show the details" for everything shown before, what
    /// was looked at folded, and two prepared questions not asked yet.
    @ViewBuilder private var answered: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let headline = AnswerHooks.headline(answer) {
                WordFlowText(headline).font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("ask-model-headline")
            }
            Text(AnswerHooks.answeredLine(answer)).font(.footnote).foregroundStyle(.inkSecondary)
            Divider()
            Button { withAnimation { detailsOpen.toggle() } } label: {
                Label(detailsOpen ? "Hide the details" : "Show the details",
                      systemImage: detailsOpen ? "chevron.up" : "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.brand)
            .accessibilityIdentifier("ask-model-details")
            if detailsOpen { details }
            if let lines = answer.lookedAt, !lines.isEmpty {
                DisclosureGroup {
                    lookedAt
                } label: {
                    Text("What Livermore looked at (\(lines.count))").font(.subheadline.weight(.semibold))
                }
                .accessibilityIdentifier("ask-looked-at-group")
            }
            if let stock = answer.symbol ?? hint {
                ForEach(AnswerHooks.modelFollowUps(symbol: stock, notYetAsked: notYetAsked(stock), canAsk: canAsk),
                        id: \.self) { followUp in
                    if case .prepared(let q, let s) = followUp {
                        Button { prepared(q, s) } label: { FollowUpLabel(followUp: followUp) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("ask-model-follow-up-\(q.rawValue)")
                    }
                }
            }
        }
    }

    /// Everything a model answer showed before M3, unchanged.
    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let paragraph = answer.shownParagraph {
                Text(paragraph).font(.body).textSelection(.enabled)
                    .accessibilityIdentifier("ask-paragraph")
            }
            AskPicture(answer: answer)
            if let used = answer.used, !used.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("What this used").font(.caption.weight(.semibold)).foregroundStyle(.inkSecondary)
                    ForEach(used, id: \.id) { item in usedRow(item) }
                }
                .accessibilityIdentifier("ask-used")
            }
            opens
            if let message = answer.message {
                Text(message).font(.caption).foregroundStyle(.inkSecondary)
            }
        }
    }

    /// Slice L1b: a reply that found nothing says what was looked at and
    /// offers the stock's computed questions, so it is never a dead end.
    @ViewBuilder private var nothingFound: some View {
        VStack(alignment: .leading, spacing: 14) {
            AskNotice(text: answer.message ?? "The news and prices Livermore has don't answer this.")
            lookedAt
            if let stock = answer.symbol ?? hint {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Livermore's own figures on \(stock)").font(.caption.weight(.semibold)).foregroundStyle(.inkSecondary)
                    ForEach(PreparedQuestion.allCases.filter(\.isComputed)) { question in
                        Button { prepared(question, stock) } label: {
                            Label(question.question(stock), systemImage: "arrow.turn.down.right")
                                .font(.subheadline.weight(.semibold))
                                .multilineTextAlignment(.leading)
                        }
                        .accessibilityIdentifier("ask-nothing-\(question.rawValue)")
                    }
                }
            }
        }
    }

    /// What was looked at to answer, used or not, in the server's words.
    @ViewBuilder private var lookedAt: some View {
        if let lines = answer.lookedAt, !lines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("What was looked at").font(.caption.weight(.semibold)).foregroundStyle(.inkSecondary)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "checkmark.circle").font(.caption).foregroundStyle(.inkSecondary)
                            .accessibilityHidden(true)
                        Text(line).font(.caption).foregroundStyle(.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ask-looked-at")
        }
    }

    @ViewBuilder private func usedRow(_ item: AskUsedItem) -> some View {
        let detail = [item.source, AskTime.day(item.date)].compactMap { $0 }.joined(separator: " · ")
        let content = HStack(alignment: .top, spacing: 10) {
            Image(systemName: Self.icon(item.kind)).foregroundStyle(.inkSecondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.label).font(.subheadline).multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    if !detail.isEmpty { Text(detail) }
                    if item.shownAsPicture == true {
                        Text("Drawn above").padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Color.well, in: Capsule())
                    }
                }
                .font(.caption).foregroundStyle(.inkSecondary)
            }
            Spacer(minLength: 0)
            if item.url != nil { Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(Color.brand) }
        }
        if let link = item.url.flatMap(URL.init(string:)) {
            Button { openURL(link) } label: { content.touchTarget(width: 44, height: 36) } // the whole row, 44 pt tall (F3, A1)
                .buttonStyle(.plain)
                .accessibilityHint("Opens the article")
        } else {
            content
        }
    }

    /// The source's icon. `kind` is a plain string (an open enum, see
    /// refresh_openapi.py), so a kind this build does not know, as M1 adds,
    /// still shows, as a plain source line.
    static func icon(_ kind: String) -> String {
        switch kind {
        case "news": "newspaper"
        case "move": "arrow.up.arrow.down"
        case "closes": "chart.xyaxis.line"
        case "sector": "square.grid.3x1.below.line.grid.1x2"
        case "finding": "doc.text"
        case "scan": "waveform.path.ecg"
        case "figures": "tablecells"
        case "indicators": "chart.line.uptrend.xyaxis"
        default: "doc.plaintext"
        }
    }

    @ViewBuilder private var opens: some View {
        if let symbol = answer.symbol {
            NavigationLink(value: symbol) {
                Label("Open \(symbol)", systemImage: "building.columns")
                    .font(.subheadline.weight(.semibold))
            }
            .accessibilityIdentifier("ask-open-\(symbol)")
        }
        if let others = answer.otherSymbols, !others.isEmpty {
            HStack(spacing: 8) {
                Text("Also named:").font(.caption).foregroundStyle(.inkSecondary)
                ForEach(others, id: \.self) { other in
                    NavigationLink(other, value: other).font(.caption.weight(.semibold))
                }
            }
        }
        if let etf = answer.sector, let sector = session.today.sectors.first(where: { $0.etf == etf }) {
            Button {
                sheet = .sector(sector)
            } label: {
                Label("Open \(sector.name)", systemImage: "square.grid.3x1.below.line.grid.1x2")
                    .font(.subheadline.weight(.semibold))
            }
            .accessibilityIdentifier("ask-open-sector")
        }
    }
}
