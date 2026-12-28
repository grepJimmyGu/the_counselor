#if DEBUG
import Foundation

/// The sample account's paper bots (K3b), answered as /api/paper-bots would.
/// Made-up figures on a made-up price path; nothing is sent anywhere.
///
/// Launch arguments, for checking each state:
///   (none)                 one NVDA bot with five simulated trades, the last unseen;
///   `-demoPaperBotsNone`   no bots (the Plans section is absent);
///   `-demoPaperBotNew`     one bot deployed and not yet judged;
///   `-demoPaperBotPaused`  one bot paused, with the server's reason;
///   `-demoPaperBotsOff`    deploying answers the server's 503.
/// Deploying adds a bot not yet judged; a fourth running bot answers the 402.
final class DemoPaperBots: @unchecked Sendable {
    private let lock = NSLock()
    private var summaries: [[String: Any]] = []
    private var details: [String: [String: Any]] = [:]
    private var nextID = 1
    let switchedOff: Bool

    static let arguments = ProcessInfo.processInfo.arguments

    init(arguments: [String] = DemoPaperBots.arguments) {
        switchedOff = arguments.contains("-demoPaperBotsOff")
        if arguments.contains("-demoPaperBotsNone") { return }
        if arguments.contains("-demoPaperBotNew") {
            add(Self.notYetJudged(id: "sample-bot-new", symbol: "NVDA", firstSession: "2026-12-28"))
        } else if arguments.contains("-demoPaperBotPaused") {
            add(Self.traded(id: "sample-bot-paused", status: "paused",
                            reason: "No prices for NVDA since 2026-12-08; the bot judges nothing until they return.",
                            through: 26))
        } else {
            add(Self.traded(id: "sample-bot-nvda", status: "running", reason: nil, through: Self.sessions.count))
        }
    }

    private func add(_ detail: [String: Any]) {
        let id = detail["id"] as! String
        details[id] = detail
        summaries.append(Self.summary(of: detail))
    }

    var list: [String: Any] {
        lock.withLock {
            ["bots": summaries, "unseen_fills": summaries.map { $0["unseen_fills"] as? Int ?? 0 }.reduce(0, +),
             "running": summaries.filter { $0["status"] as? String == "running" }.count, "max_running": 3]
        }
    }

    func detail(_ id: String) -> [String: Any]? { lock.withLock { details[id] } }

    /// A new bot, or the server's refusal (status, detail).
    func deploy(_ sent: [String: Any]) -> (Int, [String: Any]) {
        lock.withLock {
            if switchedOff { return (503, ["detail": "Paper bots are switched off."]) }
            let running = summaries.filter { $0["status"] as? String == "running" }.count
            if running >= 3 {
                return (402, ["detail": ["entitlement": ["code": "paper_bots_limit_reached",
                    "detail": "You have \(running) running bots, the most allowed. Stop one to deploy another."]]])
            }
            let id = "sample-bot-\(nextID)"
            nextID += 1
            var bot = Self.notYetJudged(id: id, symbol: (sent["symbol"] as? String ?? "NVDA").uppercased(),
                                        firstSession: "2026-12-28")
            bot["rule"] = sent["rule"] as? String ?? "moving_average_filter"
            let params = (sent["params"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? Double).map(Int.init) ?? ($0 as? Int) }
            bot["params"] = params
            bot["rule_in_words"] = "Hold \(bot["symbol"]!) by the rule you tested; otherwise hold cash."
            if let cash = sent["starting_cash"] as? Double {
                bot["starting_cash"] = cash
                bot["value"] = cash
            }
            details[id] = bot
            let summary = Self.summary(of: bot)
            summaries.insert(summary, at: 0)
            return (201, summary)
        }
    }

    func markSeen(_ id: String) {
        lock.withLock {
            guard var bot = details[id] else { return }
            bot["fills"] = (bot["fills"] as? [[String: Any]] ?? []).map { var f = $0; f["seen"] = true; return f }
            bot["unseen_fills"] = 0
            details[id] = bot
            if let index = summaries.firstIndex(where: { $0["id"] as? String == id }) { summaries[index]["unseen_fills"] = 0 }
        }
    }

    func stop(_ id: String) -> [String: Any]? {
        lock.withLock {
            guard var bot = details[id] else { return nil }
            bot["status"] = "stopped"
            bot["waiting_on"] = NSNull()
            details[id] = bot
            let summary = Self.summary(of: bot)
            if let index = summaries.firstIndex(where: { $0["id"] as? String == id }) { summaries[index] = summary }
            return summary
        }
    }

    func delete(_ id: String) {
        lock.withLock {
            details[id] = nil
            summaries.removeAll { $0["id"] as? String == id }
        }
    }

    // MARK: Made-up bots

