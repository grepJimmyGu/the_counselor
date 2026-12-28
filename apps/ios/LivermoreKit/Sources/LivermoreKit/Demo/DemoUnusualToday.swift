#if DEBUG
import Foundation

/// "Unusual today" for the sample account (`-demo`), answered here, nothing sent.
///
/// The default, for the close on Dec 24:
/// - NVDA has a lead in its filing, from the real SEC fixture (`filings-nvda.json`).
///   That 10-Q was filed Dec 9, 15 days earlier, so it is not new (D17). Its card
///   is not marked, and the lead stays in Ask.
/// - AMZN is not checked yet ("Checked after today's close.").
/// - SPAXX is never checked, as a money-market fund is not.
/// - Every other stock was checked and nothing was unusual.
///
/// `-demoUnusualNewFiling`: the rows are for the close on Dec 14, five days after
/// that 10-Q, so NVDA's filing is new and its card is marked. `-demoUnusualNone`:
/// every stock checked, nothing unusual. `-demoUnusualNotChecked`: nothing checked
/// yet, as before the job's first run. No scan is marked
/// unusual: the only real scan fixture is IBM's, for another date, and an
/// invented one would be presented as real. So Ask's price sample is absent
/// in the demo, as it is before the job has found one.
enum DemoUnusualToday {
    /// The rows' close; Dec 14 with `-demoUnusualNewFiling`.
    static var session: String {
        ProcessInfo.processInfo.arguments.contains("-demoUnusualNewFiling") ? "2026-12-14" : "2026-12-24"
    }

    static func answer(_ sent: [String: Any]) -> [String: Any] {
        let args = ProcessInfo.processInfo.arguments
        let symbols = (sent["symbols"] as? [String] ?? []).map { $0.uppercased() }
        let detail = sent["detail"] as? Bool ?? false
        var rows: [[String: Any]] = []
        for symbol in symbols {
            if symbol == "SPAXX" || symbol.count > 5 || symbol.contains(where: \.isNumber) {
                rows.append(["symbol": symbol, "status": "not_checked", "message": "Livermore doesn't check this stock."])
            } else if args.contains("-demoUnusualNotChecked") || (symbol == "AMZN" && !args.contains("-demoUnusualNone")) {
                rows.append(["symbol": symbol, "status": "not_checked", "message": "Checked after today's close."])
            } else if symbol == "NVDA", !args.contains("-demoUnusualNone"), let finding = fixture("filings-nvda") {
                let lead = finding["lead"] as? [String: Any]
                // As the server words it: new only within seven days (D17).
                let isNew = args.contains("-demoUnusualNewFiling")
                var row: [String: Any] = [
                    "symbol": symbol, "status": "checked", "session_date": session, "unusual": true,
                    "unusual_new": isNew, "finding_new": isNew,
                    "finding_filed": (finding["latest"] as? [String: Any])?["filed"] ?? NSNull(),
                    "finding_unusual": true, "finding_label": lead?["label"] ?? "A figure",
                    "scan_unusual": false, "scan_labels": [String](), "scan_as_of": session,
                ]
                if detail { row["finding"] = finding }
                rows.append(row)
            } else {
                rows.append([
                    "symbol": symbol, "status": "checked", "session_date": session, "unusual": false,
                    "unusual_new": false, "finding_new": false,
                    "finding_unusual": false, "scan_unusual": false, "scan_labels": [String](), "scan_as_of": session,
                ])
            }
        }
        let checked = rows.filter { $0["status"] as? String == "checked" }.count
        let unusual = rows.filter { $0["unusual"] as? Bool == true }.count
        return ["session_date": session, "rows": rows, "checked": checked, "unusual": unusual]
    }

    static func fixture(_ name: String) -> [String: Any]? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}
#endif
