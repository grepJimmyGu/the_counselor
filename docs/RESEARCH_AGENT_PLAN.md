# Research agent: packaged research for any model

**Status: proposed for discussion, 2026-12-14. Nothing is agreed or built.**

Jimmy, 2026-12-14: "I would like integrate a agentic research steps, that
actually integrate my existing resources accessible via app to help users
answer generic stock research objectives … 1. model-agnostic, users can use
any model or personal agent they have on phone to integrate and conduct
research, we offer a packaged agentic workflow and data. 2. user-friendly,
users with least agentic knowledge could use the agent and notice the
difference between agentic solution vs. just a common LLM language answer.
3. data safety, users don't need to share the personal finance data (if
needed, ask grant) when accessing agent."

## 1. The idea in one paragraph

Livermore owns the research method and the data; the user's model only talks.
A research objective ("is this business getting better or worse?") is a fixed
list of steps that Livermore's own code runs against its own data. The result
is a **brief**: dated facts with ids and sources, the tests that were run and
how they came out, and what is not known. Any model can turn a brief into
prose, and none of them chooses what to fetch or does the arithmetic. That is
the same rule Ask already follows (`services/ask`: "the model chooses nothing
to fetch"; every number in the reply must be in a cited item).

## 2. Three ways in, one engine

| Way in | Who it is for | What the user does | Model |
|---|---|---|---|
| **In Livermore** | No agent, no setup | Picks an objective and a stock, taps Run | Livermore's (the existing gateway) |
| **Share to any agent** | Has any assistant app | Runs the objective, taps Share, picks their assistant | Theirs; gets the brief as text |
| **Connector** | Has an assistant that takes connectors | Adds Livermore once, then asks in their own assistant | Theirs; calls Livermore's tools |

The first two need nothing from any assistant vendor, so they are the
model-agnostic floor. The connector is the full version.

## 3. What a phone assistant can connect to today (checked 2026-12-14)

- **A remote MCP server** is the one interface several assistants share.
  Claude's iOS and Android apps use connectors added on the web or desktop.
  ChatGPT accepts custom connectors by URL; reports differ on which plans
  have it and one says its mobile app does not run tools that take
  arguments. I found nothing confirming the Gemini consumer app.
- **Apple:** reports from 2025 betas say MCP is being built into App Intents.
  I found no confirmation that it has shipped.
- **Agent Skills** (a `SKILL.md` package) is an open standard many
  assistants read; it can carry the same objectives as instructions.

Sources are third-party posts and conflict; each must be re-checked against
the vendor's own pages before a slice depends on it. This is why the two
no-connector ways in exist.

## 4. What the brief contains

- **Facts:** id, value, unit, date, source, and the exact wording allowed.
- **Tests:** what was tested, the threshold, the result, the count behind it.
- **Steps run:** in order, with what each read ("8 quarters of filings").
- **Not known:** every gap, stated (no price history, filing not parsed).
- **Method:** how each figure is worked out, with its published source.
- No recommendation and no price prediction, as everywhere in Livermore.

**A check any model can use.** A tool takes a draft answer and the ids it
cites and returns whether every number in it is in those facts: the check
Ask applies today (`services/ask/check.py`). In Livermore a failing answer is
withheld. Through a connector Livermore cannot withhold another vendor's
answer; it can only offer the check and the stamp.

## 5. Example objectives, mapped to what exists

Public data only:

| # | Objective | Steps draw on |
|---|---|---|
| 1 | Is this business getting better or worse? | `/api/company/{symbol}/filings` (10-Q/10-K trends), `/api/fundamental/*` |
| 2 | Why did it move today, or this week? | `/api/today/moves`, news, sector flows (Ask's own retrieval) |
| 3 | Is it expensive against its own past and its peers? | `/api/fundamental/metrics`, competitor group, sector comparison |
| 4 | Where is the price in its trend, and where are the levels? | `/api/company/{symbol}/trend`, the Price tab's entry and exit test |
| 5 | What would break the story? | `/api/supply-chain/{symbol}/*`, `/api/sentiment/*`, filings risk changes |
| 6 | Compare two stocks | 1, 3 and 4 side by side |
| 7 | Find stocks that meet a description | `/api/search/parse`, `/api/screen/*`, signal primitives |
| 8 | Has this idea worked before? | `/api/backtest/run`, `/api/robustness/run` |
| 9 | What is the market doing, and where is money moving? | `/api/market/*`, `/api/today/sectors`, macro signals |
| 10 | What does a call or put on it cost, and where does it break even? | `/api/options/{symbol}/chain` |

With a grant:

| # | Objective | Needs |
|---|---|---|
| 11 | How would this stock sit with what I hold? | Holdings |
| 12 | What is my trading record telling me? | Trading record (`/api/snaptrade/behavior`, `/api/mirror/timing`) |
| 13 | Am I keeping to the prices I set? | Kept trades (`/api/trades`) |

Not every source is ready. Known today: P/E was null across the stored
universe until a backfill is run; a first view of a company not opened that
week takes 3 to 8 s; some GET routes write (`/api/data/daily`); sentiment
costs money on a first view. A tool wraps only a handler that is proven
read-only and fast, and each objective is built only on sources that pass.

## 6. Data safety

- **Default: nothing personal.** Objectives 1 to 10 never read an account.
- **A grant is asked for when a step needs it,** in Livermore's own app, per
  kind of data (holdings, trading record, kept trades), with an end date.
  It can be withdrawn at any time.
- **Two levels per grant:** shares only (percentages, no dollars, no account
  numbers) or full figures. Shares only is the default.
- **A log the user can read:** which assistant read what, and when.
- **Read-only.** No tool places, changes or cancels anything.
- **In Livermore, personal steps can run with nothing leaving Livermore.**
  Through a connector, what a tool returns goes to that assistant's vendor;
  the grant screen says so in plain words.

## 7. How a user with no agent knowledge sees the difference

- Objectives are cards with a plain question; no prompt to write.
- The run shows its steps as they happen ("Read 8 quarters of filings",
  "Compared 5 peers").
- Every number in the answer opens its fact: value, date, source.
- The answer ends with what was not known, and what was tested.
- A plain chatbot answer has none of the four.

## 8. Slices (proposed order)

| Slice | What | Depends on |
|---|---|---|
| J0 | Contracts: the brief's shape, three objectives' step lists, the tool list; checks in §9 | Nothing |
| J1 | The engine and three objectives (1, 2, 4), run in Livermore | J0; `ASK_ENABLED` and a model on the server |
| J2 | Share to any agent: the brief as text through the share sheet | J1 |
| J3 | Connector: public tools and objectives, sign-in, limits, the read log | J1; §3 re-checked |
| J4 | Grants and objectives 11 to 13 | J3; §9 answered |
| J5 | More objectives; the Skills package; Apple, if it ships | J3 |

## 9. Not known, to settle before the slice that needs it

- **Data licences.** Whether Livermore's price, fundamentals and news
  providers allow their data to be passed to a third party's model (J2, J3).
- **The broker link's terms.** Whether holdings and trades read through
  SnapTrade may be passed to an assistant vendor at the user's request (J4).
- **Cost.** A connector uses the user's model, so Livermore pays for data
  calls, not for the model. An assistant can call tools in a loop; limits
  per user and per day are needed. Whether the connector is a paid feature
  is Jimmy's decision.
- **Regulation.** Livermore gives no advice; an outside model may. What the
  tool descriptions and the grant screen must say needs a decision.
- **Which assistants really work on a phone** (§3), tested on real devices.

## 9a. A worked example that exposes a gap (2026-12-14)

Jimmy's test question: "Can Salesforce successfully monetize its AI
products". Checked against the code, not run on production (the company
routes store what they fetch; sentiment costs money on a first view).

What Livermore holds for it: quarterly revenue, margins, R&D, stock
compensation and deferred revenue from 10-Q/10-K facts
(`filing_financials.py`); product segments from the fundamentals provider
(`revenue_segment_service.py`); the business, risk-factor and MD&A sections
of filings (`filing_section_parser.py`); price trend, peers, news, sentiment.

What it does not hold: the figures the question turns on. Agentforce and
Data Cloud recurring revenue, paid deal counts and pricing changes are given
in earnings releases and calls, not in the facts Livermore reads. Remaining
performance obligation is not among the tags read either.

Consequences for the plan:
- A question of this kind is a **thesis question**. The engine cannot answer
  "can it"; it breaks the question into tests and says what is not known.
- Without the company's own disclosures the brief is honest but thin on the
  central point, and a chatbot with web search could look better. **Proposed
  addition to J0:** earnings releases (8-K exhibits, free from the SEC) as a
  source, quoted with their date, and remaining performance obligation added
  to the facts read.
- The strongest answer is the two together: Livermore's dated brief, and the
  user's model reasoning over it. That is the case for the connector.

## 9b. Where the "aha" comes from (2026-12-14, for discussion)

Jimmy: "the noticable 'aha' difference from asking Chatgpt/claude vs. asking
Livermore is valuable converting users; how do we have create the aha
experience?"

The planner's answer, which revises §7: sources, dates, visible steps and a
"not known" list build trust, but a user does not feel them. The aha comes
from an answer a chatbot cannot give at all, that the user can verify in
seconds. Four moments, in the order a user would meet them:

| Moment | What the user sees | Why a chatbot cannot | Built on |
|---|---|---|---|
| **Check an answer** | Pastes or shares any chatbot's answer; each number is marked confirmed, out of date (with the newer figure and its date), wrong, or not in Livermore's sources | It has no dated record to check itself against | `services/ask/check.py`, run the other way |
| **It ran the numbers** | A figure nobody could write from text: "after its last 12 results days the stock moved…", "212 past cases of this setup, 58% higher 60 days on" | It recalls; it does not compute over stored prices | Backtester, robustness, asset behaviour, signal primitives |
| **It is about you** | The answer applied to the user's own position and habits: share of the account, the price set, how their past sales of similar stocks turned out | It has no broker record | Holdings, Your trading (G, H, I), kept trades |
| **It keeps watching** | The answer names what would change it and comes back when one of those happens | It answers once and forgets | Kept trades and reminders, the portfolio monitor, signal subscriptions |

Rules that follow:
- **Lead with one finding, not a framework.** The first line is the most
  unusual fact the steps found (furthest from the stock's own history or
  from its peers), as Today leads with the most unusual move.
- **Say how much was checked.** "Checked 6 of 9 numbers; 3 are not in
  Livermore's sources." A check that hides its coverage is worse than none.
- **Personal moments run inside Livermore.** Nothing leaves, which is itself
  the point: "your chatbot cannot see this, and does not need to."

How they convert: *Check an answer* is the hook (thirty seconds, works with
any model, needs no account for public figures, can be shared). *It ran the
numbers* is the first session. *It is about you* is the reason to link a
broker and to pay. *It keeps watching* is the reason to come back.

**Proposed before anything is built:** a paper test. Five real questions;
for each, a chatbot's answer beside a Livermore answer built by hand from
production data, shown to Jimmy. If the four moments do not land on paper
they will not land in the app. It needs a handful of production reads that
store what they fetch, so it waits for Jimmy's go.

**Effect on the order in §8 if agreed:** the paper test first; then *Check
an answer* as the first thing built (the checker exists; it needs the
facts to check against, including earnings releases, §9a); the engine and
objectives after it.

**Paper test run 2026-12-27; see `RESEARCH_AGENT_PAPER_TEST.md`.** It
changes the order proposed above. The chatbot with web search had no wrong
figure in 70, so *Check an answer* is not the hook. What landed in four of
five questions was a fact from the filings that bears on the question and
that the chatbot left out. *It ran the numbers* and *It keeps watching* have
no route behind them today. *It is about you* was not tested (needs a
signed-in account). Proposed order now: the filings finding first; earnings
releases to keep level; then the three missing pieces (valuation history,
past-cases route, alert on a filing figure). Nothing agreed.

**Second paper test, 2026-12-27; see `RESEARCH_AGENT_PAPER_TEST_2.md`.**
Jimmy named three sources of the aha that evening: filings data; trend and
technical-indicator signals, finding the outlier; and a paper trading test of
a simple rule. On Nvidia, testing a rule was the clearest difference yet (the
chatbot said it could not compute; Livermore gave the figure in 4.4 s). The
indicator scan was a partial win and is blocked by a defect: the indicator
route is not adjusted for share splits. Proposed order now: filings finding;
test a rule; then the indicator scan with a count of past cases. Nothing
agreed.

## 9b-2. Jimmy's direction, 2026-12-27 (his words, in Chinese)

On the order proposed after the second test (filings finding; test a rule;
then the indicator scan): "我觉得计划没有问题" (the plan is fine).

On paper trading: "paper trading的一部分是我希望用户可以直接部署一个24/7的
trading bot去完成假定逻辑的trading，我看回测没有显示" (part of paper trading
is that a user can deploy a trading bot that runs around the clock and trades
an assumed rule; the backtest did not show this).

