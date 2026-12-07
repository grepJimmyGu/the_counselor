import Charts
import LivermoreKit
import os
import SwiftUI

// Revamp E4: the panel under Market today's cards. The number, its change and
// the dates they refer to; a chart per range; a slide reads a date, a hold
// then slide selects a range that can be zoomed; Top 3 and Bottom 3.

#if DEBUG
/// "panel tap" and "chart drawn", for measuring tap to chart on the simulator.
let panelTiming = Logger(subsystem: "com.livermorealpha.app", category: "timing")
#endif

struct MarketPanelView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    /// At accessibility text sizes a row stacks rather than truncating (F1, T3).
    private var row: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
    }
    @Environment(AppSession.self) private var session
    let entry: MarketEntry
    let quote: LiveQuote?
    let close: () -> Void
    let open: (String) -> Void
    let note: (MethodNote) -> Void

    @State private var range: MarketRange = .d1
    @State private var shown: MarketSeries?
    @State private var reading: Int?
    @State private var selecting = false
    @State private var anchor: Int?
    @State private var span: ClosedRange<Int>?
    @State private var zoom: ClosedRange<Int>?
    @State private var rangeNote: String?
    @State private var moversQuery: MarketPanelMath.MoversQuery?

    private var store: MarketPanelStore { session.marketPanel }
    private var key: MarketPanelStore.SeriesKey { .init(id: entry.id, range: range) }
    private var offered: Set<MarketRange> { MarketPanelMath.offered(entry) }

    /// The value the range is measured from (R28): the series' first value
    /// (for 1D and 1W the close before the first bar), or a zoom's first point.
    private var baseline: MarketPoint? {
        if zoom == nil, let first = shown?.first { return first }
        return points.first
    }

    /// The dates shown carry their year when what is drawn (with the value it
    /// is measured from) spans more than one calendar year.
    private var yearsShown: Bool {
        MarketPanelMath.spansYears((baseline.map { [$0] } ?? []) + points)
    }

    /// The points drawn: the whole range, or the zoom.
    private var points: [MarketPoint] {
        let all = shown?.points ?? []
        guard let zoom else { return all }
        return MarketPanelMath.slice(all, zoom)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            ranges
            if let rangeNote {
                Text(rangeNote).font(.caption).foregroundStyle(.inkSecondary)
                    .accessibilityIdentifier("panel-range-note")
            }
            chartArea
            readoutLine
            if let shown, let warnings = shown.warnings, !warnings.isEmpty {
                Text(warnings.joined(separator: " ")).font(.caption2).foregroundStyle(.inkSecondary)
            }
            Divider()
            moversSection
        }
        .padding(12)
        // Inside a List row, buttons without their own style all fire on any
        // tap in the row: each one answers only to its own tap.
        .buttonStyle(.borderless)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .padding(.horizontal, Metrics.screenPadding)
        .task(id: key) { await loadRange() }
        .accessibilityIdentifier("market-panel")
    }

    // MARK: Header (R27, R35)

    @ViewBuilder private var header: some View {
        row {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(entry.numberIs).font(.caption).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !typeSize.isAccessibilitySize { Spacer() }
            HStack(spacing: 4) {
                Button { note(method) } label: { Image(systemName: "info.circle") }
                    .touchTarget(width: 24, height: 22)
                    .accessibilityLabel("How this is worked out")
                Button("Close", action: close).font(.subheadline)
                    .lineLimit(1).fixedSize()
                    .touchTarget(width: 24, height: 22)
                    .accessibilityIdentifier("panel-close")
            }
        }
        if zoom != nil, let zFirst = points.first, let zLast = points.last {
            // Zoomed: the header describes what is drawn (R28, R35): the span's
            // last value, its change and its two dates. "Reset zoom" returns.
            row {
                Text(MarketToday.number(zLast.v, unit: entry.unit))
                    .font(.title3.weight(.semibold).monospacedDigit())
                ChangePill(fraction: MarketPanelMath.change(from: zFirst.v, to: zLast.v), compact: true)
            }
            Text("Zoomed: \(MarketPanelMath.label(zFirst.t, withYear: yearsShown)) to \(MarketPanelMath.label(zLast.t, withYear: yearsShown))")
                .font(.caption).foregroundStyle(.inkSecondary)
                .accessibilityIdentifier("panel-dates")
        } else if let shown, shown.covered, let last = shown.last, let first = shown.first {
            row {
                Text(MarketToday.number(last.v, unit: entry.unit))
                    .font(.title3.weight(.semibold).monospacedDigit())
                ChangePill(fraction: shown.changePct, compact: true)
                if shown.range == MarketRange.d1.rawValue, let ratio = store.ratios[entry.symbol] ?? nil,
                   let text = TileStyle.ratioText(ratio) {
                    Text(text).font(.caption).foregroundStyle(.inkSecondary)
                }
            }
            // The chart on screen's own range: while a new range loads, the old
            // chart (and this line) stay as they are.
            let years = MarketPanelMath.spansYears([first, last])
            Text("\(shown.range): \(shown.firstLabel ?? MarketPanelMath.label(first.t, withYear: years)) to "
                 + (shown.lastIsLive == true ? "the latest price, \(MarketPanelMath.label(last.t, withYear: years))"
                                              : MarketPanelMath.label(last.t, withYear: years)))
                .font(.caption).foregroundStyle(.inkSecondary)
                .accessibilityIdentifier("panel-dates")
        } else if let quote {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(MarketToday.number(quote.price, unit: entry.unit))
                    .font(.title3.weight(.semibold).monospacedDigit())
                ChangePill(fraction: MarketToday.move(quote), compact: true)
            }
        }
    }

    private var method: MethodNote { MarketPanelMath.method(entry) }

    // MARK: Ranges (R30)

    private var ranges: some View {
        RangePicker(
            options: MarketRange.allCases,
            label: { $0.rawValue },
            isSelected: { range == $0 },
            isAvailable: { offered.contains($0) },
            unavailableLabel: { "\($0.rawValue), not available" },
            identifier: { "panel-range-\($0.rawValue)" }
        ) { r in
            if offered.contains(r) {
                rangeNote = nil
                range = r
            } else {
                rangeNote = MarketPanelMath.notOfferedLine(entry)
            }
        }
    }

    // MARK: Chart (R28, R29)

    @ViewBuilder private var chartArea: some View {
        ZStack(alignment: .topTrailing) {
            if let shown, !shown.covered {
                Text(shown.reason ?? "This range isn't available.")
                    .font(.subheadline).foregroundStyle(.inkSecondary)
                    .frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
                    .accessibilityIdentifier("panel-not-covered")
            } else if points.count > 1 {
                chart
            } else if let failure = store.seriesFailure[key], shown == nil {
                Text(failure.message).font(.subheadline).foregroundStyle(.inkSecondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                SkeletonBlock(height: 160)
            }
            // The chart on screen stays until the next one arrives (R37).
            if store.loadingSeries.contains(key), shown != nil {
                ProgressView().controlSize(.small).padding(4)
            }
        }
    }

    private var chart: some View {
        let pts = points
        let first = baseline ?? pts.first!
        let values = pts.map(\.v) + [first.v]
        let low = values.min() ?? 0, high = values.max() ?? 1
        let pad = max((high - low) * 0.08, high * 0.0005)
        let up = (pts.last?.v ?? 0) >= first.v
        return VStack(alignment: .leading, spacing: 2) {
            Chart {
                if let span {
                    RectangleMark(xStart: .value("From", span.lowerBound), xEnd: .value("To", span.upperBound))
                        .foregroundStyle(Color.brand.opacity(0.12))
                }
                // The first value of the range shown, dashed (R28).
                RuleMark(y: .value("First", first.v))
                    .foregroundStyle(Color.inkSecondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                ForEach(Array(pts.enumerated()), id: \.offset) { i, p in
                    // The one chart style (F4). The dashed first-value line and
                    // a selection are drawn over the fill and stay visible.
                    AreaMark(x: .value("Point", i), yStart: .value("Floor", low - pad), yEnd: .value("Value", p.v))
                        .foregroundStyle(ChartStyle.fill(up ? Color.gain : Color.loss))
                    LineMark(x: .value("Point", i), y: .value("Value", p.v))
                        .foregroundStyle(up ? Color.gain : Color.loss)
                        .lineStyle(ChartStyle.line)
                }
                if let reading, reading < pts.count {
                    RuleMark(x: .value("Read", reading)).foregroundStyle(Color.inkSecondary.opacity(0.5))
                    PointMark(x: .value("Read", reading), y: .value("Value", pts[reading].v))
                        .foregroundStyle(Color.primary)
                }
            }
            .chartYScale(domain: (low - pad)...(high + pad))
            .chartXScale(domain: 0...(pts.count - 1))
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) {
                    AxisGridLine()
                    AxisTick()
                    // The default axis grey was 3.44 : 1 (F1, K1).
                    AxisValueLabel().foregroundStyle(Color.inkSecondary)
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { drag in
                                // A new touch on a selection that isn't being made clears it.
                                if !selecting, span != nil, drag.translation == .zero { span = nil; requestMovers() }
                                track(drag.location, proxy, geo, count: pts.count)
                            }
                            .onEnded { _ in release() })
                        .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in
                            selecting = true
                            anchor = reading
                        })
                }
            }
            .frame(height: 160)
            .onAppear {
                #if DEBUG
                panelTiming.log("chart drawn \(entry.id, privacy: .public) \(range.rawValue, privacy: .public)")
                #endif
            }
            // At accessibility sizes the two dates stack instead of
            // truncating ("Previou…", "Dec 4,…").
            row {
                Text(shownFirstLabel(first)).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                    .accessibilityIdentifier("panel-first-label")
                if !typeSize.isAccessibilitySize { Spacer() }
                Text(MarketPanelMath.label(pts.last!.t, withYear: yearsShown)).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
            }
            .font(.caption2).foregroundStyle(.inkSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.shortName), \(range.rawValue), from \(MarketToday.number(first.v, unit: entry.unit)) to \(MarketToday.number(pts.last!.v, unit: entry.unit))")
        .accessibilityIdentifier("panel-chart")
    }

    private func shownFirstLabel(_ first: MarketPoint) -> String {
        if zoom == nil, let label = shown?.firstLabel, shown?.first?.t == first.t { return label }
        return MarketPanelMath.label(first.t, withYear: yearsShown)
    }

    private func track(_ location: CGPoint, _ proxy: ChartProxy, _ geo: GeometryProxy, count: Int) {
        guard let frame = proxy.plotFrame else { return }
        let x = location.x - geo[frame].origin.x
        guard let value: Double = proxy.value(atX: x) else { return }
        let i = min(max(Int(value.rounded()), 0), count - 1)
        reading = i
        if selecting, let anchor {
            span = min(anchor, i)...max(anchor, i)
        }
    }

    /// The finger lifts: a selection is kept and its stocks asked for (R37);
    /// a plain read stays on screen until the next touch.
    private func release() {
        if selecting, let span, span.lowerBound < span.upperBound {
            reading = nil
            requestMovers()
        } else if selecting {
            self.span = nil
        }
        selecting = false
        anchor = nil
    }

    @ViewBuilder private var readoutLine: some View {
        let pts = points
        if let span, span.upperBound < pts.count {
            VStack(alignment: .leading, spacing: 6) {
                Text(MarketPanelMath.selection(pts[span.lowerBound], pts[span.upperBound], withYear: yearsShown))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .accessibilityIdentifier("panel-selection")
                HStack(spacing: 16) {
                    Button("Zoom in to this range") { zoomIn(span) }
                        .accessibilityIdentifier("panel-zoom")
                    Button("Clear") { self.span = nil; requestMovers() }
                }
                .font(.caption.weight(.semibold))
            }
        } else if let reading, reading < pts.count, let first = baseline {
            Text(MarketPanelMath.readout(pts[reading], from: first, unit: entry.unit, withYear: yearsShown))
                .font(.caption.weight(.semibold).monospacedDigit())
                .accessibilityIdentifier("panel-readout")
        } else if zoom != nil {
            Button("Reset zoom") {
                zoom = nil
                span = nil
                requestMovers()
            }
            .font(.caption.weight(.semibold))
            .accessibilityIdentifier("panel-reset-zoom")
        } else {
            Text("Slide to read a date. Hold, then slide, to select a range.")
                .font(.caption2).foregroundStyle(.inkSecondary)
        }
    }

    private func zoomIn(_ span: ClosedRange<Int>) {
        let base = zoom?.lowerBound ?? 0
        zoom = (base + span.lowerBound)...(base + span.upperBound)
        self.span = nil
        requestMovers()
    }

    // MARK: Loading

    private func loadRange() async {
        #if DEBUG
        panelTiming.log("panel tap \(entry.id, privacy: .public) \(range.rawValue, privacy: .public)")
        #endif
        span = nil
        zoom = nil
        reading = nil
        if let kept = store.series[key] {
            shown = kept
            #if DEBUG
            panelTiming.log("series shown (kept) \(entry.id, privacy: .public) \(range.rawValue, privacy: .public)")
            #endif
        }
        if range == .d1 { Task { await store.loadRatio(entry.symbol) } }
        await store.load(entry.id, range)
        if let fresh = store.series[key] {
            shown = fresh
            #if DEBUG
            panelTiming.log("series shown \(entry.id, privacy: .public) \(range.rawValue, privacy: .public)")
            #endif
        }
        requestMovers()
    }

    /// The span selected or zoomed, in the whole range's indexes.
    private var spanInRange: ClosedRange<Int>? {
        let base = zoom?.lowerBound ?? 0
        if let span { return (base + span.lowerBound)...(base + span.upperBound) }
        return zoom
    }

    private func requestMovers() {
        guard let shown, shown.covered, shown.range == range.rawValue else { return }
        let query = MarketPanelMath.moversQuery(range: range, series: shown, span: spanInRange)
        moversQuery = query
        guard entry.members != nil else { return }
        Task { await store.loadMovers(entry.id, query) }
    }

    // MARK: Top 3 and Bottom 3 (R31, R32)

    @ViewBuilder private var moversSection: some View {
        if entry.members == nil {
            Text(entry.membersNote ?? "Livermore has no member list for this.")
                .font(.caption).foregroundStyle(.inkSecondary)
                .accessibilityIdentifier("panel-no-members")
        } else if let query = moversQuery {
            let key = MarketPanelStore.MoversKey(id: entry.id, query: query)
            if let movers = store.movers[key] {
                MoversBlock(movers: movers, range: range, open: open)
            } else if let failure = store.moversFailure[key] {
                Text(failure.message).font(.caption).foregroundStyle(.inkSecondary)
            } else {
                SkeletonBlock(height: 60)
            }
        }
    }
}

