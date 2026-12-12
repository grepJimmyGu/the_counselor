import LivermoreKit
import SwiftUI

// Revamp C2: Today's blocks: your stocks today, prices you care about, and
// where money moved. Revamp E3 put Market today above them, folded the
// watchlist into Prices you care about, and gave both sections an Add button.

/// The three Today blocks, as List sections.
struct TodaySections: View {
    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Opens a company page: a tile is a plain button, not a list link.
    let open: (String) -> Void
    /// The tile block's fixed height.
    let blockHeight: Double

    /// What Today has open over the tab; presented by the tab's list, since
    /// a sheet on a List section does not present.
    @Binding var sheet: TodaySheet?

    @State private var showAll = false
    /// Prices you care about shows every plain row.
    @State private var showAllPrices = false

    private var today: TodayStore { session.today }

    /// The user's own stocks: watchlist (newest first) and broker holdings.
    /// Empty while the watchlist is the untouched starter list and there are
    /// no holdings: then the largest companies are shown, labelled.
    var list: (symbols: [String], total: Int) {
        let holdings = session.brokerageLink.holdings.map(\.symbol)
        if !session.showsOwnStocks { return ([], 0) }
        return TodayList.combine(watchlist: session.watchlist.symbols, holdings: holdings)
    }

    var body: some View {
        stocksSection
        pricesSection
        sectorsSection
    }

    // MARK: Your stocks today

    private var showsLargest: Bool { list.symbols.isEmpty }

    private var tileMoves: [TodayMove] { Self.tileMoves(session) }

    /// The tiles in their order: the user's own stocks, or the largest
    /// companies for a new user; most unusual first, then out-of-date ones,
    /// then those whose normal day is under the floor, unknown last
    /// (`TodayOrder`). Ask's starting questions use the same order.
    static func tileMoves(_ session: AppSession) -> [TodayMove] {
        let holdings = session.brokerageLink.holdings.map(\.symbol)
        let own = !session.showsOwnStocks
            ? [] : TodayList.combine(watchlist: session.watchlist.symbols, holdings: holdings).symbols
        let symbols = own.isEmpty ? (session.today.largest?.companies.map(\.symbol) ?? []) : own
        let moves = symbols.compactMap { session.today.moves[$0] ?? TodayMove(symbol: $0) }
        return TodayOrder.rank(moves)
    }

