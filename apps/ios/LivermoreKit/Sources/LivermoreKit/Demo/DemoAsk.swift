#if DEBUG
import Foundation

/// Ask for the sample account (`-demo`): answered from fixtures, nothing sent.
///
/// It behaves as the real route does: a question naming a stock is answered
/// about the first one (the others come back as `other_symbols`); a sector
/// word gets the sector's five weeks; no stock and no sector is answered from
/// market news with no picture; "should I buy" gets a description, never a
/// recommendation; an unknown `$TICKER` finds nothing. Every number in a
/// sample paragraph is in the items it cites, as the server's check requires.
///
/// Launch arguments: `-demoAskOff` (switched off), `-demoAskCap` (no
/// questions left), `-demoAskStatus <status>` (every answer has that status:
/// no_model, busy, provider_failed, rejected, nothing_found, daily_cap,
/// turned_off).
enum DemoAsk {
    struct Sample {
        let name: String
        let last: Double
        let movePct: Double
        let ratio: Double
        let sector: String
    }

    static let samples: [String: Sample] = [
        "NVDA": Sample(name: "Nvidia", last: 138.81, movePct: -7.84, ratio: -2.3, sector: "Technology"),
        "AAPL": Sample(name: "Apple", last: 345.87, movePct: 0.44, ratio: 0.3, sector: "Technology"),
        "MSFT": Sample(name: "Microsoft", last: 517.99, movePct: -3.7, ratio: -1.0, sector: "Technology"),
        "AMD": Sample(name: "AMD", last: 455.40, movePct: -2.1, ratio: -0.6, sector: "Technology"),
        "GOOG": Sample(name: "Alphabet", last: 310.20, movePct: -2.2, ratio: -0.5, sector: "Communication"),
        "GOOGL": Sample(name: "Alphabet", last: 311.05, movePct: -2.2, ratio: -0.5, sector: "Communication"),
        "AMZN": Sample(name: "Amazon", last: 236.50, movePct: -1.6, ratio: -0.6, sector: "Consumer Disc."),
        "META": Sample(name: "Meta", last: 690.10, movePct: -0.3, ratio: -0.1, sector: "Communication"),
        "AVGO": Sample(name: "Broadcom", last: 402.30, movePct: -7.8, ratio: -1.2, sector: "Technology"),
        "TSM": Sample(name: "TSMC", last: 288.40, movePct: -4.7, ratio: -0.7, sector: "Technology"),
        "LLY": Sample(name: "Eli Lilly", last: 1012.60, movePct: 2.4, ratio: 0.8, sector: "Healthcare"),
        "BRK.B": Sample(name: "Berkshire Hathaway", last: 512.30, movePct: 1.3, ratio: 0.9, sector: "Financials"),
    ]
    static let sectorWords: [(String, String, String)] = [
        ("tech", "XLK", "Technology"), ("energy", "XLE", "Energy"), ("health", "XLV", "Healthcare"),
        ("bank", "XLF", "Financials"), ("financ", "XLF", "Financials"), ("utilit", "XLU", "Utilities"),
    ]

    static var arguments: [String] { ProcessInfo.processInfo.arguments }

    static func forcedStatus() -> String? {
        guard let i = arguments.firstIndex(of: "-demoAskStatus"), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    static func status(left: Int) -> [String: Any] {
        let off = arguments.contains("-demoAskOff")
        let used = arguments.contains("-demoAskCap")
        var out: [String: Any] = [
            "enabled": !off, "model_configured": true, "daily_cap": 20,
            "questions_left": used ? 0 : left, "provider_host": "api.openai.com",
        ]
        if used || left < 20 { out["resets_at"] = iso(Date.now.addingTimeInterval(used ? 2 * 3600 : 22 * 3600)) }
        return out
    }

    /// The last 30 weekdays to Friday 2026-12-04, as ISO dates.
    static func sessions() -> [String] {
        var out: [String] = []
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4))!
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        while out.count < 30 {
            if !calendar.isDateInWeekend(day) { out.append(f.string(from: day)) }
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return out.reversed()
    }

