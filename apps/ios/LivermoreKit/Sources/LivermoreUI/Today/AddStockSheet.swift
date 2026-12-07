import LivermoreAPI
import LivermoreKit
import SwiftUI

// Revamp E3: the Add sheet behind both sections' Add buttons. A stock added
// here is followed (the watchlist), so it shows in Your stocks today and in
// Prices you care about. From Prices you care about it also takes a price to
// watch: kept on this device, shown as a distance, never a reminder (R33).

struct AddStockSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    /// Opened from Prices you care about: the price to watch is offered.
    let withPrice: Bool
    /// Closes this sheet and opens the screenshot import.
    let importScreenshot: () -> Void

    @State private var query = ""
    @State private var results: [SymbolMatch] = []
    @State private var searching = false
    @State private var failure: String?
    @State private var picked: SymbolMatch?
    @State private var priceText = ""
    @FocusState private var priceFocused: Bool

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }
    private var level: Double? {
        Double(priceText.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: ""))
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if let picked {
                        chosen(picked)
                    } else {
                        if trimmed.isEmpty {
                            Section {
                                Button(action: importScreenshot) {
                                    Label("Add from a screenshot of Stocks", systemImage: "text.viewfinder")
                                }
                                .accessibilityIdentifier("add-import")
                            } footer: {
                                Group {
                                    Text("Or search for a company or ticker.")
                                }
                                .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                            }
                        } else if let failure {
                            Text(failure).foregroundStyle(.inkSecondary)
                        } else if results.isEmpty && !searching {
                            ContentUnavailableView.search(text: trimmed).listRowBackground(Color.clear)
                        }
                        ForEach(results.filter(ResearchService.isUSListing), id: \.symbol) { match in
                            Button { choose(match) } label: {
                                HStack {
                                    Text(match.symbol).font(.headline.monospaced())
                                    Text(match.name).font(.subheadline).foregroundStyle(.inkSecondary).lineLimit(1)
                                    Spacer()
                                    if session.watchlist.contains(match.symbol) {
                                        Text("Following").font(.caption).foregroundStyle(.inkSecondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("add-result-\(match.symbol)")
                        }
                    }
                }
                // Rows on the app's own surface, the sheet on its canvas (F1, K12).
                .listRowBackground(Color.surface)
            }
            .screenBackground()
            .navigationTitle(withPrice ? "Add a price you care about" : "Add a stock")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .searchable(text: $query, prompt: "Ticker or company")
            #if os(iOS)
            // Cancel stays on screen while the search is active (F1, T8).
            .modifier(KeepToolbarWhileSearching())
            .textInputAutocapitalization(.characters)
            // Tickers and names are Latin text: a pinyin or kana keyboard would
            // send its half-composed text, as on Today's own search.
            .keyboardType(.asciiCapable)
            #endif
            .autocorrectionDisabled()
            .task(id: trimmed) { await search() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                // The title wraps rather than truncating at the largest sizes
                // ("Add a price you care ab…"; F1, T9). Same words.
                ToolbarItem(placement: .principal) {
                    Text(withPrice ? "Add a price you care about" : "Add a stock")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .accessibilityAddTraits(.isHeader)
                }
                #if os(iOS)
                // The decimal pad has no return key: Done puts it away and
                // nothing else; it does not add (F1, T8).
                ToolbarItemGroup(placement: .keyboard) {
                    if priceFocused {
                        Spacer()
                        Button("Done") { priceFocused = false }
                            .accessibilityIdentifier("add-price-done")
                    }
                }
                #endif
            }
        }
    }

    @ViewBuilder
    private func chosen(_ match: SymbolMatch) -> some View {
        Section {
            HStack {
                Text(match.symbol).font(.headline.monospaced())
                Text(match.name).font(.subheadline).foregroundStyle(.inkSecondary).lineLimit(1)
            }
            TextField("Price to watch (optional)", text: $priceText)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .focused($priceFocused)
                .accessibilityIdentifier("add-price")
        } footer: {
            Group {
                Text("Prices you care about shows how far the price is from it. Nothing reminds you.")
            }
            .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
        }
        Section {
            Button("Add \(match.symbol)") { add(match, level: level) }
                .disabled(!priceText.isEmpty && (level ?? 0) <= 0)
                .accessibilityIdentifier("add-confirm")
            Button("Choose another") { picked = nil; priceText = "" }
        }
    }

    private func choose(_ match: SymbolMatch) {
        if withPrice {
            picked = match
            if let watch = session.watchedPrices.level(for: match.symbol) {
                priceText = String(format: "%.2f", watch.level)
            }
            // The keyboard moves from the search to the price.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))
                priceFocused = true
            }
        } else {
            add(match, level: nil)
        }
    }

    private func add(_ match: SymbolMatch, level: Double?) {
        session.follow(match.symbol, name: match.name, watch: level)
        dismiss()
    }

    private func search() async {
        failure = nil
        guard !trimmed.isEmpty else {
            results = []
            return
        }
        searching = true
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do throws(ResearchError) {
            let found = try await session.research.search(trimmed)
            guard !Task.isCancelled else { return }
            results = found
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            failure = error.message
        }
        searching = false
    }
}


#if os(iOS)
/// Keeps the navigation bar, and its Cancel, while the search field is active
/// (iOS 17.1 and later; earlier systems keep their default).
private struct KeepToolbarWhileSearching: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.1, *) {
            content.searchPresentationToolbarBehavior(.avoidHidingContent)
        } else {
            content
        }
    }
}
#endif