    @ViewBuilder private var stocksSection: some View {
        let moves = tileMoves
        let shown = showAll ? moves : Array(moves.prefix(6))
        Section {
            if today.moves.isEmpty, today.movesFailure == nil, !moves.isEmpty {
                SkeletonBlock(height: 120).listRowBackground(Color.clear)
            } else if let failure = today.movesFailure, today.moves.isEmpty {
                Text(failure.message).font(.subheadline).foregroundStyle(.inkSecondary)
            } else {
                TileBlock(moves: shown, open: open)
                    .frame(height: blockHeight)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("today-tiles")
            }
            if moves.count > 6 {
                Button(showAll ? "Show the six most unusual" : "Show all \(moves.count)") {
                    withMotion(reduceMotion) { showAll.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("today-show-all")
            }
            if showsLargest {
                Button { sheet = .add(withPrice: false) } label: {
                    Label("Add your own stocks to see them here", systemImage: "magnifyingglass")
                        .font(.subheadline)
                }
                .accessibilityIdentifier("today-add-own")
            }
        } header: {
            Group {
                AdaptiveRow {
                    if showsLargest {
                        Text("Largest companies\(today.largest?.readRange.map { " · market values read \($0)" } ?? "")")
                    } else {
                        Text("Your stocks · \(MoveWording.label(marketOpen: today.marketOpen, sessionDate: today.sessionDate))")
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 12) {
                        Button { sheet = .note(.unusualToday) } label: { Image(systemName: "info.circle") }
                            .foregroundStyle(Color.brand)
                            .headerAction()
                            // 44 pt to tap, the same look and the same layout (F1, T1).
                            .touchTarget(width: 24, height: 22)
                            .accessibilityLabel("How unusual today is worked out")
                        Button("Add") { sheet = .add(withPrice: false) }
                            .font(.subheadline)
                            .foregroundStyle(Color.brand)
                            .headerAction()
                            // 44 pt to tap, the same look and the same layout (F1, T1).
                            .touchTarget(width: 24, height: 22)
                            .accessibilityIdentifier("today-stocks-add")
                    }
                }
            }
            .sectionByline() // F4: a section header is a byline
        } footer: {
            Group {
                VStack(alignment: .leading, spacing: 2) {
                    Text(MoveWording.header(marketOpen: today.marketOpen, sessionDate: today.sessionDate))
                    if let checked = today.checkedAt {
                        Text("Checked \(checked.formatted(date: .omitted, time: .shortened))")
                    }
                    if !showsLargest, list.total > TodayList.most {
                        Text("Showing the \(TodayList.most) most recently added of \(list.total).")
                    }
                    if showsLargest {
                        Text("These are not your stocks: the largest companies on Livermore's large-company list, by market value. The order is as exact as the dates the values were read.")
                    }
                }
            }
            .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
        }
    }

    // MARK: Prices you care about

    /// Every followed stock: rows with a level first, nearest first; then the
    /// rest, most unusual move first. An untouched starter list isn't the
    /// user's and isn't shown.
    var priceRows: PricesYouCareAbout.Rows {
        let holdings = session.brokerageLink.holdings.map(\.symbol)
        // The tiles' rule: an untouched starter list with no holdings isn't
        // the user's; with holdings, the list shows as it does in the tiles.
        let watchlist = !session.showsOwnStocks ? [] : session.watchlist.symbols
        return PricesYouCareAbout.rows(trades: PricesYouCareAbout.tradeLevels(session.plans.trades), watchlist: watchlist, holdings: holdings,
                                       watched: session.watchedPrices.levels, moves: today.moves)
    }

    @ViewBuilder private var pricesSection: some View {
        let rows = priceRows
        let plain = showAllPrices ? rows.plain : Array(rows.plain.prefix(PricesYouCareAbout.shown))
        Section {
            if rows.levels.isEmpty && rows.plain.isEmpty {
                Text("Prices from trades you watch, and the stocks you follow, appear here.")
                    .font(.subheadline).foregroundStyle(.inkSecondary)
                    .accessibilityIdentifier("today-prices-empty")
            }
            ForEach(rows.levels) { level in
                switch level.source {
                case .trade(let id, let name):
                    NavigationLink(value: PlanRoute(id: id)) {
                        LevelRow(symbol: level.symbol, name: name, level: level.level, move: today.moves[level.symbol])
                    }
                case .watched:
                    Button { open(level.symbol) } label: {
                        LevelRow(symbol: level.symbol, name: "Watching", level: level.level, move: today.moves[level.symbol])
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        if session.watchlist.contains(level.symbol) {
                            Button("Remove", role: .destructive) { session.unfollow(level.symbol) }
                                .tint(.loss)
                        }
                        Button("Stop watching") { session.watchedPrices.remove(level.symbol) }
                    }
                    .accessibilityIdentifier("today-watched-\(level.symbol)")
                }
            }
            ForEach(plain) { row in
                Button { open(row.symbol) } label: {
                    FollowedRow(symbol: row.symbol, name: name(of: row.symbol), move: today.moves[row.symbol],
                                line: session.monthLines.lines[row.symbol])
                }
                .buttonStyle(.plain)
                .swipeActions {
                    // A holding is the broker's: it can't be removed here.
                    if row.follow == .watchlist {
                        Button("Remove", role: .destructive) { session.unfollow(row.symbol) }
                            .tint(.loss)
                    }
                }
                .accessibilityIdentifier("today-followed-\(row.symbol)")
            }
            if rows.plain.count > PricesYouCareAbout.shown {
                Button(showAllPrices ? "Show \(PricesYouCareAbout.shown)" : "Show all \(rows.plain.count)") {
                    withMotion(reduceMotion) { showAllPrices.toggle() }
                    if showAllPrices {
                        let all = rows.plain.map(\.symbol)
                        Task { await session.monthLines.load(all) }
                    }
                }
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("today-prices-show-all")
            }
        } header: {
            Group {
                AdaptiveRow {
                    Text("Prices you care about")
                    Spacer(minLength: 8)
                    Button("Add") { sheet = .add(withPrice: true) }
                        .font(.subheadline)
                        .foregroundStyle(Color.brand)
                        .headerAction()
                        // 44 pt to tap, the same look and the same layout (F1, T1).
                        .touchTarget(width: 24, height: 22)
                        .accessibilityIdentifier("today-prices-add")
                }
            }
            .sectionByline() // F4: a section header is a byline
        }
    }

    private func name(of symbol: String) -> String? {
        // Holdings carry no company name: the row shows the ticker alone.
        session.watchlist.entries.first { $0.symbol == symbol }?.name
    }

    // MARK: Where money moved

    @ViewBuilder private var sectorsSection: some View {
        Section {
            if today.sectors.isEmpty {
                if let failure = today.sectorsFailure {
                    Text(failure.message).font(.subheadline).foregroundStyle(.inkSecondary)
                } else {
                    SkeletonBlock(height: 60).listRowBackground(Color.clear)
                }
            }
            ForEach(today.sectors, id: \.etf) { row in
                Button { sheet = .sector(row) } label: { SectorRow(sector: row, behind: SectorFreshness.behind(row, among: today.sectors)) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("today-sector")
            }
        } header: {
            Group {
                AdaptiveRow {
                    Text("Where money moved")
                    Spacer(minLength: 8)
                    Button { sheet = .note(.moneyFlow) } label: { Image(systemName: "info.circle") }
                        .foregroundStyle(Color.brand)
                        .headerAction()
                        // 44 pt to tap, the same look and the same layout (F1, T1).
                        .touchTarget(width: 24, height: 22)
                        .accessibilityLabel("How money moved is worked out")
                }
            }
            .sectionByline() // F4: a section header is a byline
        } footer: {
            Group {
                if let through = today.sectors.compactMap(\.asOf).max().flatMap(MoveWording.day) {
                    Text("Weekly, money out to money in, through \(through.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())). The last week may be part of one.")
                }
            }
            .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
        }
    }
}

extension TodaySector: Identifiable {
    public var id: String { etf }
}

/// What Today can open over the tab.
enum TodaySheet: Identifiable {
    case note(MethodNote)
    case sector(TodaySector)
    case importing
    /// Add a stock; from Prices you care about, with a price to watch.
    case add(withPrice: Bool)
    /// Choose what Market today shows.
    case markets
    /// From the Ask bar, signed out.
    case signIn

    var id: String {
        switch self {
        case .note(let note): "note-\(note.term)"
        case .sector(let sector): "sector-\(sector.etf)"
        case .importing: "import"
        case .signIn: "sign-in"
        case .add(let withPrice): withPrice ? "add-price" : "add"
        case .markets: "markets"
        }
    }

    /// `present` swaps the sheet: the Add sheet's screenshot button closes it
    /// and opens the import.
    @MainActor @ViewBuilder func content(present: @escaping (TodaySheet?) -> Void) -> some View {
        switch self {
        case .add(let withPrice): AddStockSheet(withPrice: withPrice, importScreenshot: { present(.importing) })
        case .markets: MarketSearchSheet()
        case .note(let note): MethodSheet(note: note)
        case .sector(let sector): SectorSheet(sector: sector)
        case .importing: ScreenshotImportView()
        case .signIn: SignInView()
        }
    }
}

// MARK: - Tiles

/// The tile block: a squarified treemap in a frame that never grows.
struct TileBlock: View {
    let moves: [TodayMove]
    let open: (String) -> Void

    var body: some View {
        GeometryReader { geo in
            let bounds = TileLayout.Rect(x: 0, y: 0, width: geo.size.width, height: geo.size.height)
            let rects = TileLayout.squarify(moves.map(\.style.weight), in: bounds)
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(moves, rects)), id: \.0.symbol) { move, rect in
                    Button { open(move.symbol) } label: {
                        Tile(move: move, width: rect.width, height: rect.height)
                    }
                    .buttonStyle(.plain)
                    .frame(width: max(rect.width - 3, 0), height: max(rect.height - 3, 0))
                    .offset(x: rect.x + 1.5, y: rect.y + 1.5)
                }
            }
        }
        .padding(.horizontal, Metrics.screenPadding - 1.5)
    }
}

