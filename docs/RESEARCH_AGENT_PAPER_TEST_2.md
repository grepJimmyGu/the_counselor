# Research agent: second paper test (indicators and a trading rule)

**Run 2026-12-27, 8:39pm to 8:50pm PST, by the planning session, on Jimmy's
word ("跑第二次测试").** Nothing was built. The first test is in
`RESEARCH_AGENT_PAPER_TEST.md`.

Jimmy's three sources of an "aha", given that evening: filings data; recent
trend and technical-indicator signals, finding the outlier; and a paper
trading test where a user runs a simple rule and sees whether it made money.
The first was covered by test one. This test covers the other two, on one
stock, Nvidia, as "find, then verify".

## The result in five lines

1. **The trading rule is the clearest "aha" so far.** Asked whether holding
   Nvidia only above its 200-day average beat holding it since 2016, the
   chatbot said "probably about the same, or somewhat less" and that it could
   not give a figure. Livermore answered in 4.4 seconds: $10,000 became
   $2.34M under the rule against $1.80M held, with a largest fall of 41.8%
   against 66.3%.
2. **Indicators: a partial win.** The chatbot described the same picture from
   web pages (RSI near 48, 25 to 30% below the 200-day average, "rare for
   Nvidia"). Livermore could say how rare, and one thing the chatbot could
   not: after past days like it, Nvidia did no better than on a typical day.
3. **A naive outlier scan would mislead.** Ranked by percentile alone, the
   top two "outliers" were noise: an indicator that sits at its maximum one
   day in six, and low volume on a half-day session. The chatbot spotted the
   half-day itself.
4. **A defect that blocks the indicator idea:** the indicator route computes
   on prices that are not adjusted for share splits. Nvidia's series drops
   from 1,208.88 on 2024-06-07 to 121.79 on 2024-06-10. Every indicator
   is wrong for its look-back window after a split.
5. **"Find, then verify" worked by hand.** No layer does the scan, the
   rarity count or the hand-off to a rule today.

## How it was run

- **Chatbot side:** Claude with web search, one fresh run per question.
- **Livermore side, production, no sign-in:**
  - `GET /api/signal-primitives/{id}/preview?symbol=NVDA&days=2000` for 23
    indicators computed from stored prices, plus the close and the 200-day
    average (25 calls). I left out the 8 indicators that call the data
    provider on every request and the 9 fundamental and sentiment ones.
  - `POST /api/anonymous/backtest/run`, once.
  - `GET /api/data/status/{symbol}` before and after.
- **What the calls wrote:** the indicator calls wrote nothing (bar count
  unchanged at 6,829). The backtest stored one result
  (`9a46f1bc-0cb4-461f-8d24-c1f5d0b14182`), one anonymous session row with
  this machine's address, and refreshed the fetch time on NVDA and SPY. No
  model was called.
- **By hand:** the split adjustment, the percentiles, the count of past
  cases and what followed them. An engine would have to do each of these.

## Part 1. Find: what is unusual about Nvidia's indicators

**Chatbot, in short:** an oversold bounce inside a deep downtrend. RSI 48 to
54, up from about 35; MACD negative but turning; 25 to 30% below the 200-day
average, "which is rare for Nvidia"; daily range about 6% of the price; thin
volume on the bounce, and December 24 was a shortened session. It noted that
one source's figures looked intraday and disagreed with the others.

**Livermore, from production, prices to 2026-12-24.** Each figure is ranked
against Nvidia's own history since July 2021 (about 1,300 sessions), with the
look-back window after each split removed by hand.

| Indicator | Now | Where that sits in its own history | Earlier runs like it |
|---|---|---|---|
| Distance from the 200-day average | 28.4% below | Lower on 8% of days | 2 (May 2022, April 2025) |
| Distance from the 52-week low | 19.0% above | Closer on 9% of days | 3 |
| 12-and-26-day trend gap (PPO) | −5.3 | Lower on 8% of days | 5 |
| Daily range, 14-day (NATR) | 6.1% of price | Higher on 16% of days | 11 |
| 21-day swings, yearly rate | 69.5% | Higher on 15% of days | 11 |
| RSI, 14-day | 47.4 | Middle | Not unusual |
| Money flow, CCI, CMO, Williams %R | Middle | Middle | Not unusual |

Nothing short-term is extreme today. The extreme was nine days earlier:

| On 2026-12-15 | Value | Where that sat |
|---|---|---|
| Distance from the 200-day average | 40.3% below | Lower on 0.7% of days |
| 12-and-26-day trend gap (PPO) | −10.4 | Lower on 0.2% of days |
| Distance from the 63-day average price | 30.4% below | Lower on 0.2% of days |
| RSI, 14-day | 29.4 | Lower on 4% of days |
| 21-day swings, yearly rate | 134% | Higher on 1% of days |

The deepest reading in the window was 42.7% below the 200-day average, on
2022-10-14.

**The two false outliers a percentile ranking put first:**

- Stochastic RSI at its maximum of 1.0: "100th percentile", and it was there
  on 205 earlier days in 43 separate runs.
- Volume against its 20-day average at 0.43: "lowest 0.4%", with 4 earlier
  cases. The last was 2025-12-24. Both are half-day sessions.

**Verdict:** partial. The chatbot had the picture and the caution about thin
volume. Livermore adds the count behind "rare", and that the unusual day was
the 15th, not today.

## Part 2. Verify: what followed past cases

Days on which Nvidia closed at least 25% below its 200-day average, since
April 2022 (split-adjusted by hand from the route's closes):

| Run began | Close | 20 sessions later | 60 sessions later | 250 sessions later |
|---|---|---|---|---|
| 2022-05-09 | $16.95 | +11.7% | +13.4% | +72.0% |
| 2025-04-04 | $94.31 | +20.7% | +66.7% | +88.4% |
| 2026-11-18 | $150.96 | −8.7% | not yet | not yet |

Across all 117 such days, against every day in the window:

| | Such days | Any day |
|---|---|---|
| Median change 20 sessions later | +3.6% | +3.2% |
| Share of days higher 20 sessions later | 60% | 63% |
| Median change 60 sessions later | +10.4% | +12.1% |
| Share of days higher 60 sessions later | 65% | 72% |

**What it says:** two finished cases is too few to conclude anything, and on
the days themselves there was no edge over a typical Nvidia day. The honest
sentence is "this is rare, and so far it has not meant anything." A chatbot
cannot produce that sentence; the app cannot either, yet, because no route
counts past cases and the indicator route reaches back only 2,000 calendar
days.

## Part 3. The trading rule

**Question:** "If I had only held Nvidia while it was above its 200-day
moving average, and moved to cash whenever it closed below, starting in 2016,
would I have made more money than just holding it?"

**Chatbot:** "Probably about the same, or somewhat less. I couldn't find a
published test of this exact rule from 2016 to today, and I haven't run one
myself, so I can't give you a definite figure." It cited someone else's test
of a similar rule over 2018 to mid-2025 (about 2,900% against 2,700%, no
costs), explained where such a rule helps and hurts, said the ride would be
smoother, and pointed the user to two outside backtesting tools.

**Livermore, one run, 2016-01-04 to 2026-12-24, $10,000, 0.05% cost and
0.05% slippage per trade:**

| | The rule | Held throughout | S&P 500 fund |
|---|---|---|---|
| Ending value | $2,341,269 | $1,803,234 | $43,958 |
| Yearly rate | 64.6% | 60.7% | |
| Largest fall | 41.8% (to 2020-03-18) | 66.3% (to 2022-10-14) | 33.7% |
| Time holding the stock | 81% | 100% | |

- 17 trades. 8 gained, 9 lost. The median trade lost 1.4%.
- Two trades made the result: January 2016 to October 2018 (+670%) and
  January 2023 to January 2025 (+601%).
- The worst trade lost 7.1%. The rule has been in cash since 2026-11-04.
- By year, the rule's gap to holding: 2018 +21% against −31%; 2022 −33%
  against −50%; 2026 −4% against −24%. In 2019, 2020, 2021, 2023 and 2025 it
  trailed.

**What has to be said beside it:** more than half the trades lost; the edge
is three years of falls avoided; it is one stock that rose 180-fold, chosen
with hindsight; taxes are not counted. The app's robustness check exists for
this and was not run here.

**Verdict:** Livermore, clearly. The chatbot's guess at the direction was
wrong for this period, it said it could not compute, and it sent the user
elsewhere.

## What this changes in the plan

1. **Put "test a rule" early.** It is the one place where the difference
   needs no explaining: the chatbot says it cannot, Livermore shows the
   figure. The engine is on `main` and fast. What is missing is the way in
   (a rule a user can state in a sentence), honest framing beside the
   result, and the limit of one run for a visitor who is not signed in.
2. **The indicator scan needs three things first:** split-adjusted prices in
   the indicator route; a rarity measure that counts separate past runs, not
   a percentile; and a list of what to ignore (half-days, indicators that
   sit at their limits).
3. **"What followed past cases" is the link between finding and testing**,
   and it does not exist. Test one found the same gap.
4. **Order now proposed:** filings finding; test a rule; then the indicator
   scan with past cases, once the split defect is fixed. Earnings releases
   and the personal question as before. Nothing agreed.

## Defects met on the way

None fixed; none sent to the builder.

| Defect | Seen |
|---|---|
| Indicators are computed on prices not adjusted for splits | `/api/signal-primitives/sma/preview?symbol=NVDA&period=1`: 751.19 then 186.12 at 2021-07-20; 1,208.88 then 121.79 at 2024-06-10. I have not traced whether saved strategies, the screener or signal alerts read the same series |
| The route's `days` is described as trading days and counts calendar days | 2,000 returned 1,375 sessions |
| SPY also holds a bar dated 2026-12-25 | `/api/data/status/SPY`; waits for the clean-up script from #455 |

## Not done

- Other stocks. One stock that rose 180-fold flatters any trend rule.
- The robustness check on the rule.
- Paper trading forward from today: saved strategies and their alerts were
  not tested, and the alerts are off by default.
- Other chatbots. Any reading by a retail user; the verdicts are the
  planner's.
