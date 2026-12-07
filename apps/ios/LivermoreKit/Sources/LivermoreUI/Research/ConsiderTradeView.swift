import Charts
import LivermoreKit
import SwiftUI

/// "Consider a trade" (revamp plan §3.4): one screen that fits without
/// scrolling until a reference card is opened.
///
/// Two kinds of number live here and are kept apart: the payoff is
/// arithmetic on the three prices and the size; the odds and the duration
/// are a record of what happened when the same prices were tried on past
/// days. Livermore places no order from this screen.
struct ConsiderTradeView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    /// The horizon chosen on the Price tab: the wind follows it.
    @AppStorage("price-horizon") private var horizonRaw = SignalHorizon.short.rawValue

    let symbol: String
    let closes: [DailyClose]
    let benchmark: [DailyClose]
    let levels: PriceLevels?
    /// The live price, or the last close when there is none.
    let priceNow: Double
    let isLive: Bool
    /// What the trade is sized against (revamp A2b), read from the session
    /// so the open screen updates when the broker link lands (B4). An
    /// account in another currency gives no size and says why.
    private var sizing: TradeSizing { session.tradeSizing.pricing(symbol) }

    private var accountValue: Double? { sizing.account?.total }

    @State private var idea: TradeIdea
    @State private var history: TradeHistory = .oneYear
    @State private var open: Reference?
    @State private var note: MethodNote?
    @State private var chain: OptionChain?
    @State private var optionLoad: OptionLoad = .idle
    /// What the user is typing into a price box, until it is a number.
    @State private var typed: [Field: String] = [:]
    @FocusState private var focus: Field?
    /// Said after Watch: saved, or why not (revamp B4).
    @State private var watchNote: WatchNote?

    enum WatchNote: Equatable {
        case saved
        case problem(String)
    }

    enum Reference: String, CaseIterable, Identifiable {
        case timing, odds, duration, wind
        var id: String { rawValue }
    }

    enum Field: Hashable { case entry, giveUp, target }

    enum OptionLoad: Equatable {
        case idle, loading, signedOut
        case failed(String)
    }

    init(
        symbol: String, closes: [DailyClose], benchmark: [DailyClose], levels: PriceLevels?,
        priceNow: Double, isLive: Bool, starting: TradeIdea? = nil
    ) {
        self.symbol = symbol
        self.closes = closes
        self.benchmark = benchmark
        self.levels = levels
        self.priceNow = priceNow
        self.isLive = isLive
        _idea = State(initialValue: starting ?? TradeIdea.starting(.shares, price: priceNow, levels: levels))
    }

    // MARK: Derived

    private var option: TradeOption? {
        guard idea.instrument.isOption, let chain else { return nil }
        return TradeOption(idea.instrument, chain: chain)
    }

    private var payoff: TradePayoff? { TradePayoff(idea: idea, account: accountValue, option: option) }

    private var odds: TradeOdds? {
        TradeOdds.run(idea, closes: closes, priceNow: priceNow, history: history, today: closes.last?.date ?? .now)
    }

    private var timing: TradeTiming { TradeTiming(idea: idea, priceNow: priceNow, levels: levels) }

    private var wind: TradeWind? {
        let horizon = SignalHorizon(rawValue: horizonRaw) ?? .short
        return TechnicalRead(closes: closes, benchmark: benchmark).map {
            TradeWind(read: $0.weighing(horizon), side: idea.instrument.side)
        }
    }

    // MARK: Body

    var body: some View {
        let odds = odds
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    payoffCard(odds)
                    Picker("Instrument", selection: instrument) {
                        ForEach(TradeIdea.Instrument.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("trade-instrument")

                    priceBoxes
                    if let problem = idea.problem {
                        Notice(text: problem, systemImage: "exclamationmark.triangle.fill", tint: .caution)
                            .accessibilityIdentifier("trade-problem")
                    }
                    riskRow
                    references(odds)
                    historyBar
                        .accessibilityIdentifier("trade-history")
                    if let open {
                        clip(open, odds: odds).id("clip")
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.top, 4)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: open) { _, now in
                guard now != nil else { return }
                // No animated scroll when the reader asked for less motion (F2, K11).
                withMotion(reduceMotion) { proxy.scrollTo("clip", anchor: .top) }
            }
        }
        // What Watch did, said above the bar and gone by itself: it never
        // changes the page's height, so the screen still fits (R20). The
        // lasting confirmation is the button ("Watching ✓").
        .overlay(alignment: .bottom) {
            if let watchNote {
                watchNotice(watchNote)
                    .padding(.horizontal, Metrics.screenPadding)
                    .padding(.bottom, 6)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture { withMotion(reduceMotion) { self.watchNote = nil } }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: watchNote)
        .task(id: watchNote) {
            guard watchNote != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { watchNote = nil }
        }
        // Revamp A3b: the way out to the broker; B4: Watch beside it, in
        // the same bar height.
        .bottomBar {
            HStack(spacing: 8) {
                watchButton
                tradeNowButton
            }
        }
        .screenBackground()
        .navigationTitle("Consider a trade")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
        .sheet(item: $note) { MethodSheet(note: $0) }
        .task(id: idea.instrument) { await loadOption() }
        .task { await loadAccountAndPlans() }
        .onChange(of: draft) { _, _ in
            // A changed price or instrument is a different trade.
            if case .problem = watchNote { watchNote = nil }
            if case .saved = watchNote, let draft, session.plans.saved(draft) == nil { watchNote = nil }
        }
        .onChange(of: focus) { _, _ in typed = [:] }
        .sensoryFeedback(.selection, trigger: idea.instrument)
    }

    /// The trade as it would be kept: nil while it cannot be (the prices
    /// are in the wrong order, or an option has no contract yet).
    private var draft: TradeDraft? {
        guard idea.isValid, !idea.instrument.isOption || option != nil else { return nil }
        let quantity: Int?
        switch payoff?.size {
        case .shares(let count)?: quantity = count
        case .contracts(let count)? where count > 0: quantity = count
        default: quantity = nil
        }
        return TradeDraft(
            symbol: symbol, instrument: idea.instrument, entry: idea.entry, giveUp: idea.giveUp, target: idea.target,
            riskPercent: accountValue == nil ? nil : idea.riskPercent, quantity: quantity,
            horizon: SignalHorizon(rawValue: horizonRaw) ?? .short, option: option, priceAtSave: priceNow
        )
    }

    /// Watch: keep the trade, watching. Once kept it reads as what it is
    /// now and opens it, until a price or the instrument changes; a second
    /// tap while the first is out does nothing.
    @ViewBuilder private var watchButton: some View {
        if let draft, let saved = session.plans.saved(draft) {
            NavigationLink {
                TradeDetailView(tradeID: saved.id)
            } label: {
                Label(saved.stateTitle, systemImage: "checkmark")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("trade-watching")
        } else {
            let saving = draft.map { session.plans.isSaving($0) } ?? false
            Button {
                watch()
            } label: {
                if saving {
                    ProgressView()
                } else {
                    Label("Watch", systemImage: "binoculars")
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(draft == nil || saving)
            .accessibilityIdentifier("trade-watch")
        }
    }

    private func watch() {
        guard let draft else { return }
        guard session.isSignedIn else {
            watchNote = .problem("Sign in from the Account tab to keep this trade.")
            return
        }
        Task {
            do throws(APIFailure) {
                if try await session.plans.save(draft, as: .watching) != nil { watchNote = .saved }
            } catch {
                watchNote = .problem(error == .notSignedIn ? "Sign in from the Account tab to keep this trade." : error.message)
            }
        }
    }

    private func watchNotice(_ note: WatchNote) -> some View {
        switch note {
        case .saved:
            // The reminder terms live on the trade's page; here only what
            // would be wrong to leave unsaid.
            let line: String
            switch session.plans.sending {
            case .notSending, .unreadable: line = " " + (session.plans.sending.line ?? "")
            default: line = ""
            }
            return Notice(text: "Saved to Plans.\(line)", systemImage: "checkmark.circle.fill", tint: .brand)
                .background(.bar, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
                .accessibilityIdentifier("trade-watch-note")
        case .problem(let text):
            return Notice(text: text, systemImage: "exclamationmark.triangle.fill", tint: .caution)
                .background(.bar, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
                .accessibilityIdentifier("trade-watch-note")
        }
    }

    /// The broker link (for the size) and the trades (for "already kept"
    /// and what reminders are sent), when nothing has loaded them yet.
    private func loadAccountAndPlans() async {
        guard session.isSignedIn else { return }
        if session.brokerageLink.loadedAt == nil, !session.brokerageLink.isLoading {
            await session.brokerageLink.refresh()
        }
        if session.plans.loadedAt == nil { await session.plans.refresh() }
    }

    /// Disabled while the trade cannot be entered as it stands; the line
    /// under the payoff says why.
    private var tradeNowButton: some View {
        let ticket = TradeTicket(idea: idea, symbol: symbol, priceNow: priceNow, account: accountValue, option: option)
        return NavigationLink {
            if let ticket {
                TradeNowView(ticket: ticket, priceNow: priceNow, isLive: isLive, draft: draft)
            }
        } label: {
            Label("Trade now", systemImage: "arrow.up.forward.app")
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(ticket == nil)
        .accessibilityIdentifier("trade-now")
    }

    /// Changing what is bought starts the three prices again from the key
    /// levels: a put needs them the other way round. The risk is kept.
    private var instrument: Binding<TradeIdea.Instrument> {
        Binding(
            get: { idea.instrument },
            set: { new in
                guard new != idea.instrument else { return }
                idea = TradeIdea.starting(new, price: priceNow, levels: levels, riskPercent: idea.riskPercent)
                typed = [:]
            }
        )
    }

    private func loadOption() async {
        guard idea.instrument.isOption else { return }
        guard session.isSignedIn else { optionLoad = .signedOut; return }
        guard chain == nil else { return }
        optionLoad = .loading
        do {
            chain = try await session.options.chain(symbol)
            optionLoad = .idle
        } catch {
            optionLoad = .failed(OptionsService.message(for: error))
        }
    }

    // MARK: Payoff

    // The card's palette lives in Theme.swift (F1, K14).
    private static let lossInk = Color.darkCardLoss
    private static let gainInk = Color.darkCardGain
    private static let quiet = Color.darkCardQuiet
    private static let dark = Color.darkCard

    private func payoffCard(_ odds: TradeOdds?) -> some View {
        let payoff = payoff
        let blank = payoff == nil || payoff?.contractOverBudget != nil
        return VStack(alignment: .leading, spacing: 2) {
            Text(sizeLine(payoff))
                .font(.caption.weight(.semibold)).foregroundStyle(Self.quiet)
                // At accessibility sizes the line wraps in full and the two
                // outcomes stack, instead of "1.00% o…" and "If the targe…"
                // (F2, C5).
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2).minimumScaleFactor(0.85)
            AdaptiveRow(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(idea.instrument.isOption ? "Most you can lose" : "If the give-up price is hit")
                        .font(.caption).foregroundStyle(Self.quiet)
                    Text(blank ? "—" : amount(-(payoff?.lose ?? 0)))
                        .scaledFont(26, weight: .bold, relativeTo: .title, monospacedDigits: true).foregroundStyle(Self.lossInk)
                        .minimumScaleFactor(0.6).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 0) {
                    Text(idea.instrument.isOption ? "If \(symbol) is at \(Fmt.price(idea.target)) at expiry" : "If the target is reached")
                        .font(.caption).foregroundStyle(Self.quiet)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
                    Text(blank ? "—" : amount(payoff?.make ?? 0))
                        .scaledFont(26, weight: .bold, relativeTo: .title, monospacedDigits: true)
                        .foregroundStyle((payoff?.make ?? 0) < 0 ? Self.lossInk : Self.gainInk)
                        .minimumScaleFactor(0.6).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("trade-payoff")
            AdaptiveRow(alignment: .center, spacing: 8) {
                if !blank, let rate = odds?.odds {
                    let reading = TradeReading(odds: rate, breakEven: idea.breakEven)
                    Text(reading.title)
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(readingColor(reading), in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(Self.dark)
                }
                Text(readLine(payoff, odds))
                    .font(.footnote).foregroundStyle(Color.darkCardInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                infoButton(.breakEven, tint: Color.darkCardInk)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Self.dark, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    /// "NVDA · $145.72 now · 160 shares · 1.00% of $40,000".
    private func sizeLine(_ payoff: TradePayoff?) -> String {
        var parts = ["\(symbol) · \(Fmt.price(priceNow)) \(isLive ? "now" : "at the last close")"]
        if let option {
            parts.append("\(OptionText.strike(option.strike)) \(option.kind == .call ? "call" : "put") \(OptionText.shortDay(option.expiration)) at \(option.isEstimate ? "est. " : "")\(Fmt.price(option.premium))")
        }
        switch payoff?.size {
        case .shares(let count)?:
            parts.append("\(count) shares · \(String(format: "%.2f", idea.riskPercent))% of \(accountMoney(accountValue ?? 0))")
        case .contracts(let count)? where count > 0:
            parts.append(OptionText.contracts(count))
        case .contracts?:
            // None fits the budget: the line under the payoff says so.
            break
        case .perShare?:
            parts.append(unsizedReason == nil ? "per share, no broker linked" : "per share, not sized")
        case .perContract?:
            parts.append(unsizedReason == nil ? "per contract, no broker linked" : "per contract, not sized")
        case nil:
            break
        }
        return parts.joined(separator: " · ")
    }

    private func readLine(_ payoff: TradePayoff?, _ odds: TradeOdds?) -> String {
        if !idea.isValid { return "Check the three prices below." }
        if idea.instrument.isOption {
            switch optionLoad {
            case .signedOut: return "Sign in to price an option."
            case .loading: return "Getting the option's price…"
            case .failed(let message): return message
            case .idle: break
            }
            if option == nil, chain != nil { return "No \(idea.instrument == .call ? "call" : "put") is listed for \(symbol)." }
        }
        guard let payoff else { return "" }
        if let cost = payoff.contractOverBudget, let budget = payoff.budget {
            return "One contract costs \(Fmt.wholeMoney(cost)), more than your \(Fmt.wholeMoney(budget)) risk budget."
        }
        let ratio = String(format: "%.1f to 1", payoff.ratio)
        if let odds, let rate = odds.odds {
            return "\(ratio) · target first \(Fmt.wholePercent(rate)) of \(odds.settled) · needs \(Fmt.wholePercent(idea.breakEven))"
        }
        let needs = Fmt.wholePercent(idea.breakEven)
        return "\(ratio) · needs \(needs) · no try reached either price"
    }

    private func readingColor(_ reading: TradeReading) -> Color {
        switch reading {
        case .ahead: Self.gainInk
        case .about: Color.darkCardNeutral
        case .behind: Self.lossInk
        }
    }

    /// Whole dollars at a size, cents per share or per contract.
    private func amount(_ value: Double) -> String {
        let perUnit = payoff.map { $0.size == .perShare || $0.size == .perContract } ?? true
        let text = perUnit ? Fmt.price(abs(value)) : Fmt.wholeMoney(abs(value))
        return (value < 0 ? "−" : "+") + text
    }

    // MARK: Prices

    private var priceBoxes: some View {
        // Three across; one under another at accessibility sizes, where three
        // columns pushed the page wider than the screen (F2, C5).
        AdaptiveRow(spacing: 8) {
            priceBox("Enter at", .entry, tint: .primary, value: idea.entry) { idea.entry = $0 }
            priceBox("Give up at", .giveUp, tint: .loss, value: idea.giveUp) { idea.giveUp = $0 }
            priceBox("Target", .target, tint: .gain, value: idea.target) { idea.target = $0 }
        }
    }

    private func priceBox(_ title: String, _ field: Field, tint: Color, value: Double, set: @escaping (Double) -> Void) -> some View {
        let step = TradeIdea.step(price: priceNow)
        let text = Binding<String>(
            get: { typed[field] ?? String(format: "%.2f", value) },
            set: { new in
                typed[field] = new
                if let number = Double(new.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "$", with: "")), number > 0 {
                    set((number * 100).rounded() / 100)
                }
            }
        )
        return VStack(spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.inkSecondary)
            TextField(title, text: text)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .focused($focus, equals: field)
                .multilineTextAlignment(.center)
                .font(.body.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
                .frame(height: typeSize.isAccessibilitySize ? nil : 34)
                .frame(minHeight: 34)
                .background(Color.canvas, in: RoundedRectangle(cornerRadius: Metrics.chipRadius))
                .overlay(RoundedRectangle(cornerRadius: Metrics.chipRadius).strokeBorder(Color.hairline))
                .accessibilityIdentifier("trade-\(title)")
            HStack(spacing: 4) {
                stepButton("minus", label: "Lower \(title)") { typed[field] = nil; set(max(0.01, ((value - step) * 100).rounded() / 100)) }
                stepButton("plus", label: "Raise \(title)") { typed[field] = nil; set(((value + step) * 100).rounded() / 100) }
            }
        }
        .padding(5)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Metrics.tileRadius))
        .overlay(RoundedRectangle(cornerRadius: Metrics.tileRadius).strokeBorder(Color.hairline.opacity(0.8)))
    }

    private func stepButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // Sized by the taller glyph, so − and + are the same height at
            // every text size (F3 sweep).
            Image(systemName: "plus").hidden().overlay(Image(systemName: symbol)).font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 38)
                // 44 pt to tap without growing the page, which must still fit
                // the screen (R20; F2, C6).
                .touchTarget(width: 44, height: 38)
        }
        .buttonStyle(.plain)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Metrics.chipRadius))
        .overlay(RoundedRectangle(cornerRadius: Metrics.chipRadius).strokeBorder(Color.hairline))
        .accessibilityLabel(label)
    }

    // MARK: Risk

    @ViewBuilder private var riskRow: some View {
        if let accountValue {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Risk on this trade").font(.subheadline.weight(.semibold)).foregroundStyle(Color.brand)
                    Spacer(minLength: 4)
                    Text("\(String(format: "%.2f", idea.riskPercent))% · \(accountMoney(idea.budget(account: accountValue)))")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                    infoButton(.risk, tint: .brand)
                }
                Slider(value: $idea.riskPercent, in: TradeIdea.riskLimits, step: TradeIdea.riskStep)
                    .accessibilityLabel("Risk on this trade")
                    .accessibilityValue("\(String(format: "%.2f", idea.riskPercent)) percent of the account")
                    .accessibilityIdentifier("trade-risk")
                // The value the size comes from, and when the broker last
                // synced it (the dates-visible rule).
                HStack {
                    Text("0.1%")
                    Spacer()
                    Text(accountLine).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer()
                    Text("5%")
                }
                .font(.caption2).foregroundStyle(Color.brand)
                .accessibilityIdentifier("trade-account-value")
                // A partial total says so beside the size, not only when
                // there is no size: never sized against a figure that silently
                // leaves an account out.
                if let note = sizing.account?.note {
                    Label(note, systemImage: "exclamationmark.circle")
                        .font(.caption2).foregroundStyle(Color.caution)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("trade-account-note")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(Color.brand.opacity(0.10), in: RoundedRectangle(cornerRadius: Metrics.tileRadius))
            .overlay(RoundedRectangle(cornerRadius: Metrics.tileRadius).strokeBorder(Color.brand.opacity(0.35)))
        } else {
            // Jimmy's rule on sizing: with a linked broker, give the size; if
            // not, skip it. No slider that changes nothing. Linked with no
            // usable total says why instead.
            HStack(spacing: 8) {
                Image(systemName: unsizedReason == nil ? "link" : "exclamationmark.circle").foregroundStyle(Color.brand)
                Text(unsizedReason ?? "Link a broker to size this trade").font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                infoButton(.risk, tint: .brand)
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(Color.brand.opacity(0.08), in: RoundedRectangle(cornerRadius: Metrics.tileRadius))
            .accessibilityIdentifier("trade-risk-unlinked")
        }
    }

    private var unsizedReason: String? {
        switch sizing {
        case .unsized(let reason): reason
        case .loading: TradeSizing.loadingLine
        default: nil
        }
    }

    /// Whole units of the account's own currency.
    private func accountMoney(_ value: Double) -> String {
        value.formatted(.currency(code: sizing.account?.currency ?? "USD").precision(.fractionLength(0)))
    }

    /// "of $40,000 · Dec 4": the total and the stalest sync behind it.
    private var accountLine: String {
        guard let account = sizing.account else { return "" }
        let date = account.asOf.map { " · \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? " · date not given"
        return "of \(accountMoney(account.total))\(date)"
    }

    // MARK: Reference cards

    private struct Tile {
        let title: String
        let headline: String
        let detail: String
        let dot: Color
        /// The small bar: how far it fills, in what colour, and where its
        /// mark sits (nil for none), each 0 to 1.
        let fill: Double
        let fillColor: Color
        let mark: Double?
    }

    private func references(_ odds: TradeOdds?) -> some View {
        // Two across; one a row at accessibility sizes, where each card's
        // headline and detail then wrap in full ("At the pr…", "Duratio / n").
        let wide = typeSize.isAccessibilitySize
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: wide ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Reference.allCases) { reference in
                let tile = tile(reference, odds: odds)
                Button {
                    open = open == reference ? nil : reference
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Circle().fill(tile.dot).frame(width: 8, height: 8)
                            Text(tile.title).font(.caption.weight(.bold)).foregroundStyle(.inkSecondary)
                        }
                        Text(tile.headline).font(.subheadline.weight(.bold)).lineLimit(wide ? nil : 1).minimumScaleFactor(0.75)
                        Text(tile.detail).font(.caption2).foregroundStyle(.inkSecondary).lineLimit(wide ? nil : 1).minimumScaleFactor(0.85)
                        MiniBar(fill: tile.fill, color: tile.fillColor, mark: tile.mark).padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: Metrics.tileRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Metrics.tileRadius)
                            .strokeBorder(open == reference ? Color.brand : Color.hairline, lineWidth: open == reference ? 2 : 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(open == reference ? "Closes the working" : "Opens the working")
                .accessibilityIdentifier("trade-card-\(reference.rawValue)")
            }
        }
    }

    private func tile(_ reference: Reference, odds: TradeOdds?) -> Tile {
        // Prices in the wrong order cannot be tried: say that, not that the
        // history is short.
        if !idea.isValid, reference == .odds || reference == .duration {
            return Tile(
                title: reference == .odds ? "Odds" : "Duration", headline: "—", detail: "Check the three prices",
                dot: .inkSecondary, fill: 0, fillColor: .inkSecondary, mark: nil
            )
        }
        switch reference {
        case .timing:
            let timing = timing
            let where_ = timing.isAtPriceNow ? "At the price now"
                : "\(Fmt.percent(abs(timing.gap))) \(timing.gap > 0 ? "above" : "below") now"
            let level = timing.levelAtEntry.map { "Entry sits at the \($0.name.components(separatedBy: " · ").first ?? $0.name)" }
            return Tile(
                title: "Timing", headline: where_, detail: level ?? "Entry is between key levels",
                dot: .inkSecondary, fill: timing.pricePosition, fillColor: Color.brand.opacity(0.4), mark: timing.entryPosition
            )
        case .odds:
            guard let odds, let rate = odds.odds else {
                return Tile(
                    title: "Odds", headline: odds == nil ? "Not enough history" : "None reached a price",
                    detail: "Needs \(Fmt.wholePercent(idea.breakEven))", dot: .inkSecondary, fill: 0, fillColor: .inkSecondary, mark: idea.breakEven
                )
            }
            let reading = TradeReading(odds: rate, breakEven: idea.breakEven)
            let color: Color = reading == .ahead ? .gain : reading == .behind ? .loss : .inkSecondary
            return Tile(
                title: "Odds", headline: "\(Fmt.wholePercent(rate)) reached target",
                detail: "Needs \(Fmt.wholePercent(idea.breakEven)) · \(odds.ranOut) of \(odds.finished) ran out",
                dot: color, fill: rate, fillColor: color, mark: idea.breakEven
            )
        case .duration:
            guard let days = odds?.medianDays else {
                return Tile(title: "Duration", headline: "—", detail: "No try reached either price", dot: .inkSecondary, fill: 0, fillColor: .inkSecondary, mark: nil)
            }
            return Tile(
                title: "Duration", headline: "About \(days) \(days == 1 ? "day" : "days")", detail: "Middle case, trading days",
                dot: .inkSecondary, fill: max(0.04, Double(days) / Double(TradeIdea.timeLimit)), fillColor: Color.brand.opacity(0.4), mark: nil
            )
        case .wind:
            guard let wind, !wind.rows.isEmpty else {
                return Tile(title: "Wind", headline: "Not enough history", detail: "", dot: .inkSecondary, fill: 0, fillColor: .inkSecondary, mark: 0.5)
            }
            let color: Color = wind.with >= 2 ? .gain : wind.against >= 2 ? .loss : .inkSecondary
            return Tile(
                title: "Wind", headline: "\(wind.with) of \(wind.rows.count) with you", detail: "\(wind.horizon.title) signals",
                dot: color, fill: Double(wind.with) / Double(wind.rows.count), fillColor: color, mark: 0.5
            )
        }
    }

    // MARK: History

    private var historyBar: some View {
        // The label beside the shared range control (F2, K13); at
        // accessibility sizes the label sits above it.
        AdaptiveRow(spacing: 4) {
            Text("History").font(.caption).foregroundStyle(.inkSecondary).frame(minWidth: 50, alignment: .leading)
            RangePicker(
                options: Array(TradeHistory.allCases),
                label: { $0.label },
                isSelected: { history == $0 },
                identifier: { "history-\($0.label)" }
            ) { history = $0 }
        }
    }

    // MARK: Clips

    private func clip(_ reference: Reference, odds: TradeOdds?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(clipTitle(reference)).font(.headline)
            switch reference {
            case .timing: ladder
            case .odds: oddsClip(odds)
            case .duration: durationClip(odds)
            case .wind: windClip
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("How it is worked out").eyebrowStyle()
                Text(working(reference, odds: odds)).font(.footnote).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.well, in: RoundedRectangle(cornerRadius: 10))
            Button("Method and source") { note = methodNote(reference) }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityIdentifier("trade-method")
        }
        .padding(12)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Metrics.controlRadius))
        .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius).strokeBorder(Color.brand, lineWidth: 2))
        .accessibilityIdentifier("trade-clip")
    }

    private func clipTitle(_ reference: Reference) -> String {
        switch reference {
        case .timing: "Timing: where your prices sit"
        case .odds: "Odds: what happened when this was tried"
        case .duration: "Duration: how long it took to settle"
        case .wind: "Wind: is momentum with this trade"
        }
    }

    private func methodNote(_ reference: Reference) -> MethodNote {
        switch reference {
        case .timing: .timing
        case .odds: .odds
        case .duration: .duration
        case .wind: .wind
        }
    }

    private func working(_ reference: Reference, odds: TradeOdds?) -> String {
        if !idea.isValid, reference == .odds || reference == .duration {
            return "These prices are in the wrong order, so they cannot be tried. Fix them above."
        }
        switch reference {
        case .timing:
            let timing = timing
            return "Entry \(Fmt.price(idea.entry)) ÷ price now \(Fmt.price(priceNow)) − 1 = \(Fmt.percent(timing.gap, signed: true)). On the small bar, the left end is your give-up price, the right end your target, the black mark your entry, and the blue fill the price now."
        case .odds:
            guard let odds, let rate = odds.odds else {
                return "No try in this range has reached the target or the give-up price yet. Choose a longer range."
            }
            let risk = idea.riskPerShare, both = idea.riskPerShare + idea.rewardPerShare
            return "This entry, give-up price and target were tried from each of \(odds.tried) trading days. \(odds.settled) reached one price or the other, and the target came first on \(odds.reachedTarget): \(odds.reachedTarget) ÷ \(odds.settled) = \(Fmt.wholePercent(rate)). Separately, \(odds.ranOut) of the \(odds.finished) with an outcome ran out of time before either price. Break-even is the give-up distance ÷ both distances: \(Fmt.price(risk)) ÷ \(Fmt.price(both)) = \(Fmt.wholePercent(idea.breakEven)), the black mark on the small bar, and it is about the same tries: those that end at one price or the other."
        case .duration:
            guard let odds, let days = odds.medianDays else { return "No try in this range reached either price." }
            return "The middle of \(odds.settledDays.count) tries that reached the target or the give-up price took \(days) trading \(days == 1 ? "day" : "days") from entry. Tries that ran out of time after \(TradeIdea.timeLimit) days are not in it. The small bar runs from 0 to \(TradeIdea.timeLimit) days."
        case .wind:
            let horizon = SignalHorizon(rawValue: horizonRaw) ?? .short
            let needs = idea.rises ? "up" : "down"
            return "The three signals weighted most for \(horizon.phrase) on the Price tab. This trade needs the price to go \(needs); \(wind?.with ?? 0) of them lean that way. Change short-term or long-term on the Price tab."
        }
    }

    // Timing: the three prices among the key levels.
    private var ladder: some View {
        struct Rung: Identifiable {
            let name: String
            let price: Double
            let color: Color
            let bold: Bool
            var id: String { name }
        }
        var rungs = (levels?.levels ?? []).map { Rung(name: $0.name, price: $0.price, color: .inkSecondary, bold: false) }
        rungs += [
            Rung(name: "Your target", price: idea.target, color: .gain, bold: true),
            Rung(name: "Your entry", price: idea.entry, color: .primary, bold: true),
            Rung(name: "Your give-up price", price: idea.giveUp, color: .loss, bold: true),
            Rung(name: isLive ? "Price now" : "Last close", price: priceNow, color: .brand, bold: true),
        ]
        rungs.sort { $0.price > $1.price }
        return VStack(spacing: 0) {
            ForEach(rungs) { rung in
                HStack(spacing: 10) {
                    Text(Fmt.price(rung.price)).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(rung.color)
                        .frame(width: 84, alignment: .leading)
                    Text(rung.name).font(.subheadline.weight(rung.bold ? .semibold : .regular))
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 30)
                .overlay(alignment: .top) { Rectangle().fill(Color.hairline.opacity(0.6)).frame(height: 0.5) }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // Odds: the most recent winning try drawn, and the last 30 as dots.
    @ViewBuilder private func oddsClip(_ odds: TradeOdds?) -> some View {
        if let odds {
            if let win = odds.latestWin, let example = example(win) {
                VStack(alignment: .leading, spacing: 4) {
                    Chart {
                        ForEach(example.points, id: \.date) { point in
                            LineMark(x: .value("Day", point.date), y: .value("Price", point.close))
                                .foregroundStyle(Color.brand)
                        }
                        RuleMark(y: .value("Target", example.target)).foregroundStyle(Color.gain)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        RuleMark(y: .value("Entry", example.entry)).foregroundStyle(Color.primary)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        RuleMark(y: .value("Give up", example.giveUp)).foregroundStyle(Color.loss)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    }
                    .chartYScale(domain: example.low...example.high)
                    // Axis labels in the app's secondary ink; the default grey
                    // was 3.44 : 1 (F2, K1).
                    .chartYAxis {
                        AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) {
                            AxisGridLine(); AxisTick(); AxisValueLabel().foregroundStyle(Color.inkSecondary)
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 3)) {
                            AxisGridLine(); AxisTick(); AxisValueLabel().foregroundStyle(Color.inkSecondary)
                        }
                    }
                    .frame(height: 110)
                    Text(example.caption).font(.caption).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(example.caption)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("The last \(odds.lastFinished.count) finished tries, oldest first").font(.caption.weight(.semibold)).foregroundStyle(.inkSecondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(14), spacing: 4), count: 15), alignment: .leading, spacing: 4) {
                    ForEach(Array(odds.lastFinished.enumerated()), id: \.offset) { _, result in
                        Circle()
                            .fill(result == .target ? Color.gain : result == .stop ? Color.loss : Color.inkSecondary.opacity(0.45))
                            .frame(width: 14, height: 14)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(dotsLabel(odds))
                Text("Green reached the target first. Red reached the give-up price first. Grey reached neither in \(TradeIdea.timeLimit) trading days.")
                    .font(.caption).foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Text(countsLine(odds)).font(.caption).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("trade-odds-counts")
        } else {
            Notice(text: idea.isValid ? "Not enough price history to try these prices." : "Put the three prices in order to try them.")
        }
    }

    private func dotsLabel(_ odds: TradeOdds) -> String {
        let wins = odds.lastFinished.filter { $0 == .target }.count
        let losses = odds.lastFinished.filter { $0 == .stop }.count
        return "Of the last \(odds.lastFinished.count) finished tries, \(wins) reached the target first, \(losses) the give-up price, and \(odds.lastFinished.count - wins - losses) neither."
    }

    /// Every count, with the days it covers: nothing is hidden behind the
    /// percentage.
    private func countsLine(_ odds: TradeOdds) -> String {
        var parts: [String] = []
        if let from = odds.from, let to = odds.to {
            parts.append("Tries started \(Fmt.tradingDay(from)) to \(Fmt.tradingDay(to)): \(odds.tried) days.")
        }
        if !odds.entryAlwaysReached {
            parts.append("The entry was reached on \(odds.entered) of \(odds.tried) days.")
        }
        parts.append("\(odds.reachedTarget) reached the target, \(odds.gaveUp) the give-up price, \(odds.ranOut) ran out of time.")
        if odds.stillOpen > 0 {
            parts.append("\(odds.stillOpen) \(odds.stillOpen == 1 ? "is" : "are") still open and not counted.")
        }
        return parts.joined(separator: " ")
    }

    private struct Example {
        struct Point { let date: Date; let close: Double }
        let points: [Point]
        let entry: Double
        let giveUp: Double
        let target: Double
        let low: Double
        let high: Double
        let caption: String
    }

    /// The days around one winning try, with that try's own three prices.
    private func example(_ win: BracketTry) -> Example? {
        guard let entered = win.entered, let ended = win.ended, let entry = win.entryPrice,
              let plan = idea.bracket(priceNow: priceNow),
              let first = closes.firstIndex(where: { $0.date >= entered }),
              let last = closes.firstIndex(where: { $0.date >= ended })
        else { return nil }
        let window = closes[max(0, first - 5)...min(closes.count - 1, last + 5)]
        let rise = plan.side == .rise
        let giveUp = entry * (rise ? 1 - plan.stop : 1 + plan.stop)
        let target = entry * (rise ? 1 + plan.target : 1 - plan.target)
        let prices = window.map(\.close) + [giveUp, target, entry]
        let low = prices.min() ?? entry, high = prices.max() ?? entry
        let pad = (high - low) * 0.08
        let days = win.days ?? 0
        return Example(
            points: window.map { Example.Point(date: $0.date, close: $0.close) },
            entry: entry, giveUp: giveUp, target: target, low: low - pad, high: high + pad,
            caption: "The most recent win: entered at \(Fmt.price(entry)) on \(Fmt.tradingDay(entered)), reached the target of \(Fmt.price(target)) on \(Fmt.tradingDay(ended)), \(days) trading \(days == 1 ? "day" : "days") later. Dashed lines: target, entry and give-up price for that try."
        )
    }

    // Duration: a histogram of days to settle.
    @ViewBuilder private func durationClip(_ odds: TradeOdds?) -> some View {
        if let odds, let median = odds.medianDays {
            let counts = odds.binCounts
            let most = max(counts.max() ?? 1, 1)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(TradeOdds.bins.enumerated()), id: \.offset) { index, bin in
                        VStack(spacing: 2) {
                            Text("\(counts[index])").font(.caption2.monospacedDigit()).foregroundStyle(.inkSecondary)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(bin.contains(median) ? Color.primary : Color.brand.opacity(0.4))
                                .frame(height: max(3, 64 * CGFloat(counts[index]) / CGFloat(most)))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 80, alignment: .bottom)
                HStack(spacing: 6) {
                    ForEach(Array(TradeOdds.bins.enumerated()), id: \.offset) { _, bin in
                        Text("\(bin.lowerBound)–\(bin.upperBound)").font(.caption2).foregroundStyle(.inkSecondary).frame(maxWidth: .infinity)
                    }
                }
                Text("Trading days until the target or the give-up price was reached. The dark bar holds the middle case.")
                    .font(.caption).foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Trading days to settle: " + zip(TradeOdds.bins, counts).map { "\($0.lowerBound) to \($0.upperBound) days, \($1)" }.joined(separator: "; "))
        } else {
            Notice(text: idea.isValid ? "No try in this range reached either price." : "Put the three prices in order to try them.")
        }
    }

    // Wind: the weighted signals, each with or against the trade.
    @ViewBuilder private var windClip: some View {
        if let wind {
            VStack(spacing: 0) {
                ForEach(wind.rows) { row in
                    HStack(spacing: 8) {
                        Text(row.signal.title).font(.subheadline)
                        Spacer(minLength: 4)
                        Text(row.signal.value).font(.subheadline.weight(.bold).monospacedDigit())
                        Text(stanceTitle(row.stance))
                            .font(.caption.weight(.bold))
                            .frame(width: 86).padding(.vertical, 3)
                            .background(stanceColor(row.stance).opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(stanceColor(row.stance))
                    }
                    .frame(minHeight: 34)
                    .overlay(alignment: .top) { Rectangle().fill(Color.hairline.opacity(0.6)).frame(height: 0.5) }
                    .accessibilityElement(children: .combine)
                }
                Button("See each one on the chart") { dismiss() }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        } else {
            Notice(text: "Not enough price history for the signals.")
        }
    }

    private func stanceTitle(_ stance: TradeWind.Stance) -> String {
        switch stance {
        case .with: "With you"
        case .against: "Against you"
        case .neutral: "Neutral"
        }
    }

    private func stanceColor(_ stance: TradeWind.Stance) -> Color {
        switch stance {
        case .with: .gain
        case .against: .loss
        case .neutral: .inkSecondary
        }
    }

    // MARK: Pieces

    private func infoButton(_ note: MethodNote, tint: Color) -> some View {
        Button {
            self.note = note
        } label: {
            Image(systemName: "info.circle").font(.body).foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .touchTarget(width: 32, height: 32)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Method and source: \(note.term)")
    }
}

/// A small bar: a fill from the left and an optional black mark.
private struct MiniBar: View {
    let fill: Double
    let color: Color
    let mark: Double?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.well)
                Capsule().fill(color).frame(width: max(0, min(1, fill)) * width)
                if let mark {
                    Rectangle().fill(Color.primary).frame(width: 3, height: 14)
                        .offset(x: max(0, min(1, mark)) * width - 1.5)
                }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
