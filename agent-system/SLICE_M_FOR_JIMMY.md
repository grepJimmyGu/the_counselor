# Slice M: what was done, and what needs you

Written 2026-12-28 17:10 PST. Everything is merged (main `6b93922`), live on
the server and installed on your iPhone at 17:06.

## What changed

| You asked | What shipped | PR |
|---|---|---|
| "where is my grid chart" | The grid is back on Today above "Your stocks", exactly as before | #475 |
| The rule test should look at the recent 12 to 18 months | The table defaults to 18 months; 6 months to 10 years offered | #476 |
| A period choice in "Change the numbers" | A period row on the table and a period menu in the rule test | #478 |
| "is MSFT free cash flow declining" should be answered | Ask reads reported figures by quarter and price indicators, worked out on the server | #479 |
| The Ask layout is overwhelming | Every answer opens as one headline and a date; details and follow-ups are one tap away | #477 |

## Nothing is required from you

## Worth a look when you have time

1. Ask "is MSFT free cash flow declining" on your phone. My run answered "Yes,
   declined year over year for four consecutive quarters", $18.63 billion in
   the latest quarter, down 27.4%, matching the server's filings data.
2. Try an indicator question ("is NVDA above its 200-day average"). I did not
   spend a second question on it, so it is unchecked on production.
3. The rules question: switch between 1 year, 18 months and 10 years.

## Defaults I chose

1. 18 months, not 12 (a 200-day rule barely trades in 12).
2. The rule test opened from anywhere starts on 18 months.
3. The server does the arithmetic; the model only repeats figures.
4. Follow-up questions are fixed lists.
5. Model answers: a headline of at most 20 words plus at most 70 words.
6. The grid shows six tiles and expands with the list's "Show all".

## Open, your call

- Follow-ups that go to the model use one of the 20 daily questions. Some
  (for example "where is it against its averages") could be answered from
  Livermore's own figures for free.
- The number check is stricter than before but still loose for indicator
  answers; a tighter version is possible.
- Still waiting from before: #466, #399, ETFs, the watchlist reaching the
  server.

## My mistakes this slice

- I removed the grid in Slice L on my own reading of "each stock once".
- My plan said the number check looked at every item sent; it already checked
  only cited items.
- Two timestamps written without checking the clock, corrected.
