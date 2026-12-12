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
///
/// Timing (G2), over the whole record: `-demoTimingNone` (nothing measured),
/// `-demoTimingDown` (502), `-demoTimingTooMany` (429), `-demoTimingSlow`.
///
/// Every trade (H2a): each answer carries a `coverage` block, and
/// `GET /api/snaptrade/trades` answers with rows whose statuses add up to it
/// (`TradeCoverageTests` holds that). `-demoTradingUnread` names a second
/// account that could not be read.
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
       "as_of":"2026-12-10",
       "by_symbol":[{"symbol":"NVDA","dollars":1702.00,"sells_measured":8},{"symbol":"AMD","dollars":1240.10,"sells_measured":6},{"symbol":"AAPL","dollars":-980.25,"sells_measured":3},{"symbol":"TSLA","dollars":870.60,"sells_measured":5},{"symbol":"MSFT","dollars":-760.40,"sells_measured":2},{"symbol":"PLTR","dollars":442.20,"sells_measured":2},{"symbol":"META","dollars":-310.00,"sells_measured":4},{"symbol":"GOOGL","dollars":-63.70,"sells_measured":2},{"symbol":"INTC","dollars":-55.30,"sells_measured":1},{"symbol":"NFLX","dollars":55.30,"sells_measured":1}],
       "excluded":[]},
     "execution":{"dollars":318.4,"buy_dollars":201.1,"sell_dollars":117.3,"fills_measured":80,"fills_total":87,
       "buy_percentile":0.61,"sell_percentile":0.44,"in_worst_tercile":false},
     "recoverable":{"dollars":2382.85,"exit_gap":2140.55,"fees":41.2,"execution":201.1,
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
       "as_of":"2026-12-10",
       "by_symbol":[{"symbol":"NVDA","dollars":-50.00,"sells_measured":2},{"symbol":"AAPL","dollars":-24.20,"sells_measured":2},{"symbol":"AMD","dollars":-10.00,"sells_measured":1}],
       "excluded":[]},
     "execution":{"dollars":-12.5,"buy_dollars":-8.0,"sell_dollars":-4.5,"fills_measured":14,"fills_total":15,
       "buy_percentile":0.42,"sell_percentile":0.58,"in_worst_tercile":false},
     "recoverable":{"dollars":6.0,"exit_gap":0.0,"fees":6.0,"execution":0.0,"components":["fees"]},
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

    /// Timing over the whole record: two costly habits (the second has more
    /// trades than are shown), a third that is not shown, how far trades went
    /// against the user, and 31 of 38 positions measured.
    public static let timing = #"""
    {"opening_entry_profile":{"horizons":[{"horizon":1,"n":28,"median":-0.006,"q1":-0.026,"q3":0.014,"straddles_zero":true},{"horizon":3,"n":27,"median":-0.011,"q1":-0.031,"q3":0.009,"straddles_zero":true},{"horizon":5,"n":26,"median":-0.008,"q1":-0.028,"q3":0.012,"straddles_zero":true},{"horizon":10,"n":25,"median":0.012,"q1":-0.008,"q3":0.032,"straddles_zero":true},{"horizon":20,"n":24,"median":0.041,"q1":0.021,"q3":0.061,"straddles_zero":false}],"excluded_beyond_window":2,"has_consistent_pattern":true},"add_on_profile":{"horizons":[]},"final_exit_profile":{"horizons":[{"horizon":1,"n":28,"median":-0.004,"q1":-0.022,"q3":0.014,"straddles_zero":true},{"horizon":3,"n":27,"median":-0.012,"q1":-0.03,"q3":0.006,"straddles_zero":true},{"horizon":5,"n":26,"median":-0.021,"q1":-0.039,"q3":-0.003,"straddles_zero":false},{"horizon":10,"n":25,"median":-0.03,"q1":-0.048,"q3":-0.012,"straddles_zero":false},{"horizon":20,"n":24,"median":-0.045,"q1":-0.063,"q3":-0.027,"straddles_zero":false}],"excluded_beyond_window":2,"has_consistent_pattern":true},"partial_exit_profile":{"horizons":[]},"excursions":{"winner_mae":-0.042,"winner_n":14,"loser_mae":-0.118,"loser_n":11,"median_capture":0.46,"capture_n":14,"same_day_excluded":3,"approximate_boundary":1},"setups":[{"setup":"breakout","n":6,"wins":4,"win_rate":0.667,"median_return":0.034,"median_mae":-0.031,"median_capture":0.52},{"setup":"pullback","n":7,"closed":6,"wins":3,"win_rate":0.5,"median_return":0.008,"median_mae":-0.044,"median_capture":0.41},{"setup":"extended_momentum","n":6,"closed":5,"wins":1,"win_rate":0.2,"median_return":-0.027,"median_mae":-0.068,"median_capture":0.18},{"setup":"oversold","n":5,"wins":3,"win_rate":0.6,"median_return":0.019,"median_mae":-0.052,"median_capture":0.47},{"setup":"trend_continuation","n":4,"wins":2,"win_rate":0.5,"median_return":0.011,"median_mae":-0.029,"median_capture":0.44},{"setup":"unclassified","n":5,"wins":2,"win_rate":0.4,"median_return":-0.004,"median_mae":-0.047,"median_capture":0.33}],"outcomes":{"giveback":4,"panic_exit":7,"early_entry":2,"chased":1,"premature_exit":3,"trend_exhaustion_exit":2,"efficient_stop":3},"leaks":[{"key":"giveback","n":4,"dollars":1840.5,"trades":[{"symbol":"NVDA","opened_on":"2026-02-03","closed_on":"2026-03-10","units":40,"entry_price":100.0,"exit_price":101.0,"realised_return":0.012,"mae":-0.03,"mfe":0.184,"after_exit_5d":0.021,"after_exit_20d":0.064,"dollars":612.4},{"symbol":"AMD","opened_on":"2026-04-14","closed_on":"2026-05-20","units":60,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.004,"mae":-0.03,"mfe":0.126,"after_exit_5d":0.01,"after_exit_20d":-0.022,"dollars":488.1},{"symbol":"TSLA","opened_on":"2026-06-02","closed_on":"2026-06-30","units":25,"entry_price":100.0,"exit_price":101.0,"realised_return":0.021,"mae":-0.03,"mfe":0.142,"after_exit_5d":-0.015,"after_exit_20d":0.038,"dollars":421.0},{"symbol":"AAPL","opened_on":"2026-08-11","closed_on":"2026-09-15","units":30,"entry_price":100.0,"exit_price":101.0,"realised_return":0.008,"mae":-0.03,"mfe":0.091,"after_exit_5d":0.004,"after_exit_20d":0.017,"dollars":319.0}]},{"key":"panic_exit","n":7,"dollars":960.2,"trades":[{"symbol":"PLTR","opened_on":"2026-01-12","closed_on":"2026-01-29","units":80,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.081,"mae":-0.03,"mfe":0.02,"after_exit_5d":0.064,"after_exit_20d":0.112,"dollars":214.3},{"symbol":"AMD","opened_on":"2026-03-02","closed_on":"2026-03-18","units":50,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.066,"mae":-0.03,"mfe":0.01,"after_exit_5d":0.052,"after_exit_20d":0.09,"dollars":198.7},{"symbol":"TSLA","opened_on":"2026-05-04","closed_on":"2026-05-22","units":20,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.094,"mae":-0.03,"mfe":0.03,"after_exit_5d":0.071,"after_exit_20d":0.084,"dollars":176.2},{"symbol":"SHOP","opened_on":"2026-07-07","closed_on":"2026-07-24","units":45,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.052,"mae":-0.03,"mfe":0.02,"after_exit_5d":0.048,"after_exit_20d":0.061,"dollars":142.0},{"symbol":"NVDA","opened_on":"2026-09-08","closed_on":"2026-09-25","units":15,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.047,"mae":-0.03,"mfe":0.04,"after_exit_5d":0.039,"after_exit_20d":0.075,"dollars":118.5},{"symbol":"MSFT","opened_on":"2026-10-05","closed_on":"2026-10-21","units":10,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.038,"mae":-0.03,"mfe":0.02,"after_exit_5d":0.031,"after_exit_20d":0.022,"dollars":62.1},{"symbol":"AAPL","opened_on":"2026-11-02","closed_on":"2026-11-13","units":12,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.029,"mae":-0.03,"mfe":0.01,"after_exit_5d":0.026,"after_exit_20d":0.019,"dollars":48.4}]},{"key":"early_entry","n":2,"dollars":420.0,"trades":[{"symbol":"NVDA","opened_on":"2026-04-01","closed_on":"2026-05-12","units":30,"entry_price":100.0,"exit_price":101.0,"realised_return":0.11,"mae":-0.03,"mfe":0.16,"after_exit_5d":0.01,"after_exit_20d":0.03,"dollars":220.0},{"symbol":"META","opened_on":"2026-07-14","closed_on":"2026-08-20","units":10,"entry_price":100.0,"exit_price":101.0,"realised_return":0.06,"mae":-0.03,"mfe":0.09,"after_exit_5d":0.0,"after_exit_20d":0.02,"dollars":200.0}]},{"key":"premature_exit","n":3,"dollars":610.0,"trades":[{"symbol":"NFLX","opened_on":"2026-05-31","closed_on":"2026-06-16","units":15.0,"entry_price":100.0,"exit_price":105.0,"realised_return":0.05,"mae":-0.05,"mfe":0.15,"after_exit_5d":0.09,"after_exit_20d":0.09,"dollars":203.33},{"symbol":"AMD","opened_on":"2026-05-04","closed_on":"2026-05-09","units":25.0,"entry_price":100.0,"exit_price":105.0,"realised_return":0.05,"mae":-0.07,"mfe":0.15,"after_exit_5d":0.09,"after_exit_20d":0.09,"dollars":203.33},{"symbol":"NFLX","opened_on":"2025-11-27","closed_on":"2025-12-08","units":25.0,"entry_price":100.0,"exit_price":105.0,"realised_return":0.05,"mae":-0.03,"mfe":0.15,"after_exit_5d":0.09,"after_exit_20d":0.09,"dollars":203.33}]},{"key":"chased","n":1,"dollars":95.0,"trades":[{"symbol":"SHOP","opened_on":"2026-02-14","closed_on":"2026-02-22","units":45.0,"entry_price":100.0,"exit_price":96.0,"realised_return":-0.04,"mae":-0.05,"mfe":0.03,"after_exit_5d":0.02,"after_exit_20d":0.02,"dollars":95.0}]}],"coverage":{"episodes_total":40,"episodes_analysed":33,"symbols_measured":10,"excluded":[["SPY","no_price_history"]],"unclassified_entries":5,"classified_entries":26,"unclassified_share":0.16,"window_start":"2025-03-04","window_end":"2026-12-09"},"episodes":[{"symbol":"META","opened_on":"2026-12-08","closed_on":null,"units":5.0,"entry_price":600.0,"exit_price":null,"realised_return":null,"mae":-0.021,"mfe":0.034,"after_exit_5d":null,"after_exit_20d":null,"after_exit_20d_from_entry":null,"outcome":null,"setup":"extended_momentum","same_day":false},{"symbol":"AMD","opened_on":"2026-12-01","closed_on":null,"units":20.0,"entry_price":140.0,"exit_price":null,"realised_return":null,"mae":-0.038,"mfe":0.012,"after_exit_5d":null,"after_exit_20d":null,"after_exit_20d_from_entry":null,"outcome":null,"setup":"pullback","same_day":false},{"symbol":"NVDA","opened_on":"2026-12-04","closed_on":"2026-12-04","units":10.0,"entry_price":100.0,"exit_price":98.0,"realised_return":-0.02,"mae":null,"mfe":null,"after_exit_5d":-0.01,"after_exit_20d":-0.01,"after_exit_20d_from_entry":-0.03,"outcome":null,"setup":"breakout","same_day":true},{"symbol":"AMD","opened_on":"2026-11-05","closed_on":"2026-11-15","units":15.0,"entry_price":100.0,"exit_price":93.5,"realised_return":-0.065,"mae":-0.09,"mfe":0.02,"after_exit_5d":0.085,"after_exit_20d":0.085,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":"pullback","same_day":false},{"symbol":"TSLA","opened_on":"2026-10-10","closed_on":"2026-10-27","units":20.0,"entry_price":100.0,"exit_price":95.0,"realised_return":-0.05,"mae":-0.05,"mfe":0.01,"after_exit_5d":-0.06,"after_exit_20d":-0.06,"after_exit_20d_from_entry":-0.11,"outcome":"efficient_stop","setup":"extended_momentum","same_day":false},{"symbol":"AAPL","opened_on":"2026-10-08","closed_on":"2026-10-08","units":25.0,"entry_price":100.0,"exit_price":101.0,"realised_return":0.01,"mae":null,"mfe":null,"after_exit_5d":-0.01,"after_exit_20d":-0.01,"after_exit_20d_from_entry":0.0,"outcome":null,"setup":"oversold","same_day":true},{"symbol":"PLTR","opened_on":"2026-09-19","closed_on":"2026-09-19","units":30.0,"entry_price":100.0,"exit_price":102.0,"realised_return":0.02,"mae":null,"mfe":null,"after_exit_5d":-0.01,"after_exit_20d":-0.01,"after_exit_20d_from_entry":null,"outcome":null,"setup":"trend_continuation","same_day":true},{"symbol":"SHOP","opened_on":"2026-08-18","closed_on":"2026-08-31","units":35.0,"entry_price":100.0,"exit_price":93.5,"realised_return":-0.065,"mae":-0.1,"mfe":0.02,"after_exit_5d":0.085,"after_exit_20d":0.085,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":null,"same_day":false},{"symbol":"MSFT","opened_on":"2026-07-23","closed_on":"2026-08-12","units":40.0,"entry_price":100.0,"exit_price":93.0,"realised_return":-0.07,"mae":-0.08,"mfe":0.02,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":"breakout","same_day":false},{"symbol":"META","opened_on":"2026-06-27","closed_on":"2026-07-24","units":45.0,"entry_price":100.0,"exit_price":100.0,"realised_return":0.0,"mae":-0.03,"mfe":0.07,"after_exit_5d":-0.03,"after_exit_20d":-0.03,"after_exit_20d_from_entry":-0.03,"outcome":null,"setup":"pullback","same_day":false},{"symbol":"GOOGL","opened_on":"2026-06-26","closed_on":"2026-07-05","units":10.0,"entry_price":100.0,"exit_price":102.0,"realised_return":0.02,"mae":-0.04,"mfe":0.15,"after_exit_5d":0.01,"after_exit_20d":0.01,"after_exit_20d_from_entry":0.03,"outcome":"giveback","setup":"extended_momentum","same_day":false},{"symbol":"NFLX","opened_on":"2026-05-31","closed_on":"2026-06-16","units":15.0,"entry_price":100.0,"exit_price":105.0,"realised_return":0.05,"mae":-0.05,"mfe":0.15,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.14,"outcome":"premature_exit","setup":"oversold","same_day":false},{"symbol":"NVDA","opened_on":"2026-05-05","closed_on":"2026-05-28","units":20.0,"entry_price":100.0,"exit_price":93.0,"realised_return":-0.07,"mae":-0.09,"mfe":0.02,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":"trend_continuation","same_day":false},{"symbol":"AMD","opened_on":"2026-05-04","closed_on":"2026-05-09","units":25.0,"entry_price":100.0,"exit_price":105.0,"realised_return":0.05,"mae":-0.07,"mfe":0.15,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.14,"outcome":"premature_exit","setup":null,"same_day":false},{"symbol":"TSLA","opened_on":"2026-04-08","closed_on":"2026-04-20","units":30.0,"entry_price":100.0,"exit_price":100.0,"realised_return":0.0,"mae":-0.02,"mfe":0.04,"after_exit_5d":0.02,"after_exit_20d":0.02,"after_exit_20d_from_entry":0.02,"outcome":null,"setup":"breakout","same_day":false},{"symbol":"AAPL","opened_on":"2026-03-13","closed_on":"2026-04-01","units":35.0,"entry_price":100.0,"exit_price":101.0,"realised_return":0.01,"mae":-0.03,"mfe":0.05,"after_exit_5d":0.02,"after_exit_20d":0.02,"after_exit_20d_from_entry":0.03,"outcome":null,"setup":"pullback","same_day":false},{"symbol":"PLTR","opened_on":"2026-02-15","closed_on":"2026-03-13","units":40.0,"entry_price":100.0,"exit_price":95.0,"realised_return":-0.05,"mae":-0.05,"mfe":0.01,"after_exit_5d":-0.06,"after_exit_20d":-0.06,"after_exit_20d_from_entry":-0.11,"outcome":"efficient_stop","setup":"extended_momentum","same_day":false},{"symbol":"SHOP","opened_on":"2026-02-14","closed_on":"2026-02-22","units":45.0,"entry_price":100.0,"exit_price":96.0,"realised_return":-0.04,"mae":-0.05,"mfe":0.03,"after_exit_5d":0.02,"after_exit_20d":0.02,"after_exit_20d_from_entry":-0.02,"outcome":"chased","setup":"oversold","same_day":false},{"symbol":"MSFT","opened_on":"2026-01-19","closed_on":"2026-02-03","units":10.0,"entry_price":100.0,"exit_price":99.0,"realised_return":-0.01,"mae":-0.06,"mfe":0.04,"after_exit_5d":0.0,"after_exit_20d":0.0,"after_exit_20d_from_entry":-0.01,"outcome":null,"setup":"trend_continuation","same_day":false},{"symbol":"META","opened_on":"2025-12-24","closed_on":"2026-01-15","units":15.0,"entry_price":100.0,"exit_price":100.0,"realised_return":0.0,"mae":-0.07,"mfe":0.05,"after_exit_5d":0.0,"after_exit_20d":0.0,"after_exit_20d_from_entry":0.0,"outcome":null,"setup":null,"same_day":false},{"symbol":"GOOGL","opened_on":"2025-12-23","closed_on":"2025-12-27","units":20.0,"entry_price":100.0,"exit_price":93.0,"realised_return":-0.07,"mae":-0.08,"mfe":0.02,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":"breakout","same_day":false},{"symbol":"NFLX","opened_on":"2025-11-27","closed_on":"2025-12-08","units":25.0,"entry_price":100.0,"exit_price":105.0,"realised_return":0.05,"mae":-0.03,"mfe":0.15,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.14,"outcome":"premature_exit","setup":"pullback","same_day":false},{"symbol":"NVDA","opened_on":"2025-11-01","closed_on":"2025-11-19","units":30.0,"entry_price":100.0,"exit_price":98.0,"realised_return":-0.02,"mae":-0.04,"mfe":0.04,"after_exit_5d":0.05,"after_exit_20d":0.05,"after_exit_20d_from_entry":0.03,"outcome":null,"setup":"extended_momentum","same_day":false},{"symbol":"AMD","opened_on":"2025-10-06","closed_on":"2025-10-31","units":35.0,"entry_price":100.0,"exit_price":110.0,"realised_return":0.1,"mae":-0.05,"mfe":0.13,"after_exit_5d":-0.08,"after_exit_20d":-0.08,"after_exit_20d_from_entry":0.02,"outcome":"trend_exhaustion_exit","setup":"oversold","same_day":false},{"symbol":"TSLA","opened_on":"2025-10-05","closed_on":"2025-10-12","units":40.0,"entry_price":100.0,"exit_price":109.0,"realised_return":0.09,"mae":-0.06,"mfe":0.14,"after_exit_5d":0.03,"after_exit_20d":0.03,"after_exit_20d_from_entry":0.12,"outcome":"early_entry","setup":"trend_continuation","same_day":false},{"symbol":"AAPL","opened_on":"2025-09-09","closed_on":"2025-09-23","units":45.0,"entry_price":100.0,"exit_price":102.0,"realised_return":0.02,"mae":-0.07,"mfe":0.15,"after_exit_5d":0.01,"after_exit_20d":0.01,"after_exit_20d_from_entry":0.03,"outcome":"giveback","setup":null,"same_day":false},{"symbol":"PLTR","opened_on":"2025-08-14","closed_on":"2025-09-04","units":10.0,"entry_price":100.0,"exit_price":110.0,"realised_return":0.1,"mae":-0.02,"mfe":0.13,"after_exit_5d":-0.08,"after_exit_20d":-0.08,"after_exit_20d_from_entry":0.02,"outcome":"trend_exhaustion_exit","setup":"breakout","same_day":false},{"symbol":"SHOP","opened_on":"2025-08-13","closed_on":"2025-08-16","units":15.0,"entry_price":100.0,"exit_price":102.0,"realised_return":0.02,"mae":-0.03,"mfe":0.12,"after_exit_5d":0.01,"after_exit_20d":0.01,"after_exit_20d_from_entry":0.03,"outcome":"giveback","setup":"pullback","same_day":false},{"symbol":"MSFT","opened_on":"2025-07-18","closed_on":"2025-07-28","units":20.0,"entry_price":100.0,"exit_price":102.0,"realised_return":0.02,"mae":-0.04,"mfe":0.13,"after_exit_5d":0.01,"after_exit_20d":0.01,"after_exit_20d_from_entry":0.03,"outcome":"giveback","setup":"extended_momentum","same_day":false},{"symbol":"META","opened_on":"2025-06-22","closed_on":"2025-07-09","units":25.0,"entry_price":100.0,"exit_price":95.0,"realised_return":-0.05,"mae":-0.05,"mfe":0.01,"after_exit_5d":-0.06,"after_exit_20d":-0.06,"after_exit_20d_from_entry":-0.11,"outcome":"efficient_stop","setup":"oversold","same_day":false},{"symbol":"GOOGL","opened_on":"2025-05-27","closed_on":"2025-06-20","units":30.0,"entry_price":100.0,"exit_price":109.0,"realised_return":0.09,"mae":-0.06,"mfe":0.14,"after_exit_5d":0.03,"after_exit_20d":0.03,"after_exit_20d_from_entry":0.12,"outcome":"early_entry","setup":"trend_continuation","same_day":false},{"symbol":"NFLX","opened_on":"2025-05-26","closed_on":"2025-06-01","units":35.0,"entry_price":100.0,"exit_price":93.5,"realised_return":-0.065,"mae":-0.1,"mfe":0.02,"after_exit_5d":0.085,"after_exit_20d":0.085,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":null,"same_day":false},{"symbol":"NVDA","opened_on":"2025-04-30","closed_on":"2025-05-13","units":40.0,"entry_price":100.0,"exit_price":93.0,"realised_return":-0.07,"mae":-0.08,"mfe":0.02,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":"breakout","same_day":false}],"episodes_count":33,"episodes_open":2}
    """#

    /// A record with closed positions, none of which could be measured.
    /// `-demoTimingNoPattern` (I3): every horizon's middle half straddles zero.
    public static let timingNoPattern = #"""
    {"opening_entry_profile":{"horizons":[{"horizon":1,"n":28,"median":-0.003,"q1":-0.033,"q3":0.027,"straddles_zero":true},{"horizon":3,"n":27,"median":0.002,"q1":-0.028,"q3":0.032,"straddles_zero":true},{"horizon":5,"n":26,"median":0.004,"q1":-0.026,"q3":0.034,"straddles_zero":true},{"horizon":10,"n":25,"median":-0.002,"q1":-0.032,"q3":0.028,"straddles_zero":true},{"horizon":20,"n":24,"median":0.006,"q1":-0.024,"q3":0.036,"straddles_zero":true}],"excluded_beyond_window":2,"has_consistent_pattern":false},"add_on_profile":{"horizons":[]},"final_exit_profile":{"horizons":[{"horizon":1,"n":28,"median":0.002,"q1":-0.028,"q3":0.032,"straddles_zero":true},{"horizon":3,"n":27,"median":-0.004,"q1":-0.034,"q3":0.026,"straddles_zero":true},{"horizon":5,"n":26,"median":0.003,"q1":-0.027,"q3":0.033,"straddles_zero":true},{"horizon":10,"n":25,"median":-0.006,"q1":-0.036,"q3":0.024,"straddles_zero":true},{"horizon":20,"n":24,"median":0.004,"q1":-0.026,"q3":0.034,"straddles_zero":true}],"excluded_beyond_window":2,"has_consistent_pattern":false},"partial_exit_profile":{"horizons":[]},"excursions":{"winner_mae":-0.042,"winner_n":14,"loser_mae":-0.118,"loser_n":11,"median_capture":0.46,"capture_n":14,"same_day_excluded":3,"approximate_boundary":1},"setups":[{"setup":"breakout","n":6,"wins":4,"win_rate":0.667,"median_return":0.034,"median_mae":-0.031,"median_capture":0.52},{"setup":"pullback","n":6,"wins":3,"win_rate":0.5,"median_return":0.008,"median_mae":-0.044,"median_capture":0.41},{"setup":"extended_momentum","n":5,"wins":1,"win_rate":0.2,"median_return":-0.027,"median_mae":-0.068,"median_capture":0.18},{"setup":"oversold","n":5,"wins":3,"win_rate":0.6,"median_return":0.019,"median_mae":-0.052,"median_capture":0.47},{"setup":"trend_continuation","n":4,"wins":2,"win_rate":0.5,"median_return":0.011,"median_mae":-0.029,"median_capture":0.44},{"setup":"unclassified","n":5,"wins":2,"win_rate":0.4,"median_return":-0.004,"median_mae":-0.047,"median_capture":0.33}],"outcomes":{"giveback":4,"panic_exit":7,"early_entry":2,"chased":1,"premature_exit":3,"trend_exhaustion_exit":2,"efficient_stop":3},"leaks":[{"key":"giveback","n":4,"dollars":1840.5,"trades":[{"symbol":"NVDA","opened_on":"2026-02-03","closed_on":"2026-03-10","units":40,"entry_price":100.0,"exit_price":101.0,"realised_return":0.012,"mae":-0.03,"mfe":0.184,"after_exit_5d":0.021,"after_exit_20d":0.064,"dollars":612.4},{"symbol":"AMD","opened_on":"2026-04-14","closed_on":"2026-05-20","units":60,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.004,"mae":-0.03,"mfe":0.126,"after_exit_5d":0.01,"after_exit_20d":-0.022,"dollars":488.1},{"symbol":"TSLA","opened_on":"2026-06-02","closed_on":"2026-06-30","units":25,"entry_price":100.0,"exit_price":101.0,"realised_return":0.021,"mae":-0.03,"mfe":0.142,"after_exit_5d":-0.015,"after_exit_20d":0.038,"dollars":421.0},{"symbol":"AAPL","opened_on":"2026-08-11","closed_on":"2026-09-15","units":30,"entry_price":100.0,"exit_price":101.0,"realised_return":0.008,"mae":-0.03,"mfe":0.091,"after_exit_5d":0.004,"after_exit_20d":0.017,"dollars":319.0}]},{"key":"panic_exit","n":7,"dollars":960.2,"trades":[{"symbol":"PLTR","opened_on":"2026-01-12","closed_on":"2026-01-29","units":80,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.081,"mae":-0.03,"mfe":0.02,"after_exit_5d":0.064,"after_exit_20d":0.112,"dollars":214.3},{"symbol":"AMD","opened_on":"2026-03-02","closed_on":"2026-03-18","units":50,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.066,"mae":-0.03,"mfe":0.01,"after_exit_5d":0.052,"after_exit_20d":0.09,"dollars":198.7},{"symbol":"TSLA","opened_on":"2026-05-04","closed_on":"2026-05-22","units":20,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.094,"mae":-0.03,"mfe":0.03,"after_exit_5d":0.071,"after_exit_20d":0.084,"dollars":176.2},{"symbol":"SHOP","opened_on":"2026-07-07","closed_on":"2026-07-24","units":45,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.052,"mae":-0.03,"mfe":0.02,"after_exit_5d":0.048,"after_exit_20d":0.061,"dollars":142.0},{"symbol":"NVDA","opened_on":"2026-09-08","closed_on":"2026-09-25","units":15,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.047,"mae":-0.03,"mfe":0.04,"after_exit_5d":0.039,"after_exit_20d":0.075,"dollars":118.5},{"symbol":"MSFT","opened_on":"2026-10-05","closed_on":"2026-10-21","units":10,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.038,"mae":-0.03,"mfe":0.02,"after_exit_5d":0.031,"after_exit_20d":0.022,"dollars":62.1},{"symbol":"AAPL","opened_on":"2026-11-02","closed_on":"2026-11-13","units":12,"entry_price":100.0,"exit_price":101.0,"realised_return":-0.029,"mae":-0.03,"mfe":0.01,"after_exit_5d":0.026,"after_exit_20d":0.019,"dollars":48.4}]},{"key":"early_entry","n":2,"dollars":420.0,"trades":[{"symbol":"NVDA","opened_on":"2026-04-01","closed_on":"2026-05-12","units":30,"entry_price":100.0,"exit_price":101.0,"realised_return":0.11,"mae":-0.03,"mfe":0.16,"after_exit_5d":0.01,"after_exit_20d":0.03,"dollars":220.0},{"symbol":"META","opened_on":"2026-07-14","closed_on":"2026-08-20","units":10,"entry_price":100.0,"exit_price":101.0,"realised_return":0.06,"mae":-0.03,"mfe":0.09,"after_exit_5d":0.0,"after_exit_20d":0.02,"dollars":200.0}]},{"key":"premature_exit","n":3,"dollars":610.0,"trades":[{"symbol":"NFLX","opened_on":"2026-05-31","closed_on":"2026-06-16","units":15.0,"entry_price":100.0,"exit_price":105.0,"realised_return":0.05,"mae":-0.05,"mfe":0.15,"after_exit_5d":0.09,"after_exit_20d":0.09,"dollars":203.33},{"symbol":"AMD","opened_on":"2026-05-04","closed_on":"2026-05-09","units":25.0,"entry_price":100.0,"exit_price":105.0,"realised_return":0.05,"mae":-0.07,"mfe":0.15,"after_exit_5d":0.09,"after_exit_20d":0.09,"dollars":203.33},{"symbol":"NFLX","opened_on":"2025-11-27","closed_on":"2025-12-08","units":25.0,"entry_price":100.0,"exit_price":105.0,"realised_return":0.05,"mae":-0.03,"mfe":0.15,"after_exit_5d":0.09,"after_exit_20d":0.09,"dollars":203.33}]},{"key":"chased","n":1,"dollars":95.0,"trades":[{"symbol":"SHOP","opened_on":"2026-02-14","closed_on":"2026-02-22","units":45.0,"entry_price":100.0,"exit_price":96.0,"realised_return":-0.04,"mae":-0.05,"mfe":0.03,"after_exit_5d":0.02,"after_exit_20d":0.02,"dollars":95.0}]}],"coverage":{"episodes_total":38,"episodes_analysed":31,"symbols_measured":10,"excluded":[["SPY","no_price_history"]],"unclassified_entries":5,"classified_entries":26,"unclassified_share":0.16,"window_start":"2025-03-04","window_end":"2026-12-09"},"episodes":[{"symbol":"NVDA","opened_on":"2026-12-04","closed_on":"2026-12-04","units":10.0,"entry_price":100.0,"exit_price":98.0,"realised_return":-0.02,"mae":null,"mfe":null,"after_exit_5d":-0.01,"after_exit_20d":-0.01,"after_exit_20d_from_entry":-0.03,"outcome":null,"setup":"breakout","same_day":true},{"symbol":"AMD","opened_on":"2026-11-05","closed_on":"2026-11-15","units":15.0,"entry_price":100.0,"exit_price":93.5,"realised_return":-0.065,"mae":-0.09,"mfe":0.02,"after_exit_5d":0.085,"after_exit_20d":0.085,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":"pullback","same_day":false},{"symbol":"TSLA","opened_on":"2026-10-10","closed_on":"2026-10-27","units":20.0,"entry_price":100.0,"exit_price":95.0,"realised_return":-0.05,"mae":-0.05,"mfe":0.01,"after_exit_5d":-0.06,"after_exit_20d":-0.06,"after_exit_20d_from_entry":-0.11,"outcome":"efficient_stop","setup":"extended_momentum","same_day":false},{"symbol":"AAPL","opened_on":"2026-10-08","closed_on":"2026-10-08","units":25.0,"entry_price":100.0,"exit_price":101.0,"realised_return":0.01,"mae":null,"mfe":null,"after_exit_5d":-0.01,"after_exit_20d":-0.01,"after_exit_20d_from_entry":0.0,"outcome":null,"setup":"oversold","same_day":true},{"symbol":"PLTR","opened_on":"2026-09-19","closed_on":"2026-09-19","units":30.0,"entry_price":100.0,"exit_price":102.0,"realised_return":0.02,"mae":null,"mfe":null,"after_exit_5d":-0.01,"after_exit_20d":-0.01,"after_exit_20d_from_entry":null,"outcome":null,"setup":"trend_continuation","same_day":true},{"symbol":"SHOP","opened_on":"2026-08-18","closed_on":"2026-08-31","units":35.0,"entry_price":100.0,"exit_price":93.5,"realised_return":-0.065,"mae":-0.1,"mfe":0.02,"after_exit_5d":0.085,"after_exit_20d":0.085,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":null,"same_day":false},{"symbol":"MSFT","opened_on":"2026-07-23","closed_on":"2026-08-12","units":40.0,"entry_price":100.0,"exit_price":93.0,"realised_return":-0.07,"mae":-0.08,"mfe":0.02,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":"breakout","same_day":false},{"symbol":"META","opened_on":"2026-06-27","closed_on":"2026-07-24","units":45.0,"entry_price":100.0,"exit_price":100.0,"realised_return":0.0,"mae":-0.03,"mfe":0.07,"after_exit_5d":-0.03,"after_exit_20d":-0.03,"after_exit_20d_from_entry":-0.03,"outcome":null,"setup":"pullback","same_day":false},{"symbol":"GOOGL","opened_on":"2026-06-26","closed_on":"2026-07-05","units":10.0,"entry_price":100.0,"exit_price":102.0,"realised_return":0.02,"mae":-0.04,"mfe":0.15,"after_exit_5d":0.01,"after_exit_20d":0.01,"after_exit_20d_from_entry":0.03,"outcome":"giveback","setup":"extended_momentum","same_day":false},{"symbol":"NFLX","opened_on":"2026-05-31","closed_on":"2026-06-16","units":15.0,"entry_price":100.0,"exit_price":105.0,"realised_return":0.05,"mae":-0.05,"mfe":0.15,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.14,"outcome":"premature_exit","setup":"oversold","same_day":false},{"symbol":"NVDA","opened_on":"2026-05-05","closed_on":"2026-05-28","units":20.0,"entry_price":100.0,"exit_price":93.0,"realised_return":-0.07,"mae":-0.09,"mfe":0.02,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":"trend_continuation","same_day":false},{"symbol":"AMD","opened_on":"2026-05-04","closed_on":"2026-05-09","units":25.0,"entry_price":100.0,"exit_price":105.0,"realised_return":0.05,"mae":-0.07,"mfe":0.15,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.14,"outcome":"premature_exit","setup":null,"same_day":false},{"symbol":"TSLA","opened_on":"2026-04-08","closed_on":"2026-04-20","units":30.0,"entry_price":100.0,"exit_price":100.0,"realised_return":0.0,"mae":-0.02,"mfe":0.04,"after_exit_5d":0.02,"after_exit_20d":0.02,"after_exit_20d_from_entry":0.02,"outcome":null,"setup":"breakout","same_day":false},{"symbol":"AAPL","opened_on":"2026-03-13","closed_on":"2026-04-01","units":35.0,"entry_price":100.0,"exit_price":101.0,"realised_return":0.01,"mae":-0.03,"mfe":0.05,"after_exit_5d":0.02,"after_exit_20d":0.02,"after_exit_20d_from_entry":0.03,"outcome":null,"setup":"pullback","same_day":false},{"symbol":"PLTR","opened_on":"2026-02-15","closed_on":"2026-03-13","units":40.0,"entry_price":100.0,"exit_price":95.0,"realised_return":-0.05,"mae":-0.05,"mfe":0.01,"after_exit_5d":-0.06,"after_exit_20d":-0.06,"after_exit_20d_from_entry":-0.11,"outcome":"efficient_stop","setup":"extended_momentum","same_day":false},{"symbol":"SHOP","opened_on":"2026-02-14","closed_on":"2026-02-22","units":45.0,"entry_price":100.0,"exit_price":96.0,"realised_return":-0.04,"mae":-0.05,"mfe":0.03,"after_exit_5d":0.02,"after_exit_20d":0.02,"after_exit_20d_from_entry":-0.02,"outcome":"chased","setup":"oversold","same_day":false},{"symbol":"MSFT","opened_on":"2026-01-19","closed_on":"2026-02-03","units":10.0,"entry_price":100.0,"exit_price":99.0,"realised_return":-0.01,"mae":-0.06,"mfe":0.04,"after_exit_5d":0.0,"after_exit_20d":0.0,"after_exit_20d_from_entry":-0.01,"outcome":null,"setup":"trend_continuation","same_day":false},{"symbol":"META","opened_on":"2025-12-24","closed_on":"2026-01-15","units":15.0,"entry_price":100.0,"exit_price":100.0,"realised_return":0.0,"mae":-0.07,"mfe":0.05,"after_exit_5d":0.0,"after_exit_20d":0.0,"after_exit_20d_from_entry":0.0,"outcome":null,"setup":null,"same_day":false},{"symbol":"GOOGL","opened_on":"2025-12-23","closed_on":"2025-12-27","units":20.0,"entry_price":100.0,"exit_price":93.0,"realised_return":-0.07,"mae":-0.08,"mfe":0.02,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":"breakout","same_day":false},{"symbol":"NFLX","opened_on":"2025-11-27","closed_on":"2025-12-08","units":25.0,"entry_price":100.0,"exit_price":105.0,"realised_return":0.05,"mae":-0.03,"mfe":0.15,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.14,"outcome":"premature_exit","setup":"pullback","same_day":false},{"symbol":"NVDA","opened_on":"2025-11-01","closed_on":"2025-11-19","units":30.0,"entry_price":100.0,"exit_price":98.0,"realised_return":-0.02,"mae":-0.04,"mfe":0.04,"after_exit_5d":0.05,"after_exit_20d":0.05,"after_exit_20d_from_entry":0.03,"outcome":null,"setup":"extended_momentum","same_day":false},{"symbol":"AMD","opened_on":"2025-10-06","closed_on":"2025-10-31","units":35.0,"entry_price":100.0,"exit_price":110.0,"realised_return":0.1,"mae":-0.05,"mfe":0.13,"after_exit_5d":-0.08,"after_exit_20d":-0.08,"after_exit_20d_from_entry":0.02,"outcome":"trend_exhaustion_exit","setup":"oversold","same_day":false},{"symbol":"TSLA","opened_on":"2025-10-05","closed_on":"2025-10-12","units":40.0,"entry_price":100.0,"exit_price":109.0,"realised_return":0.09,"mae":-0.06,"mfe":0.14,"after_exit_5d":0.03,"after_exit_20d":0.03,"after_exit_20d_from_entry":0.12,"outcome":"early_entry","setup":"trend_continuation","same_day":false},{"symbol":"AAPL","opened_on":"2025-09-09","closed_on":"2025-09-23","units":45.0,"entry_price":100.0,"exit_price":102.0,"realised_return":0.02,"mae":-0.07,"mfe":0.15,"after_exit_5d":0.01,"after_exit_20d":0.01,"after_exit_20d_from_entry":0.03,"outcome":"giveback","setup":null,"same_day":false},{"symbol":"PLTR","opened_on":"2025-08-14","closed_on":"2025-09-04","units":10.0,"entry_price":100.0,"exit_price":110.0,"realised_return":0.1,"mae":-0.02,"mfe":0.13,"after_exit_5d":-0.08,"after_exit_20d":-0.08,"after_exit_20d_from_entry":0.02,"outcome":"trend_exhaustion_exit","setup":"breakout","same_day":false},{"symbol":"SHOP","opened_on":"2025-08-13","closed_on":"2025-08-16","units":15.0,"entry_price":100.0,"exit_price":102.0,"realised_return":0.02,"mae":-0.03,"mfe":0.12,"after_exit_5d":0.01,"after_exit_20d":0.01,"after_exit_20d_from_entry":0.03,"outcome":"giveback","setup":"pullback","same_day":false},{"symbol":"MSFT","opened_on":"2025-07-18","closed_on":"2025-07-28","units":20.0,"entry_price":100.0,"exit_price":102.0,"realised_return":0.02,"mae":-0.04,"mfe":0.13,"after_exit_5d":0.01,"after_exit_20d":0.01,"after_exit_20d_from_entry":0.03,"outcome":"giveback","setup":"extended_momentum","same_day":false},{"symbol":"META","opened_on":"2025-06-22","closed_on":"2025-07-09","units":25.0,"entry_price":100.0,"exit_price":95.0,"realised_return":-0.05,"mae":-0.05,"mfe":0.01,"after_exit_5d":-0.06,"after_exit_20d":-0.06,"after_exit_20d_from_entry":-0.11,"outcome":"efficient_stop","setup":"oversold","same_day":false},{"symbol":"GOOGL","opened_on":"2025-05-27","closed_on":"2025-06-20","units":30.0,"entry_price":100.0,"exit_price":109.0,"realised_return":0.09,"mae":-0.06,"mfe":0.14,"after_exit_5d":0.03,"after_exit_20d":0.03,"after_exit_20d_from_entry":0.12,"outcome":"early_entry","setup":"trend_continuation","same_day":false},{"symbol":"NFLX","opened_on":"2025-05-26","closed_on":"2025-06-01","units":35.0,"entry_price":100.0,"exit_price":93.5,"realised_return":-0.065,"mae":-0.1,"mfe":0.02,"after_exit_5d":0.085,"after_exit_20d":0.085,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":null,"same_day":false},{"symbol":"NVDA","opened_on":"2025-04-30","closed_on":"2025-05-13","units":40.0,"entry_price":100.0,"exit_price":93.0,"realised_return":-0.07,"mae":-0.08,"mfe":0.02,"after_exit_5d":0.09,"after_exit_20d":0.09,"after_exit_20d_from_entry":0.02,"outcome":"panic_exit","setup":"breakout","same_day":false}],"episodes_count":31}
    """#

    public static let timingNone = #"""
    {"leaks":[],"setups":[],"outcomes":{},"excursions":{"winner_n":0,"loser_n":0},"coverage":{"episodes_total":6,"episodes_analysed":0,"symbols_measured":0,"excluded":[],"window_start":"2026-02-02","window_end":"2026-12-01"}}
    """#

    static func timingReply() -> (status: Int, body: String) {
        if arguments.contains("-demoTimingDown") { return (502, #"{"detail":"Couldn't read your trading history."}"#) }
        if arguments.contains("-demoTimingTooMany") {
            return (429, #"{"detail":"You've refreshed this a lot in the last hour. Try again shortly."}"#)
        }
        if arguments.contains("-demoTimingNone") { return (200, timingNone) }
        if arguments.contains("-demoTimingNoPattern") { return (200, timingNoPattern) }
        return (200, timing)
    }

    /// The answer for a `start_date`, as status and body. The year's figures
    /// for anything that starts more than six months back.
    static func reply(startDate: String?, today: Date = .now) -> (status: Int, body: String) {
        if arguments.contains("-demoTradingBrokerDown") {
            return (502, #"{"detail":"Couldn't read your trading history."}"#)
        }
        if arguments.contains("-demoTradingTooMany") { return (429, #"{"detail":"Too many requests."}"#) }
        let sample = sample(startDate: startDate, today: today)
        return (200, withCoverage(sample.record, coverage(sample.rows, startDate: startDate, today: today)))
    }

    /// `GET /api/snaptrade/trades` for a `start_date`: the rows behind the
    /// record's coverage, newest first.
    static func tradesReply(startDate: String?, today: Date = .now) -> (status: Int, body: String) {
        if arguments.contains("-demoTradingBrokerDown") {
            return (502, #"{"detail":"Couldn't read your trading history."}"#)
        }
        if arguments.contains("-demoTradingTooMany") { return (429, #"{"detail":"Too many requests."}"#) }
        let rows = sample(startDate: startDate, today: today).rows
        let listed = rows.enumerated().map { index, row in row.json(row: index) }.joined(separator: ",")
        let body = #"{"rows":[\#(listed)],"coverage":\#(coverage(rows, startDate: startDate, today: today))}"#
        return (200, body)
    }

    /// Which sample answers this launch: the record and the trade rows it rests on.
    static func sample(startDate: String?, today: Date) -> (record: String, rows: [DemoTradeRow]) {
        if arguments.contains("-demoTradingNone") { return (none, []) }
        if arguments.contains("-demoTradingOpen") { return (openOnly, openOnlyRows) }
        if arguments.contains("-demoTradingSalesOnly") { return (salesOnly, salesOnlyRows) }
        if arguments.contains("-demoTradingMixed") { return (mixed, mixedRows) }
        let cutoff = TradingRange.sixMonths.startDate(from: today)
        if let startDate, startDate < cutoff { return (year, yearRows) }
        return (recent, recentRows)
    }

    /// The record with its coverage block added.
    static func withCoverage(_ record: String, _ coverage: String) -> String {
        var body = record.trimmingCharacters(in: .whitespacesAndNewlines)
        body.removeLast()
        return body + #","coverage":"# + coverage + "}"
    }

    /// The coverage block for a set of rows, counted from them, so the two
    /// can never disagree.
    static func coverage(_ rows: [DemoTradeRow], startDate: String?, today: Date) -> String {
        let counted = rows.filter { $0.status == "counted" }.count
        let open = rows.filter { $0.status == "open" }.count
        var reasons: [String: Int] = [:]
        for row in rows where row.status == "left_out" { reasons[row.reason ?? "", default: 0] += 1 }
        let order = ["before_history", "no_price", "no_units", "no_date", "split_unreconciled", "transfer_no_basis",
                     "transferred_out", "exercised_or_assigned", "expired_no_record", "unknown_instrument"]
        let byReason = order.compactMap { reason in
            reasons[reason].map { #"{"reason":"\#(reason)","count":\#($0)}"# }
        }
        let partly = rows.filter { $0.partly }.count
        let options = rows.filter { $0.option != nil }.count
        let unread = arguments.contains("-demoTradingUnread")
            ? #"[{"account_id":"acct-2","name":"Roth IRA","institution_name":"Sample Brokerage"}]"#
            : "[]"
        let fetched = ISO8601DateFormatter().string(from: today.addingTimeInterval(-11 * 60))
        let end = TradingRange.isoDay(today)
        return #"{"trades_read":\#(rows.count),"counted":\#(counted),"still_open":\#(open),"left_out":\#(rows.count - counted - open),"left_out_by_reason":[\#(byReason.joined(separator: ","))],"partly_matched":\#(partly),"option_rows":\#(options),"other_rows":\#(rows.isEmpty ? 0 : 6),"accounts_read":1,"accounts_unread":\#(unread),"history_start":"2025-03-04","fetched_at":"\#(fetched)","range_start":\#(startDate.map { "\"\($0)\"" } ?? "null"),"range_end":"\#(end)"}"#
    }

    // MARK: The trade rows

    static func row(
        _ date: String, _ side: String, _ symbol: String, _ units: Double, _ price: Double?,
        _ status: String, reason: String? = nil, realised: Double? = nil, partly: Bool = false,
        option: DemoTradeRow.Option? = nil
    ) -> DemoTradeRow {
        DemoTradeRow(date: date, side: side, symbol: symbol, units: units, price: price, status: status,
                     reason: reason, realised: realised, partly: partly, option: option)
    }

    /// The year: the rows behind `year`, and they add up to it (R57): 48
    /// bought and 39 sold; 31 round trips from 31 counted sales and expiries
    /// closing 31 counted purchases (28 of shares, 3 options), 18 won and 13
    /// lost; realised -$1,284.00; 5 purchases still open; 3 sales of shares
    /// bought before the broker's history. Also left out: SMCI's 13 rows (its
    /// split doesn't reconcile), 5 purchases sent with no price, and a put
    /// closed by exercise with its purchase.
    static let yearRows: [DemoTradeRow] = {
        let aapl = DemoTradeRow.Option(ticker: "AAPL260116C00200000", kind: "CALL", strike: 200, expiry: "2026-01-16", underlying: "AAPL")
        let nvda = DemoTradeRow.Option(ticker: "NVDA260918C00150000", kind: "CALL", strike: 150, expiry: "2026-09-18", underlying: "NVDA")
        let amd = DemoTradeRow.Option(ticker: "AMD261016P00140000", kind: "PUT", strike: 140, expiry: "2026-10-16", underlying: "AMD")
        let tsla = DemoTradeRow.Option(ticker: "TSLA260619P00300000", kind: "PUT", strike: 300, expiry: "2026-06-19", underlying: "TSLA")
        var rows: [DemoTradeRow] = [
            row("2026-11-04", "sold", "GOOGL", 12, 176.4, "left_out", reason: "before_history"),
            row("2026-08-19", "sold", "GOOGL", 8, 168.1, "left_out", reason: "before_history"),
            row("2026-03-12", "sold", "META", 5, 512.0, "left_out", reason: "before_history"),
            row("2026-05-01", "bought", "TSLA260619P00300000", 1, 9.4, "left_out", reason: "exercised_or_assigned", option: tsla),
            row("2026-06-19", "exercised", "TSLA260619P00300000", 1, nil, "left_out", reason: "exercised_or_assigned", option: tsla),
            row("2026-12-09", "bought", "NVDA", 10, 141.2, "open"),
            row("2026-12-02", "bought", "AMD", 15, 128.6, "open"),
            row("2026-11-24", "bought", "MSFT", 4, 488.0, "open"),
            row("2026-11-18", "bought", "AAPL", 10, 231.9, "open"),
            row("2026-10-30", "bought", "PLTR", 40, 44.1, "open"),
            row("2026-01-07", "bought", "AAPL260116C00200000", 2, 3.1, "counted", option: aapl),
            row("2026-01-14", "sold", "AAPL260116C00200000", 2, 4.65, "counted", realised: 310.0, option: aapl),
            row("2026-08-03", "bought", "NVDA260918C00150000", 1, 5.2, "counted", option: nvda),
            row("2026-09-18", "expired", "NVDA260918C00150000", 1, nil, "counted", realised: -520.0, option: nvda),
            row("2026-09-21", "bought", "AMD261016P00140000", 2, 2.4, "counted", option: amd),
            row("2026-10-16", "expired", "AMD261016P00140000", 2, nil, "counted", realised: -480.0, option: amd),
        ]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let first = calendar.date(from: DateComponents(year: 2026, month: 1, day: 5))!
        func day(_ offset: Int) -> String { TradingRange.isoDay(calendar.date(byAdding: .day, value: offset, to: first)!, calendar: calendar) }
        // SMCI: 6 purchases and 7 sales, all left out for the split.
        for i in 0..<13 {
            rows.append(row(day(20 + i * 6), i < 6 ? "bought" : "sold", "SMCI", Double(10 + i),
                            i < 6 ? 800.0 - Double(i) * 10 : 80.0 + Double(i), "left_out", reason: "split_unreconciled"))
        }
        // Five purchases the broker sent with no price.
        for i in 0..<5 {
            rows.append(row(day(30 + i * 40), "bought", "KO", 2, nil, "left_out", reason: "no_price"))
        }
        // 28 purchases and 28 sales of shares, all counted: 17 won, 11 lost.
        // With the options' 1 win and 2 losses: 18 and 13, -$1,284.00 in all.
        let names = ["NVDA", "AMD", "TSLA", "AAPL", "MSFT", "PLTR"]
        var results: [Double] = (0..<28).map { i -> Double in
            let size = Double(40 + (i * 37) % 260)
            return i % 5 == 1 || i % 5 == 3 ? -size : size
        }
        let optionResults = 310.0 - 520.0 - 480.0
        let sharesSoFar = results.reduce(0, +)
        results[26] += -1284.0 - optionResults - sharesSoFar
        for i in 0..<28 {
            let symbol = names[i % names.count]
            let units = Double(5 + i % 10)
            let price = 60.0 + Double((i * 53) % 400)
            rows.append(row(day(i * 11), "bought", symbol, units, price, "counted"))
            rows.append(row(day(i * 11 + 4), "sold", symbol, units, price + results[i] / units,
                            "counted", realised: (results[i] * 100).rounded() / 100))
        }
        return rows.sorted { $0.date > $1.date }
    }()

    /// The recent stretch behind `recent`: 9 bought, 6 sold. Counted 10, still
    /// open 4, and MSFT's sale of shares bought before the broker's history.
    static let recentRows: [DemoTradeRow] = [
        row("2026-12-09", "bought", "NVDA", 10, 141.2, "open"),
        row("2026-12-08", "sold", "NVDA", 10, 139.8, "counted", realised: 182.0),
        row("2026-12-05", "bought", "NVDA", 10, 121.6, "counted"),
        row("2026-12-04", "sold", "MSFT", 4, 492.3, "left_out", reason: "before_history"),
        row("2026-12-03", "sold", "AAPL", 10, 233.1, "counted", realised: 142.3),
        row("2026-12-02", "bought", "AMD", 15, 128.6, "open"),
        row("2026-12-01", "bought", "AAPL", 10, 218.87, "counted"),
        row("2026-11-28", "sold", "AMD", 10, 126.0, "counted", realised: -240.0),
        row("2026-11-26", "bought", "AMD", 10, 150.0, "counted"),
        row("2026-11-25", "sold", "NVDA", 5, 131.0, "counted", realised: 310.0),
        row("2026-11-24", "bought", "MSFT", 4, 488.0, "open"),
        row("2026-11-21", "bought", "NVDA", 5, 69.0, "counted"),
        row("2026-11-20", "sold", "AMD", 6, 112.0, "counted", realised: -81.9),
        row("2026-11-19", "bought", "AMD", 6, 125.65, "counted"),
        row("2026-11-18", "bought", "AAPL", 10, 231.9, "open"),
    ]

    static let openOnlyRows: [DemoTradeRow] = [
        row("2026-12-08", "bought", "NVDA", 10, 141.2, "open"),
        row("2026-12-01", "bought", "AMD", 15, 128.6, "open"),
        row("2026-11-24", "bought", "NVDA", 5, 133.0, "open"),
    ]

    static let salesOnlyRows: [DemoTradeRow] = [
        row("2026-12-05", "sold", "AAPL", 10, 233.1, "left_out", reason: "before_history"),
        row("2026-11-28", "sold", "MSFT", 2, 492.3, "left_out", reason: "before_history"),
        row("2026-11-19", "sold", "AAPL", 5, 228.4, "left_out", reason: "before_history"),
    ]

    static let mixedRows: [DemoTradeRow] = [
        row("2026-12-08", "bought", "NVDA", 10, 141.2, "open"),
        row("2026-12-02", "sold", "META", 3, 590.0, "left_out", reason: "before_history"),
        row("2026-11-20", "bought", "AMD", 15, 128.6, "open"),
        row("2026-11-14", "sold", "META", 2, 571.5, "left_out", reason: "before_history"),
    ]
}

/// One sample trade row, written as `GET /api/snaptrade/trades` writes it.
struct DemoTradeRow: Sendable {
    struct Option: Sendable {
        let ticker: String, kind: String, strike: Double, expiry: String, underlying: String
    }

    let date: String, side: String, symbol: String, units: Double, price: Double?, status: String
    let reason: String?, realised: Double?, partly: Bool, option: Option?

    func json(row: Int) -> String {
        func text(_ value: String?) -> String { value.map { "\"\($0)\"" } ?? "null" }
        func number(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "null" }
        let optionJSON = option.map {
            #"{"ticker":"\#($0.ticker)","kind":"\#($0.kind)","strike":\#($0.strike),"expiry":"\#($0.expiry)","underlying":"\#($0.underlying)","is_mini":false}"#
        } ?? "null"
        let matched = status == "counted" ? (partly ? units / 2 : units) : 0
        return #"{"row":\#(row),"activity_id":null,"date":"\#(date)","account_id":"acct-1","instrument":"\#(symbol)","symbol":\#(text(option?.underlying ?? symbol)),"option":\#(optionJSON),"side":"\#(side)","units":\#(units),"price":\#(number(price)),"fee":0.0,"status":"\#(status)","reason":\#(text(reason)),"units_matched":\#(matched),"realised":\#(number(realised))}"#
    }
}
#endif
