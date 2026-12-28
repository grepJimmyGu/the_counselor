import LivermoreAPI
import LivermoreKit
import SwiftUI

// The filings finding (K1). Since Slice L3 it is shown in Ask, under the first
// prepared question; the stock page reaches it through its "Ask about" row.

/// Where the quarterly filing analysis stands for a company.
enum FilingsState {
    case loading
    case loaded(FilingAnalysis)
    /// No analysis, with the reason when there is one worth showing.
    case unavailable(String?)
}

// MARK: - The filings finding

/// The one figure in the latest quarter furthest from the company's own last
/// eight (K1), first on the tab: the backend's sentence, the quarter and
/// filing date, and the filing itself. Up to two more sit beneath it,
/// smaller. When nothing is far from its history the card says so plainly.
struct UnusualLeadCard: View {
    let analysis: FilingAnalysis

    var body: some View {
        if analysis.lead != nil || analysis.nothingUnusual != nil || analysis.release != nil {
            Card {
                Text("Against its own history").eyebrowStyle()
                if let lead = analysis.lead {
                    UnusualFactText(fact: lead, prominent: true)
                    ReleaseRow(release: analysis.release)
                    if let link = lead.filingUrl.flatMap(URL.init(string:)) {
                        Link(destination: link) {
                            Label("Open the \(lead.form ?? "filing") on sec.gov", systemImage: "doc.text.magnifyingglass")
                                .font(.subheadline.weight(.semibold))
                        }
                        .accessibilityIdentifier("open-lead-filing")
                    }
                    ForEach(Array((analysis.alsoUnusual ?? []).enumerated()), id: \.offset) { _, fact in
                        Divider()
                        UnusualFactText(fact: fact, prominent: false)
                    }
                } else if let nothing = analysis.nothingUnusual {
                    let latest = analysis.latest
                    VStack(alignment: .leading, spacing: 6) {
                        Text(nothing).font(.title3.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(Self.dateLine(label: latest.label, periodEnd: latest.periodEnd, form: latest.form, filed: latest.filed))
                            .font(.footnote).foregroundStyle(.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("nothing-unusual")
                    ReleaseRow(release: analysis.release)
                } else {
                    ReleaseRow(release: analysis.release)
                }
            }
        }
    }

    /// "Q3 FY2027 · quarter ended Oct 25, 2026 · 10-Q filed Nov 19, 2026"
    static func dateLine(label: String, periodEnd: String, form: String?, filed: String?) -> String {
        var parts = [label, "quarter ended \(FilingDate.long(periodEnd))"]
        if let filed { parts.append("\(form ?? "filing") filed \(FilingDate.long(filed))") }
        return parts.joined(separator: " · ")
    }
}

/// The company's own earnings release for the quarter (K5a): opens its
/// Exhibit 99.1 on sec.gov. Nothing is read out of it. Hidden when the
/// company filed none.
private struct ReleaseRow: View {
    let release: FilingRelease?

    var body: some View {
        if let release, let link = URL(string: release.url) {
            Link(destination: link) {
                Label(Self.text(release), systemImage: "newspaper")
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("open-release")
        }
    }

    /// "The company's release, Nov 17, 2026 · 22 days before its 10-Q"
    static func text(_ release: FilingRelease) -> String {
        var line = (release.exhibitFound ? "The company's release, " : "The company's release filing, ")
            + FilingDate.long(release.filed)
        if let days = release.daysBeforeReport, let form = release.reportForm {
            switch days {
            case 0: line += " · the same day as its \(form)"
            case 1: line += " · 1 day before its \(form)"
            default: line += " · \(days) days before its \(form)"
            }
        }
        if !release.exhibitFound { line += " (the release itself could not be identified)" }
        return line
    }
}

/// One fact's sentence over its dates, read by VoiceOver as one element.
private struct UnusualFactText: View {
    let fact: FilingUnusual
    let prominent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: prominent ? 6 : 3) {
            // Word by word: "+$2.9B" broke after the "$" at normal size.
            WordFlowText(fact.sentence)
                .font(prominent ? .title3.weight(.semibold) : .subheadline)
            Text(UnusualLeadCard.dateLine(label: fact.quarterLabel, periodEnd: fact.periodEnd, form: fact.form, filed: fact.filed))
                .font(prominent ? .footnote : .caption).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(prominent ? "unusual-lead" : "unusual-\(fact.key)")
    }
}