private struct Tile: View {
    let move: TodayMove
    let width: Double
    let height: Double

    private var style: TileStyle { move.style }

    private var fill: Color {
        let alpha = [0.0, 0.16, 0.32, 0.55, 0.8][style.strength]
        switch style.direction {
        case .up: return Color.gain.opacity(alpha)
        case .down: return Color.loss.opacity(alpha)
        case .flat: return Color.well
        }
    }

    private var ink: Color { style.strength >= 4 ? .white : .primary }

    /// The reader's text size relative to the default, for the tile's
    /// thresholds (F1, T6).
    @ScaledMetric(relativeTo: .caption) private var textScale: Double = 1

    @ViewBuilder private var moveText: some View {
        if let pct = move.movePct {
            Text(PercentText.signed(pct, decimals: 1))
                .font(.caption.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                // Never below 10 pt (caption is 12 pt at the default size).
                .minimumScaleFactor(10 / 12)
        }
    }

    var body: some View {
        let fit = TileText.fitting(width: width, height: height, scale: textScale)
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(move.symbol).font(.subheadline.weight(.bold).monospaced()).lineLimit(1).minimumScaleFactor(0.6)
                if fit == .wide { moveText }
            }
            if fit == .full || fit == .symbolAndMove { moveText }
            if fit == .full {
                Group {
                    if style.isStale, let through = move.rangeThrough.flatMap(MoveWording.day) {
                        Text("normal day from \(through.formatted(.dateTime.month(.abbreviated).day()))")
                    } else if let text = TileStyle.caption(move) {
                        Text(text)
                    } else {
                        Text("—")
                    }
                }
                .font(.caption2)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(ink)
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            if style.isStale {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.inkSecondary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        // Large text never spills past the tile's edge.
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
    }

    private var accessibility: String {
        var parts = [move.symbol]
        if let pct = move.movePct { parts.append(PercentText.signedSpoken(pct, decimals: 1)) }
        if let text = TileStyle.ratioText(move.ratio) { parts.append(text) }
        if style.isStale { parts.append("normal day out of date") }
        if let text = TileStyle.exDividendText(move) { parts.append(text) }
        if let reason = move.reason { parts.append(reason) }
        return parts.joined(separator: ", ")
    }
}

// MARK: - A followed stock

/// A followed stock: who, the month's shape, the price and the day's move.
private struct FollowedRow: View {
    let symbol: String
    let name: String?
    let move: TodayMove?
    let line: [Double]?

    var body: some View {
        // Side by side; one under another at accessibility sizes, where the
        // name read "Alph…" and the change wrapped (F1, T5).
        AdaptiveRow(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(symbol).font(.headline.monospaced())
                if let name { Text(name).font(.caption).foregroundStyle(.inkSecondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            if let line, line.count > 1 {
                Sparkline(values: line).frame(width: 64, height: 28)
            }
            VStack(alignment: .trailing, spacing: 3) {
                if let price = move?.price {
                    Text(Fmt.price(price)).font(.subheadline.weight(.semibold).monospacedDigit())
                } else if move == nil {
                    SkeletonBlock(height: 14, width: 60)
                } else {
                    Text("—").font(.subheadline).foregroundStyle(.inkSecondary)
                }
                ChangePill(fraction: move?.movePct, compact: true)
                if let text = TileStyle.exDividendText(move) {
                    Text(text).font(.caption2).foregroundStyle(.inkSecondary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minWidth: 84, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - A level

private struct LevelRow: View {
    let symbol: String
    let name: String
    let level: Double
    let move: TodayMove?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // At accessibility sizes the ticker, the level and the price each
            // take a line; side by side they broke into one-letter columns.
            AdaptiveRow {
                Text(symbol).font(.headline.monospaced())
                Text("\(name) \(Fmt.price(level))").font(.subheadline)
                Spacer(minLength: 8)
                if let price = move?.price {
                    Text(Fmt.price(price)).font(.subheadline.weight(.semibold).monospacedDigit())
                        .lineLimit(1).fixedSize()
                }
            }
            if let price = move?.price, price > 0 {
                let gap = level - price
                GeometryReader { geo in
                    // How close: full when at the level, empty at three normal
                    // days away (or 10% when the normal day is unknown).
                    let reach = (move?.range).map { 3 * $0 } ?? price * 0.10
                    let closeness = max(0, 1 - abs(gap) / max(reach, 0.01))
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.well)
                        Capsule().fill(Color.brand.opacity(0.7)).frame(width: geo.size.width * closeness)
                    }
                }
                .frame(height: 6)
                Text(distance(gap: gap, price: price))
                    .font(.caption).foregroundStyle(.inkSecondary)
            } else {
                Text("No price right now.").font(.caption).foregroundStyle(.inkSecondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func distance(gap: Double, price: Double) -> String {
        let direction = gap >= 0 ? "above" : "below"
        var text = "\(Fmt.price(abs(gap))) \(direction) the price (\(String(format: "%.1f", abs(gap) / price * 100))%)"
        if let range = move?.range, range > 0 {
            text += String(format: " · %.1f normal days away", abs(gap) / range)
        }
        return text
    }
}

// MARK: - A sector

struct SectorRow: View {
    let sector: TodaySector
    /// The sector's own day when its figures run to an earlier day than the
    /// section's footer names (R45); nil when it is in step.
    var behind: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the name sits above the weeks and the value,
        // so neither is cut nor wrapped a character a line (F1, T4).
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            // One line always: a name is one or two words, and a word must not
            // break ("Communicati / on"); at the largest sizes it shrinks.
            Text(sector.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                .minimumScaleFactor(stacked ? 0.5 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                HStack(spacing: 3) {
                    ForEach(Array(sector.weeks.suffix(5).enumerated()), id: \.offset) { _, week in
                        WeekSquare(cmf: week.cmf).frame(width: 18, height: 18)
                    }
                }
                .accessibilityHidden(true)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(sector.return5d.map { PercentText.signed($0, decimals: 1) } ?? "—")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle((sector.return5d ?? 0).changeColor(shownTo: 1))
                        .lineLimit(1)
                        .fixedSize()
                    // Only on a row that is behind the footer's date: the day
                    // its figure and its weekly squares run to (R45).
                    if let marker = behind.flatMap(SectorFreshness.marker) {
                        Text(marker).font(.caption2).foregroundStyle(.inkSecondary)
                            .lineLimit(1).fixedSize()
                            .accessibilityIdentifier("sector-behind-\(sector.etf)")
                    }
                }
                .frame(minWidth: 54, alignment: .trailing)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(sector.name). \(SectorRow.reading(sector)). Five days \(behind.flatMap(SectorFreshness.spoken).map { $0 + ", " } ?? "")\(sector.return5d.map { PercentText.signedSpoken($0, decimals: 1) } ?? "unknown").")
    }

    /// From money out (red) to money in (green), in four steps each way.
    static func color(_ cmf: Double?) -> Color {
        guard let cmf else { return Color.well }
        let size = abs(cmf)
        let alpha = size < 0.05 ? 0.15 : size < 0.15 ? 0.35 : size < 0.3 ? 0.6 : 0.85
        return (cmf >= 0 ? Color.gain : Color.loss).opacity(alpha)
    }

    /// "Money in four of five weeks".
    static func reading(_ sector: TodaySector) -> String {
        let weeks = sector.weeks.suffix(5).compactMap(\.cmf)
        guard !weeks.isEmpty else { return "No weekly reading" }
        let inflow = weeks.filter { $0 > 0 }.count
        let words = ["none", "one", "two", "three", "four", "five"]
        let count = weeks.count
        if inflow * 2 >= count {
            return "Money in \(words[min(inflow, 5)]) of \(words[min(count, 5)]) weeks"
        }
        return "Money out \(words[min(count - inflow, 5)]) of \(words[min(count, 5)]) weeks"
    }
}

/// A sector's stocks, most unusual first, with how many of how many.
struct SectorSheet: View {
    static func weekLabel(_ week: TodayWeek) -> String {
        MoveWording.day(week.weekStart).map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? ""
    }

    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let sector: TodaySector

    @State private var stocks: SectorStocks?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(SectorRow.reading(sector)).font(.subheadline)
                            // The same marker as the row, when this sector's
                            // weeks run to an earlier day than the rest (R45).
                            if let day = SectorFreshness.behind(sector, among: session.today.sectors),
                               let marker = SectorFreshness.marker(day) {
                                Text(marker).font(.caption2).foregroundStyle(.inkSecondary)
                                    .accessibilityLabel(SectorFreshness.spoken(day) ?? marker)
                                    .accessibilityIdentifier("sector-sheet-behind")
                            }
                        }
                        // Five columns; when a week's date can't fit its column
                        // on one line (the largest sizes), one week a row
                        // instead of "No / v 2" (F1, T4).
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                ForEach(Array(sector.weeks.suffix(5).enumerated()), id: \.offset) { _, week in
                                    VStack(spacing: 3) {
                                        WeekSquare(cmf: week.cmf).frame(height: 18)
                                        Text(Self.weekLabel(week)).font(.caption2).foregroundStyle(.inkSecondary)
                                            .lineLimit(1).fixedSize()
                                    }
                                }
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(sector.weeks.suffix(5).enumerated()), id: \.offset) { _, week in
                                    HStack(spacing: 8) {
                                        WeekSquare(cmf: week.cmf).frame(width: 28, height: 28)
                                        Text(Self.weekLabel(week)).font(.caption2).foregroundStyle(.inkSecondary)
                                    }
                                }
                            }
                        }
                    }
                    Section {
                        if let stocks {
                            ForEach(stocks.stocks, id: \.symbol) { move in
                                NavigationLink(value: move.symbol) { StockMoveRow(move: move) }
                            }
                        } else if let failure {
                            Text(failure).foregroundStyle(.inkSecondary)
                        } else {
                            ProgressView()
                        }
                    } header: {
                        Group {
                            if let stocks {
                                let when = MoveWording.label(marketOpen: stocks.marketOpen, sessionDate: stocks.stocks.compactMap(\.sessionDate).max())
                                    .replacingOccurrences(of: "'s move", with: "")
                                Text("Changing most \(when == "Today" ? "today" : "on \(when)") · \(stocks.stocks.count) of \(stocks.universeCount) on \(stocks.universe ?? "Livermore's large-company list")")
                            }
                        }
                        .sectionByline() // F4: a section header is a byline
                    } footer: {
                        Group {
                            if let stocks {
                                Text(MoveWording.header(marketOpen: stocks.marketOpen, sessionDate: stocks.stocks.compactMap(\.sessionDate).max())
                                     + ". A dashed figure's normal day is out of date; it is listed after the current ones."
                                     + (stocks.unassigned > 0 ? " \(stocks.unassigned) on the list have no sector and appear in none." : ""))
                            }
                        }
                        .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                    }
                }
                // Rows on the app's own surface, the sheet on its canvas (F1, K12).
                .listRowBackground(Color.surface)
            }
            .screenBackground()
            .navigationTitle(sector.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationDestination(for: String.self) { CompanyView(symbol: $0) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                do throws(APIFailure) {
                    stocks = try await session.today.stocks(in: sector.etf)
                } catch {
                    failure = error.message
                }
            }
        }
    }
}

private struct StockMoveRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let move: TodayMove

    var body: some View {
        // Side by side; one under the other at accessibility sizes, where the
        // ticker broke across lines ("KLA / C") beside the values.
        let stacked = typeSize.isAccessibilitySize
        AdaptiveRow {
            HStack {
                Text(move.symbol).font(.headline.monospaced()).lineLimit(1).fixedSize()
                if move.style.isStale {
                    Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.inkSecondary)
                        .accessibilityLabel("normal day out of date")
                }
            }
            if !stacked { Spacer() }
            VStack(alignment: stacked ? .leading : .trailing, spacing: 1) {
                Text(move.movePct.map { PercentText.signed($0, decimals: 1) } ?? "—")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle((move.movePct ?? 0).changeColor(shownTo: 1))
                Text(TileStyle.caption(move) ?? (move.reason ?? "—"))
                    .font(.caption).foregroundStyle(.inkSecondary)
                    .overlay(alignment: .bottom) {
                        if move.style.isStale {
                            Rectangle().stroke(style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(height: 1).offset(y: 2)
                        }
                    }
                if let text = TileStyle.exDividendText(move) {
                    Text(text).font(.caption2).foregroundStyle(.inkSecondary)
                        .multilineTextAlignment(stacked ? .leading : .trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        // Clear of the dashed underline an out-of-date caption carries.
                        .padding(.top, 4)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}


/// One week of money flow: the colour from money out (red) to money in
/// (green), and a mark that says the same thing without colour (R44; F1, T7).
struct WeekSquare: View {
    let cmf: Double?

    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(SectorRow.color(cmf))
            .overlay {
                if let cmf {
                    Image(systemName: cmf >= 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(abs(cmf) >= 0.15 ? Color.white : Color.primary.opacity(0.75))
                }
            }
    }
}
