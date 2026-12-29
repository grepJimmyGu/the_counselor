# Research agent: the paper test

**Run 2026-12-27, 7:02pm to 7:10pm PST, by the planning session, on Jimmy's
word ("Run the paper test").** Nothing was built. This is the test proposed
in `RESEARCH_AGENT_PLAN.md` §9b: five real questions, a chatbot's answer
beside a Livermore answer made by hand from what production returns today.

## The result in five lines

1. **The chatbot was better than the plan assumed.** With web search it gave
   dated, sourced, careful answers. Of 70 figures in its five answers, I
   could check 22 against Livermore's production data: 20 matched, 1 agreed
   by arithmetic, 1 differed for a likely reason, **none was wrong.**
2. **"Check an answer" did not land as the hook.** A check that says
   "confirmed" 20 times and "not in our sources" 48 times shows Livermore's
   gaps more than the chatbot's.
3. **What did land was not one of the four moments.** In four of five
   questions the filings turned up a fact that bears on the question and
   that the chatbot's answer did not contain. Example: Salesforce went from
   $2.9B net cash to $32.0B net debt in a year and bought back $27.3B of
   stock in one quarter.
4. **Two moments cannot be made today.** "It ran the numbers" has no route
   behind it (no "what happened after past cases" for a stock). "It keeps
   watching" has no alert on a filing figure.
5. **"It is about you" was not tested.** I cannot sign in to an account. It
   is still the strongest on paper: on the Apple question the chatbot ended
   by asking for exactly the three things Livermore already holds.

## How it was run

- **Chatbot side:** Claude with web search, one fresh run per question, told
  only to answer as a consumer chat assistant would. Not ChatGPT, not Gemini,
  and not a chatbot without search. Three to four searches each.
- **Livermore side:** production, 30 calls, no sign-in. Routes used:
  `/api/company/{s}/filings`, `/api/company/{s}/trend`,
  `/api/fundamental/metrics/{s}`, `/api/data/status/{s}`,
  `/api/market/sector-comparison/{s}`, and `/api/assets/NVDA/behavior`.
- **Not called, on purpose:** the company overview (can call the model twice
  and store a weak result for 90 days), the anonymous backtest (stores a
  session and can rewrite shared price rows), sentiment, Ask.
- **What the calls wrote:** at most one empty usage row for the shared
  anonymous id. No model was called. The valuation route calls the paid data
  provider once per call (8 calls).
- **Livermore's "answer" below is facts I picked by hand** from the
  responses. No engine chose them. A real brief would need a rule for which
  fact leads.

## Q1. Can Salesforce successfully monetize its AI products?

**Chatbot, in short:** probably at some scale, not yet shown in revenue.
Agentforce recurring revenue above $1.5B at 31 July 2026; the December
results dropped that figure and gave only a usage count; revenue +13% to
$11.6B, about 9% without the Informatica purchase; pricing changed three
times; stock down 35% to 40%.

**Livermore, from production (10-Q filed 2026-12-03, prices to 2026-12-24):**

| Fact | Value | A year earlier |
|---|---|---|
| Revenue, quarter to 2026-10-31 | $11.63B, +13.4% | $10.26B |
| Operating margin | 22.8% | 21.3% |
| R&D | $1.70B, +18.9% | $1.43B |
| Cash from operations | $1.63B, down 30% | $2.32B |
| Free cash flow | $1.47B, down 33% | $2.18B |
| Deferred revenue | $17.04B, +13.6% | $15.00B |
| Debt | $39.30B | $8.44B |
| Cash less debt | −$31.97B | +$2.88B |
| Buybacks, quarter to 2026-04-30 | $27.25B | $2.63B |
| Diluted shares | 0.82B, down 13.6% | 0.95B |
| Price | $156.67, −40.1% over 12 months | |
| Price against the S&P 500 fund, 12 months | 48.2 points behind | |

**Not in Livermore:** every AI figure. Agentforce revenue, usage counts,
deal counts, pricing, the share from the acquisition, guidance.