    static func symbols(in question: String, hint: String?) -> [String] {
        var found: [String] = []
        if let hint { found.append(hint.uppercased()) }
        let words = question.split(whereSeparator: { !$0.isLetter && $0 != "$" && $0 != "." }).map(String.init)
        for word in words {
            let bare = word.trimmingCharacters(in: CharacterSet(charactersIn: "$.?")).uppercased()
            let named = samples.first { $0.value.name.lowercased() == word.lowercased() }?.key
            if word.hasPrefix("$") || samples[bare] != nil || named != nil {
                let symbol = named ?? bare
                if !found.contains(symbol) { found.append(symbol) }
            }
        }
        return found
    }

    static func answer(question: String, symbol hint: String?, left: Int) -> [String: Any] {
        let now = iso(Date.now)
        if let forced = forcedStatus() {
            var out: [String: Any] = ["status": forced, "as_of": now, "questions_left": left]
            switch forced {
            case "no_model": out["message"] = "Ask needs a language model, and none is configured on this server."
            case "turned_off": out["message"] = "Ask isn't switched on yet."
            case "busy": out["message"] = "Ask is busy right now. Try again in a moment."
            case "provider_failed": out["message"] = "The language model didn't answer. Try again in a minute."
            case "rejected":
                out["message"] = "Livermore couldn't check this answer against its sources, so it isn't shown."
                out["paragraph"] = "This sample paragraph is never shown."
            case "nothing_found":
                let stock = hint?.uppercased() ?? "ZZZZ"
                out["message"] = "Livermore has no recent news or price data for \(stock)."
                if hint != nil { out["symbol"] = stock }
                out["looked_at"] = ["News for \(stock): none in the last 7 days", "\(stock)'s move today: no price"]
            case "daily_cap":
                out["message"] = "You've asked 20 questions in the last 24 hours."
                out["questions_left"] = 0
                out["resets_at"] = iso(Date.now.addingTimeInterval(2 * 3600))
            default: break
            }
            return out
        }
        if arguments.contains("-demoAskOff") {
            return ["status": "turned_off", "as_of": now, "message": "Ask isn't switched on yet."]
        }
        if arguments.contains("-demoAskCap") {
            return ["status": "daily_cap", "as_of": now, "questions_left": 0,
                    "resets_at": iso(Date.now.addingTimeInterval(2 * 3600)),
                    "message": "You've asked 20 questions in the last 24 hours."]
        }
        let found = symbols(in: question, hint: hint)
        if let first = found.first {
            guard let sample = samples[first] else {
                // As the real route says it (Slice L0): what was looked at.
                return ["status": "nothing_found", "as_of": now, "questions_left": left, "symbol": first,
                        "message": "Livermore has no recent news or price data for \(first).",
                        "looked_at": ["News for \(first): none in the last 7 days",
                                      "\(first)'s move today: no price"]]
            }
            return symbolAnswer(first, sample, others: Array(found.dropFirst()), question: question, left: left - 1)
        }
        if let (word, etf, name) = sectorWords.first(where: { question.lowercased().contains($0.0) }) {
            _ = word
            return sectorAnswer(etf: etf, name: name, left: left - 1)
        }
        return marketAnswer(left: left - 1)
    }

