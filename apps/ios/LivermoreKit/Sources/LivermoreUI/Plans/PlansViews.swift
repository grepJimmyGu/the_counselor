import LivermoreKit
import SwiftUI

// Revamp B4: Plans, at the top of the Actions tab until C3 reshapes it.
// "Needs you" (trades with a reminder not yet read), then every trade with
// its state. A trade opens to its prices, its reminders and what can be done
// with it. Livermore places no order from any of it.

/// Opens a trade's page from a list.
struct PlanRoute: Hashable {
    let id: String
}

/// The Plans part of the Actions list. With no trades it is one quiet line,
/// so the tab reads as it did before for someone who has none.
struct PlansSection: View {
    @Environment(AppSession.self) private var session
    /// The Plans tab (revamp C3): with no trades, say how one gets here.
    var standalone = false

    private var plans: TradePlans { session.plans }

    var body: some View {
        if plans.trades.isEmpty {
            if plans.loadedAt != nil {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Trades you watch or place appear here.", systemImage: "binoculars")
                        if standalone {
                            Text("Open a stock, tap Consider a trade, then Watch or I placed it.")
                        }
                    }
                    .font(.subheadline).foregroundStyle(.inkSecondary)
                    .accessibilityIdentifier("plans-empty")
                }
            } else if let failure = plans.failure {
                Section { Text(failure.message).font(.subheadline).foregroundStyle(.inkSecondary) }
            }
        } else {
            let waiting = plans.needsYou
            if !waiting.isEmpty {
                Section {
                    ForEach(waiting, id: \.id) { trade in
                        NavigationLink(value: PlanRoute(id: trade.id)) { TradeRow(trade: trade, showsReminder: true) }
                            .accessibilityIdentifier("needs-you-row")
                    }
                } header: {
                    Group {
                        Text("Needs you")
                    }
                    .sectionByline() // F4: a section header is a byline
                }
            }
            Section {
                ForEach(ordered, id: \.id) { trade in
                    NavigationLink(value: PlanRoute(id: trade.id)) { TradeRow(trade: trade, showsReminder: false) }
                        .accessibilityIdentifier("plan-row")
                }
            } header: {
                Group {
                    Text("Your trades")
                }
                .sectionByline() // F4: a section header is a byline
            } footer: {
                Group {
                    if let line = plans.sending.line { Text(line) }
                }
                .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
            }
        }
    }

    /// Open trades first (in a trade, then watching), then closed; newest first in each.
    private var ordered: [TradePlan] {
        func rank(_ trade: TradePlan) -> Int {
            switch trade.state {
            case .inTrade: 0
            case .watching: 1
            case .closed: 2
            }
        }
        return plans.trades.sorted { (rank($0), $1.createdAt) < (rank($1), $0.createdAt) }
    }
}

/// One trade: symbol, what is bought, state, and its three prices. In "Needs
/// you" the newest unread reminder takes the last line.
struct TradeRow: View {
    let trade: TradePlan
    let showsReminder: Bool

    var body: some View {
        // The icon beside the text; above it at accessibility sizes, where
        // the text ran under the icon (F3, P1).
        AdaptiveRow(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3).foregroundStyle(tint)
                .frame(width: 42, height: 42)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                // The state on the same line when it fits, under it when the
                // text is large; never broken inside a word.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(trade.symbol).font(.headline.monospaced())
                        Text(trade.whatIsBought).font(.subheadline).lineLimit(1)
                        Spacer(minLength: 6)
                        state
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(trade.symbol).font(.headline.monospaced())
                        Text(trade.whatIsBought).font(.subheadline)
                        state
                    }
                }
                if showsReminder, let reminder = trade.unreadReminders.first {
                    Text(reminder.title).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(priceLine).font(.caption.monospacedDigit()).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var state: some View {
        Text(trade.stateTitle).font(.caption.weight(.semibold)).foregroundStyle(tint)
            .lineLimit(1).fixedSize()
    }

    private var priceLine: String {
        if trade.state == .closed {
            let how = trade.endingTitle ?? "Closed"
            return trade.closedPrice.map { "\(how) · \(Fmt.price($0))" } ?? how
        }
        // A holding was never entered here: its first price is the price
        // when its two prices were set (H3b, R66).
        let first = trade.isHolding ? HoldingText.priceWhenSet : "Entry"
        return "\(first) \(Fmt.price(trade.entry)) · give up \(Fmt.price(trade.giveUp)) · target \(Fmt.price(trade.target))"
    }

    private var icon: String {
        switch trade.state {
        case .watching: "binoculars"
        case .inTrade: "chart.line.uptrend.xyaxis"
        case .closed: "checkmark.circle"
        }
    }

    private var tint: Color {
        if showsReminder { return .brand }
        switch trade.state {
        case .watching: return .brand
        case .inTrade: return .gain
        case .closed: return .inkSecondary
        }
    }
}