**Verdict:** the chatbot answered the question; Livermore could not. What
Livermore adds is the context the chatbot left out: earnings per share are
being lifted by a 13.6% smaller share count paid for with $31B of new debt,
while cash from operations fell 30%. That changes how a reader weighs
"revenue +13%".

## Q2. Is Costco stock expensive right now?

**Chatbot, in short:** yes. Trailing P/E about 48; forward 46 against a
five-year average of 43 and a ten-year average of 37; Walmart 40, BJ's 21;
the last two times it traded this high it fell 32% and 21%.

**Livermore, from production:**

| Fact | Costco | Walmart | BJ's | Target |
|---|---|---|---|---|
| P/E, trailing | 47.94 | 47.37 | 18.41 | 14.59 |
| Enterprise value ÷ EBITDA | 30.2 | 23.0 | 11.5 | 8.6 |
| Free cash flow ÷ market value | 2.0% | 1.3% | 4.4% | 5.8% |

Price $1,051.81 on 2026-12-24, +23.4% over 12 months, 6.6% above its
200-day average.

**Not in Livermore:** its own past valuation (no stored P/E history), any
forward figure, dividend yield (returned empty), and **the whole filings
page: the route returned "not found" for Costco**, saying it has no
quarterly revenue in the SEC's records. Costco is a US filer, so this is a
defect, not a coverage rule.

**Verdict:** the chatbot won outright. "Expensive against its own past"
needs a history Livermore does not keep.

## Q3. Is now a good time to buy Nvidia?

**Chatbot, in short:** nobody can say. Stock $141.83, 40% below its October
high; revenue $115.8B, +103%; fell on the chief executive's resignation and
return, a late filing that reported weak financial controls, and
investigations; 8 to 9 times expected earnings.

**Livermore, from production (10-Q filed 2026-12-09):**

| Fact | Value | Earlier |
|---|---|---|
| Revenue, quarter to 2026-10-25 | $115.84B, +103.2% | $57.01B |
| Cash from operations ÷ net income | 74 cents per dollar | 74 cents a year ago; 40 cents the quarter before |
| Days to collect from customers | 63.7, highest of 9 quarters | 53.3 a year ago |
| Debt | $32.37B | $8.47B two quarters earlier |
| Buybacks in the quarter | $22.12B | $12.46B |
| Days from quarter end to filing | 45 | 24 a year ago |
| Price against its 200-day average | 28.2% below | |
| Low of the last 90 sessions | $119.22 on 2026-12-15 | |
| P/E, trailing | 15.11 | |
| Daily swings, yearly rate | 54.9% over 1 year | 54.1% over 5 years |
| Largest fall in 5 years | 63.7% | |

**Not in Livermore:** the resignation, the investigations, the controls
finding, guidance, any forward figure, and **any count of what followed past
cases.** I looked for a route that answers "after earlier falls of this size,
what happened next" and there is none.

**Verdict:** a draw. The chatbot had the story. Livermore had two figures
that speak to the same worry and were not in the chatbot's answer: customers
are taking ten days longer to pay, and the company borrowed $24B.

## Q4. Should I sell some of my Apple shares?

**Chatbot, in short:** cannot say without your situation. Strong company at
a full price. Then: "tell me roughly what share of your portfolio Apple is,
whether it's in a taxable account, and your time horizon."

**Livermore, from production (10-K filed 2026-11-03):**

| Fact | Value | A year earlier |
|---|---|---|
| Revenue, quarter to 2026-09-26 | $114.48B, +11.7% | $102.47B |
| Gross margin | 47.9%, down 2.2 points in the quarter | 47.2% |
| Inventory | $14.5B, 22 days of cost of sales | 10 days |
| Buybacks and dividends | $28.2B | Free cash flow was $25.9B |
| P/E, trailing | 38.1 | |
| Price | $345.67, +26.7% over 12 months | |

**The personal half:** not tested. The record a signed-in user has (share of
the account, purchase dates and prices, how their past sales turned out) is
what the chatbot asked for. I could not read an account, so I do not know
how this reads with real figures.

**Verdict:** open. On public facts the two are level. The case for Livermore
rests on the half I could not run.

## Q5. I own Microsoft for its cloud growth. What should I watch for?