    static func symbolAnswer(_ symbol: String, _ s: Sample, others: [String], question: String, left: Int) -> [String: Any] {
        let days = sessions()
        let step = s.last * 0.004
        let points = days.enumerated().map { i, d in
            ["date": d, "close": ((s.last - Double(29 - i) * step * (s.movePct < 0 ? -1 : 1)) * 100).rounded() / 100]
        }
        let direction = s.movePct < 0 ? "down" : "up"
        let move = String(format: "%.2f", abs(s.movePct))
        let close = String(format: "%.2f", s.last)
        let ratio = String(format: "%.1f", abs(s.ratio))
        var paragraph = "Reuters reported on Dec 4 that \(s.name) signed a new supply agreement, and Bloomberg "
            + "reported on Dec 3 that analysts were reviewing its guidance. \(symbol) closed at $\(close) on Dec 4, "
            + "\(direction) \(move)%, about \(ratio) times a normal day."
        if question.lowercased().contains("buy") {
            paragraph = "Livermore doesn't say whether to buy. " + paragraph
        }
        return [
            "status": "answered", "as_of": iso(Date.now), "symbol": symbol, "other_symbols": others,
            // M1: one sentence of at most 20 words, its figures from the items.
            "headline": "\(symbol) closed at $\(close) on Dec 4, \(direction) \(move)%, about \(ratio) times a normal day.",
            "paragraph": paragraph, "questions_left": left,
            "used": [
                ["id": "n1", "kind": "news", "label": "\(s.name) signs a new supply agreement", "source": "Reuters",
                 "date": "2026-12-04T13:05:00", "url": "https://www.reuters.com/"],
                ["id": "n2", "kind": "news", "label": "Analysts review \(s.name)'s guidance", "source": "Bloomberg",
                 "date": "2026-12-03T18:30:00", "url": "https://www.bloomberg.com/"],
                ["id": "m1", "kind": "move", "label": "\(symbol) today's move against a normal day", "date": "2026-12-04"],
                ["id": "c1", "kind": "closes", "label": "\(symbol) daily closes, last 30 sessions", "date": "2026-12-04",
                 "shown_as_picture": true],
            ],
            "picture": ["kind": "closes", "symbol": symbol, "points": points],
            "looked_at": ["News for \(symbol): 2 articles, Dec 3 to Dec 4",
                          "\(symbol)'s move on Dec 4 against a normal day",
                          "\(symbol)'s last 30 daily closes, to Dec 4"],
        ]
    }

    static func sectorAnswer(etf: String, name: String, left: Int) -> [String: Any] {
        let weeks = ["2026-11-06", "2026-11-13", "2026-11-20", "2026-11-27", "2026-12-04"]
        let cmf = [0.12, 0.08, -0.05, -0.18, -0.24]
        return [
            "status": "answered", "as_of": iso(Date.now), "sector": etf, "questions_left": left,
            "paragraph": "Reuters reported on Dec 4 that stocks slipped as tech led the decline. The \(name) fund's "
                + "money flow turned negative three weeks ago and reached -0.24 in the week to Dec 4; its 5-day "
                + "return is -3.76%.",
            "used": [
                ["id": "n1", "kind": "news", "label": "Stocks slip as tech leads the decline", "source": "Reuters",
                 "date": "2026-12-04T21:00:00", "url": "https://www.reuters.com/"],
                ["id": "s1", "kind": "sector", "label": "\(name) sector fund (\(etf)), five weeks of money flow",
                 "date": "2026-12-04", "shown_as_picture": true],
            ],
            "picture": ["kind": "sector_flow", "etf": etf, "return_5d": -0.0376,
                        "weeks": zip(weeks, cmf).map { ["week_ending": $0, "cmf": $1] }],
        ]
    }

    static func marketAnswer(left: Int) -> [String: Any] {
        [
            "status": "answered", "as_of": iso(Date.now), "questions_left": left,
            "paragraph": "Reuters reported on Dec 4 that the Nasdaq fell 2.37% as technology led the decline. "
                + "Over five days the Technology fund returned -3.76%, while Health Care returned 1.57% and "
                + "Consumer Staples 1.00%.",
            "used": [
                ["id": "n1", "kind": "news", "label": "Stocks slip as tech leads the decline", "source": "Reuters",
                 "date": "2026-12-04T21:00:00", "url": "https://www.reuters.com/"],
                ["id": "s1", "kind": "sector", "label": "Technology sector fund (XLK), 5-day return", "date": "2026-12-04"],
                ["id": "s5", "kind": "sector", "label": "Healthcare sector fund (XLV), 5-day return", "date": "2026-12-04"],
                ["id": "s4", "kind": "sector", "label": "Consumer Staples sector fund (XLP), 5-day return", "date": "2026-12-04"],
            ],
        ]
    }
}

/// How many sample questions are left this launch.
final class DemoAskCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var left = 17

    func current() -> Int { lock.withLock { left } }

    func take(answered: Bool) -> Int {
        lock.withLock {
            if answered { left = max(left - 1, 0) }
            return left
        }
    }
}
#endif
