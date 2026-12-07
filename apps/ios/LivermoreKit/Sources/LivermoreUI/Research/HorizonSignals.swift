import Charts
import LivermoreKit
import SwiftUI

/// The signals, weighted by how long a trade is meant to last: the three that
/// matter most for the horizon as large cards, the rest as background. Every
/// one opens to its arithmetic, a chart with its reference drawn, and the
/// method behind it.
struct HorizonSignalsCard: View {
    let read: TechnicalRead
    let closes: [DailyClose]
    let benchmark: [DailyClose]

    /// Kept across launches: the trade screen reads the same choice.
    @AppStorage("price-horizon") private var horizonRaw = SignalHorizon.short.rawValue
    @State private var openID: String?
    @State private var note: MethodNote?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var horizon: SignalHorizon { SignalHorizon(rawValue: horizonRaw) ?? .short }

    var body: some View {
        let weighed = read.weighing(horizon)
        Card("Signals") {
            HorizonSwitch(selection: horizon) { picked in
                withMotion(reduceMotion, .easeInOut(duration: 0.18)) {
                    horizonRaw = picked.rawValue
                    openID = nil
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(weighed.headline)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(weighed.lean.tint == .inkSecondary ? Color.primary : weighed.lean.tint)
                    .accessibilityIdentifier("horizon-headline")
                Text("Weigh these most for \(horizon.phrase)").eyebrowStyle()
            }

            ForEach(weighed.weighted) { signal in
                VStack(alignment: .leading, spacing: 10) {
                    Button { toggle(signal) } label: {
                        WeightedSignal(signal: signal, isOpen: openID == signal.id)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("signal-\(signal.id)")
                    if openID == signal.id { working(signal) }
                }
                .padding(12)
                .background(Color.well, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
            }
            if weighed.weighted.count < 3 {
                Text("A signal this stock's price history is too short for is left out, not estimated.")
                    .font(.caption2).foregroundStyle(.inkSecondary)
            }

            if !weighed.background.isEmpty {
                Text("Background for \(horizon.phrase)").eyebrowStyle().padding(.top, 2)
                ForEach(Array(weighed.background.enumerated()), id: \.element.id) { index, signal in
                    if index > 0 { Divider() }
                    Button { toggle(signal) } label: {
                        BackgroundSignal(signal: signal, isOpen: openID == signal.id)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("signal-\(signal.id)")
                    if openID == signal.id { working(signal) }
                }
            }
        }
        .sheet(item: $note) { MethodSheet(note: $0) }
    }

    private func toggle(_ signal: TechnicalSignal) {
        withMotion(reduceMotion, .easeInOut(duration: 0.18)) {
            openID = openID == signal.id ? nil : signal.id
        }
    }

    /// The arithmetic, the chart, and the way to the method.
    @ViewBuilder
    private func working(_ signal: TechnicalSignal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("How it is worked out").eyebrowStyle()
            Text(signal.arithmetic)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("signal-arithmetic")
            Text(signal.reading).font(.footnote).foregroundStyle(.inkSecondary)
            if let chart = SignalChart(signalID: signal.id, closes: closes, benchmark: benchmark) {
                SignalChartView(chart: chart)
            }
            Button { note = signal.method } label: {
                Label("Method and source", systemImage: "info.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 36)
                    .touchTarget(width: 44, height: 36)
            }
            .accessibilityIdentifier("method-source")
        }
    }
}

// MARK: - Pieces

private extension TechnicalSignal.Lean {
    var tint: Color {
        switch self {
        case .up: .gain
        case .down: .loss
        case .neutral: .inkSecondary
        }
    }
}

/// Short-term / Long-term, in the page's own segmented style.
private struct HorizonSwitch: View {
    let selection: SignalHorizon
    let pick: (SignalHorizon) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SignalHorizon.allCases) { option in
                Button { pick(option) } label: {
                    Text(option.title)
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .foregroundStyle(option == selection ? Color.white : .inkSecondary)
                        .background(option == selection ? Color.brandFill : Color.clear, in: Capsule())
                        // 44 pt to tap, the same look (F2, C3).
                        .touchTarget(width: 44, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("horizon-\(option.id)")
                .accessibilityAddTraits(option == selection ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.well, in: Capsule())
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// One of the three weighed most: title and lean, then the value and where
/// it sits on the signal's own scale.
private struct WeightedSignal: View {
    let signal: TechnicalSignal
    let isOpen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Side by side; at accessibility sizes the title, its lean, the
            // value and the scale each take a line, so no word or number
            // breaks ("again / st the 20-", "-10. / 1%"; F2, C2).
            AdaptiveRow(alignment: .firstTextBaseline, spacing: 8) {
                Text(signal.title).font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Tag(signal.leanWord, tint: signal.lean.tint)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
            }
            AdaptiveRow(alignment: .center, spacing: 14) {
                Text(signal.value)
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(signal.lean.tint == .inkSecondary ? Color.primary : signal.lean.tint)
                    .lineLimit(1).fixedSize()
                    .frame(minWidth: 84, alignment: .leading)
                ScaleMarker(position: signal.scale)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(signal.title): \(signal.value), leans \(signal.leanWord.lowercased())")
        .accessibilityHint(isOpen ? "Hides how it is worked out" : "Shows how it is worked out")
    }
}

/// A marker on a scale that runs from far down, through a middle tick, to
/// far up.
private struct ScaleMarker: View {
    let position: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(
                    LinearGradient(colors: [Color.loss.opacity(0.3), Color.surface, Color.gain.opacity(0.3)],
                                   startPoint: .leading, endPoint: .trailing)
                )
                .frame(height: 6)
                Rectangle().fill(Color.inkSecondary.opacity(0.5))
                    .frame(width: 1, height: 12)
                    .offset(x: proxy.size.width / 2)
                Circle().fill(Color.primary)
                    .overlay(Circle().stroke(Color.well, lineWidth: 2))
                    .frame(width: 14, height: 14)
                    .offset(x: (proxy.size.width - 14) * position)
            }
            .frame(height: 14)
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

/// A background signal: one compact line.
private struct BackgroundSignal: View {
    let signal: TechnicalSignal
    let isOpen: Bool

    var body: some View {
        AdaptiveRow(spacing: 8) {
            Text(signal.title).font(.subheadline)
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                Text(signal.value).font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1).fixedSize()
                Tag(signal.leanWord, tint: signal.lean.tint)
                    .frame(minWidth: 58, alignment: .trailing)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
        }
        .frame(minHeight: 32)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(signal.title): \(signal.value), leans \(signal.leanWord.lowercased())")
    }
}

// MARK: - Chart

/// The price with what the signal measures it against.
private struct SignalChartView: View {
    let chart: SignalChart

    private static let dashes: [[CGFloat]] = [[5, 4], [2, 3]]

    var body: some View {
        let values = chart.price.map(\.value) + chart.references.flatMap { $0.points.map(\.value) }
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let pad = max((high - low) * 0.08, high * 0.002)
        VStack(alignment: .leading, spacing: 6) {
            Chart {
                ForEach(chart.price) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Price", point.value), series: .value("Series", "Price"))
                        .foregroundStyle(Color.brand)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                ForEach(Array(chart.references.enumerated()), id: \.element.id) { index, line in
                    ForEach(line.points) { point in
                        LineMark(x: .value("Date", point.date), y: .value("Price", point.value), series: .value("Series", line.name))
                            .foregroundStyle(Color.primary)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: Self.dashes[index % Self.dashes.count]))
                    }
                }
            }
            .chartYScale(domain: (low - pad)...(high + pad))
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(Color.hairline.opacity(0.5))
                    AxisValueLabel { if let amount = value.as(Double.self) { Text(Fmt.axisPrice(amount)) } }.foregroundStyle(Color.inkSecondary)
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: Fmt.utc(.dateTime.month(.abbreviated).day())).foregroundStyle(Color.inkSecondary)
                }
            }
            .frame(height: 140)

            if !chart.lower.isEmpty {
                Chart {
                    ForEach(chart.lower) { point in
                        LineMark(x: .value("Date", point.date), y: .value("RSI", point.value))
                            .foregroundStyle(Color.primary)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    }
                    ForEach(chart.lowerMarks, id: \.self) { mark in
                        RuleMark(y: .value("Line", mark))
                            .foregroundStyle(Color.inkSecondary.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(position: .trailing, values: [30, 70]) { _ in AxisValueLabel().foregroundStyle(Color.inkSecondary) }
                }
                .chartXAxis(.hidden)
                .frame(height: 64)
            }

            Text(chart.caption).font(.caption2).foregroundStyle(.inkSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chart.caption)
        .accessibilityIdentifier("signal-chart")
    }
}

// MARK: - Method and source

/// What a term means, how it is calculated, and where the method comes from.
struct MethodSheet: View {
    @Environment(\.dismiss) private var dismiss
    let note: MethodNote

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                    Text(note.term).font(.title2.weight(.bold)).padding(.horizontal, 4)
                    Card {
                        section("What it means", note.meaning)
                        Divider()
                        section("How it is calculated", note.method)
                        Divider()
                        section("Where the method comes from", note.source)
                    }
                }
                .padding(Metrics.screenPadding)
            }
            .screenBackground()
            .navigationTitle("Method and source")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).eyebrowStyle()
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
