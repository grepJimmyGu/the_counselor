#if DEBUG
import Foundation

/// The sample account's trades (revamp B4): one watched NVDA trade whose
/// entry was reached (an unread reminder), one AAPL call in a trade, and one
/// AMD trade closed at its target. Saving, moving, entering, closing and
/// deleting change this list for the launch; nothing is sent anywhere.
///
/// Launch arguments, for checking each state:
///   `-demoNoTrades`         starts with no trades;
///   `-demoRemindersOff`     the backend says it isn't sending reminders;
///   `-demoRemindersUnknown` the status can't be read (a 500);
///   `-demoSlowBroker`       the broker link answers after three seconds.
///   `-demoStaleSector`      Energy's sector figures run two days behind the rest (handled in DemoTransport).
final class DemoTrades: @unchecked Sendable {
    private let lock = NSLock()
    private var rows: [[String: Any]]
    private var nextID = 1

    static let arguments = ProcessInfo.processInfo.arguments

    init(arguments: [String] = DemoTrades.arguments) {
        rows = arguments.contains("-demoNoTrades") ? [] : DemoData.sampleTrades
        remindersOff = arguments.contains("-demoRemindersOff")
        remindersUnknown = arguments.contains("-demoRemindersUnknown")
    }

    let remindersOff: Bool
    let remindersUnknown: Bool

    var list: [[String: Any]] { lock.withLock { rows } }

    func trade(_ id: String) -> [String: Any]? { lock.withLock { rows.first { $0["id"] as? String == id } } }

    func create(_ sent: [String: Any]) -> [String: Any] {
        lock.withLock {
            var row = sent
            let now = Self.now()
            row["id"] = "sample-trade-\(nextID)"
            nextID += 1
            row["symbol"] = (sent["symbol"] as? String ?? "").uppercased()
            row["state"] = sent["state"] as? String ?? "watching"
            row["entered_at"] = row["state"] as? String == "in_trade" ? now : nil
            row["fired"] = [String: Any]()
            row["reminders"] = [[String: Any]]()
            row["created_at"] = now
            row["updated_at"] = now
            rows.insert(row, at: 0)
            return row
        }
    }

    func change(_ id: String, _ apply: (inout [String: Any]) -> Void) -> [String: Any]? {
        lock.withLock {
            guard let index = rows.firstIndex(where: { $0["id"] as? String == id }) else { return nil }
            apply(&rows[index])
            rows[index]["updated_at"] = Self.now()
            return rows[index]
        }
    }

    func delete(_ id: String) { lock.withLock { rows.removeAll { $0["id"] as? String == id } } }

    /// Marks a trade's reminders read; the count marked.
    func readReminders(of id: String) -> Int {
        lock.withLock {
            guard let index = rows.firstIndex(where: { $0["id"] as? String == id }),
                  var reminders = rows[index]["reminders"] as? [[String: Any]] else { return 0 }
            let unread = reminders.filter { !($0["read"] as? Bool ?? false) }.count
            for i in reminders.indices { reminders[i]["read"] = true }
            rows[index]["reminders"] = reminders
            return unread
        }
    }

    var status: [String: Any] {
        ["sending": !remindersOff, "hours": "9:30 am–4:00 pm ET, weekdays", "opens": "09:30", "closes": "16:00",
         "time_zone": "America/New_York", "delay_minutes": 15, "channels": ["in the app", "by email"]]
    }

    /// Naive UTC, as the trade routes send their times.
    static func now() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withDashSeparatorInDate]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: .now)
    }
}

extension DemoData {
    /// Prices from the 2026-12-04 close. Trade times are naive UTC, as the
    /// backend sends them; reminder times carry an offset, as it sends those.
    nonisolated(unsafe) static let sampleTrades: [[String: Any]] = [
        [
            "id": "sample-nvda", "symbol": "NVDA", "instrument": "shares", "entry": 138.81, "give_up": 124.30,
            "target": 171.22, "risk_percent": 1.0, "quantity": 27, "horizon": "short", "price_at_save": 141.20,
            "state": "watching", "created_at": "2026-12-03T19:12:00", "updated_at": "2026-12-03T19:12:00",
            "fired": ["entry": ["at": "2026-12-04T15:35:00+00:00", "sent": "2026-12-04T15:55:00+00:00"]],
            "reminders": [[
                "id": 9001, "read": false, "created_at": "2026-12-04T15:55:00+00:00",
                "title": "NVDA reached your entry, $138.81, around 10:35 ET on Dec 4",
                "body": "Your plan: 27 shares, entering at $138.81, giving up at $124.30, with a target of $171.22. Prices are about 15 minutes delayed. Livermore has placed nothing.",
            ]],
        ],
        [
            "id": "sample-aapl", "symbol": "AAPL", "instrument": "call", "entry": 345.87, "give_up": 330.00,
            "target": 380.00, "risk_percent": 1.0, "quantity": 2, "horizon": "long", "price_at_save": 345.87,
            "option": ["kind": "call", "strike": 350.0, "premium": 12.40, "expiration": "2027-01-15",
                       "contract_id": "AAPL270115C00350000", "is_estimate": true],
            "state": "in_trade", "entered_price": 346.10, "entered_at": "2026-12-01T15:02:00",
            "created_at": "2026-12-01T14:48:00", "updated_at": "2026-12-01T15:02:00",
            "fired": [String: Any](), "reminders": [[String: Any]](),
        ],
        [
            "id": "sample-amd", "symbol": "AMD", "instrument": "shares", "entry": 440.00, "give_up": 420.00,
            "target": 455.00, "risk_percent": 0.5, "quantity": 10, "horizon": "short", "price_at_save": 438.50,
            "state": "closed", "entered_price": 440.20, "entered_at": "2026-11-18T15:10:00",
            "closed_at": "2026-11-24T20:30:00", "closed_reason": "target", "closed_price": 455.40,
            "created_at": "2026-11-17T16:00:00", "updated_at": "2026-11-24T20:30:00",
            "fired": ["target": ["at": "2026-11-24T18:15:00+00:00", "sent": "2026-11-24T18:35:00+00:00"]],
            "reminders": [[
                "id": 8001, "read": true, "created_at": "2026-11-24T18:35:00+00:00",
                "title": "AMD reached your target, $455.00, around 13:15 ET on Nov 24",
                "body": "Your plan: 10 shares, entered at $440.00, giving up at $420.00, with a target of $455.00. Prices are about 15 minutes delayed. Livermore has placed nothing.",
            ]],
        ],
    ]
}
#endif
