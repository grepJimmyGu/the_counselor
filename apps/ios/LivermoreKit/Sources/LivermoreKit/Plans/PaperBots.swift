import Foundation
import LivermoreAPI
import OpenAPIRuntime

/// Paper bots (Slice K3b): a rule from the rule test, run forward with
/// made-up money. The server (K3a) judges each bot once after every market
/// close and keeps its record; the phone deploys, lists, shows, stops and
/// deletes. No order is placed anywhere, and nothing here is counted in any
/// real total.
public typealias PaperBotSummary = Components.Schemas.PaperBotSummary
public typealias PaperBotDetail = Components.Schemas.PaperBotDetail
public typealias PaperBotFill = Components.Schemas.PaperBotFillView
public typealias PaperBotDay = Components.Schemas.PaperBotDayView

// MARK: - From a tested rule to a deploy request

public enum PaperBotDraft {
    public static let defaultStartingCash = 10_000.0
    public static let startingCashRange: ClosedRange<Double> = 1_000...1_000_000
    public static let maxRunning = 3

    /// The settings the rule test's slots hold, in the names the server takes.
    /// RSI's window is the rule test's fixed 14.
    public static func params(_ rule: RuleTest.Rule) -> [String: Double] {
        switch rule.kind {
        case .aboveAverage: ["window": Double(rule.first)]
        case .averageCross: ["fast_window": Double(rule.first), "slow_window": Double(rule.second)]
        case .rsi: ["window": 14, "buy_below": Double(rule.first), "sell_above": Double(rule.second)]
        case .breakout: ["entry_window": Double(rule.first), "exit_window": Double(rule.second)]
        }
    }

    public static func body(rule: RuleTest.Rule, symbol: String, startingCash: Double) -> Components.Schemas.PaperBotCreate {
        Components.Schemas.PaperBotCreate(
            params: .init(additionalProperties: params(rule)),
            rule: rule.kind.strategyType,
            startingCash: startingCash,
            symbol: symbol.uppercased()
        )
    }

    /// A typed starting amount, or nil when it is outside $1,000-$1,000,000.
    public static func startingCash(_ text: String) -> Double? {
        let digits = text.filter { $0.isNumber || $0 == "." }
        guard let value = Double(digits), startingCashRange.contains(value) else { return nil }
        return value
    }
}

// MARK: - Calls

public struct PaperBotService: Sendable {
    let client: Client

    public init(client: Client) { self.client = client }

