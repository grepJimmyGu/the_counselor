import LivermoreKit
import SwiftUI

/// Ask (revamp D2): a question about a stock or the market, answered only
/// from the news and market data Livermore collected, with what it used.
/// This visit's questions stay in memory; nothing is kept on the phone.
struct AskView: View {
    @Environment(AppSession.self) private var session
    @State private var draft = ""
    @State private var sheet: TodaySheet?
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ask: AskStore { session.ask }
    private var state: AskBarState { ask.barState(signedIn: session.isSignedIn) }
    private var canType: Bool {
        if case .ready = state { return true }
        return false
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // At the accessibility sizes the note is a screen long, so
                    // it follows the conversation there instead of pushing it
                    // off the screen (F3, A2). Same words, same scroll.
                    if !typeSize.isAccessibilitySize { privacyNote }
                    if ask.exchanges.isEmpty, canType {
                        starters
                    }
                    ForEach(ask.exchanges) { exchange in
                        ExchangeView(exchange: exchange, sheet: $sheet, retry: { Task { await ask.retry(exchange) } })
                            .id(exchange.id)
                    }
                    if typeSize.isAccessibilitySize { privacyNote }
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
            if ask.status == nil { await ask.refreshStatus() }
            #if DEBUG
            // `-demoAskDraft <question>`: fills the field, for screenshots.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-demoAskDraft"), i + 1 < args.count, ask.exchanges.isEmpty {
                draft = args[i + 1]
                return
            }
            #endif
            if ask.exchanges.isEmpty, canType { focused = true }
        }
    }

    private var privacyNote: some View {
        Text(Ask.privacyLine(providerHost: ask.status?.providerHost))
            .font(.footnote).foregroundStyle(.inkSecondary)
            .accessibilityIdentifier("ask-privacy")
    }

    // MARK: Starting questions

    @ViewBuilder private var starters: some View {
        let questions = Ask.starterQuestions(from: TodaySections.tileMoves(session).map(\.symbol))
        if !questions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Try").sectionByline() // F4
                ForEach(questions, id: \.symbol) { starter in
                    Button {
                        focused = false
                        Task { await ask.ask(starter.question, symbol: starter.symbol) }
                    } label: {
                        Text(starter.question)
                            .font(.subheadline)
                            .padding(.vertical, 8).padding(.horizontal, 12)
                            .background(Color.brand.opacity(0.1), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.brand)
                    .accessibilityIdentifier("ask-starter-\(starter.symbol)")
                }
            }
        }
    }

    // MARK: The field

    @ViewBuilder private var inputBar: some View {
        VStack(spacing: 4) {
            Divider()
            if canType {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Ask about a stock or the market", text: $draft, axis: .vertical)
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

    private var closedReason: String {
        switch state {
        case .used(let resetsAt): "You've used today's questions. Ask again after \(AskTime.short(resetsAt))."
        case .signedOut: "Sign in to ask."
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

// MARK: - One question and its answer

private struct ExchangeView: View {
    @Environment(AppSession.self) private var session
    let exchange: AskExchange
    @Binding var sheet: TodaySheet?
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(exchange.question)
                .font(.subheadline)
                .padding(.vertical, 8).padding(.horizontal, 12)
                .background(Color.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
            Group {
                if let answer = exchange.answer {
                    AnswerView(answer: answer, sheet: $sheet, retry: retry)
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
    @Binding var sheet: TodaySheet?
    let retry: () -> Void

    var body: some View {
        switch answer.status {
        case .answered: answered
        case .nothingFound:
            AskNotice(text: answer.message ?? "The news and prices Livermore has don't answer this.")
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

    @ViewBuilder private var answered: some View {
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

    static func icon(_ kind: AskUsedItem.KindPayload) -> String {
        switch kind {
        case .news: "newspaper"
        case .move: "arrow.up.arrow.down"
        case .closes: "chart.xyaxis.line"
        case .sector: "square.grid.3x1.below.line.grid.1x2"
        case .finding: "doc.text"
        case .scan: "waveform.path.ecg"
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