So "test a rule" has two halves: the backtest (looks back, exists) and a
**paper trading bot** (runs forward from today on the server, with made-up
money, no real order). The second test covered only the first half.

What exists on `main` that the bot would stand on (read 2026-12-27, not run):
- `jobs/signal_cron.py`, daily at 22:00 UTC: re-runs each saved strategy,
  stores its current signal, records a change, fills
  `strategy_live_performance` (return since the publish date) and sends an
  e-mail and an in-app banner. Community strategies already show the label
  "Live paper tracking" from it (`routes/strategy_storage.py`).
- `jobs/daily_position_jobs.py` and `jobs/intraday_jobs.py`: watch real
  positions a user holds against an exit ladder and notify. By an earlier
  decision they never simulate a sale.
- `signal_alerts_enabled` and `trade_monitor_enabled` default to off.
  Production values not known to the planner.

What does not exist: a paper account (cash, simulated fills, a trade log of
its own); a phone screen for it; a per-user limit on running bots. Whether
the forward tracking works on production has not been verified by anyone.

## 9b-3. Slices in the agreed order (written 2026-12-27; none handed to the builder)

Jimmy on when the bot decides: "收盘后判断" (after the close). So the bot
judges once per trading day on the finished daily bar, as the backtest does.

These replace J1 as the first things built. J2 to J5 (share, connector,
grants) keep their order after them.

