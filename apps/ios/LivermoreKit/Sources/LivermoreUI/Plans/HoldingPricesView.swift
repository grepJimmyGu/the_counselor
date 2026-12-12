import LivermoreKit
import SwiftUI

// Two prices on shares already held (revamp H3b, R66–R73). Opened from the
// holdings line under the answer on "Your trading" (I3; it was on "What to
// change" before that section was removed). Livermore places no order and
// names no stock to act on: the list is the user's own holdings.

struct UncoveredHoldingsRoute: Hashable {}
struct HoldingRoute: Hashable { let symbol: String }

extension View {
    /// Reads the broker link when nothing has read it yet, as "Your trading"
    /// does, so these screens stand on their own.
    func readsBrokerLink() -> some View { modifier(ReadsBrokerLink()) }
}

private struct ReadsBrokerLink: ViewModifier {
    @Environment(AppSession.self) private var session
    func body(content: Content) -> some View {
        content.task {
            let link = session.brokerageLink
            if session.isSignedIn, link.status == nil, !link.isLoading { await link.refresh() }
        }
    }
}

/// The count under the Target and Give-up items, after the facts and the
/// evidence and before the step. Nothing when the count could not be exact.
struct HoldingCoverageRow: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        let coverage = HoldingCoverage.from(link: session.brokerageLink, plans: session.plans)
        if let line = coverage.line {
            if coverage.uncovered.isEmpty {
                Label { Text(line).font(.subheadline).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: "checkmark.circle").foregroundStyle(Color.inkSecondary)
                }
                .accessibilityIdentifier("holding-coverage")
            } else {
                NavigationLink { UncoveredHoldingsView() } label: {
                    Label { Text(line).font(.subheadline).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: "square.stack.3d.up").foregroundStyle(Color.inkSecondary)
                    }
                }
                .accessibilityIdentifier("holding-coverage")
            }
        }
    }
}

/// Each share holding with no kept trade: shares, cost and the price now,
/// each with its time and source.
struct UncoveredHoldingsView: View {
    @Environment(AppSession.self) private var session

    private var coverage: HoldingCoverage { HoldingCoverage.from(link: session.brokerageLink, plans: session.plans) }

