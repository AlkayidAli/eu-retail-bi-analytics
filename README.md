# EU Retail BI Analytics

An end-to-end BI project on one year of H&M transaction data (Sept 2019 – Sept 2020): load raw data into PostgreSQL, model it as a star schema, predict customer churn, and present it in a Power BI dashboard.

**Stack:** PostgreSQL 17 (Docker) · Python (pandas, SQLAlchemy) · Power BI (planned)

**Status:** Phase 1 (loading and profiling) done. Phase 2 (star schema) next.

## Findings

Notes from exploring the data, added as I go. Prices in this dataset are anonymized, so revenue figures are relative, not real currency.

### Phase 1: Raw data profiling

**The data is clean where it matters.**
I loaded 14.9M transactions, 1.37M customers and 105k articles. Every transaction matches a known customer and article, and there are no duplicate IDs, so joins won't silently drop sales.

**Duplicate rows are actually quantities.**
The data has no quantity column. Buying two of the same item on the same day just creates two identical rows. Grouping them turns 14.9M rows into 13.6M purchase lines, and one customer bought 120 of the same item in a day. That's probably a reseller or an error, so I'll check it before modelling.

**Not everyone in the data is a customer.**
27.5% of registered customers bought nothing during the year, and a third of the articles never sold. "Customers" and "active customers" need separate definitions in the dashboard.

**Online seems to dominate.**
Channel 2 accounts for 72% of items, and its average item price is about 30% higher. The data doesn't say which channel is which. I believe channel 2 is online, because April 2020 sales rose 25% while stores were closed for COVID, but I still need to confirm this.

**The prices hide real price points.**
Multiplying the anonymized price by 590 gives familiar shelf prices like 14.99, 29.99 and 299.00. This is my hypothesis, not confirmed. The lowest price works out to one cent, which also needs a look.

**Partial months break month-over-month numbers.**
The window starts on 22 September and ends on 22 September, so the first and last months are incomplete. That produced a fake +129% jump in October. Late September 2019 was also unusually busy, which I still need to explain.

**Black Friday is huge, but partly borrowed.**
On 29 Nov 2019, about 5.5× the usual number of items sold, at an 18% lower average price. The sale ran Thursday to Monday. The week after sold about 12% less than the week before, so some of the spike was purchases moved earlier, not new ones.

**The markdown cycle is visible.**
The Christmas sale started on 18 December, not after Christmas. Average prices kept falling through the 2–4 January clearance and hit their lowest in June and July (summer sale). By September they were back to full price for the new collection.

**Customer data needs a few cleaning rules.**
- *Newsletter preference:* "NONE" (opted out) and blank (unknown) mean different things, so I'll keep them separate.
- *Club status:* only 467 customers ever "left the club", so churn has to be measured by buying behaviour, not membership.
- *Age:* there are two peaks, 16–34 and 45–54. That may be parents shopping for their teenagers on their own accounts.
