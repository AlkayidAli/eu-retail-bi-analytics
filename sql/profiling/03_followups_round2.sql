-- =====================================================================
-- Phase 1 – Round 2 follow-ups
-- =====================================================================

-- A3. Did store sales really stop in April 2020, or is store data missing?
--     A real shutdown fades in/out; a data gap switches off/on on one date.
SELECT t_dat::date AS day,
       COUNT(*) FILTER (WHERE sales_channel_id = 1) AS store_items,
       COUNT(*) FILTER (WHERE sales_channel_id = 2) AS online_items
FROM raw_staging.transactions
WHERE t_dat BETWEEN '2020-02-01' AND '2020-05-31'
GROUP BY 1 ORDER BY 1;

-- D2. What happened on 28 Sept 2019? Compare with the Saturday before and after.
--     If buyers grow ~5x -> real event (sale/campaign).
--     If buyers stay flat but items per buyer explode -> likely duplicated data.
SELECT t_dat::date AS day,
       COUNT(*)                                   AS items,
       COUNT(DISTINCT customer_id)                AS buyers,
       ROUND(COUNT(*)::numeric / COUNT(DISTINCT customer_id), 2) AS items_per_buyer,
       ROUND(100.0 * COUNT(*) FILTER (WHERE sales_channel_id = 2) / COUNT(*), 1) AS pct_online,
       ROUND(AVG(price * 590)::numeric, 2)        AS avg_price_x590
FROM raw_staging.transactions
WHERE t_dat IN ('2019-09-22', '2019-09-28', '2019-10-05', '2019-10-12')
GROUP BY 1 ORDER BY 1;

-- D3. Which product groups drove 28 Sept?
SELECT a.product_group_name,
       COUNT(*) FILTER (WHERE t.t_dat = '2019-09-28') AS items_sep28,
       COUNT(*) FILTER (WHERE t.t_dat = '2019-10-05') AS items_oct05,
	   COUNT(*) FILTER (WHERE t.t_dat = '2019-10-12') AS items_oct012
FROM raw_staging.transactions t
JOIN raw_staging.articles a USING (article_id)
WHERE t.t_dat IN ('2019-09-28', '2019-10-05', '2019-10-12')
GROUP BY 1 ORDER BY items_sep28 DESC
LIMIT 12;

-- B2. Bulk lines are rows, not buyers: how many distinct customers are behind them?
WITH g AS (
    SELECT customer_id, COUNT(*) AS qty
    FROM raw_staging.transactions
    GROUP BY t_dat, customer_id, article_id, sales_channel_id, price
)
SELECT COUNT(*) AS lines_qty_20_plus, COUNT(DISTINCT customer_id) AS customers_behind_them
FROM g WHERE qty >= 20;

-- E2. FN and Active: what values exist besides NULL?
SELECT "FN", "Active", COUNT(*) FROM raw_staging.customers GROUP BY 1, 2 ORDER BY 3 DESC;
