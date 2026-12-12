import LivermoreKit
import SwiftUI

// "The most it could come to", drawn (revamp I2, R76–R79). Open, from the
// record's answer, so it follows the range. Every chart has its numbers as
// text beside it, one spoken summary, and marks that do not rely on colour.

struct CeilingSection: View {
    let record: TradingBehavior
    let asked: TradingAsk
    @State private var allStocks = false

    var body: some View {
        let ceiling = WorthChangingText.ceiling(record)
        let none = WorthChangingText.noCeilingLine(record)
        let exits = WorthChangingText.exits(record)
        let fills = WorthChangingText.fills(record)
        let stocks = CeilingBlock.byStock(record)
        if ceiling != nil || none != nil || exits != nil || fills != nil || !stocks.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    // The record's own dates: this block is the same answer (R50).
                    Text(TradingRecordText.asked(asked)).font(.footnote).foregroundStyle(.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let ceiling {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ceiling.headline).heroFont()
                                .accessibilityIdentifier("ceiling-headline")
                            Text(CeilingBlock.notAnExpectation).font(.subheadline.weight(.semibold))
                                .foregroundStyle(.inkSecondary)
                        }
                        .accessibilityElement(children: .combine)
                        if let parts = CeilingBlock.parts(record) {
                            PartsBar(parts: parts)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(CeilingBlock.partsSpoken(parts, headline: ceiling.headline))
                                .accessibilityIdentifier("ceiling-bar")
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                                    PartRow(number: index + 1, part: part)
                                }
                            }
                        }
                        Text(ceiling.sentence).font(.footnote).foregroundStyle(.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(WorthChangingText.parts(record)?.notes ?? [], id: \.self) { note in
                            Text(note).font(.footnote).foregroundStyle(.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else if let none {
                        Text(none).font(.subheadline).foregroundStyle(.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ceiling-none")
                    }
                    if let exits {
                        WellCard(title: "When you sold") {
                            if let sides = CeilingBlock.salesSides(record) {
                                SalesSidesBar(sides: sides)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(sides.spoken)
                                    .accessibilityIdentifier("ceiling-sales-sides")
                            }
                            Lines(lines: exits)
                        }
                        .accessibilityIdentifier("ceiling-exits")
                    }
                    if let fills {
                        WellCard(title: "The prices you filled at") {
                            if let strip = CeilingBlock.fillsStrip(record) {
                                FillsStripView(strip: strip)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(strip.spoken)
                                    .accessibilityIdentifier("ceiling-fills-strip")
                            }
                            Lines(lines: fills)
                        }
                        .accessibilityIdentifier("ceiling-fills")
                    }
                    if !stocks.isEmpty {
                        WellCard(title: "When you sold, by stock") {
                            Text(CeilingBlock.byStockNote).font(.footnote).foregroundStyle(.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            let shown = allStocks ? stocks : Array(stocks.prefix(CeilingBlock.byStockShown))
                            VStack(spacing: 0) {
                                ForEach(shown) { StockLine(row: $0) }
                            }
                            if stocks.count > CeilingBlock.byStockShown {
                                Button(allStocks ? "Show the first \(CeilingBlock.byStockShown)" : "Show all \(stocks.count)") {
                                    allStocks.toggle()
                                }
                                .font(.subheadline)
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("ceiling-by-stock-all")
                // Borderless: inside a List row a default button takes a tap
                // anywhere in the row (it toggled when a position was opened).
                .buttonStyle(.borderless)
                            }
                        }
                        .accessibilityIdentifier("ceiling-by-stock")
                    }
                }
                .padding(.vertical, 6)
            } header: { Text("The most it could come to").sectionByline() }
            .id("worth")
        }
    }
}

// MARK: - Pieces

private struct WellCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.well, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
    }
}

private struct Lines: View {
    let lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Text(line).font(.subheadline)
                    .foregroundStyle(index == lines.count - 1 ? Color.inkSecondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The part's colour in the bar, and its numeral, which carries the same
/// meaning without colour.
private func partColor(_ kind: CeilingBlock.PartKind) -> Color {
    switch kind {
    case .exits: .brand
    case .fills: .caution
    case .fees: .inkSecondary
    }
}

private struct PartsBar: View {
    let parts: [CeilingBlock.Part]
    var body: some View {
        GeometryReader { geo in
            let gaps = CGFloat(max(parts.filter { $0.share > 0 }.count - 1, 0)) * 2
            let width = max(geo.size.width - gaps, 0)
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                    if part.share > 0 {
                        let w = width * part.share
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(partColor(part.kind))
                            .frame(width: w)
                            .overlay {
                                // A set size: the bar's height is set, and the
                                // spoken label carries the parts at any size.
                                if w >= 18 {
                                    Text("\(index + 1)").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.surface)
                                }
                            }
                    }
                }
            }
        }
        .frame(height: 22)
    }
}

private struct PartRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let number: Int
    let part: CeilingBlock.Part
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(number)").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.surface)
                .frame(width: 18, height: 18)
                .background(partColor(part.kind), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .padding(.top, 2)
            // Label and value side by side; one under the other at the
            // accessibility sizes.
            AdaptiveRow(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(part.label).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    Text(part.count).font(.caption).foregroundStyle(.inkSecondary)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Text(part.value).font(.subheadline.weight(.semibold).monospacedDigit())
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ceiling-part-\(part.kind.rawValue)")
    }
}

