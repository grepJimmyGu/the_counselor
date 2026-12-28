# Slice K build watch (research agent)

The plan is `docs/RESEARCH_AGENT_PLAN.md` §9b-3. This file is the record of
what the planner decided, reviewed and merged while running Slice K.

## The appointment

Jimmy, 2026-12-27, about 8:58pm PST, in Chinese: "从现在开始你开始自动制作K的
所有slice，直到完工为止，中间你可以直接做决策，你来扮演评估和merge的决策人，
具体的工作交给builder，如果卡额度了，就停下来等refresh，你可以自己开新builder，
使用opus 5.5 model；明确吗？与此同时，记录work log和中间你做的决策。"

In English: from now on the planner runs all of Slice K to completion; it may
decide along the way; it is the one who evaluates and merges; the work itself
goes to a builder; if usage runs out it stops and waits for the refresh; it
may start new builders on Opus 5.5; and it keeps the work log and a record of
its decisions.

What the planner takes this to cover:
- Merging Slice K pull requests (K0 to K5) after review, without Jimmy naming
  each one. Nothing outside Slice K. The docs PR #399 still waits for him.
- Deciding scope, defaults and copy inside Slice K.
- Starting builder sessions on Opus 5.5.

What it does not cover, and stays Jimmy's:
- Anything that writes to production by hand (the clean-up SQL from #455, any
  rebuild of stored rows). The planner prepares and Jimmy runs.
- Railway variables and feature flags. Secrets.
- Anything that costs money beyond normal use; he is told at once.
- K5's personal question, which needs him signed in.

The planner still does not write application code. It addresses Jimmy as
"Mr Gu" while this appointment lasts.

## Decisions

| # | When (PST) | Decision | Why |
|---|---|---|---|
| D1 | 12-27 8:56pm | The bot judges once per trading day, after the close | Jimmy: "收盘后判断" |
| D2 | 12-27 9:00pm | K1 is built in parallel with K0 by a second builder | They touch different files (filings reader and company page against indicator providers); K0 is already under way |
| D3 | 12-27 9:05pm | Merge K0 although a saved strategy may flip and e-mail its owner on the first run after deploy | The flip is the corrected signal; holding back a correct fix to avoid a true notice would be worse. Affects only strategies with a range or volume rule on a stock that split inside the rule's look-back. Told to Jimmy |
| D4 | 12-27 9:05pm | Accept, and log, that a backtest ending before a later split has dollar volume off by that split's ratio | Ratios are unaffected; runs normally end today; not worth holding K0 |

## Reviews and merges

### K0, #456: indicators on split-adjusted prices and volume

Reviewed at e0ae29b, merged 2026-12-27 9:05pm PST as `f20f03f`.

- Cause, as the builder traced it: `price_bars` keeps raw prices beside the
  adjusted close, and four readers took raw columns (the preview route, the
  engine's custom rules, the screener snapshot, the built-in breakout type).
- Planner's checks: full suite 3,683 passed. A hand-built series with a
  10-for-1 split, a 4-for-1 split and a 2% dividend, through all 93 locally
  computed indicators: 92 equal the clean series' answer (the other,
  `analyst_rating_change`, is not price-derived); on raw prices 76 were
  wrong. A stock with no split or dividend is unchanged.
- Engine version is now 2026.12.27. The screener snapshot rebuilds itself at
  23:00 UTC; nothing to rebuild by hand.
- Also in it: the preview route's `days` now counts trading days.
- Not verified: the first 22:00 and 23:00 UTC runs after deploy.
