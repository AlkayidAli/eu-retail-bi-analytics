# EU Retail BI Analytics

An end-to-end BI project on one year of H&M transaction data (Sept 2019 – Sept 2020): load raw data into PostgreSQL, model it as a star schema, predict customer churn, and present it in a Power BI dashboard.

**Stack:** PostgreSQL 17 (Docker) · Python (pandas, SQLAlchemy) · Power BI (planned)

**Status:** Phase 1 (loading and profiling) done. Phase 2 (star schema) next.

## Findings

Notes from exploring the data, added as I go. Prices in this dataset are anonymized, so revenue figures are relative unless stated otherwise.

### Phase 1: Raw data profiling

**The data is clean where it matters.**
I loaded 14.9M transactions, 1.37M customers and 105k articles. Every transaction matches a known customer and article, and there are no duplicate IDs, so joins won't silently drop sales.

**Duplicate rows are actually quantities.**
The data has no quantity column. Buying two of the same item on the same day just creates two identical rows. Grouping them turns 14.9M rows into 13.6M purchase lines.

**Some customers look like bulk buyers.**
266 purchase lines contain 20 or more units of a single item, and the biggest is 120 units in one order. Almost all of them are online, and some customers repeat the pattern (one bought 45 and then 117 units of the same article in the same week). This is under 0.1% of lines, so it barely changes revenue. But it can distort per-customer metrics, so I'll flag these customers rather than delete them.

**Channel 2 is online, confirmed.**
On Christmas Day, 13,591 items were sold in channel 2 and only 46 in channel 1, and New Year's Day looks the same. The online share also jumped during the spring 2020 COVID closures. Online is 72% of items, with a higher average item price than stores.

**April 2020 has no store sales at all.**
Channel 2 accounts for exactly 100% of April items. Store closures explain a drop, but a month with zero store sales anywhere is more likely missing store data than real behaviour. Until I check this, I won't draw channel-trend conclusions from April.

**The anonymized prices can be decoded.**
Multiplying the price by 590 turns it into real-looking shelf prices. The 20 most common results are 19.99, 14.99, 9.99, 24.99 and so on, almost all ending in .99. The currency is still unknown, so I'll show prices as "price × 590" and not as euros.

**A few prices are too low to be real.**
About 0.04% of rows have a decoded price under 0.59, as low as 0.02. Most of these are hair accessories, earrings and socks, but there are also some t-shirts and shorts. These are below even H&M's cheapest real price points (2.99), so they're more likely vouchers, loyalty rewards or price corrections than normal sales. They're too few to matter for revenue, so I'll flag them and keep them.

**28 September 2019 is a one-day spike.**
198,622 items sold that day, about 5× a normal day, at roughly 10% lower average prices. That one day is the only reason late September looked busy; the other days are normal. The cause (a sale event or a data problem) is still under investigation.

**Partial months break month-over-month numbers.**
The window runs from 22 September to 22 September, so the first and last months are incomplete. That produced a fake +129% jump in October. Monthly comparisons will only use complete months.

**Black Friday is huge, but partly borrowed.**
On 29 Nov 2019, about 5.5× the usual number of items sold, at an 18% lower average price. The sale ran Thursday to Monday. The week after sold about 12% less than the week before, so some of the spike was purchases moved earlier, not new ones.

**The markdown cycle is visible.**
The Christmas sale started on 18 December, not after Christmas. Average prices kept falling through the 2–4 January clearance and hit their lowest in June and July (summer sale). By September they were back to full price for the new collection.

**Customer data needs a few cleaning rules.**
- *Newsletter preference:* "NONE" (opted out) and blank (unknown) mean different things, so I'll keep them separate.
- *Club status:* only 467 customers ever "left the club", so churn has to be measured by buying behaviour, not membership.
- *Age:* ranges from 16 to 99, with two peaks, 16–34 and 45–54. That may be parents shopping for their teenagers on their own accounts. 101 customers are 90+. That's too few to matter, and they fall into the 55+ band anyway.
- *FN and Active flags:* about two-thirds of these are blank. I'm checking whether blank just means "no".
