import LivermoreKit
import SwiftUI

// Revamp E3: Market today, the first row of Today. Short cards that scroll
// sideways: the name, the number and the day's move. A card shows the last
// number it had at once, with one time line under the row, and refreshes
// behind (R36). Revamp E4: tapping a card opens its panel under the row;
// tapping it again, or Close, shuts it.

struct MarketTodaySection: View {
    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let edit: () -> Void
    /// Opens a company page (a stock in the panel's Top 3 / Bottom 3).
    let openStock: (String) -> Void
    /// Opens a method card.
    let note: (MethodNote) -> Void

    @State private var openID: String?

    var body: some View {
        let store = session.marketToday
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                // The cards grow with the text size; the row's height follows them.
                HStack(alignment: .top, spacing: 8) {
                    ForEach(store.shown, id: \.id) { entry in
                        Button {
                            withMotion(reduceMotion, .snappy) { openID = openID == entry.id ? nil : entry.id }
                        } label: {
                            MarketCard(entry: entry, quote: session.quotes.quotes[entry.symbol] ?? store.lastQuotes[entry.symbol],
                                       selected: openID == entry.id)
                        }
                        .buttonStyle(.plain)
                    }
                    Button(action: edit) {
                        VStack(spacing: 4) {
                            Image(systemName: "plus.circle").font(.title3)
                            Text("Edit").font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(.brand)
                        .frame(width: 64)
                        .frame(minHeight: 78, maxHeight: .infinity)
                        .background(Color.surface, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Choose what Market today shows")
                    .accessibilityIdentifier("market-edit-card")
                }
                .padding(.horizontal, Metrics.screenPadding)
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("market-today")
            if let id = openID, let entry = store.shown.first(where: { $0.id == id }) {
                MarketPanelView(
                    entry: entry, quote: session.quotes.quotes[entry.symbol] ?? store.lastQuotes[entry.symbol],
                    close: { withMotion(reduceMotion, .snappy) { openID = nil } }, open: openStock, note: note
                )
                .id(id)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            }
        } header: {
            Group {
                AdaptiveRow {
                    Text("Market today")
                    Spacer(minLength: 8)
                    Button("Edit", action: edit)
                        .font(.subheadline)
                        .foregroundStyle(Color.brand)
                        .headerAction()
                        // 44 pt to tap, the same look and the same layout (F1, T1).
                        .touchTarget(width: 24, height: 22)
                        .accessibilityIdentifier("market-edit")
                }
            }
            .sectionByline() // F4: a section header is a byline
        } footer: {
            Group {
                if let line = MarketToday.timeLine(store.newestQuoteTime(live: session.quotes.quotes),
                                                   marketOpen: MarketHours.isOpen(at: .now)) {
                    Text(line).accessibilityIdentifier("market-time")
                }
            }
            .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
        }
    }
}

/// One card: what it is, its number, the day's move (the quote's own change).
private struct MarketCard: View {
    let entry: MarketEntry
    let quote: LiveQuote?
    var selected = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // One line on every card, so the row stays one height (short cards).
            Text(entry.shortName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .truncationMode(.tail)
                // At accessibility sizes the card takes the name's width
                // rather than cutting it ("S&P…"; F1, T2).
                .fixedSize(horizontal: typeSize.isAccessibilitySize, vertical: false)
            if let quote {
                Text(MarketToday.number(quote.price, unit: entry.unit))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.7)
                    // The number never truncates: the card grows to fit it.
                    .fixedSize(horizontal: typeSize.isAccessibilitySize, vertical: false)
                ChangePill(fraction: MarketToday.move(quote), compact: true)
            } else {
                SkeletonBlock(height: 14, width: 70)
                SkeletonBlock(height: 12, width: 44)
            }
        }
        .padding(10)
        // Short cards of one width; at accessibility sizes a card is as wide as
        // its content needs (F1, T2).
        .frame(width: typeSize.isAccessibilitySize ? nil : 124, alignment: .topLeading)
        .frame(minWidth: 124, alignment: .topLeading)
        .frame(minHeight: 78, alignment: .topLeading)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous)
                .strokeBorder(selected ? Color.brand : Color.hairline.opacity(0.6), lineWidth: selected ? 1.5 : 0.5)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("market-card-\(entry.id)")
    }

    private var accessibility: String {
        var parts = [entry.numberIs]
        if let quote {
            parts.append(MarketToday.number(quote.price, unit: entry.unit))
            parts.append(PercentText.signedSpoken(quote.changePercent / 100, decimals: 2) + " today")
        }
        return parts.joined(separator: ", ")
    }
}

/// Search over the catalogue, each entry with a switch. At least one stays on,
/// and the last one says so.
struct MarketSearchSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private static let groups: [(String, String)] = [
        ("broad", "Broad market"), ("international", "International"), ("industry", "Industries"),
        ("sector", "Sectors"), ("commodity", "Commodities"), ("rates", "Rates and the dollar"),
        ("volatility", "Volatility"),
    ]

    private var matches: [MarketEntry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return session.marketToday.entries }
        return session.marketToday.entries.filter { entry in
            [entry.name, entry.shortName, entry.symbol, entry.tracks ?? ""].contains { $0.lowercased().contains(q) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    let found = matches
                    if found.isEmpty {
                        ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
                    }
                    ForEach(Self.groups, id: \.0) { group, title in
                        let rows = found.filter { $0.group == group }
                        if !rows.isEmpty {
                            Section {
                                ForEach(rows, id: \.id) { entry in row(entry) }
                            } header: {
                                Group {
                                    Text(title).sectionByline() // F4
                                }
                                .sectionByline() // F4: a section header is a byline
                            }
                        }
                    }
                }
                // Rows on the app's own surface, the sheet on its canvas (F1, K12).
                .listRowBackground(Color.surface)
            }
            .screenBackground()
            .navigationTitle("Market today")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .searchable(text: $query, prompt: "Index, fund, oil, gold…")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { await session.marketToday.refreshCatalogue() }
        }
    }

    private func row(_ entry: MarketEntry) -> some View {
        let store = session.marketToday
        let on = store.isShown(entry.id)
        let last = on && store.shown.count == 1
        return Toggle(isOn: Binding(get: { store.isShown(entry.id) }, set: { store.setShown(entry.id, $0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.subheadline)
                Text(entry.kind == "index" ? "Index level" : "Fund price · tracks \(entry.tracks ?? "")")
                    .font(.caption).foregroundStyle(.inkSecondary).lineLimit(2)
                if last {
                    Text("At least one stays on").font(.caption).foregroundStyle(.inkSecondary)
                        .accessibilityIdentifier("market-last-on")
                }
            }
        }
        .disabled(last)
        .accessibilityIdentifier("market-toggle-\(entry.id)")
    }
}