**Chatbot, in short:** six things. Azure growth against guidance (48% last
quarter); capacity; spending against cash flow; reliance on OpenAI ($10.0B
of revenue); bookings (down 12%); competition. Next results late January,
date not found.

**Livermore, from production (10-Q filed 2026-10-28):**

| Fact | Value | A year earlier |
|---|---|---|
| Revenue, quarter to 2026-09-30 | $92.28B, +18.8% | $77.67B |
| Capital spending | $39.37B, 42.7% of revenue | $19.39B, 25.0% |
| Free cash flow | $18.63B, down 27% | $25.66B |
| Deferred revenue | $66.87B, +13.4% | $58.99B |
| Gross margin | 67.8% | 69.0% |
| Last year's December-quarter filing | 2026-01-28 | |

**Not in Livermore:** Azure's growth rate or revenue, OpenAI's share,
bookings, capacity. And no way to be told when one of the figures above
crosses a line: alerts exist for price rules on saved strategies, not for
filing figures.

**Verdict:** the chatbot's list was better. Livermore could have turned it
into dated thresholds, but cannot yet watch them.

## The check, figure by figure

Every figure in the five chatbot answers, against production.

| Question | Figures | Confirmed | Differs | Wrong | Not in Livermore |
|---|---|---|---|---|---|
| Salesforce | 11 | 2 | 0 | 0 | 9 |
| Costco | 17 | 2 | 0 | 0 | 15 |
| Nvidia | 17 | 9 | 0 | 0 | 8 |
| Apple | 13 | 6 | 0 | 0 | 7 |
| Microsoft | 12 | 2 | 1 | 0 | 9 |
| **All** | **70** | **21** | **1** | **0** | **48** |

- Confirmed includes one that agrees by arithmetic only: OpenAI at "about
  11% of revenue" is $10.0B over Livermore's $92.28B, but the $10.0B is not
  in Livermore.
- The one that differs: Microsoft capital spending "about $45B" against
  $39.37B in the 10-Q's cash figure. The larger number probably includes
  leased equipment. Not established.
- Apple earnings per share "+13.5%": Livermore's rounded figures give 14.1%;
  net income +11.8% on 1.6% fewer shares gives 13.6%. Counted as confirmed.
- The counting is mine and by hand. Each row was one stated number or date.

## What this changes in the plan

1. **Do not lead with "Check an answer".** Against a chatbot with search it
   mostly confirms. It may still work against a chatbot without search; that
   was not tested.
2. **Lead with the filings finding.** It is the one thing that worked in
   four of five questions, and the route behind it is already on `main`,
   writes nothing and answered in under 0.7 s. What is missing is a rule
   that picks the most unusual fact for the question asked.
3. **Earnings releases are needed to keep up, not to get ahead.** The
   chatbot opened Salesforce's release itself. Without it Livermore cannot
   answer a thesis question at all.
4. **Three things have to exist before their moments can:** a stored
   valuation history (Q2), a "what followed past cases" route for one stock
   (Q3), an alert on a filing figure (Q5).
5. **Run Q4 with a real account before deciding anything about grants.** It
   needs Jimmy signed in, or a demo account with a made-up record.

## Defects met on the way

Found while reading production. None fixed; none sent to the builder.

| Defect | Seen |
|---|---|
| Filings page returns "not found" for Costco | `GET /api/company/COST/filings`, 404 |
| A price bar dated 2026-12-25, a market holiday, equal to the 24th | AAPL and MSFT; CRM, COST and NVDA end on the 24th |
| Salesforce's quarter to 2026-01-31 is labelled "Q4 FY2025"; it is FY2026 | `/api/company/CRM/filings` |
| The valuation route carries no date, and no dividend yield | `as_of_date` and `dividend_yield` empty for all eight stocks |
| "Sector comparison" compares the stock with the S&P 500, not its sector | `sector_name` equals the symbol |
| Nvidia finding titled "Gross margin widened" over a quarter where it fell 0.2 points | The title follows the yearly change |

## Not done

- Other chatbots, and a chatbot without search.
- The personal question with a real account.
- Any reading of what a retail user makes of either answer. The verdicts
  above are the planner's.