    var body: some View {
        let uncovered = coverage.uncovered
        List {
            if session.isDemo { SampleDataNotice().listRowBackground(Color.clear) }
            Section {
                if uncovered.isEmpty {
                    Text(coverage.line ?? HoldingText.noCount)
                        .font(.subheadline).foregroundStyle(.inkSecondary)
                }
                ForEach(uncovered) { held in
                    NavigationLink { HoldingPricesView(symbol: held.symbol) } label: { row(held) }
                        .accessibilityIdentifier("uncovered-\(held.symbol)")
                }
            } header: {
                if let line = coverage.line, !uncovered.isEmpty { Text(line).sectionByline() }
            } footer: {
                if let asOf = HoldingText.asOf(uncovered.first?.asOf) {
                    Text(asOf).foregroundStyle(.inkSecondary)
                }
            }
            .listRowBackground(Color.surface)
        }
        .liveQuotes(uncovered.map(\.symbol))
        .readsBrokerLink()
        .screenBackground()
        .navigationTitle("No kept trade")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func row(_ held: HeldShares) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(held.symbol).font(.headline.monospaced())
            ForEach(Array(held.lots.enumerated()), id: \.offset) { _, lot in
                Text(HoldingText.lot(lot)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if let now = HoldingPriceNow.of(held, quote: session.quotes.quotes[held.symbol]) {
                Text("Price now \(now.line())").font(.caption.monospacedDigit()).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// One holding: what is held, the price now, "Give up at" and "Target", what
/// each comes to on the shares held, and one button that keeps it. No entry,
/// no watching, no order.
struct HoldingPricesView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("price-horizon") private var priceTabHorizon = SignalHorizon.short.rawValue
    let symbol: String

    @State private var giveUp: Double?
    @State private var target: Double?
    @State private var horizon: SignalHorizon?
    @State private var levels: PriceLevels?
    @State private var levelsRead = false
    @State private var typed: [Field: String] = [:]
    @FocusState private var focus: Field?
    @State private var problem: String?
    @State private var saving = false

    enum Field: Hashable { case giveUp, target }

    private var held: HeldShares? {
        HoldingCoverage.shareHoldings(session.brokerageLink.holdings)?.first { $0.symbol == symbol }
    }

    private var priceNow: HoldingPriceNow? {
        held.flatMap { HoldingPriceNow.of($0, quote: session.quotes.quotes[symbol]) }
    }

    /// A share trade on this stock that is not closed: the holding is kept.
    private var kept: TradePlan? {
        session.plans.trades.first {
            $0.state != .closed && $0.instrument == .shares && $0.symbol.uppercased() == symbol
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                if session.isDemo { SampleDataNotice().padding(.horizontal, 4) }
                if let held {
                    holdingCard(held)
                    if let now = priceNow {
                        Card("Price now") {
                            Text(now.line()).font(.subheadline.monospacedDigit())
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("holding-price-now")
                        }
                        if let kept {
                            Notice(text: "\(symbol) already has a kept trade, in Plans.", systemImage: "checkmark.circle")
                            NavigationLink { TradeDetailView(tradeID: kept.id) } label: {
                                Label("Open it", systemImage: "list.bullet.rectangle")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        } else {
                            pricesCard(held, now)
                            horizonCard
                            if let problem {
                                Notice(text: problem, systemImage: "exclamationmark.triangle.fill", tint: .caution)
                            }
                            Button { save(held, now) } label: {
                                if saving { ProgressView() } else { Label("Keep these two prices", systemImage: "checkmark.seal") }
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(saving || giveUp == nil || target == nil)
                            .accessibilityIdentifier("holding-keep")
                        }
                    } else {
                        Notice(text: "The price now could not be read, so no prices can be set yet.",
                               systemImage: "exclamationmark.triangle.fill", tint: .caution)
                    }
                } else {
                    Notice(text: "\(symbol) is not among the share holdings your broker sent.", systemImage: "tray")
                }
                Text("Livermore places no order. The two prices are kept here, against the shares you hold.")
                    .font(.footnote).foregroundStyle(.inkSecondary).padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Metrics.screenPadding)
        }
        .liveQuotes([symbol])
        .readsBrokerLink()
        .screenBackground()
        .navigationTitle(symbol)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
        .onChange(of: focus) { _, _ in typed = [:] }
        .task(id: symbol) { await readLevels() }
        .onAppear { if horizon == nil { horizon = SignalHorizon(rawValue: priceTabHorizon) ?? .short } }
        .onChange(of: priceNow?.price) { _, _ in startPrices() }
    }

    // MARK: What is held (R68)

    private func holdingCard(_ held: HeldShares) -> some View {
        Card("What you hold") {
            ForEach(Array(held.lots.enumerated()), id: \.offset) { _, lot in
                VStack(alignment: .leading, spacing: 2) {
                    if held.lots.count > 1 {
                        Text(accountName(lot.accountID)).font(.caption).foregroundStyle(.inkSecondary)
                    }
                    Text(HoldingText.lot(lot)).font(.subheadline.monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if held.lots.count > 1 {
                Text(HoldingText.costByAccount).font(.footnote).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if held.singleCost == nil {
                Text(HoldingText.noCost).font(.footnote).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let asOf = HoldingText.asOf(held.asOf) {
                Text(asOf).font(.caption).foregroundStyle(.inkSecondary)
                    .accessibilityIdentifier("holding-as-of")
            }
        }
    }

    private func accountName(_ id: String) -> String {
        guard let account = session.brokerageLink.account(id: id) else { return "An account" }
        return [account.institutionName, account.name].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: The two prices

    private func pricesCard(_ held: HeldShares, _ now: HoldingPriceNow) -> some View {
        Card("Your two prices") {
            AdaptiveRow(spacing: 8) {
                priceBox("Give up at", .giveUp, tint: .loss, value: giveUp ?? now.price, step: TradeIdea.step(price: now.price)) { giveUp = $0 }
                priceBox("Target", .target, tint: .gain, value: target ?? now.price, step: TradeIdea.step(price: now.price)) { target = $0 }
            }
            if let giveUp { outcome("Give up at \(Fmt.price(giveUp))", giveUp, held, now) }
            if let target { outcome("Target \(Fmt.price(target))", target, held, now) }
            if let source = levelSource { Text(source).font(.caption).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func outcome(_ title: String, _ price: Double, _ held: HeldShares, _ now: HoldingPriceNow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title), on \(HoldingText.shares(held.totalUnits))").font(.subheadline.weight(.semibold))
            Text(HoldingText.comesTo(price: price, priceNow: now.price, units: held.totalUnits, cost: held.singleCost))
                .font(.subheadline.monospacedDigit()).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// Which key level each price sits on, from the daily closes, as the
    /// trade screen offers them.
    private var levelSource: String? {
        let named = (levels?.levels ?? [])
        func at(_ price: Double?) -> String? {
            guard let price else { return nil }
            return named.first { abs($0.price - price) < 0.005 }?.name
        }
        var parts: [String] = []
        if let name = at(giveUp) { parts.append("the give-up price is at the \(name)") }
        if let name = at(target) { parts.append("the target is at the \(name)") }
        if parts.isEmpty {
            return levelsRead && levels == nil ? "No key levels could be read from the daily closes; the prices start two typical days' range from the price now." : nil
        }
        return "From the daily closes: " + parts.joined(separator: "; ") + "."
    }

    private func priceBox(
        _ title: String, _ field: Field, tint: Color, value: Double, step: Double, set: @escaping (Double) -> Void
    ) -> some View {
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
                .accessibilityIdentifier("holding-\(title)")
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
            Image(systemName: "plus").hidden().overlay(Image(systemName: symbol)).font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 38)
                .touchTarget(width: 44, height: 38)
        }
        .buttonStyle(.plain)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Metrics.chipRadius))
        .overlay(RoundedRectangle(cornerRadius: Metrics.chipRadius).strokeBorder(Color.hairline))
        .accessibilityLabel(label)
    }

    // MARK: Horizon

    private var horizonCard: some View {
        Card("Horizon") {
            Picker("Horizon", selection: Binding(get: { horizon ?? .short }, set: { horizon = $0 })) {
                ForEach(SignalHorizon.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("holding-horizon")
            Text(HoldingText.horizonLine(horizon ?? .short)).font(.footnote).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Reading and saving

    private func readLevels() async {
        if let closes = try? await session.priceHistory.closes(for: symbol) {
            levels = PriceLevels(closes: closes, price: priceNow?.price)
        }
        levelsRead = true
        startPrices(force: true)
    }

    /// The trade screen's own starting prices for shares, until the user
    /// changes one.
    private func startPrices(force: Bool = false) {
        guard let now = priceNow, force || giveUp == nil || target == nil else { return }
        guard typed.isEmpty, focus == nil else { return }
        if !force, giveUp != nil, target != nil { return }
        let idea = TradeIdea.starting(.shares, price: now.price, levels: levels)
        giveUp = idea.giveUp
        target = idea.target
    }

    private func save(_ held: HeldShares, _ now: HoldingPriceNow) {
        guard let giveUp, let target else { return }
        focus = nil
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            do throws(APIFailure) {
                try await session.plans.keepHolding(
                    held, priceNow: now.price, giveUp: giveUp, target: target, horizon: horizon ?? .short
                )
                dismiss()
            } catch {
                problem = error.message
            }
        }
    }
}
