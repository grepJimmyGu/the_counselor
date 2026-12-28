#if DEBUG
import Foundation

/// The classic rules for the sample account (`-demo`, Slice L5).
///
/// The default asks the live backend. Signed out, as the sample account is to
/// it, that reads a stored table only and never computes; with none stored it
/// says `not_run`, as it does for a signed-out user. A bundled
/// `classic-rules-<symbol>.json` (the backend's own stored answer, read
/// signed out) is served instead when there is one.
///
/// `-demoClassicRules <state>` shows the other states in the route's own
/// words, with no figures: `not_run`, `not_covered`, `stale`,
/// `too_little_history`, or `network` (the request fails).
enum DemoClassicRules {
    static func forced() -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demoClassicRules"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func answer(_ state: String, symbol: String) -> [String: Any] {
        var out: [String: Any] = ["symbol": symbol, "session_date": "2026-12-24", "status": state, "rows": [Any]()]
        switch state {
        case "not_run": out["message"] = "Sign in to run the rules on \(symbol)."
        case "not_covered": out["message"] = "Livermore doesn't run the rules on this stock."
        case "stale":
            out["message"] = "Livermore's stored prices for \(symbol) end on Dec 10, 2026, so the rules were not run."
            out["last_date"] = "2026-12-10"
        case "too_little_history": out["message"] = "Too little stored history for \(symbol) to test the rules."
        default: break
        }
        return out
    }

    static func fixture(_ symbol: String) -> Data? {
        Bundle.module.url(forResource: "classic-rules-\(symbol.lowercased())", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
    }
}
#endif