/// What the movers route returned, as it returned it: the six stocks, the
/// date they're ranked through, "N of M ranked", the warnings, or the reason
/// there are none. Never asked again on its own.
private struct MoversBlock: View {
    let movers: MarketMovers
    let range: MarketRange
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if movers.members == nil || movers.reason != nil && (movers.top ?? []).isEmpty {
                Text(movers.reason ?? "No stocks for this.")
                    .font(.caption).foregroundStyle(.inkSecondary)
                    .accessibilityIdentifier("panel-movers-reason")
            } else {
                HStack(alignment: .top, spacing: 12) {
                    column("Top 3", movers.top ?? [])
                    column("Bottom 3", movers.bottom ?? [])
                }
                Text(rankedLine).font(.caption2).foregroundStyle(.inkSecondary)
                    .accessibilityIdentifier("panel-movers-ranked")
                if let note = MarketPanelMath.wholeRangeNote(range) {
                    Text(note).font(.caption2).foregroundStyle(.inkSecondary)
                }
                if let warnings = movers.warnings, !warnings.isEmpty {
                    Text(warnings.joined(separator: " ")).font(.caption2).foregroundStyle(.inkSecondary)
                }
            }
        }
    }

    private func column(_ title: String, _ rows: [MarketMover]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.inkSecondary)
            ForEach(rows, id: \.symbol) { m in
                Button { open(m.symbol) } label: {
                    HStack {
                        Text(m.symbol).font(.caption.weight(.bold).monospaced())
                        Spacer(minLength: 4)
                        Text(MarketPanelMath.percent(m.changePct)).font(.caption.monospacedDigit())
                            .foregroundStyle(m.changePct.changeColor(shownTo: 2))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(m.symbol)\(m.name.map { ", \($0)" } ?? ""), \(MarketPanelMath.percent(m.changePct)), from \(Fmt.price(m.startClose)) to \(Fmt.price(m.endClose))")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "478 of 522 ranked · through Dec 4 · 6 under $1 billion left out" (R31, R35).
    private var rankedLine: String {
        var parts = ["\(movers.ranked ?? 0) of \(movers.memberCount ?? 0) ranked"]
        if movers.endIsLive == true, let at = movers.quotesAsOf {
            var time = Date.FormatStyle(date: .omitted, time: .shortened).locale(Locale(identifier: "en_US"))
            time.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
            parts.append("to the latest prices, \(at.formatted(time))")
        } else if let through = movers.endUsed {
            parts.append("through \(MarketPanelMath.label(through))")
        }
        if let label = movers.membersLabel { parts.append(label) }
        return parts.joined(separator: " · ")
    }
}
