-- =====================================================================
-- Phase 1 – Follow-up checks on anomalies found in 01_raw_profiling.sql
-- =====================================================================

-- A1. Is channel 2 really online?  Test 1: COVID store closures (Mar–May 2020)
--     If 2 = online, its share should jump in spring 2020.
SELECT
    date_trunc('month', t_dat::date)::date AS month,
    ROUND(100.0 * COUNT(*) FILTER (WHERE sales_channel_id = 2) / COUNT(*), 1) AS pct_items_channel_2
FROM raw_staging.transactions
GROUP BY 1 ORDER BY 1;

-- A2. Test 2: days when Swedish stores are closed (Christmas Day, New Year's Day)
--     If 2 = online, channel 2 should dominate these days.
SELECT t_dat::date AS day, sales_channel_id, COUNT(*) AS items
FROM raw_staging.transactions
WHERE t_dat IN ('2019-12-24', '2019-12-25', '2019-12-26', '2020-01-01')
GROUP BY 1, 2 ORDER BY 1, 2;

-- B. Quantity outliers: who buys 120 of the same item on one day?
SELECT t_dat, customer_id, article_id, sales_channel_id, price, COUNT(*) AS qty
FROM raw_staging.transactions
GROUP BY 1, 2, 3, 4, 5
HAVING COUNT(*) >= 20
ORDER BY qty DESC
LIMIT 40;

-- How many lines are "bulk" at each threshold?
WITH g AS (
    SELECT COUNT(*) AS qty
    FROM raw_staging.transactions
    GROUP BY t_dat, customer_id, article_id, sales_channel_id, price
)
SELECT
    COUNT(*) FILTER (WHERE qty >= 5)  AS lines_qty_5_plus,
    COUNT(*) FILTER (WHERE qty >= 10) AS lines_qty_10_plus,
    COUNT(*) FILTER (WHERE qty >= 20) AS lines_qty_20_plus
FROM g;

-- C. Price scale: prices look like (shelf price / 590). Check the hypothesis:
--    if true, price * 590 should mostly land on x.99 / x.00 price points.
SELECT ROUND((price * 590)::numeric, 2) AS price_x590, COUNT(*) AS items
FROM raw_staging.transactions
GROUP BY 1 ORDER BY items DESC
LIMIT 20;

-- C2. Near-zero prices (below 0.001, i.e. < 0.59 after x590)
SELECT
    COUNT(*)                         AS tiny_price_rows,
    ROUND(SUM(price)::numeric, 4)    AS tiny_price_revenue
FROM raw_staging.transactions
WHERE price < 0.001;

SELECT a.product_type_name, a.product_group_name, COUNT(*) AS rows, MIN(t.price) AS min_price, ROUND((AVG(price * 590))::numeric, 2) AS price_x590
FROM raw_staging.transactions t
JOIN raw_staging.articles a USING (article_id)
WHERE t.price < 0.001
GROUP BY 1, 2 ORDER BY rows DESC
LIMIT 15;

-- D. Late September 2019 looks unusually busy (≈54k items/day vs ≈37k in Oct)
SELECT t_dat::date AS day, COUNT(*) AS items, ROUND(AVG(price)::numeric, 5) AS avg_price
FROM raw_staging.transactions
WHERE t_dat BETWEEN '2019-09-22' AND '2019-10-08'
GROUP BY 1 ORDER BY 1;

-- E. The first part of query 7 (not shared yet): completeness + age range
SELECT
    ROUND(100.0 * COUNT(*) FILTER (WHERE "FN" IS NULL) / COUNT(*), 1)     AS pct_null_fn,
    ROUND(100.0 * COUNT(*) FILTER (WHERE "Active" IS NULL) / COUNT(*), 1) AS pct_null_active,
    MIN(age) AS min_age, MAX(age) AS max_age,
    COUNT(*) FILTER (WHERE age >= 90) AS age_90_plus
FROM raw_staging.customers;
