import Foundation

// Slice M3 (Jimmy, 2026-12-28: "the Ask layout is overwhelming; show only the
// hook and invite the user to ask or tap to see more"). Every answer first
// shows its question, one headline sentence, at most one supporting figure,
// and one date line; the full card is one tap away. The words come from the
// routes' own answers, never written here.

/// What a collapsed answer shows.
public struct AnswerHook: Equatable, Sendable {
    public let headline: String
    public let figure: String?
    public let dateLine: String?

    public init(headline: String, figure: String? = nil, dateLine: String? = nil) {
        self.headline = headline
        self.figure = figure
        self.dateLine = dateLine
    }
}

/// A follow-up under a collapsed answer. Fixed per kind of answer; each offers
/// only what the server can do.
public enum FollowUp: Equatable, Hashable, Sendable {
    /// A question for Ask (one of the user's daily questions).
    case ask(String)
    /// Opens the filing on sec.gov.
    case openFiling(URL)
    /// Opens the top unusual reading's earlier runs ("How rare is this?").
    case howRare
    /// Shows the whole rules table.
    case seeAllRules(Int)
    /// Opens the rule test.
    case changeNumbers
    /// Opens the table with its row of periods (M2b).
    case anotherPeriod
    /// One of the four prepared questions, under a model answer.
    case prepared(PreparedQuestion, String)

    public var title: String {
        switch self {
        case .ask(let q): q
        case .openFiling: "Open the filing"
        case .howRare: "How rare is this?"
        case .seeAllRules(let n): n == 1 ? "See the rule" : "See all \(Self.word(n))"
        case .changeNumbers: "Change the numbers"
        case .anotherPeriod: "Try another period"
        case .prepared(let q, let symbol): q.question(symbol)
        }
    }

    /// Uses one of the user's daily questions.
    public var usesQuestion: Bool {
        switch self {
        case .ask: true
        case .prepared(let q, _): !q.isComputed
        default: false
        }
    }

    static func word(_ n: Int) -> String {
        let words = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return words.indices.contains(n) ? words[n] : String(n)
    }
}

public enum AnswerHooks {
    /// Under the four prepared questions, once for the group.
    public static let groupNote = "The first three answer from Livermore's own figures and don't use one of your questions. The fourth uses one."

    /// The latest filing: the lead finding's sentence, or "Nothing unusual in
    /// Q3 FY2027."; the filing's date line. Nil when there is nothing to say
    /// (the full card then says why).
    public static func filing(_ a: FilingAnalysis) -> AnswerHook? {
        if let lead = a.lead {
            return AnswerHook(headline: lead.sentence,
                              dateLine: dateLine(label: lead.quarterLabel, form: lead.form, filed: lead.filed, periodEnd: lead.periodEnd))
        }
        guard a.nothingUnusual != nil else { return nil }
        let l = a.latest
        return AnswerHook(headline: "Nothing unusual in \(l.label).",
                          dateLine: dateLine(label: l.label, form: l.form, filed: l.filed, periodEnd: l.periodEnd))
    }

    public static func filingFollowUps(_ a: FilingAnalysis, symbol: String) -> [FollowUp] {
        var out: [FollowUp] = [.ask("How have \(symbol)'s main figures moved?")]
        if let url = (a.lead?.filingUrl ?? a.latest.filingUrl).flatMap(URL.init(string:)) { out.append(.openFiling(url)) }
        return out
    }

    /// Price today: the top unusual reading's sentence, or "Nothing unusual at
    /// the close."; "As of the close on Dec 24, 2026". Too little history: the
    /// route's own message.
    public static func price(_ s: SignalScan) -> AnswerHook? {
        if s.status == "too_little_history" { return s.message.map { AnswerHook(headline: $0) } }
        let date = s.asOf.map(SignalScanFormat.asOf)
        if let top = s.items?.first { return AnswerHook(headline: top.sentence, dateLine: date) }
        guard s.nothingUnusual != nil else { return nil }
        return AnswerHook(headline: "Nothing unusual at the close.", dateLine: date)
    }

    public static func priceFollowUps(_ s: SignalScan, symbol: String) -> [FollowUp] {
        var out: [FollowUp] = []
        if s.items?.first != nil { out.append(.howRare) }
        out.append(.ask("Where is \(symbol) against its averages?"))
        return out
    }

    /// The rules table: the server's count line, which carries the dates.
    public static func rules(_ v: ClassicRulesView) -> AnswerHook? {
        guard v.status == .ready, let line = v.countLine else { return nil }
        return AnswerHook(headline: line)
    }

    public static func rulesFollowUps(_ v: ClassicRulesView) -> [FollowUp] {
        var out: [FollowUp] = [.seeAllRules(v.rows?.count ?? 0)]
        if ClassicRulesText.offered(v).count > 1 { out.append(.anotherPeriod) }
        if (v.rows ?? []).contains(where: { ClassicRulesText.ruleTest($0) != nil }) { out.append(.changeNumbers) }
        return out
    }

    /// A model answer's headline: the server's (M1), or its paragraph's first
    /// sentence from a server without one. Nil when nothing is shown.
    public static func headline(_ answer: AskAnswer) -> String? {
        if let h = answer.headline, !h.isEmpty, answer.status == .answered { return h }
        return answer.shownParagraph.map(firstSentence)
    }

    /// "Answered Dec 28, 2026 at 4:31 PM": when the answer was written.
    public static func answeredLine(_ answer: AskAnswer) -> String {
        "Answered " + answer.asOf.formatted(.dateTime.month(.abbreviated).day().year().hour().minute()
            .locale(Locale(identifier: "en_US")))
    }

    /// Under a model answer: up to two of the stock's prepared questions not
    /// asked yet, in their usual order; today's move only while Ask can take it.
    public static func modelFollowUps(symbol: String, notYetAsked: [PreparedQuestion], canAsk: Bool) -> [FollowUp] {
        notYetAsked.filter { $0.isComputed || canAsk }.prefix(2).map { .prepared($0, symbol) }
    }

    /// An earlier answer folded to one line: its headline, or the paragraph's
    /// first sentence while the server sends no headline.
    public static func firstSentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A full stop followed by a space and a capital ends a sentence; "2.4%"
        // and "U.S." do not.
        let chars = Array(trimmed)
        for i in chars.indices where chars[i] == "." && i + 2 < chars.count {
            if chars[i + 1] == " ", chars[i + 2].isUppercase { return String(chars[...i]) }
        }
        return trimmed
    }

    /// "10-Q filed Dec 9, 2026 · Q3 FY2027, quarter ended Oct 25, 2026"
    static func dateLine(label: String, form: String?, filed: String?, periodEnd: String) -> String {
        var parts: [String] = []
        if let filed { parts.append("\(form ?? "Filing") filed \(SignalScanFormat.day(filed))") }
        parts.append("\(label), quarter ended \(SignalScanFormat.day(periodEnd))")
        return parts.joined(separator: " · ")
    }
}
