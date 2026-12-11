#if DEBUG
import Foundation

/// The sample account's trading record (revamp G1, R57), shaped like the
/// real `GET /api/snaptrade/behavior` answer and decoded through the
/// generated client in `TradingRecordTests`.
///
/// 1Y answers with a year that has every part of "what was left out": a
/// stock dropped for an unreconciled split (SMCI), sales with no cost basis
/// (GOOGL, META), lots still open, a split accounted for and fees. 6M and 1M
/// answer with a short recent stretch. Made-up figures; no real account.
///
/// Launch arguments, for checking each state (R55):
///   `-demoTradingNone`         no trades in the range;
///   `-demoTradingOpen`         bought, nothing closed;
///   `-demoTradingSalesOnly`    sold shares bought before the range, bought nothing;
///   `-demoTradingMixed`        bought, and sold shares bought before the range;
///   `-demoTradingBrokerDown`   the broker can't be read (502);
///   `-demoTradingTooMany`      too many reads (429);
///   `-demoTradingSlow`         the record answers after three seconds;
///   `-demoNoBroker`            no broker linked (shared with Today).
public enum DemoTrading {
    static var arguments: [String] { ProcessInfo.processInfo.arguments }

    public static let year = """
    {"window_start":"2026-01-05","window_end":"2026-12-09","total_buys":48,"total_sells":39,"symbols_traded":12,
     "round_trips":31,"realised_pnl":-1284.0,"fees_paid":41.2,"wins":18,"losses":13,"win_rate":0.5806,
     "avg_win":412.18,"avg_loss":669.48,"win_loss_ratio":0.6157,"largest_win":1820.4,"largest_loss":-2410.75,
     "avg_holding_days":14.6,"median_holding_days":9.0,"avg_holding_days_winners":8.2,"avg_holding_days_losers":19.4,
     "holds_losers_longer":true,
     "top_symbols_by_trades":[
       {"symbol":"NVDA","trades":14,"buys":7,"sells":7,"realised_pnl":1620.3,"win_rate":0.71,"avg_holding_days":6.5,"gross_bought":18240.0},
       {"symbol":"AMD","trades":10,"buys":5,"sells":5,"realised_pnl":-1890.12,"win_rate":0.4,"avg_holding_days":22.0,"gross_bought":9875.5},
       {"symbol":"TSLA","trades":8,"buys":4,"sells":4,"realised_pnl":-960.44,"win_rate":0.25,"avg_holding_days":11.0,"gross_bought":7410.0}],
     "top_symbols_by_pnl":[
       {"symbol":"NVDA","trades":14,"buys":7,"sells":7,"realised_pnl":1620.3,"win_rate":0.71,"avg_holding_days":6.5,"gross_bought":18240.0},
       {"symbol":"MSFT","trades":4,"buys":2,"sells":2,"realised_pnl":840.1,"win_rate":1.0,"avg_holding_days":30.0,"gross_bought":9960.0},
       {"symbol":"AAPL","trades":6,"buys":3,"sells":3,"realised_pnl":512.75,"win_rate":0.67,"avg_holding_days":5.0,"gross_bought":6520.0}],
     "worst_symbols_by_pnl":[
       {"symbol":"AMD","trades":10,"buys":5,"sells":5,"realised_pnl":-1890.12,"win_rate":0.4,"avg_holding_days":22.0,"gross_bought":9875.5},
       {"symbol":"TSLA","trades":8,"buys":4,"sells":4,"realised_pnl":-960.44,"win_rate":0.25,"avg_holding_days":11.0,"gross_bought":7410.0},
       {"symbol":"PLTR","trades":4,"buys":2,"sells":2,"realised_pnl":-702.59,"win_rate":0.0,"avg_holding_days":18.0,"gross_bought":3100.0}],
     "unmatched_sells":3,"unmatched_sell_symbols":["GOOGL","META"],"open_lots":5,
     "symbols_total":12,"symbols_included":11,"excluded":[["SMCI","split_unreconciled"]],
     "splits_seen":2,"splits_adjusted":1,
     "exit_gap":{"dollars":2140.55,"sold_early_dollars":4310.2,"sold_well_dollars":-2169.65,"is_material":true,
       "sells_measured":34,"sells_total":39,"symbols_measured":10,"largest_symbol":"NVDA","largest_dollars":1702.0,
       "as_of":"2026-12-10","excluded":[]},
     "execution":{"dollars":318.4,"buy_dollars":201.1,"sell_dollars":117.3,"fills_measured":80,"fills_total":87,
       "buy_percentile":0.61,"sell_percentile":0.44,"in_worst_tercile":false},
     "recoverable":{"dollars":2500.15,"exit_gap":2140.55,"fees":41.2,"execution":318.4,
       "components":["exit_gap","fees","execution"]},
     "remedies":["exit_rule","entry_timing"]}
    """