// MARK: - A trade's page

/// A trade's prices, its reminders as sent, and what can be done with it.
/// Opening it is reading it: its reminders are marked read.
struct TradeDetailView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let tradeID: String

    @State private var sheet: Sheet?
    @State private var confirmDelete = false
    @State private var problem: String?
    @State private var working = false

    enum Sheet: String, Identifiable {
        case move, placed, close
        var id: String { rawValue }
    }

    private var trade: TradePlan? { session.plans.trade(id: tradeID) }

    var body: some View {
        Group {
            if let trade {
                content(trade)
            } else {
                ContentUnavailableView("This trade is gone", systemImage: "tray",
                                       description: Text("It was deleted, or belongs to another account."))
            }
        }
        .screenBackground()
        .navigationTitle(trade.map { "\($0.symbol) · \($0.stateTitle)" } ?? "Trade")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: tradeID) {
            guard let trade else { return }
            try? await session.plans.markRead(trade)
        }
        .sheet(item: $sheet) { which in
            if let trade {
                NavigationStack {
                    switch which {
                    case .move: MovePricesForm(trade: trade)
                    case .placed: PlacedItForm(mode: .existing(trade))
                    case .close: CloseTradeForm(trade: trade)
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    private func content(_ trade: TradePlan) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                if session.isDemo { SampleDataNotice().padding(.horizontal, 4) }
                Text("Saved \(trade.createdAt.formatted(date: .abbreviated, time: .shortened))").eyebrowStyle()
                    .padding(.horizontal, 4)

                Card("Your plan") {
                    if trade.isHolding {
                        // Shares already held: kept as held, never entered here (H3b).
                        DetailRow("Held", "Shares, already at your broker")
                        if let size = trade.sizeText { DetailRow("Size", size) }
                        DetailRow(HoldingText.priceWhenSet, Fmt.price(trade.entry))
                    } else {
                        DetailRow("Buying", trade.whatIsBought)
                        if let size = trade.sizeText { DetailRow("Size", size) }
                        DetailRow("Entry", Fmt.price(trade.entry))
                    }
                    DetailRow("Give-up price", Fmt.price(trade.giveUp), tint: .loss)
                    DetailRow("Target", Fmt.price(trade.target), tint: .gain)
                    if !trade.isHolding || abs(trade.priceAtSave - trade.entry) >= 0.005 {
                        DetailRow("Price when saved", Fmt.price(trade.priceAtSave))
                    }
                    DetailRow("Horizon", trade.horizon == .long ? "Long-term" : "Short-term")
                }

                if trade.state != .watching {
                    Card(trade.state == .closed ? "How it went" : "In the trade") {
                        if let price = trade.enteredPrice {
                            DetailRow(trade.isHolding ? "Your broker's cost" : "Entered at", Fmt.price(price))
                        }
                        if let at = trade.enteredAt { DetailRow("Recorded", at.formatted(date: .abbreviated, time: .shortened)) }
                        if let ending = trade.endingTitle { DetailRow("Ended", ending) }
                        if let price = trade.closedPrice { DetailRow("Closed at", Fmt.price(price)) }
                        if let at = trade.closedAt { DetailRow("Closed", at.formatted(date: .abbreviated, time: .shortened)) }
                    }
                }

                Card("Reminders") {
                    if trade.allReminders.isEmpty {
                        Text(trade.state == .closed ? "None were sent." : "None yet.")
                            .font(.subheadline).foregroundStyle(.inkSecondary)
                    }
                    // Each as sent: its own words, which already say when.
                    ForEach(trade.allReminders, id: \.id) { reminder in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(reminder.title).font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(reminder.body).font(.footnote).foregroundStyle(.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Sent \(reminder.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2).foregroundStyle(.inkSecondary)
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("trade-reminder")
                    }
                    if trade.state != .closed, let line = session.plans.sending.line {
                        Notice(text: line, systemImage: "bell")
                    }
                }

                if let problem {
                    Notice(text: problem, systemImage: "exclamationmark.triangle.fill", tint: .caution)
                }
                actions(trade)
                NavigationLink {
                    CompanyView(symbol: trade.symbol)
                } label: {
                    Label("\(trade.symbol)'s page", systemImage: "chart.xyaxis.line")
                }
                .buttonStyle(SecondaryButtonStyle())
                Text("Livermore places no order. What you do at your broker is yours to record here.")
                    .font(.footnote).foregroundStyle(.inkSecondary).padding(.horizontal, 4)
            }
            .padding(Metrics.screenPadding)
        }
        .confirmationDialog("Delete this trade?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete(trade) }
        } message: {
            Text("It leaves Plans, with its reminders. This can't be undone.")
        }
    }

    @ViewBuilder private func actions(_ trade: TradePlan) -> some View {
        VStack(spacing: 8) {
            if trade.state == .watching {
                Button { sheet = .placed } label: { Label("I placed it", systemImage: "checkmark.seal") }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("plan-placed")
            }
            if trade.state != .closed {
                Button { sheet = .move } label: { Label("Move a price", systemImage: "arrow.up.and.down") }
                    .buttonStyle(SecondaryButtonStyle())
                Button { sheet = .close } label: { Label("Close, and say how it ended", systemImage: "flag.checkered") }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("plan-close")
            }
            Button(role: .destructive) { confirmDelete = true } label: {
                Label("Delete", systemImage: "trash")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .foregroundStyle(Color.loss)
            .disabled(working)
        }
    }

    private func delete(_ trade: TradePlan) {
        working = true
        Task {
            defer { working = false }
            do throws(APIFailure) {
                try await session.plans.delete(trade)
                dismiss()
            } catch {
                problem = error.message
            }
        }
    }
}

// MARK: - Forms

/// "I placed it": the price the order filled at and how many, both
/// prefilled and editable. From the trade screen it saves a new trade in a
/// trade; from a watched trade it records the entry.
struct PlacedItForm: View {
    enum Mode {
        case new(TradeDraft)
        case existing(TradePlan)
    }

    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let mode: Mode
    var onSaved: ((TradePlan) -> Void)?

    @State private var price = ""
    @State private var quantity = ""
    @State private var problem: String?
    @State private var saving = false

    private var isOption: Bool {
        switch mode {
        case .new(let draft): draft.instrument.isOption
        case .existing(let trade): trade.option != nil
        }
    }

    var body: some View {
        Form {
            Group {
                Section {
                    LabeledContent("Entered at") {
                        TextField("Price", text: $price).numberKeys(decimal: true).multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("placed-price")
                    }
                    LabeledContent(isOption ? "Contracts" : "Shares") {
                        TextField("How many", text: $quantity).numberKeys(decimal: false).multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("placed-quantity")
                    }
                } footer: {
                    Group {
                        Text("The stock's price your order filled at, and how many \(isOption ? "contracts" : "shares"). Livermore has placed nothing; this records what you did at your broker.")
                    }
                    .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                }
                if let problem {
                    Section { Text(problem).foregroundStyle(Color.caution) }
                }
                Section {
                    Button {
                        save()
                    } label: {
                        HStack {
                            Spacer()
                            if saving { ProgressView() } else { Text("Save to Plans").bold() }
                            Spacer()
                        }
                    }
                    .disabled(saving || Double(price) == nil)
                    .accessibilityIdentifier("placed-save")
                }
            }
            // Every card on the app's own surface (F4; finishes K12).
            .listRowBackground(Color.surface)
        }
        .screenBackground()
        .navigationTitle("I placed it")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        }
        .onAppear(perform: prefill)
    }

    private func prefill() {
        guard price.isEmpty else { return }
        switch mode {
        case .new(let draft):
            price = Self.number(draft.entry)
            quantity = draft.quantity.map(String.init) ?? ""
        case .existing(let trade):
            price = Self.number(trade.entry)
            quantity = trade.quantity.map(String.init) ?? ""
        }
    }

    private static func number(_ value: Double) -> String { String(format: "%.2f", value) }

    private func save() {
        guard session.isSignedIn else {
            problem = "Sign in from the Account tab to keep this trade. What you typed stays here."
            return
        }
        guard let entered = Double(price), entered > 0 else { return }
        let count = Int(quantity)
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            do throws(APIFailure) {
                let trade: TradePlan?
                switch mode {
                case .new(let draft):
                    trade = try await session.plans.place(draft, enteredPrice: entered, quantity: count)
                case .existing(let existing):
                    try await session.plans.recordEntry(existing, price: entered, quantity: count)
                    trade = session.plans.trade(id: existing.id)
                }
                if let trade { onSaved?(trade) }
                dismiss()
            } catch {
                problem = error == .notSignedIn
                    ? "Sign in from the Account tab to keep this trade."
                    : error.message
            }
        }
    }
}

