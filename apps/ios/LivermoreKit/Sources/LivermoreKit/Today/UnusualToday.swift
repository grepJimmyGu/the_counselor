import Foundation
import LivermoreAPI
import Observation
import OpenAPIRuntime

// Slice L2 (phone side, L1b part 2): "unusual today". The backend's nightly
// job stores, per symbol and session, whether the latest filing has a lead
// (K1) and whether the indicator scan found anything (K4). Today marks the
// cards whose row is unusual and says how many are; Ask shows one real, dated
// sample under each of its first two questions.

public typealias UnusualTodayRow = Components.Schemas.UnusualTodayRow
public typealias UnusualTodayView = Components.Schemas.UnusualTodayView

public struct UnusualTodayService: Sendable {
    let client: Client

    public init(client: Client) {
        self.client = client
    }

    /// The stored rows for `symbols` (at most `UnusualToday.perRequest`).
    /// Signed in, the server may compute a few missing ones first.
    public func rows(_ symbols: [String], detail: Bool) async throws(APIFailure) -> UnusualTodayView {
        let output = try await APIFailure.perform {
            try await client.unusualTodayApiUnusualTodayPost(body: .json(.init(detail: detail, symbols: symbols)))
        }
        switch output {
        case .ok(let ok):
            guard case .json(let body) = ok.body else { throw .server(status: 200) }
            return body
        case .unprocessableContent:
            throw .rejected("Those aren't ticker symbols Livermore can look up.")
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }
}

public enum UnusualToday {
    /// The route takes at most 60 symbols (`schemas/unusual_today.MAX_SYMBOLS`).
    public static let perRequest = 60

    /// The job's sample names, in its order (`services/unusual_today.SAMPLE_SYMBOLS`).
    /// Keep in step with the backend.
    public static let sampleSymbols = [
        "AAPL", "MSFT", "NVDA", "GOOGL", "AMZN", "META", "TSLA", "AVGO", "JPM", "LLY",
        "V", "XOM", "UNH", "MA", "COST", "HD", "PG", "JNJ", "ORCL", "NFLX",
    ]

