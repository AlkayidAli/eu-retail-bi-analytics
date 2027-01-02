# EU Retail BI Analytics

An end-to-end BI project on one year of H&M transaction data (Sept 2019 – Sept 2020): load raw data into PostgreSQL, model it as a star schema, predict customer churn, and present it in a Power BI dashboard.

**Stack:** PostgreSQL 17 (Docker) · Python (pandas, SQLAlchemy) · Power BI (planned)

**Status:** Phases 1 (loading and profiling) and 2 (star schema) done. Phase 3 (churn model) in progress.

## Data model

A star schema in the `analytics_dw` schema, built from the untouched `raw_staging` tables:

```
                      dim_date
                         |
dim_customer ------- fact_sales ------- dim_article
                         |
                    dim_channel
```

- **fact_sales:** one row per day × customer × article × channel, with `quantity`, `revenue` and `revenue_x590`.
- **dim_date:** every day in the window, with business-calendar flags (Black Week, Christmas sale, store closure…).
- **dim_customer:** all registered customers, with cleaned labels, age bands and activity flags.
- **dim_article:** two product hierarchies (who it's for / what it is), plus price tiers.
- **dim_channel:** Store / Online.

Rebuild everything with `python etl/build_dw.py`, which runs `sql/dw/01–07` in order and finishes with a validation report.

## Findings

Notes from exploring the data, added as I go. Prices in this dataset are anonymized, so revenue figures are relative unless stated otherwise.

### Phase 1: Raw data profiling

**The data is clean where it matters.**
I loaded 14.9M transactions, 1.37M customers and 105k articles. Every transaction matches a known customer and article, and there are no duplicate IDs, so joins won't silently drop sales.

**Duplicate rows are actually quantities.**
The data has no quantity column. Buying two of the same item on the same day just creates two identical rows. Grouping them turns 14.9M rows into 13.6M purchase lines.

**Some customers look like bulk buyers.**
266 purchase lines contain 20 or more units of a single item, and the biggest is 120 units in one order. They come from 224 customers, almost all online. Most did it once, but a small group repeats the pattern (one bought 45 and then 117 units of the same article in the same week), which looks like reselling. This is under 0.1% of lines, so it barely changes revenue. But it can distort per-customer metrics, so I'll flag these customers rather than delete them.

**Channel 2 is online, confirmed.**
On Christmas Day, 13,591 items were sold in channel 2 and only 46 in channel 1, and New Year's Day looks the same. The online share also jumped during the spring 2020 COVID closures. Online is 72% of items, with a higher average item price than stores.

**Stores were closed from 20 March to 5 May 2020.**
Store sales fell by about 70% in mid-March and then hit zero on 20 March. Apart from a handful of stray items, they stayed at zero until 6 May, then climbed back over about three weeks. Meanwhile online sales roughly doubled. A gradual fade before and a ramp after look like a real closure, not missing data. Sweden never ordered shops closed, so the stores in this dataset are probably not only Swedish; the data doesn't say which countries are included. I'll flag this period in the date dimension so store-vs-online trends aren't misread.

**The anonymized prices can be decoded.**
Multiplying the price by 590 turns it into real-looking shelf prices. The 20 most common results are 19.99, 14.99, 9.99, 24.99 and so on, almost all ending in .99. The currency is still unknown, so I'll show prices as "price × 590" and not as euros.

**A few prices are too low to be real.**
About 0.04% of rows have a decoded price under 0.59, as low as 0.02. Most of these are hair accessories, earrings and socks, but there are also some t-shirts and shorts. These are below even H&M's cheapest real price points (2.99), so they're more likely vouchers, loyalty rewards or price corrections than normal sales. They're too few to matter for revenue, so I'll flag them and keep them.

**28 September 2019 was a big online event.**
198,622 items sold that day, about 4.6× a normal Saturday. It was almost all online: 85% of items, against about 53% on other Saturdays. About 3× more people bought, each bought about 1.6× more items, and every product group grew. Average prices were the same as on other Saturdays, so it wasn't a markdown. It looks like a real campaign, such as a member event or an online promotion, not a data error. Easter Saturday 2020 (11 April) shows a similar online-only spike. This one day is the only reason late September looked busy.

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
- *FN and Active flags:* these only ever contain 1 or blank, never 0, so blank means "no". The 476,930 customers with FN = 1 almost exactly match the 478,258 who subscribe to fashion news, so FN most likely means "receives Fashion News". Active is only ever set for FN subscribers.

### Phase 2: Building the warehouse

**The warehouse matches the source exactly.**
`fact_sales` holds all 14,932,373 units and the same revenue as the raw data (421,459.87), and the per-channel totals match too. Nothing was lost or double-counted on the way.

**Same item, same day, different price.**
The fact table has 13,457,816 rows, about 106k fewer than the purchase lines counted in profiling. Those are customers who bought the same article on the same day at two different prices, for example one at full price and one marked down. They're now a single line, and revenue still adds up exactly.

**Unusual prices are flagged, not removed.**
5,250 purchase lines contain at least one near-zero price. They carry a `has_unusual_price` flag, so a report can exclude them in one click.

### Phase 3: Defining churn

**Churn has to come from buying behaviour.**
H&M customers never cancel anything; they just stop coming back. The club data can't stand in for that: only 467 customers ever "left the club", and the status has no date. So a customer counts as churned when they stop buying, measured from `fact_sales`.

**A third of buyers shopped only once.**
Of the 995k customers who bought something, 34% did it on a single day, 16% on two days, and only 10% on 11 or more days. One-time buyers have no repeat pattern to learn from, so they didn't shape the churn definition, but the rule still applies to them.

**Most returns happen fast, but the tail is long.**
Across 3.4M gaps between shopping days, the median wait is 20 days but the average is 38, which shows a long tail of slow returners. 62% of returns happen within 30 days, 80% within 60 and 88% within 90. After that the curve flattens: waiting a further month only catches about 4% more returns.

**Decision: a customer has churned after 90 days without a purchase.**
- At 90 days, 88% of real returns have already happened, so only about 12% of returning customers would be flagged too early. At 30 days it would be 38%.
- Waiting longer than 90 days barely improves the label.
- 90 days is about one fashion season, which leaves the business time to act.
- It still leaves about 9 months of history for the model: features use data up to 23 Jun 2020, and the label covers 24 Jun – 22 Sep 2020.

**Limitations of this definition.**
- *One window for everyone:* frequent shoppers (11+ visits) usually return within 47 days, while occasional ones (2 visits) can take 227. To make up for this, the model gets a feature comparing each customer's silence with their own usual gap.
- *Frequent shoppers carry more weight:* the gap analysis counts gaps, not customers, so people who shop often have more influence on it. That's one more reason not to go shorter than 90 days.
- *Long gaps are under-counted:* with only 12 months of data, any gap longer than a year looks like a customer who never came back.
- *The label window is summer:* it covers the summer sale and the back-to-season period, so the model learns summer churn specifically.

### Phase 3: The feature table

**882k customers to learn from, and just over half churned.**
882,304 customers bought at least once before the cutoff (24 June 2020). 53.3% of them made no purchase in the following 90 days. Because the two groups are roughly equal in size, the model has plenty of examples of both. It also means a model that simply says "everyone churns" would already be 53% accurate, so accuracy isn't a useful score here.

**Another 113k customers are too new to include.**
About 113k customers bought for the first time after the cutoff. They have no history yet, so they're correctly left out.

**No data from after the cutoff leaked in.**
Every feature uses purchases up to 23 June only; the most recent purchase in the features is 1 day before the cutoff. One-time buyers (37%) have no average gap, so those values are left empty on purpose.

**Recency matters, but it isn't enough on its own.**
The churn rate rises steadily with time since the last visit: 33% for customers seen in the last 30 days, 54% at 31–90 days, 63% at 91–180 days and 77% after 180 days. But a third of very recent customers still don't come back, and almost a quarter of customers silent for 6+ months do. A simple rule can't separate those cases, which is why a model with more features is worth building.

### Phase 3: What separates churners from loyal customers

**Shopping often and recently is the strongest signal.**
One-time buyers churned at 78%, against 39% for repeat customers. Churn also falls steadily with the number of visits in the 90 days before the cutoff: 69% with no visits, 36% with 2, 10% with 5 and about 1% with 11 or more.

**Customers won during big promotions often don't come back.**
The churners' "days since last visit" chart has two clear spikes, at about 205 and 270 days before the cutoff. Those dates are Black Week (early December 2019) and the 28 September 2019 online campaign. Many customers shopped once during the event and never returned. That's a useful insight for marketing: promotions bring in many new customers, but few of them become regulars.

**Incomplete profiles signal weak engagement.**
Customers who never finished signing up for the club ("Pre-create") churned at 86%, and those with an unknown newsletter preference at 86%. Newsletter subscribers churned less (45%) than those who opted out (58%). Age barely matters: every age band churns at 50–59%.

**Pure online shoppers churn more.**
64% of churners bought only online, against 37% of customers who stayed. This doesn't mean online shopping causes churn. It probably reflects the many one-off online event buyers.

**Recent store visits look lower than they should.**
The "last 90 days" features cover 26 March – 23 June 2020, which includes the store closure (20 March – 5 May). Store-only customers simply couldn't visit for part of that time, so a zero there doesn't always mean they lost interest. The model sees `online_share` alongside these features, which helps tell the two cases apart.

**Some features are heavily skewed.**
Total spend has a median of 106 but a maximum of 13,503. One customer shopped on 159 different days in 9 months, which looks more like a reseller than a normal customer. The days-since-last-visit ÷ usual-gap ratio jumps to extreme values for customers whose only two visits were close together long ago. Share features (online, discount) also jump straight to 0 or 1 for customers with very small baskets. Tree-based models handle all of this fine, but logistic regression needs these features compressed first (a log transform and a cap).

### Phase 3: Models

All models are scored on the same held-out 20% of customers (176k) that they never saw during training.

| Model | ROC-AUC | Precision | Recall | Lift (top 10%) |
|---|---|---|---|---|
| Everyone churns (reference) | 0.500 | 53.3% | 100% | 1.00× |
| Rule: silent > 90 days | 0.696 | 69.3% | 54.0% | 1.48× |
| Logistic regression | 0.792 | 72.3% | 78.4% | 1.64× |
| XGBoost | 0.796 | 72.6% | 78.2% | 1.66× |

**A simple rule already beats guessing, but misses half the churners.**
Flagging customers silent for more than 90 days catches only 54% of churners. It can never flag someone who shopped recently, and a third of recent customers still churn.

**Logistic regression beats the rule on everything.**
It ranks customers much better (AUC 0.79 vs 0.70) and improves precision and recall at the same time. The 10% of customers it rates riskiest churn at about 87%.

**What drives churn, according to the logistic model.**
Shopping often is the strongest sign of loyalty: each standard deviation of extra visits roughly halves the odds of churning. Buying a wider range of articles, being an active club member and subscribing to the newsletter also lower risk. The biggest risk factors are an incomplete profile (unknown newsletter preference roughly doubles the odds, Pre-create club status almost does) and being 55 or older.

**Overlapping features were removed from this model.**
Total spend is almost exactly visits × spend per visit, and the FN flag duplicates the newsletter preference. With all of them included, the model gave total spend a large positive weight and the others large negative ones that cancelled out, so the chart was impossible to read. Dropping total spend and the FN flag left the AUC unchanged (0.792) and made the coefficients meaningful.

**XGBoost is only slightly better than logistic regression.**
The tree model gains 0.004 AUC (0.796 vs 0.792), and its ROC curve sits just above the logistic one. It also isn't overfitting: validation AUC (0.797) and test AUC (0.796) are almost identical, and early stopping settled on 337 trees. The small gap means churn in this data mostly follows simple patterns that a weighted sum already captures. Pushing accuracy further would need information the dataset doesn't have, such as returns, browsing or app activity.

**Both models agree on what matters.**
How often a customer shops accounts for 55% of XGBoost's total gain. Next come the customer's usual rhythm (average gap, and silence compared with that gap), recent visits, and club and newsletter engagement. Age and spend barely contribute. Plain days-since-last-visit ranks low, not because recency doesn't matter, but because the rhythm and recent-visit features already carry that information in a more useful form.

**The probabilities can be trusted as real percentages.**
When XGBoost says 70%, about 70% of those customers actually churn. Predicted and actual churn rates match within one percentage point in every decile (Brier score 0.183). No recalibration is needed, so the scores can be used directly to calculate revenue at risk.

**The ranking turns into a clear targeting list.**
Ranked by XGBoost score, the riskiest 10% of customers churn at 89% and the safest 10% at only 8%. Contacting the riskiest 20% reaches 32% of all future churners, 1.6× better than picking customers at random. Because more than half of customers churn, even a perfect model could only reach 37.5% of churners with 20% of the contacts, so the model gets most of the way there.

### Phase 3: Scoring current customers

The final XGBoost model was trained on all labelled customers (validation AUC 0.796, 352 trees). It then scored all 995,078 customers as of 23 September 2020, using the same feature function that built the training data. Results are in `analytics_dw.fact_customer_predictions`.

**How revenue at risk is calculated.**
- *Expected spend:* each customer's normal spending rate, scaled to 90 days: total spend ÷ days as a customer × 90. Days as a customer is counted as at least 90, so brand-new customers aren't inflated.
- *Revenue at risk:* churn probability × expected spend. This is an expected value, and it's only meaningful because the probabilities are calibrated. Of 100 customers at 60% risk, about 60 will leave, so each one carries 60% of their spend as risk.

**The riskiest customers aren't where most of the money is.**
| Risk band | Customers | Avg. churn probability | Share of revenue at risk |
|---|---|---|---|
| High (≥ 70%) | 341k | 81% | 33% |
| Medium (40–70%) | 298k | 56% | 38% |
| Low (< 40%) | 356k | 21% | 29% |

High-risk customers are mostly occasional, low-spending shoppers, so each one carries little revenue. The Medium band holds the largest share of revenue at risk. Even the Low band holds almost a third, because it contains the big spenders, where a small churn probability still means a lot of money. A retention budget should therefore be targeted by revenue at risk, not by churn probability alone.

**Total: about 27.5M (price × 590 scale) expected to be lost over the next 90 days if nothing is done.**
Treat this as an order of magnitude, not a forecast:
- It assumes churners would otherwise keep spending at their past rate, and that customers who stay don't cut back.
- The model learned from summer churn but is applied to an autumn window that includes Black Week and Christmas.
- Prices are on the decoded ×590 scale, not a known currency.