/// Move the give-up price or the target, and the entry while watching. On a
/// holding there is no entry: the two prices are judged against the price
/// now, which goes with them (H3b, R67).
struct MovePricesForm: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let trade: TradePlan

    private var priceNow: HoldingPriceNow? {
        HoldingPriceNow.of(symbol: trade.symbol, quote: session.quotes.quotes[trade.symbol.uppercased()],
                           holdings: session.brokerageLink.holdings)
    }

    @State private var entry = ""
    @State private var giveUp = ""
    @State private var target = ""
    @State private var problem: String?
    @State private var saving = false

    var body: some View {
        Form {
            Group {
                Section {
                    if trade.state == .watching {
                        field("Entry", $entry)
                    }
                    if trade.isHolding {
                        LabeledContent("Price now", value: priceNow?.line() ?? "Not read yet")
                            .accessibilityIdentifier("move-price-now")
                    }
                    field("Give-up price", $giveUp)
                    field("Target", $target)
                } footer: {
                    Group {
                        Text(trade.isHolding
                             ? "Each price is judged against the price now, which is kept with them."
                             : trade.state == .watching
                             ? "A moved price can remind you again, at its new level."
                             : "The entry is where you went in; it can't move now. A moved price can remind you again, at its new level.")
                    }
                    .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                }
                if let problem {
                    Section { Text(problem).foregroundStyle(Color.caution) }
                }
                Section {
                    Button { save() } label: {
                        HStack { Spacer(); if saving { ProgressView() } else { Text("Save").bold() }; Spacer() }
                    }
                    .disabled(saving || (trade.isHolding && priceNow == nil))
                }
            }
            // Every card on the app's own surface (F4; finishes K12).
            .listRowBackground(Color.surface)
        }
        .liveQuotes(trade.isHolding ? [trade.symbol.uppercased()] : [])
        .screenBackground()
        .navigationTitle("Move a price")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .onAppear {
            entry = String(format: "%.2f", trade.entry)
            giveUp = String(format: "%.2f", trade.giveUp)
            target = String(format: "%.2f", trade.target)
        }
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField(label, text: text).numberKeys(decimal: true).multilineTextAlignment(.trailing)
        }
    }

    private func changed(_ text: String, from old: Double) -> Double? {
        guard let value = Double(text), abs(value - old) >= 0.005 else { return nil }
        return value
    }

    private func save() {
        let newEntry = trade.state == .watching ? changed(entry, from: trade.entry) : nil
        let newGiveUp = changed(giveUp, from: trade.giveUp)
        let newTarget = changed(target, from: trade.target)
        guard newEntry != nil || newGiveUp != nil || newTarget != nil else { dismiss(); return }
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            do throws(APIFailure) {
                if trade.isHolding {
                    guard let now = priceNow else { return }
                    try await session.plans.moveHolding(trade, giveUp: newGiveUp, target: newTarget, priceNow: now.price)
                } else {
                    try await session.plans.move(trade, entry: newEntry, giveUp: newGiveUp, target: newTarget)
                }
                dismiss()
            } catch {
                problem = error.message
            }
        }
    }
}