    /// What the mark on a card says (D17: only what is new). A scan reading:
    /// "Unusual at the close · RSI (14 days)". A lead in a filing filed in the
    /// last seven days: "New filing · Gross margin, filed Dec 17". Both, one
    /// a line, when both. Nil when nothing is new: an older filing's lead
    /// stays in Ask and does not mark the card. The rule is the server's
    /// (`routes/unusual_today.NEW_FILING_DAYS`); the phone reads its flags.
    public static func mark(_ row: UnusualTodayRow?) -> String? {
        guard let row, row.status == .checked, row.unusualNew == true else { return nil }
        var lines: [String] = []
        if row.scanUnusual == true {
            let labels = row.scanLabels ?? []
            lines.append("Unusual at the close · " + (labels.isEmpty ? "its indicators" : labels.joined(separator: ", ")))
        }
        if row.findingNew == true {
            let filed = row.findingFiled.flatMap(shortDay).map { ", filed \($0)" } ?? ""
            lines.append("New filing · \(row.findingLabel ?? "a figure")\(filed)")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Which prepared questions the mark opens: the filing's, the price's, or both.
    public static func questions(_ row: UnusualTodayRow?) -> [PreparedQuestion] {
        guard let row, row.unusualNew == true else { return [] }
        var out: [PreparedQuestion] = []
        if row.findingNew == true { out.append(.filing) }
        if row.scanUnusual == true { out.append(.price) }
        return out
    }

    /// The line above Today's list, for `symbols` (the cards, in order): how
    /// many have something new (D17), each part with its own date; then what
    /// was not checked, in plain sentences. `own` says whether they are the
    /// user's stocks or the largest companies standing in; `signedIn` whether
    /// the server could have checked the rest. Nil while nothing has been read.
    public static func summary(
        symbols: [String], rows: [String: UnusualTodayRow], own: Bool, signedIn: Bool
    ) -> String? {
        let mine = symbols.compactMap { rows[$0] }
        guard !mine.isEmpty else { return nil }
        let checked = mine.filter { $0.status == .checked }
        let whose = own ? "your" : "these"
        let notChecked = mine.filter { $0.status == .notChecked }
        let uncovered = notChecked.filter { $0.message == Self.notCovered }.count
        let pending = notChecked.count - uncovered
        var sentences: [String] = []
        if checked.isEmpty {
            if pending > 0 {
                sentences.append(signedIn
                    ? "None of \(whose) stocks has been checked yet. They will be checked after today's close."
                    : "None of \(whose) stocks has been checked yet. Sign in so Livermore can check them now.")
            }
        } else {
            let when = closes(checked.compactMap(\.sessionDate))
            let scans = checked.filter { $0.scanUnusual == true }.count
            let filings = checked.filter { $0.findingNew == true }.count
            let new = checked.filter { $0.unusualNew == true }.count
            let of = "\(new) of \(whose) \(count(checked.count, "stock"))"
            if new == 0 {
                sentences.append("Nothing new in \(whose) \(count(checked.count, "stock")): no unusual reading \(when), and no new filing with anything unusual.")
            } else {
                var parts: [String] = []
                if scans > 0 { parts.append("\(scans) unusual \(when)") }
                if filings > 0 { parts.append("\(filings) with a new filing") }
                sentences.append("\(of) \(new == 1 ? "has" : "have") something new: \(parts.joined(separator: ", ")).")
            }
            if pending > 0 {
                sentences.append(signedIn
                    ? "\(pending) will be checked after today's close."
                    : "Sign in so Livermore can check the other \(pending) now.")
            }
        }
        if uncovered > 0 {
            sentences.append(uncovered == 1 ? "1 isn't a stock Livermore checks." : "\(uncovered) aren't stocks Livermore checks.")
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    /// "Dec 17" from "2026-12-17".
    static func shortDay(_ iso: String) -> String? {
        MoveWording.day(iso).map { $0.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US"))) }
    }

    /// The route's words for a holding it never checks (a fund or bond id).
    public static let notCovered = "Livermore doesn't check this stock."

    /// A sample for one of Ask's first two questions: the first sample name,
    /// in the job's order, whose row for the newest session among them is
    /// unusual in that way. Nil when there is none (before the job's first
    /// run there are no rows at all): Ask then shows no sample.
    public static func sample(for question: PreparedQuestion, in view: UnusualTodayView) -> UnusualTodayRow? {
        let checked = view.rows.filter { $0.status == .checked }
        guard let newest = checked.compactMap(\.sessionDate).max() else { return nil }
        let order = Dictionary(uniqueKeysWithValues: sampleSymbols.enumerated().map { ($1, $0) })
        let candidates = checked.filter { $0.sessionDate == newest }
            .sorted { (order[$0.symbol] ?? .max) < (order[$1.symbol] ?? .max) }
        switch question {
        case .filing: return candidates.first { $0.findingUnusual == true }
        case .price: return candidates.first { $0.scanUnusual == true }
        case .rule, .move: return nil
        }
    }

    /// "at the close on Dec 24", or "at the closes on Dec 23 and Dec 24"
    /// when rows are from two sessions (the evening run had not reached all).
    static func closes(_ days: [String]) -> String {
        let unique = Array(Set(days)).sorted()
        let names = unique.compactMap(shortDay)
        switch names.count {
        case 0: return "at the last close"
        case 1: return "at the close on \(names[0])"
        default: return "at the closes on \(names.dropLast().joined(separator: ", ")) and \(names.last!)"
        }
    }

    static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
}

/// Today's rows and Ask's samples, read once a session and shared.
@MainActor
@Observable
public final class UnusualTodayStore {
    public private(set) var rows: [String: UnusualTodayRow] = [:]
    public private(set) var failed = false
    /// The samples' rows, with the detail for the one or two picked.
    public private(set) var samples: [PreparedQuestion: UnusualTodayRow] = [:]
    /// The unusual stocks Today's order puts first: taken when the list first
    /// draws (and on pull-to-refresh), so a mark that arrives later is added
    /// to its card without moving it.
    public private(set) var ordered: Set<String> = []
    /// The rows have been read once (answered or failed).
    public private(set) var hasRead = false

    /// Takes the order from the rows read so far.
    public func settleOrder() {
        ordered = Set(rows.values.filter { $0.status == .checked && $0.unusualNew == true }.map { $0.symbol.uppercased() })
    }

    private let service: UnusualTodayService
    /// Symbols asked this session. A "not checked" one is asked once more at
    /// a later load: signed in, the server goes on computing it.
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var askedAgain: Set<String> = []
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var samplesRead = false

    init(service: UnusualTodayService) {
        self.service = service
    }

    /// Reads the rows for those of `symbols` not read yet (at most 60, one
    /// call). A load under way is joined.
    public func load(_ symbols: [String]) async {
        if let running {
            await running.value
        }
        let wanted = Array(symbols.map { $0.uppercased() }.filter { !asked.contains($0) }.prefix(UnusualToday.perRequest))
        guard !wanted.isEmpty else { return }
        asked.formUnion(wanted)
        let task = Task { await read(wanted) }
        running = task
        await task.value
        running = nil
    }

    private func read(_ wanted: [String]) async {
        do throws(APIFailure) {
            let view = try await service.rows(wanted, detail: false)
            for row in view.rows { rows[row.symbol.uppercased()] = row }
            failed = false
            hasRead = true
            for row in view.rows where row.status == .notChecked && row.message != UnusualToday.notCovered {
                let s = row.symbol.uppercased()
                if askedAgain.insert(s).inserted { asked.remove(s) }
            }
        } catch {
            failed = rows.isEmpty
            hasRead = true
            asked.subtract(wanted.filter { askedAgain.insert($0).inserted })
        }
    }

    /// Ask's samples, once a session: the sample names' rows without detail,
    /// then the detail for the one or two picked only.
    public func loadSamples() async {
        guard !samplesRead else { return }
        samplesRead = true
        do throws(APIFailure) {
            let view = try await service.rows(UnusualToday.sampleSymbols, detail: false)
            let picked = [PreparedQuestion.filing, .price].compactMap { q in UnusualToday.sample(for: q, in: view).map { (q, $0.symbol) } }
            guard !picked.isEmpty else { return }
            let detail = try await service.rows(Array(Set(picked.map(\.1))).sorted(), detail: true)
            for (question, symbol) in picked {
                if let row = detail.rows.first(where: { $0.symbol == symbol }) { samples[question] = row }
            }
        } catch {
            samplesRead = false
        }
    }

    public func reset() {
        rows = [:]
        failed = false
        samples = [:]
        ordered = []
        hasRead = false
        asked = []
        askedAgain = []
        samplesRead = false
    }
}