    /// Trading days from Nov 2 to Dec 24, 2026 (Thanksgiving left out).
    static let sessions: [String] = {
        var out: [String] = []
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        var day = f.date(from: "2026-11-02")!
        let last = f.date(from: "2026-12-24")!
        while day <= last {
            let weekday = calendar.component(.weekday, from: day)
            let iso = f.string(from: day)
            if weekday != 1 && weekday != 7 && iso != "2026-11-26" { out.append(iso) }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return out
    }()

    /// A made-up close for session `i`: a rise, a dip, a recovery.
    static func close(_ i: Int) -> Double {
        let x = Double(i)
        return 132 + 0.45 * x + 6 * sin(x / 4.2)
    }

    static func traded(id: String, status: String, reason: String?, through: Int) -> [String: Any] {
        let cash0 = 10_000.0, rate = 0.001
        // Buy on these sessions, sell on those (indexes into `sessions`).
        let buys: Set<Int> = [0, 13, 33], sells: Set<Int> = [8, 22]
        var cash = cash0, shares = 0.0
        let heldShares = cash0 / close(0)
        var days: [[String: Any]] = [], fills: [[String: Any]] = []
        for i in 0..<through {
            let price = close(i)
            var side: String?
            var traded = 0.0, cost = 0.0
            if buys.contains(i), shares == 0 {
                cost = cash * rate; traded = (cash - cost) / price; shares = traded; cash = 0; side = "buy"
            } else if sells.contains(i), shares > 0 {
                let proceeds = shares * price; cost = proceeds * rate; traded = shares; cash = proceeds - cost; shares = 0; side = "sell"
            }
            days.append(["session_date": sessions[i], "desired": shares > 0 ? "in" : "out", "close": price,
                         "shares": shares, "cash": cash, "value": cash + shares * price, "held_value": heldShares * price])
            if let side {
                let next: Any = i + 1 < through ? close(i + 1) * 1.003 : NSNull()
                fills.append(["session_date": sessions[i], "side": side, "shares": traded, "price": price, "cost": cost,
                              "cash_after": cash, "shares_after": shares, "next_open": next, "seen": i < 33])
            }
        }
        let last = days.last!
        let value = last["value"] as! Double, held = last["held_value"] as! Double
        let unseen = fills.filter { !($0["seen"] as! Bool) }.count
        var bot: [String: Any] = [
            "id": id, "symbol": "NVDA", "rule": "moving_average_filter", "params": ["window": 50],
            "rule_in_words": "Hold NVDA while its close is above its 50-day average; otherwise hold cash.",
            "status": status, "reason": reason ?? NSNull(), "starting_cash": cash0,
            "first_session": sessions[0], "last_judged_session": sessions[through - 1],
            "value": value, "change": value / cash0 - 1, "holding": shares > 0 ? "in" : "out",
            "unseen_fills": unseen, "created_at": "2026-10-30T20:00:00",
            "held_value": held, "held_change": held / cash0 - 1, "waiting_on": NSNull(),
            "days": days, "fills": fills, "costs_paid": fills.map { $0["cost"] as! Double }.reduce(0, +),
            "fill_basis": "Each trade fills at the raw close of the session the rule was judged on, after that close, as the backtest does; costs are 0.05% commission and 0.05% slippage on the money moved. A split multiplies the shares held on its date. The bot holds dividends as cash on their ex-date; the backtest reinvests them through adjusted prices, so on a stock that pays dividends the two differ by that much. The next session's open is shown beside each fill for what an order placed after the close would have got; the account uses the close.",
        ]
        bot["comparison"] = [
            "start": sessions[0], "end": sessions[through - 1], "backtest_value": value * 1.00003, "bot_value": value,
            "note": "The backtest of this rule from \(PaperBotText.day(sessions[0])) to \(PaperBotText.day(sessions[through - 1])) ends at \(PaperBotText.money(value * 1.00003, cents: true)); the bot is at \(PaperBotText.money(value, cents: true)). The bot pays 0.1% of the proceeds on a sale; the backtest charges 0.1% of the value at the previous close, so they differ by 0.1% of the day's move on each sale day (a few thousandths of a percent over a year). The bot holds dividends as cash on their ex-date; the backtest reinvests them through adjusted prices, so on a stock that pays dividends the two differ by that much.",
        ] as [String: Any]
        return bot
    }

    static func notYetJudged(id: String, symbol: String, firstSession: String) -> [String: Any] {
        [
            "id": id, "symbol": symbol, "rule": "moving_average_filter", "params": ["window": 200],
            "rule_in_words": "Hold \(symbol) while its close is above its 200-day average; otherwise hold cash.",
            "status": "running", "reason": NSNull(), "starting_cash": 10_000.0, "first_session": firstSession,
            "last_judged_session": NSNull(), "value": 10_000.0, "change": 0.0, "holding": "out", "unseen_fills": 0,
            "created_at": "2026-12-27T22:00:00", "held_value": NSNull(), "held_change": NSNull(), "waiting_on": NSNull(),
            "days": [[String: Any]](), "fills": [[String: Any]](), "costs_paid": 0.0,
            "fill_basis": "Each trade fills at the raw close of the session the rule was judged on, after that close, as the backtest does; costs are 0.05% commission and 0.05% slippage on the money moved.",
            "comparison": NSNull(), "comparison_unavailable": "No session has been judged yet.",
        ]
    }

    static func summary(of detail: [String: Any]) -> [String: Any] {
        var s = detail
        for key in ["days", "fills", "costs_paid", "fill_basis", "comparison", "comparison_unavailable"] { s[key] = nil }
        return s
    }
}
#endif
