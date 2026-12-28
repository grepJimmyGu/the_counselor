import LivermoreAPI
import LivermoreKit
import SwiftUI

/// Today: Market today, Ask, the grid, Your stocks, Where money moved (L4, M4);
/// search for anything else, with what you looked at last under the field.
struct ResearchView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase

    @State private var query = ""
    @State private var results: [SymbolMatch] = []
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var searchOpen = false
    /// Where the tab has navigated: Today's tiles push onto it.
    @State private var path = NavigationPath()
    /// The screen's height including its safe areas, for the tile block's
    /// fixed frame. The List's own height changes by ~52 pt when the large
    /// title collapses, which re-laid the treemap out mid-scroll and squeezed
    /// small tiles below the size that shows their move (F1, T6); the height
    /// with its insets does not change with the title.
    @State private var screenHeight: Double = 844
    @Environment(\.dynamicTypeSize) private var typeSize
    /// What Today has open: a method card, a sector, the screenshot import.
    @State private var todaySheet: TodaySheet?
    /// Today's first stocks read has finished, plans' stocks included: until
    /// then Your stocks shows its skeleton rather than a list that reorders.
    @State private var stocksSettled = false
    /// Today's load under way: a second trigger (the tab opening and the app
    /// becoming active fire together at launch) joins it.
    @State private var todayLoad: Task<Void, Never>?

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }
    private var watchlist: Watchlist { session.watchlist }
    /// The cards' symbols: the only live quotes Today asks for. Followed
    /// stocks' prices come with their moves.
    private var cardSymbols: [String] { session.marketToday.shownSymbols }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if trimmedQuery.isEmpty, searchOpen {
                    Group { recentlyViewed }.listRowBackground(Color.surface)
                } else if trimmedQuery.isEmpty {
                    // Every card on the app's own surface; in dark mode the
                    // system list grey (#1C1C1E) sat beside it (F1, K12).
                    Group { home }.listRowBackground(Color.surface)
                } else if let searchError {
                    ContentUnavailableView("Search failed", systemImage: "wifi.exclamationmark", description: Text(searchError))
                        .listRowBackground(Color.clear)
                } else if results.isEmpty && !isSearching {
                    ContentUnavailableView.search(text: trimmedQuery).listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(results, id: \.symbol) { match in
                            if ResearchService.isUSListing(match) {
                                NavigationLink(value: match.symbol) { MatchRow(match: match) }
                            } else {
                                // The company page covers US tickers only;
                                // show the listing so the search doesn't
                                // look broken, but don't offer a page that
                                // would fail.
                                MatchRow(match: match).opacity(0.5)
                            }
                        }
                    }
                }
            }
            #if os(iOS)
            .listSectionSpacing(.compact)
            #endif
            .onGeometryChange(for: Double.self) { ($0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom).rounded() } action: { screenHeight = $0 }
            .sheet(item: $todaySheet) { $0.content(present: { todaySheet = $0 }) }
            .screenBackground()
            .navigationTitle("Today")
            .navigationDestination(for: String.self) { symbol in
                CompanyView(symbol: symbol)
            }
            .navigationDestination(for: PlanRoute.self) { TradeDetailView(tradeID: $0.id) }
            .navigationDestination(for: AskRoute.self) { AskView(startSymbol: $0.symbol, startOpen: $0.open) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) { AccountButton() }
            }
            // Always shown: by default iOS hides the field until the list is
            // pulled down, which hides the one thing this tab is for.
            #if os(iOS)
            .searchable(text: $query, isPresented: $searchOpen, placement: .navigationBarDrawer(displayMode: .always), prompt: "Ticker or company")
            .textInputAutocapitalization(.characters)
            // Tickers and company names are Latin text. Without this, a pinyin
            // or kana keyboard sends its half-composed text ("nv id" for
            // "nvid") as the query on every keystroke.
            .keyboardType(.asciiCapable)
            #else
            .searchable(text: $query, isPresented: $searchOpen, prompt: "Ticker or company")
            #endif
            .autocorrectionDisabled()
            .overlay { if isSearching && results.isEmpty { ProgressView() } }
            .task(id: trimmedQuery) { await search() }
            .refreshable {
                if session.isSignedIn { await session.ask.refreshStatus() }
                async let catalogue: Void = session.marketToday.refreshCatalogue(force: true)
                async let quotes: Void = session.quotes.refresh()
                async let today: Void = loadToday(sectors: true)
                _ = await (catalogue, quotes, today)
                // Pulled by hand: the order may take in marks read since.
                session.unusualToday.settleOrder()
            }
            .liveQuotes(cardSymbols)
            // Every card's number is kept on the device, so the next launch
            // draws it at once (R36).
            .onChange(of: session.quotes.quotes) { _, quotes in session.marketToday.remember(quotes) }
            // The catalogue: from the device, re-read in the background at most once a day (R37).
            .task { await session.marketToday.refreshCatalogue() }
            // Today (revamp C2): on opening the tab, on returning to the app,
            // and with the tab's existing quote timer at most once a minute;
            // no second timer. Sectors change once a day: once per open.
            .task { await loadToday(sectors: true) }
            // What Ask can do, read when Today opens; nothing is called signed out.
            .task(id: session.isSignedIn) {
                if session.isSignedIn {
                    await session.ask.refreshStatus()
                    if todaySheet?.id == TodaySheet.signIn.id { todaySheet = nil }
                }
            }
            // The list changed (a star, an import, a removal, a new order):
            // read its moves now rather than at the next refresh.
            .onChange(of: session.watchlist.symbols) { _, _ in Task { await loadToday(sectors: false) } }
            #if DEBUG
            .onAppear {
                if ProcessInfo.processInfo.arguments.contains("-demoImportImage") { todaySheet = .importing }
            }
            #endif
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await loadToday(sectors: false) }
                    if session.isSignedIn { Task { await session.ask.refreshStatus() } }
                }
            }
            .onChange(of: session.quotes.lastChecked) { _, _ in
                guard let last = session.today.checkedAt, Date.now.timeIntervalSince(last) >= 60 else { return }
                Task { await loadToday(sectors: false) }
            }
        }
    }

    @ViewBuilder
    private var home: some View {
        // Market today (revamp E3): first on the screen.
        MarketTodaySection(edit: { todaySheet = .markets }, openStock: { path.append($0) },
                           note: { todaySheet = .note($0) })
        // Ask (revamp D2).
        Section {
            AskBar(open: { path.append(AskRoute()) })
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
        }
        // Your stocks, then Where money moved (Slice L, L4).
        TodaySections(open: { path.append($0) }, openAsk: { path.append($0) }, settled: stocksSettled,
                      sheet: $todaySheet,
                      // A quarter of the screen: the height the block had under the inline
                      // title. Twice that at accessibility text sizes, so more tiles have
                      // room for their move (F1, T6).
                      blockHeight: (screenHeight / 4 * (typeSize.isAccessibilitySize ? 2 : 1)).rounded())
    }

    /// Recently viewed, under the search field while it is focused and empty
    /// (Slice L, L4): it no longer sits on Today beside the list.
    @ViewBuilder
    private var recentlyViewed: some View {
        let recents = watchlist.recents
        if !recents.isEmpty {
            Section {
                ForEach(recents) { entry in
                    NavigationLink(value: entry.symbol) {
                        HStack(spacing: 10) {
                            Text(entry.symbol).font(.headline.monospaced())
                            Text(entry.name).font(.subheadline).foregroundStyle(.inkSecondary).lineLimit(1)
                        }
                    }
                    .accessibilityIdentifier("recent-\(entry.symbol)")
                }
            } header: {
                Text("Recently viewed").sectionByline() // F4
            }
        }
    }

    /// Today's calls, all at once (revamp E3, R36): the stocks and the
    /// sectors together, the brokerage beside them (the tiles never wait for
    /// it), then the stocks again only if holdings brought new symbols. Each
    /// store call is single-flight, so a second trigger joins the first.
    /// Month lines come last, for the rows on screen.
    private func loadToday(sectors: Bool) async {
        if let running = todayLoad {
            await running.value
            return
        }
        let task = Task { await loadTodayNow(sectors: sectors) }
        todayLoad = task
        await task.value
        todayLoad = nil
    }

    private func loadTodayNow(sectors: Bool) async {
        async let stocks: Void = loadStocks()
        async let sectorsDone: Void = loadSectors(sectors)
        async let brokerage: Void = loadBrokerage()
        _ = await (stocks, sectorsDone, brokerage)
        session.noteHoldings()
        let holdings = session.brokerageLink.holdings.map(\.symbol)
        // Holdings brought new symbols, or the device expected holdings and
        // the broker had none: the list changed, so read it again.
        let missing = holdings.filter { session.today.moves[$0] == nil }
        if !session.showsOwnStocks && session.today.largest == nil {
            await loadStocks()
        } else if !missing.isEmpty {
            // Only what the holdings added; the rest was read a moment ago.
            await session.today.refreshMoves(missing)
        }
        // Every card's row, the ones the holdings added and the ones not
        // checked yet (signed in, the server computes ten a request, so a long
        // list fills over a few loads); the order is not changed.
        async let marks: Void = session.unusualToday.load(TodaySections.cards(session).map(\.symbol), signedIn: session.isSignedIn)
        async let lines: Void = loadMonthLines()
        _ = await (marks, lines)
    }

    /// The user's stocks (or the largest companies for someone with none),
    /// plus the symbols of open trades.
    ///
    /// The trades are read by the tab view at launch, at the same moment as
    /// this: the first request used to go out before they had arrived, so a
    /// stock with a plan but not followed got its price from a later
    /// refresh, and its card jumped up the list (Slice L, L4; seen on a real
    /// account). Now the trades are awaited beside the first request (joining
    /// the tab's read, not sending a second), any plan's stock still without
    /// a price is asked for at once, and the list keeps its skeleton until
    /// then, so it first draws in its settled order.
    private func loadStocks() async {
        let holdings = session.brokerageLink.holdings.map(\.symbol)
        let own = !session.showsOwnStocks
            ? [] : TodayList.combine(watchlist: session.watchlist.symbols, holdings: holdings).symbols
        var wanted = own
        for symbol in tradedSymbols where !wanted.contains(symbol) { wanted.append(symbol) }
        let first = Array(wanted.prefix(TodayList.most))
        // "Unusual today" (L2), beside the first prices: its rows decide which
        // cards go first, so it starts with them and is usually answered
        // first (stored rows). The list waits for it at most a second past
        // the prices (a signed-in user's stocks being computed); a mark that
        // arrives later, or for a stock the plans or holdings add, is added
        // without moving a card.
        let unusual = Task { await session.unusualToday.load(own.isEmpty ? first : wanted, signedIn: session.isSignedIn) }
        async let largest: Void = own.isEmpty ? session.today.refreshLargest() : ()
        async let moves: Void = first.isEmpty ? () : session.today.refreshMoves(first)
        async let plans: Void = session.isSignedIn ? session.plans.loadIfNeeded() : ()
        _ = await (largest, moves, plans)
        let missing = tradedSymbols.filter { session.today.moves[$0] == nil && !first.contains($0) }
        if !missing.isEmpty { await session.today.refreshMoves(missing) }
        if !stocksSettled {
            await Self.wait(for: unusual, atMost: .seconds(1))
            session.unusualToday.settleOrder()
        }
        stocksSettled = true
    }

    /// Waits for `task`, or `limit`, whichever is first; the task goes on.
    private static func wait(for task: Task<Void, Never>, atMost limit: Duration) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await task.value }
            group.addTask { try? await Task.sleep(for: limit) }
            await group.next()
            group.cancelAll()
        }
    }

    /// Open trades' symbols, upper-cased, once each.
    private var tradedSymbols: [String] {
        var seen = Set<String>()
        return session.plans.trades.filter { $0.state != .closed }.map { $0.symbol.uppercased() }
            .filter { seen.insert($0).inserted }
    }

    private func loadSectors(_ always: Bool) async {
        if always || session.today.sectors.isEmpty { await session.today.refreshSectors() }
    }

    private func loadBrokerage() async {
        if session.isSignedIn, session.brokerageLink.loadedAt == nil, !session.brokerageLink.isLoading {
            await session.brokerageLink.refresh()
        }
    }

    /// The month lines for the cards on screen: after everything else, only
    /// those not kept yet, with a time limit (MonthLines).
    private func loadMonthLines() async {
        let shown = TodaySections.cards(session).prefix(YourStocks.shown).map(\.symbol)
        if !shown.isEmpty { await session.monthLines.load(Array(shown)) }
    }

    private func search() async {
        let wanted = trimmedQuery
        searchError = nil
        guard !wanted.isEmpty else {
            results = []
            isSearching = false
            return
        }
        isSearching = true
        // Wait for a pause in typing; `.task(id:)` cancels this on each keystroke.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do throws(ResearchError) {
            let found = try await session.research.search(wanted)
            guard !Task.isCancelled else { return }
            results = found
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            searchError = error.message
        }
        isSearching = false
    }
}

private struct MatchRow: View {
    let match: SymbolMatch

    var body: some View {
        HStack(spacing: 12) {
            Text(String(match.symbol.prefix(1)))
                .font(.headline).foregroundStyle(.brand)
                .frame(width: 36, height: 36)
                .background(Color.brand.opacity(0.10), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(match.symbol).font(.headline.monospaced())
                Text(match.name).font(.caption).foregroundStyle(.inkSecondary).lineLimit(1)
                if let region = match.region, region != "United States" {
                    Text(region).font(.caption2).foregroundStyle(.inkSecondary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
