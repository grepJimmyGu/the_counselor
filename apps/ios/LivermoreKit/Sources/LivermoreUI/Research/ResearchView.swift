import LivermoreAPI
import LivermoreKit
import SwiftUI

/// Today: Market today, Ask, your stocks, the prices you care about, where
/// money moved, and what you looked at last (revamp E3); search for anything else.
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
                if trimmedQuery.isEmpty {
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
            .navigationDestination(for: AskRoute.self) { _ in AskView() }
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
            AskBar(open: { path.append(AskRoute()) }, signIn: { todaySheet = .signIn })
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
        }
        // The tile block: about a third of the visible height, never over half.
        TodaySections(
            open: { path.append($0) },
            // A quarter of the screen: the height the block had under the inline
            // title. Twice that at accessibility text sizes, so more tiles have
            // room for their move (F1, T6).
            blockHeight: (screenHeight / 4 * (typeSize.isAccessibilitySize ? 2 : 1)).rounded(),
            sheet: $todaySheet
        )

        let recents = watchlist.recents.filter { !watchlist.contains($0.symbol) }
        if !recents.isEmpty {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(recents) { entry in
                            NavigationLink(value: entry.symbol) {
                                Text(entry.symbol)
                                    .font(.subheadline.weight(.semibold).monospaced())
                                    .padding(.horizontal, 14).padding(.vertical, 9)
                                    .background(Color.surface, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.hairline.opacity(0.8), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } header: {
                Text("Recently viewed").foregroundStyle(.inkSecondary) // F1, K1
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
        await loadMonthLines()
    }

    /// The user's stocks (or the largest companies for someone with none),
    /// plus the symbols of open trades.
    private func loadStocks() async {
        let holdings = session.brokerageLink.holdings.map(\.symbol)
        let own = !session.showsOwnStocks
            ? [] : TodayList.combine(watchlist: session.watchlist.symbols, holdings: holdings).symbols
        let traded = session.plans.trades.filter { $0.state != .closed }.map(\.symbol)
        var wanted = own
        for symbol in traded where !wanted.contains(symbol) { wanted.append(symbol) }
        if own.isEmpty {
            async let largest: Void = session.today.refreshLargest()
            async let moves: Void = wanted.isEmpty ? () : session.today.refreshMoves(Array(wanted.prefix(TodayList.most)))
            _ = await (largest, moves)
        } else {
            await session.today.refreshMoves(Array(wanted.prefix(TodayList.most)))
        }
    }

    private func loadSectors(_ always: Bool) async {
        if always || session.today.sectors.isEmpty { await session.today.refreshSectors() }
    }

    private func loadBrokerage() async {
        if session.isSignedIn, session.brokerageLink.loadedAt == nil, !session.brokerageLink.isLoading {
            await session.brokerageLink.refresh()
        }
    }

    /// The month lines for the plain rows on screen: after everything else,
    /// only those not kept yet, with a time limit (MonthLines).
    private func loadMonthLines() async {
        let holdings = session.brokerageLink.holdings.map(\.symbol)
        let watchlist = !session.showsOwnStocks ? [] : session.watchlist.symbols
        let rows = PricesYouCareAbout.rows(trades: PricesYouCareAbout.tradeLevels(session.plans.trades), watchlist: watchlist, holdings: holdings,
                                           watched: session.watchedPrices.levels, moves: session.today.moves)
        let shown = rows.plain.prefix(PricesYouCareAbout.shown).map(\.symbol)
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