| Slice | What the user gets | Stands on | Missing |
|---|---|---|---|
| K0 | Correct indicators across share splits | Sent to the builder 2026-12-27 as a defect | The fix |
| K1 | **The filings finding.** A company's brief opens with the one fact furthest from its own last nine quarters, with its date and filing | `/api/company/{s}/filings` (read-only, under 0.7 s) | A rule that ranks facts by how unusual they are; a place on the phone |
| K2 | **Test a rule.** A rule said in one sentence, run over history, shown beside holding the stock | The backtest engine (4.4 s for 11 years on one stock); the existing sentence-to-strategy parsers | The way in; the honest figures beside the result |
| K3 | **Paper trading bot.** The same rule deployed with made-up money, judged after each close, running on the server | The daily signal job (22:00 UTC), `strategy_live_performance`, signal e-mail and banner; production has the signal routes mounted, so the flag is on there | A paper account; the phone screen; a limit per user |
| K4 | **Indicator scan.** What is unusual about a stock's trend and signals, with how often it happened before and what followed | 93 indicators computed from stored prices | K0; a count of separate past runs; a past-cases route; a list of what to ignore |
| K5 | Earnings releases as a source; the personal question with a real account | SEC 8-K exhibits; holdings | Both |

**Corrected 2026-12-27 after reading the code (see
`agent-system/SLICE_K_BUILD_WATCH.md`):** the K3 row above overstates what
exists. The daily signal job does not track a strategy forward (it runs on
the stored end date) and its "return since publish" appears never to be
written. K3 therefore gets its own job and table. No push notification
exists; K3 notices are in-app at first. K2 uses a sentence with slots, not
free text, and no language model.

