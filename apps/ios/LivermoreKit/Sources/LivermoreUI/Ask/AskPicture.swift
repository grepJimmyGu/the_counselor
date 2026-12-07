import Charts
import LivermoreKit
import SwiftUI

/// The answer's small picture, drawn from its data (revamp D2).
struct AskPicture: View {
    let answer: AskAnswer

    var body: some View {
        if let closes = answer.closes {
            ClosesChart(picture: closes)
        } else if let flow = answer.sectorFlow {
            FlowBlocks(picture: flow)
        }
    }
}

private struct ClosesChart: View {
    let picture: AskClosesPicture

    private struct Point: Identifiable {
        let date: Date
        let close: Double
        var id: Date { date }
    }

    private var points: [Point] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return picture.points.compactMap { p in f.date(from: p.date).map { Point(date: $0, close: p.close) } }
    }

    var body: some View {
        let pts = points
        let low = pts.map(\.close).min() ?? 0
        let high = pts.map(\.close).max() ?? 1
        let pad = max((high - low) * 0.1, 0.01)
        let up = (pts.last?.close ?? 0) >= (pts.first?.close ?? 0)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(picture.symbol) · daily closes, \(pts.count) sessions")
                Spacer()
                if let last = pts.last { Text(Fmt.price(last.close)).monospacedDigit() }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.inkSecondary)
            Chart(pts) { p in
                // The one chart style (F4).
                AreaMark(x: .value("Date", p.date), yStart: .value("Floor", low - pad), yEnd: .value("Close", p.close))
                    .foregroundStyle(ChartStyle.fill(up ? Color.gain : Color.loss))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Date", p.date), y: .value("Close", p.close))
                    .foregroundStyle(up ? Color.gain : Color.loss)
                    .lineStyle(ChartStyle.line)
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: (low - pad)...(high + pad))
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
            .frame(height: 110)
            // The sessions' own dates, not converted to this phone's time zone.
            HStack {
                Text(AskTime.day(picture.points.first?.date) ?? "")
                Spacer()
                Text(AskTime.day(picture.points.last?.date) ?? "")
            }
            .font(.caption2).foregroundStyle(.inkSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(picture.symbol) daily closes over \(pts.count) sessions, from \(Fmt.price(pts.first?.close ?? 0)) to \(Fmt.price(pts.last?.close ?? 0)).")
        .accessibilityIdentifier("ask-picture-closes")
    }
}

private struct FlowBlocks: View {
    let picture: AskSectorPicture

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(picture.etf) · money flow by week")
                Spacer()
                if let r = picture.return5d {
                    // The colour follows the number as printed (F3; P-b).
                    Text("5 days \(PercentText.signed(r, decimals: 1))")
                        .foregroundStyle(r.changeColor(shownTo: 1))
                        .monospacedDigit()
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.inkSecondary)
            HStack(spacing: 6) {
                ForEach(Array(picture.weeks.enumerated()), id: \.offset) { _, week in
                    VStack(spacing: 3) {
                        // Today's square: the colour, and a mark that says
                        // the same without colour (R44; F3).
                        WeekSquare(cmf: week.cmf)
                            .frame(height: 30)
                            .accessibilityHidden(true) // as on Today: the mark is for the eye
                        Text(AskTime.day(week.weekEnding) ?? "")
                            .font(.caption2).foregroundStyle(.inkSecondary)
                    }
                }
            }
            Text("Green: money in that week. Red: money out. Deeper colour, stronger.")
                .font(.caption2).foregroundStyle(.inkSecondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ask-picture-flow")
    }
}