/// From a centre line: well timed to the left, early to the right, each
/// labelled in words.
private struct SalesSidesBar: View {
    let sides: CeilingBlock.SalesSides
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let half = geo.size.width / 2
                let total = sides.early + sides.well
                let scale = total > 0 ? half / max(sides.early, sides.well) : 0
                ZStack(alignment: .leading) {
                    // Well timed: from the centre, leftwards.
                    Rectangle().fill(Color.gain.opacity(0.75))
                        .frame(width: sides.well * scale, height: 16)
                        .offset(x: half - sides.well * scale)
                    // Early: from the centre, rightwards, hatched.
                    Rectangle().fill(Color.loss.opacity(0.75))
                        .overlay(Hatch().stroke(Color.surface.opacity(0.6), lineWidth: 1))
                        .clipped()
                        .frame(width: sides.early * scale, height: 16)
                        .offset(x: half)
                    Rectangle().fill(Color.primary).frame(width: 1.5, height: 26).offset(x: half - 0.75, y: 0)
                }
                .frame(height: 26)
            }
            .frame(height: 26)
            // Side by side under their halves; one under the other at the
            // accessibility sizes, where a figure broke mid-number.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    side("Look well timed", sides.wellValue, alignment: .leading)
                    Spacer(minLength: 8)
                    side("Look early", sides.earlyValue, alignment: .trailing)
                }
                VStack(alignment: .leading, spacing: 6) {
                    side("Look well timed (left of the line)", sides.wellValue, alignment: .leading)
                    side("Look early (right of the line)", sides.earlyValue, alignment: .leading)
                }
            }
            Text(sides.pricedAt).font(.caption).foregroundStyle(.inkSecondary)
        }
    }
}

private func side(_ title: String, _ value: String, alignment: HorizontalAlignment) -> some View {
    VStack(alignment: alignment, spacing: 0) {
        Text(title).font(.caption).foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
        Text(value).font(.subheadline.weight(.semibold).monospacedDigit()).lineLimit(1).fixedSize()
    }
}

private struct Hatch: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            p.move(to: CGPoint(x: x, y: rect.maxY))
            p.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += 6
        }
        return p
    }
}

/// Low to high, the midpoint ticked; the average sale above the line (▼),
/// the average buy below it (▲), each pointing at its exact place.
private struct FillsStripView: View {
    let strip: CeilingBlock.FillsStrip
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            GeometryReader { geo in
                let w = geo.size.width
                let lineY: CGFloat = 26
                ZStack {
                    Capsule().fill(Color.hairline).frame(width: w, height: 4).position(x: w / 2, y: lineY)
                    Rectangle().fill(Color.inkSecondary).frame(width: 1.5, height: 14).position(x: w / 2, y: lineY)
                    if let sell = strip.sell {
                        marker(down: true).position(x: w * sell, y: lineY - 9)
                        label("Sale", at: w * sell, width: w, y: lineY - 21)
                    }
                    if let buy = strip.buy {
                        marker(down: false).position(x: w * buy, y: lineY + 9)
                        label("Buy", at: w * buy, width: w, y: lineY + 21)
                    }
                }
            }
            .frame(height: 52)
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Day's low").fixedSize()
                    Spacer()
                    Text("Midpoint").fixedSize()
                    Spacer()
                    Text("Day's high").fixedSize()
                }
                Text("From the day's low on the left to its high on the right; the tick is the midpoint.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption2).foregroundStyle(.inkSecondary)
        }
    }

    private func marker(down: Bool) -> some View {
        Triangle(down: down).fill(Color.brand).frame(width: 10, height: 8)
    }

    /// The word, centred on its mark but kept inside the strip.
    private func label(_ text: String, at x: CGFloat, width: CGFloat, y: CGFloat) -> some View {
        Text(text).font(.caption2.weight(.bold)).foregroundStyle(Color.brand).fixedSize()
            .frame(width: 40)
            .position(x: min(max(x, 20), max(width - 20, 20)), y: y)
    }
}

private struct Triangle: Shape {
    let down: Bool
    func path(in r: CGRect) -> Path {
        var p = Path()
        if down {
            p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        } else {
            p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.midX, y: r.minY))
        }
        p.closeSubpath()
        return p
    }
}

private struct StockLine: View {
    let row: CeilingBlock.StockRow
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.symbol).font(.subheadline.weight(.semibold).monospaced()).fixedSize()
                Text(row.sales).font(.caption).foregroundStyle(.inkSecondary).fixedSize()
                Spacer(minLength: 8)
                value
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(row.symbol).font(.subheadline.weight(.semibold).monospaced()).fixedSize()
                    Text(row.sales).font(.caption).foregroundStyle(.inkSecondary)
                }
                value
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.hairline).frame(height: 0.5) }
        .accessibilityElement(children: .combine)
    }

    // The sign carries the meaning; the colour only repeats it.
    private var value: some View {
        Text(row.value).font(.subheadline.monospacedDigit()).lineLimit(1).fixedSize()
            .foregroundStyle(row.dollars > 0 ? Color.loss : row.dollars < 0 ? Color.gain : .primary)
    }
}