**K2, what must sit beside every result** (from the second paper test): the
same money held throughout; the largest fall of each; how many trades, how
many gained and lost, the median trade; how much of the result came from the
two best trades; that taxes are not counted; that it is one stock chosen
with hindsight. No sentence says or implies it will work again.

**K3, defaults the planner proposes (Jimmy has agreed only the timing):**
- One paper account per bot, starting at $10,000, which the user can change.
- Judged after the close. Fills follow the engine's own rule for the same
  strategy, so the bot and its backtest can be laid side by side. The builder
  states that rule; the planner has not traced it.
- The bot's page shows what it holds, every simulated trade with its date and
  price, its value against holding, and against what the backtest expected.
- A notice at each simulated trade.
- Paper positions are never shown among real holdings, and no real order is
  ever placed. This does not change the earlier decision that the monitors of
  real positions never simulate a sale.
- A limit on bots per user. The number, and whether it differs by plan, is
  Jimmy's.
- Before building: confirm on production, read-only, that the daily signal
  job runs and fills `strategy_live_performance`. Nobody has verified it.

**Words to settle before K2 or K3 ships:** "bot" and "can it make money" read
as a promise. Every screen says made-up money, past results, not advice.

## 9c. What four hedge funds publish, and what to borrow (2026-12-14)