    public static let recent = """
    {"window_start":"2026-11-17","window_end":"2026-12-09","total_buys":9,"total_sells":6,"symbols_traded":4,
     "round_trips":5,"realised_pnl":312.4,"fees_paid":6.0,"wins":3,"losses":2,"win_rate":0.6,
     "avg_win":240.8,"avg_loss":205.0,"win_loss_ratio":1.1746,"largest_win":310.0,"largest_loss":-240.0,
     "avg_holding_days":3.8,"median_holding_days":3.5,"avg_holding_days_winners":4.0,"avg_holding_days_losers":3.0,
     "holds_losers_longer":false,
     "top_symbols_by_trades":[
       {"symbol":"NVDA","trades":6,"buys":3,"sells":3,"realised_pnl":290.1,"win_rate":0.67,"avg_holding_days":3.0,"gross_bought":5400.0},
       {"symbol":"AMD","trades":4,"buys":2,"sells":2,"realised_pnl":-120.0,"win_rate":0.5,"avg_holding_days":5.0,"gross_bought":2200.0}],
     "top_symbols_by_pnl":[
       {"symbol":"NVDA","trades":6,"buys":3,"sells":3,"realised_pnl":290.1,"win_rate":0.67,"avg_holding_days":3.0,"gross_bought":5400.0},
       {"symbol":"AAPL","trades":2,"buys":1,"sells":1,"realised_pnl":142.3,"win_rate":1.0,"avg_holding_days":4.0,"gross_bought":2800.0}],
     "worst_symbols_by_pnl":[
       {"symbol":"AMD","trades":4,"buys":2,"sells":2,"realised_pnl":-120.0,"win_rate":0.5,"avg_holding_days":5.0,"gross_bought":2200.0}],
     "unmatched_sells":1,"unmatched_sell_symbols":["MSFT"],"open_lots":4,
     "symbols_total":4,"symbols_included":4,"excluded":[],"splits_seen":0,"splits_adjusted":0,
     "exit_gap":{"dollars":-84.2,"sold_early_dollars":0.0,"sold_well_dollars":-84.2,"is_material":false,
       "sells_measured":5,"sells_total":6,"symbols_measured":3,"largest_symbol":null,"largest_dollars":null,
       "as_of":"2026-12-10","excluded":[]},
     "execution":{"dollars":-12.5,"buy_dollars":-8.0,"sell_dollars":-4.5,"fills_measured":14,"fills_total":15,
       "buy_percentile":0.42,"sell_percentile":0.58,"in_worst_tercile":false},
     "recoverable":{"dollars":-90.7,"exit_gap":-84.2,"fees":6.0,"execution":-12.5,"components":[]},
     "remedies":[]}
    """

    /// Bought in the range, nothing closed.
    public static let openOnly = """
    {"window_start":"2026-11-24","window_end":"2026-12-08","total_buys":3,"total_sells":0,"symbols_traded":2,
     "round_trips":0,"realised_pnl":0.0,"fees_paid":0.0,"wins":0,"losses":0,
     "top_symbols_by_trades":[],"top_symbols_by_pnl":[],"worst_symbols_by_pnl":[],
     "unmatched_sells":0,"unmatched_sell_symbols":[],"open_lots":3,
     "symbols_total":2,"symbols_included":2,"excluded":[],"splits_seen":0,"splits_adjusted":0,"remedies":[]}
    """

    /// Sold in the range, every sale of shares bought before it; nothing bought.
    public static let salesOnly = """
    {"window_start":"2026-11-19","window_end":"2026-12-05","total_buys":0,"total_sells":3,"symbols_traded":2,
     "round_trips":0,"realised_pnl":0.0,"fees_paid":1.5,"wins":0,"losses":0,
     "top_symbols_by_trades":[],"top_symbols_by_pnl":[],"worst_symbols_by_pnl":[],
     "unmatched_sells":3,"unmatched_sell_symbols":["AAPL","MSFT"],"open_lots":0,
     "symbols_total":2,"symbols_included":2,"excluded":[],"splits_seen":0,"splits_adjusted":0,"remedies":[]}
    """

    /// Bought in the range, and sold shares bought before it; nothing closed.
    public static let mixed = """
    {"window_start":"2026-11-14","window_end":"2026-12-08","total_buys":2,"total_sells":2,"symbols_traded":2,
     "round_trips":0,"realised_pnl":0.0,"fees_paid":2.0,"wins":0,"losses":0,
     "top_symbols_by_trades":[],"top_symbols_by_pnl":[],"worst_symbols_by_pnl":[],
     "unmatched_sells":2,"unmatched_sell_symbols":["META"],"open_lots":2,
     "symbols_total":2,"symbols_included":2,"excluded":[],"splits_seen":0,"splits_adjusted":0,"remedies":[]}
    """

    /// No trades at all in the range.
    public static let none = """
    {"total_buys":0,"total_sells":0,"symbols_traded":0,"round_trips":0,"realised_pnl":0.0,"fees_paid":0.0,
     "wins":0,"losses":0,"top_symbols_by_trades":[],"top_symbols_by_pnl":[],"worst_symbols_by_pnl":[],
     "unmatched_sells":0,"unmatched_sell_symbols":[],"open_lots":0,"symbols_total":0,"symbols_included":0,
     "excluded":[],"splits_seen":0,"splits_adjusted":0,"remedies":[]}
    """

    /// The answer for a `start_date`, as status and body. The year's figures
    /// for anything that starts more than six months back.
    static func reply(startDate: String?, today: Date = .now) -> (status: Int, body: String) {
        if arguments.contains("-demoTradingBrokerDown") {
            return (502, #"{"detail":"Couldn't read your trading history."}"#)
        }
        if arguments.contains("-demoTradingTooMany") { return (429, #"{"detail":"Too many requests."}"#) }
        if arguments.contains("-demoTradingNone") { return (200, none) }
        if arguments.contains("-demoTradingOpen") { return (200, openOnly) }
        if arguments.contains("-demoTradingSalesOnly") { return (200, salesOnly) }
        if arguments.contains("-demoTradingMixed") { return (200, mixed) }
        let cutoff = TradingRange.sixMonths.startDate(from: today)
        if let startDate, startDate < cutoff { return (200, year) }
        return (200, recent)
    }
}
#endif