    public func list() async throws(APIFailure) -> Components.Schemas.PaperBotList {
        let output = try await APIFailure.perform { try await client.listBotsApiPaperBotsGet() }
        switch output {
        case .ok(let ok):
            guard case .json(let list) = ok.body else { throw .server(status: 200) }
            return list
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }

    public func deploy(_ body: Components.Schemas.PaperBotCreate) async throws(APIFailure) -> PaperBotSummary {
        let output = try await APIFailure.perform { try await client.deployBotApiPaperBotsPost(body: .json(body)) }
        switch output {
        case .created(let created):
            guard case .json(let bot) = created.body else { throw .server(status: 201) }
            return bot
        case .unprocessableContent:
            throw .rejected("The starting amount must be between $1,000 and $1,000,000.")
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }

    public func detail(_ id: String) async throws(APIFailure) -> PaperBotDetail {
        let output = try await APIFailure.perform { try await client.botDetailApiPaperBotsBotIdGet(path: .init(botId: id)) }
        switch output {
        case .ok(let ok):
            guard case .json(let bot) = ok.body else { throw .server(status: 200) }
            return bot
        case .unprocessableContent:
            throw .server(status: 422)
        case .undocumented(let status, let payload):
            throw await APIFailure.from(status: status, payload: payload)
        }
    }

    public func markSeen(_ id: String) async throws(APIFailure) {
        let output = try await APIFailure.perform { try await client.markSeenApiPaperBotsBotIdSeenPost(path: .init(botId: id)) }
        switch output {
        case .noContent: return
        case .unprocessableContent: throw .server(status: 422)
        case .undocumented(let status, let payload): throw await APIFailure.from(status: status, payload: payload)
        }
    }

    public func stop(_ id: String) async throws(APIFailure) -> PaperBotSummary {
        let output = try await APIFailure.perform { try await client.stopBotApiPaperBotsBotIdStopPost(path: .init(botId: id)) }
        switch output {
        case .ok(let ok):
            guard case .json(let bot) = ok.body else { throw .server(status: 200) }
            return bot
        case .unprocessableContent: throw .server(status: 422)
        case .undocumented(let status, let payload): throw await APIFailure.from(status: status, payload: payload)
        }
    }

    public func delete(_ id: String) async throws(APIFailure) {
        let output = try await APIFailure.perform { try await client.deleteBotApiPaperBotsBotIdDelete(path: .init(botId: id)) }
        switch output {
        case .noContent: return
        case .unprocessableContent: throw .server(status: 422)
        case .undocumented(let status, let payload): throw await APIFailure.from(status: status, payload: payload)
        }
    }
}

// MARK: - The user's paper bots, shared

/// Loaded with Plans. Its unseen count is shown on each bot's row only: the
/// Plans badge is for real reminders and never counts simulated trades.
@MainActor
@Observable
public final class PaperBots {
    public private(set) var bots: [PaperBotSummary] = []
    public private(set) var failure: APIFailure?
    public private(set) var loadedAt: Date?

    @ObservationIgnored var onSessionExpired: (@MainActor () -> Void)?
    private let service: PaperBotService

    init(service: PaperBotService) { self.service = service }

    public var running: Int { bots.filter { $0.status == .running }.count }

    public func refresh() async {
        do throws(APIFailure) {
            bots = try await service.list().bots
            failure = nil
            loadedAt = Date()
        } catch {
            if error == .notSignedIn { onSessionExpired?() }
            failure = error
        }
    }

    public func deploy(rule: RuleTest.Rule, symbol: String, startingCash: Double) async throws(APIFailure) -> PaperBotSummary {
        let bot = try await service.deploy(PaperBotDraft.body(rule: rule, symbol: symbol, startingCash: startingCash))
        bots.insert(bot, at: 0)
        return bot
    }

    public func detail(_ id: String) async throws(APIFailure) -> PaperBotDetail { try await service.detail(id) }

    /// Opening a bot's page marks its trades seen; the row's count clears.
    public func markSeen(_ id: String) async {
        do throws(APIFailure) {
            try await service.markSeen(id)
            if let index = bots.firstIndex(where: { $0.id == id }) { bots[index].unseenFills = 0 }
        } catch {}
    }

    public func stop(_ id: String) async throws(APIFailure) {
        let bot = try await service.stop(id)
        if let index = bots.firstIndex(where: { $0.id == id }) { bots[index] = bot }
    }

    public func delete(_ id: String) async throws(APIFailure) {
        try await service.delete(id)
        bots.removeAll { $0.id == id }
    }

    func reset() {
        bots = []
        failure = nil
        loadedAt = nil
    }
}

// MARK: - The words (facts and dates only)

public enum PaperBotText {
    public static let sectionTitle = "Paper bots · made-up money"

    /// The rule test's fixed note, adapted: a record of a rule, not advice.
    public static let note = "Made-up money: no order is placed anywhere. One stock, chosen by you. Costs as stated; taxes are not counted. The held line has no trading costs. This is a record of what a rule did, not advice, and it says nothing about what happens next."

    /// What the sheet states before a bot is deployed.
    public static func deployFacts(symbol: String) -> [String] {
        [
            "Made-up money. No order is placed anywhere.",
            "It is judged once after each market close, on that day's closing price.",
            "It buys and sells at that closing price. A real order placed after the close would get the next day's opening price instead; each trade shows both.",
            "The first close it judges is shown once it is deployed.",
            "New simulated trades appear here in the app. There is no email and no notification.",
            "At most \(PaperBotDraft.maxRunning) paper bots can run at once.",
        ]
    }

    /// "$10,000 on Dec 28, 2026 is $10,412 at the close on Jan 15, 2027; held, it would be $10,650."
    public static func factLine(_ bot: PaperBotDetail) -> String? {
        guard let first = bot.days.first, let last = bot.days.last else { return nil }
        return "\(money(bot.startingCash)) on \(day(first.sessionDate)) is \(money(last.value)) at the close on \(day(last.sessionDate)); held, it would be \(money(last.heldValue))."
    }

    /// The state a bot is in, in plain words, or nil when it is simply running
    /// and judged through the last close.
    /// `status` is the server's: running, paused or stopped.
    public static func state(status: String, reason: String?, firstSession: String,
                             lastJudged: String?, waitingOn: String?) -> String? {
        switch status {
        case "stopped":
            return "Stopped. Its record is kept; it judges no more."
        case "paused":
            return reason ?? "Paused: it judges nothing until its prices return."
        default:
            if let waitingOn {
                return "Waiting on the closing price of \(weekday(waitingOn)); it is judged once that price arrives."
            }
            if lastJudged == nil { return "It first judges at the close on \(weekday(firstSession))." }
            return nil
        }
    }

    public static func state(_ bot: PaperBotSummary) -> String? {
        state(status: bot.status.rawValue, reason: bot.reason, firstSession: bot.firstSession,
              lastJudged: bot.lastJudgedSession, waitingOn: bot.waitingOn)
    }

    public static func state(_ bot: PaperBotDetail) -> String? {
        state(status: bot.status.rawValue, reason: bot.reason, firstSession: bot.firstSession,
              lastJudged: bot.lastJudgedSession, waitingOn: bot.waitingOn)
    }

    /// "Dec 29, 2026 · Bought 21.53 shares at $141.83, the closing price · cost $3.05"
    public static func fillLine(_ fill: PaperBotFill) -> String {
        let verb = fill.side == .buy ? "Bought" : "Sold"
        return "\(day(fill.sessionDate)) · \(verb) \(shares(fill.shares)) shares at \(money(fill.price, cents: true)), the closing price · cost \(money(fill.cost, cents: true))"
    }

    /// Beside a trade: what an order placed after the close would have done.
    public static func nextOpenLine(_ fill: PaperBotFill) -> String {
        guard let open = fill.nextOpen else { return "Next day's open: not known yet." }
        let atClose = fill.shares * fill.price, atOpen = fill.shares * open
        if fill.side == .buy {
            return "Next day's open \(money(open, cents: true)): that order would have cost \(money(atOpen, cents: true)), against \(money(atClose, cents: true)) at the close."
        }
        return "Next day's open \(money(open, cents: true)): that order would have brought \(money(atOpen, cents: true)), against \(money(atClose, cents: true)) at the close."
    }

    /// The rule in a few words for a row: the server's words, shortened.
    public static func shortRule(_ rule: String, params: [String: Int]) -> String {
        switch rule {
        case "moving_average_filter": "Above its \(params["window"] ?? 200)-day average"
        case "moving_average_crossover": "\(params["fast_window"] ?? 50)-day above \(params["slow_window"] ?? 200)-day average"
        case "rsi_mean_reversion": "RSI below \(params["buy_below"] ?? 30), sell above \(params["sell_above"] ?? 60)"
        case "breakout": "\(params["entry_window"] ?? 60)-day high, \(params["exit_window"] ?? 20)-day low"
        default: rule
        }
    }

    public static func change(_ fraction: Double) -> String {
        let pct = fraction * 100
        if abs(pct) < 0.05 { return "0.0%" }
        return String(format: "%@%.1f%%", pct > 0 ? "+" : "−", abs(pct))
    }

    public static func money(_ value: Double, cents: Bool = false) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.locale = Locale(identifier: "en_US")
        f.maximumFractionDigits = cents ? 2 : 0
        f.minimumFractionDigits = cents ? 2 : 0
        let text = f.string(from: NSNumber(value: abs(value))) ?? String(format: "$%.0f", abs(value))
        return value < 0 ? "−" + text : text
    }

    public static func shares(_ value: Double) -> String {
        value == value.rounded() ? String(format: "%.0f", value) : String(format: "%.2f", value)
    }

    /// "2026-12-28" as "Dec 28, 2026".
    public static func day(_ iso: String) -> String { format(iso, "MMM d, yyyy") }

    /// "2026-12-28" as "Mon, Dec 28, 2026".
    public static func weekday(_ iso: String) -> String { format(iso, "EEE, MMM d, yyyy") }

    private static func format(_ iso: String, _ pattern: String) -> String {
        let parse = DateFormatter()
        parse.calendar = Calendar(identifier: .gregorian)
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.timeZone = TimeZone(identifier: "UTC")
        parse.dateFormat = "yyyy-MM-dd"
        guard let date = parse.date(from: String(iso.prefix(10))) else { return iso }
        let out = DateFormatter()
        out.calendar = parse.calendar
        out.locale = parse.locale
        out.timeZone = parse.timeZone
        out.dateFormat = pattern
        return out.string(from: date)
    }
}