Jimmy asked for a pass over the public GitHub organisations of Two Sigma,
Jane Street, Point72 and Man Group (71 + 446 + 57 + 61 repositories; names,
descriptions and the READMEs of the relevant ones were read).

**None publishes a research-agent harness.** What they publish is
infrastructure. The agent-related items are five:

| Repository | What it is | Use for Livermore |
|---|---|---|
| `janestreet/agent_skills` (MIT, 19k stars in six weeks) | One skill, `socratic-tutor`, as a `SKILL.md`: instructions any agent loads, or that a user pastes into any chatbot | **Borrow the pattern.** It is the model-agnostic package standard 1 asks for, and its README names the paste-into-a-chatbot route this plan calls "Share to any agent" |
| `janestreet/hardcaml_agents_docs` | Design guidelines written for coding agents | The idea: write the method down for the agent, as a document |
| `point72/litellm`, `man-group/litellm` (forks) | A gateway that calls many model vendors through one interface | Two funds standardise on one gateway. Livermore has its own (`llm_adapter.py`); compare before J1 rather than maintain vendor code by hand |
| `point72/csp-bot` with `chatom` (Apache-2.0) | One bot across Slack, Telegram, Discord and others, with optional agent and MCP extras | Later, for "it keeps watching" delivered to a chat app; push notifications come first |
| `point72/better-chatbot` (fork) | An open chatbot with MCP tools | A free client to test Livermore's connector against |

What `socratic-tutor` does that a Livermore skill should copy: a
description that says when to use it *and when not to*; a guard that confirms
intent before starting; strict rules stated as rules; commands the user can
type at any time; and a "save state" block the user can paste into a new
session, which carries state between sessions on any model with no server.

**Ideas for the engine, not dependencies:**
- `point72/ccflow`: workflows as typed, named configurations with a
  registry. The same shape as "an objective is a packaged step list".
- `twosigma/memento`: every derived value keeps which function and inputs
  produced it. The same shape as a brief's facts.
- Jane Street's expect tests (`ppx_expect`): the expected output sits in the
  test and a diff is the failure. The shape for testing a brief per objective
  against a stored one.

**Outside agent tooling:**
- `man-group/PyBloqs` (LGPL-2.1): static reports as HTML, PDF or PNG from
  tables and charts. A candidate for rendering a brief to share.
- `point72/csp` (Apache-2.0): event code written once, run in simulation
  and in real time. The right kind of tool if alerts ever become intraday;
  too heavy for daily prices.
- `man-group/dtale`: a viewer for data tables; a tool for inspecting stored
  prices by hand, not for the product.

**Not to adopt:** `man-group/ArcticDB` (its README says production use needs
a paid licence, and Postgres is enough at this size); `man-group/notebooker`
(AGPL-3.0); `man-group/partialtesting` (GPL-3.0, last changed 2020; the
suite runs in 75 s); `point72/gamma-lake` and `twosigma/flint` (built for a
scale Livermore does not have).

**Effect on the plan:** the "Share to any agent" way in becomes a Livermore
skill file plus the brief, not the brief alone: the skill tells any model how
to use the brief (cite the ids, give no advice, say what is not known, offer
the check). That is cheap, needs no vendor, and is the form a fund already
ships.

## 10. Left out on purpose

Placing orders. Running a model on the phone. A general chat box. Any
objective whose steps Livermore's data cannot support. Replacing Ask or the
Agent tab before the engine has proven itself on three objectives.