/// Close a trade and say how it ended. A trade that was only watched was
/// never in the market, so it can end only as "Something else".
struct CloseTradeForm: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let trade: TradePlan

    @State private var ending: TradeEnding = .other
    @State private var price = ""
    @State private var problem: String?
    @State private var saving = false

    var body: some View {
        let choices = TradeEnding.choices(for: trade)
        Form {
            Group {
                Section {
                    Picker("How it ended", selection: $ending) {
                        ForEach(choices) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Group {
                        Text("How it ended")
                    }
                    .sectionByline() // F4: a section header is a byline
                } footer: {
                    Group {
                        if trade.state == .watching {
                            Text("You never entered this trade, so it closes as something else.")
                        }
                    }
                    .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                }
                if trade.state == .inTrade {
                    Section {
                        LabeledContent("Closed at") {
                            TextField("Optional", text: $price).numberKeys(decimal: true).multilineTextAlignment(.trailing)
                        }
                    } footer: {
                        Group {
                            Text("The stock's price when you closed, if you want it kept.")
                        }
                        .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                    }
                }
                if let problem {
                    Section { Text(problem).foregroundStyle(Color.caution) }
                }
                Section {
                    Button { save() } label: {
                        HStack { Spacer(); if saving { ProgressView() } else { Text("Close the trade").bold() }; Spacer() }
                    }
                    .disabled(saving)
                    .accessibilityIdentifier("close-save")
                }
            }
            // Every card on the app's own surface (F4; finishes K12).
            .listRowBackground(Color.surface)
        }
        .screenBackground()
        .navigationTitle("Close")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .onAppear { ending = choices.first ?? .other }
    }

    private func save() {
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            do throws(APIFailure) {
                try await session.plans.close(trade, ending: ending, price: Double(price))
                dismiss()
            } catch {
                problem = error.message
            }
        }
    }
}

extension View {
    /// The number keyboard on a phone; nothing elsewhere.
    @ViewBuilder func numberKeys(decimal: Bool) -> some View {
        #if os(iOS)
        keyboardType(decimal ? .decimalPad : .numberPad)
        #else
        self
        #endif
    }
}
