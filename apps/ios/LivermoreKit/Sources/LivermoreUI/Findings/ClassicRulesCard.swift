import LivermoreKit
import SwiftUI

/// Where the classic-rules table stands for a stock (Slice L5).
enum ClassicRulesState {
    case loading
    case loaded(ClassicRulesView)
    case failed(APIFailure)
}

/// "Would a simple rule have beaten holding {S}?" (Slice L5): every published
/// rule, run over the same stored prices, beside holding the stock. The rows
/// come in the server's fixed order, losers included, with its count line;
/// the period and the starting money are said once. No row is highlighted
/// and nothing is called best. A row the rule-test screen can run opens it
/// on that rule, where the numbers can be changed and, when the rule allows,
/// a paper bot deployed.
struct ClassicRulesCard: View {
    let state: ClassicRulesState
    let symbol: String
    let signIn: () -> Void
    let retry: () -> Void

    var body: some View {
        switch state {
        case .loading:
            Card {
                Text("Published rules, beside holding").eyebrowStyle()
                SkeletonBlock(height: 22, width: 220)
                SkeletonBlock(height: 96)
                SkeletonBlock(height: 96)
            }
            .accessibilityLabel("Running the published rules on \(symbol)")
        case .failed(let failure):
            Card {
                Notice(text: failure.message, systemImage: "exclamationmark.triangle")
                if failure.isRetryable {
                    Button("Try again", action: retry).font(.subheadline.weight(.semibold))
                }
            }
        case .loaded(let view):
            loaded(view)
        }
    }

    @ViewBuilder private func loaded(_ view: ClassicRulesView) -> some View {
        switch view.status {
        case .ready:
            table(view)
        case .notRun:
            Card {
                Notice(text: view.message ?? "Sign in to run the rules on \(symbol).", systemImage: "person.crop.circle")
                Button("Sign in", action: signIn).font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("classic-rules-sign-in")
            }
        case .notCovered:
            Card {
                Notice(text: view.message ?? "Livermore doesn't run the published rules on \(symbol).",
                       systemImage: "info.circle")
                // The single-rule test runs on any symbol with stored prices.
                ruleTestLink(title: "Test a rule on \(symbol) instead", rule: .standard(.aboveAverage))
            }
        case .stale, .tooLittleHistory:
            Card {
                Notice(text: view.message ?? "\(symbol)'s stored prices can't run the rules right now.",
                       systemImage: "clock.badge.exclamationmark")
                if !(view.rows ?? []).isEmpty { rows(view) }
            }
        }
    }

    private func table(_ view: ClassicRulesView) -> some View {
        Card {
            Text("Published rules, beside holding").eyebrowStyle()
            if let count = view.countLine {
                WordFlowText(count).font(.headline)
                    .accessibilityIdentifier("classic-rules-count")
            }
            Text(ClassicRulesText.starting(view)).font(.footnote).foregroundStyle(.inkSecondary)
            rows(view)
            if let costs = ClassicRulesText.costs(view) {
                Text(costs).font(.caption).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("classic-rules")
    }

    @ViewBuilder private func rows(_ view: ClassicRulesView) -> some View {
        ForEach(Array((view.rows ?? []).enumerated()), id: \.element.id) { index, row in
            if index > 0 { Divider() }
            ClassicRuleRowView(row: row, symbol: symbol, period: ClassicRulesText.period(view))
        }
    }

    private func ruleTestLink(title: String, rule: RuleTest.Rule) -> some View {
        NavigationLink {
            RuleTestView(symbol: symbol, historyStart: nil, rule: rule)
        } label: {
            Label(title, systemImage: "clock.arrow.circlepath").font(.subheadline.weight(.semibold))
        }
        .accessibilityIdentifier("classic-rules-rule-test")
    }
}

/// One rule: what it does, what $10,000 became and its largest fall, each
/// beside holding, how often it traded and was in the stock, and where it
/// comes from. Every row looks the same, above holding or below.
private struct ClassicRuleRowView: View {
    let row: ClassicRuleRow
    let symbol: String
    /// The table's days: the rule test this row opens runs over them too.
    let period: ClosedRange<Date>?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.name).font(.subheadline.weight(.semibold))
            Text(row.sentence).font(.footnote).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if row.status == .couldNotRun {
                Text(row.reason ?? "This rule could not run on \(symbol)'s stored prices.")
                    .font(.footnote).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("classic-rule-could-not-run-\(row.id)")
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    if let ending = ClassicRulesText.ending(row) { fact("$10,000 became", ending) }
                    if let fall = ClassicRulesText.fall(row) { fact("Largest fall", fall) }
                    if let activity = ClassicRulesText.activity(row) { fact("Trades", activity) }
                    if let against = ClassicRulesText.against(row) {
                        Text(against).font(.caption).foregroundStyle(.inkSecondary)
                    }
                }
            }
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.source)
                    Text("What was read: \(row.checked)")
                    if let differs = row.differsFromSource { Text("Differs from the source: \(differs)") }
                }
                .font(.caption).foregroundStyle(.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            } label: {
                Text("Source and what was read").font(.caption.weight(.semibold))
            }
            .accessibilityIdentifier("classic-rule-source-\(row.id)")
            if let rule = ClassicRulesText.ruleTest(row) {
                NavigationLink {
                    RuleTestView(symbol: symbol, historyStart: nil, rule: rule, period: period)
                } label: {
                    Label(row.paperBot ? "Change the numbers, or run it as a paper bot" : "Change the numbers",
                          systemImage: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                }
                .accessibilityIdentifier("classic-rule-open-\(row.id)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A label over its figures, so neither is cut at large text sizes.
    private func fact(_ label: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(.inkSecondary)
                Spacer(minLength: 8)
                Text(value).monospacedDigit()
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(label).foregroundStyle(.inkSecondary)
                Text(value).monospacedDigit()
            }
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
    }
}
