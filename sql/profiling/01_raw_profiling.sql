-- =====================================================================
-- Phase 1 – Raw staging profiling
-- Run in pgAdmin (or psql) AFTER: python etl/load_raw_staging.py
-- Note: raw tables are untyped on purpose (t_dat is TEXT), so we cast here.
-- Note: customers columns "FN" and "Active" are upper-case -> must be quoted.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Row counts per table

-- ---------------------------------------------------------------------
SELECT 'articles' AS table_name, COUNT(*) AS row_count FROM raw_staging.articles
UNION ALL SELECT 'customers', COUNT(*) FROM raw_staging.customers
UNION ALL SELECT 'transactions', COUNT(*) FROM raw_staging.transactions;

-- ---------------------------------------------------------------------
-- 1. Transactions: scope & grain check
-- ---------------------------------------------------------------------
SELECT
    MIN(t_dat::date)                 AS first_day,
    MAX(t_dat::date)                 AS last_day,
    COUNT(DISTINCT t_dat)            AS active_days,
    COUNT(*)                         AS line_items,
    COUNT(DISTINCT customer_id)      AS buying_customers,
    COUNT(DISTINCT article_id)       AS articles_sold,
    SUM(price)                       AS total_revenue_normalized
FROM raw_staging.transactions;

-- ---------------------------------------------------------------------
-- 2. Null check on transactions
-- ---------------------------------------------------------------------
SELECT
    COUNT(*) FILTER (WHERE t_dat IS NULL)            AS null_date,
    COUNT(*) FILTER (WHERE customer_id IS NULL)      AS null_customer,
    COUNT(*) FILTER (WHERE article_id IS NULL)       AS null_article,
    COUNT(*) FILTER (WHERE price IS NULL)            AS null_price,
    COUNT(*) FILTER (WHERE sales_channel_id IS NULL) AS null_channel
FROM raw_staging.transactions;

-- ---------------------------------------------------------------------
-- 3. "Duplicates" = hidden quantity
--    The dataset has no quantity column: buying 2 of the same item on the
--    same day creates 2 identical rows. These are NOT errors to delete –
--    in Phase 2 we aggregate them into a quantity column.
-- ---------------------------------------------------------------------
WITH grouped AS (
    SELECT t_dat, customer_id, article_id, price, sales_channel_id, COUNT(*) AS qty
    FROM raw_staging.transactions
    GROUP BY 1, 2, 3, 4, 5
)
SELECT
    COUNT(*)                              AS unique_lines,
    SUM(qty)                              AS raw_rows,
    COUNT(*) FILTER (WHERE qty > 1)       AS lines_with_qty_gt_1,
    MAX(qty)                              AS max_qty_single_line
FROM grouped;

-- ---------------------------------------------------------------------
-- 4. Referential integrity (will star-schema joins lose rows?)
-- ---------------------------------------------------------------------
SELECT
    (SELECT COUNT(*) FROM raw_staging.transactions t
      WHERE NOT EXISTS (SELECT 1 FROM raw_staging.customers c WHERE c.customer_id = t.customer_id)) AS orphan_customer_rows,
    (SELECT COUNT(*) FROM raw_staging.transactions t
      WHERE NOT EXISTS (SELECT 1 FROM raw_staging.articles a WHERE a.article_id = t.article_id))   AS orphan_article_rows,
    (SELECT COUNT(*) - COUNT(DISTINCT customer_id) FROM raw_staging.customers)                      AS dup_customer_ids,
    (SELECT COUNT(*) - COUNT(DISTINCT article_id)  FROM raw_staging.articles)                       AS dup_article_ids;

-- ---------------------------------------------------------------------
-- 5. Price distribution (prices are normalized/anonymized by H&M,
--    so "revenue" is relative, not EUR/SEK. Look for 0 or extreme values.)
-- ---------------------------------------------------------------------
SELECT
    MIN(price) AS min_price,
    percentile_cont(0.01) WITHIN GROUP (ORDER BY price) AS p01,
    percentile_cont(0.50) WITHIN GROUP (ORDER BY price) AS median,
    percentile_cont(0.99) WITHIN GROUP (ORDER BY price) AS p99,
    MAX(price) AS max_price,
    COUNT(*) FILTER (WHERE price <= 0) AS zero_or_negative
FROM raw_staging.transactions;

-- ---------------------------------------------------------------------
-- 6. Channel mix (community convention: 1 = store, 2 = online –
--    an assumption, document it in the README)
-- ---------------------------------------------------------------------
SELECT
    sales_channel_id,
    COUNT(*)                                        AS line_items,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_items,
    ROUND(SUM(price)::numeric, 2)                   AS revenue,
    ROUND(AVG(price)::numeric, 5)                   AS avg_price
FROM raw_staging.transactions
GROUP BY sales_channel_id
ORDER BY sales_channel_id;

-- ---------------------------------------------------------------------
-- 7. Customers: completeness & category hygiene
-- ---------------------------------------------------------------------
SELECT
    COUNT(*)                                                    AS customers,
    ROUND(100.0 * COUNT(*) FILTER (WHERE "FN" IS NULL) / COUNT(*), 1)     AS pct_null_fn,
    ROUND(100.0 * COUNT(*) FILTER (WHERE "Active" IS NULL) / COUNT(*), 1) AS pct_null_active,
    ROUND(100.0 * COUNT(*) FILTER (WHERE age IS NULL) / COUNT(*), 1)      AS pct_null_age,
    MIN(age) AS min_age, MAX(age) AS max_age
FROM raw_staging.customers;

-- Watch for inconsistent labels (e.g. 'NONE' vs 'None' vs NULL) -> clean in Phase 2
SELECT 'club_member_status' AS col, club_member_status AS val, COUNT(*) FROM raw_staging.customers GROUP BY 2
UNION ALL
SELECT 'fashion_news_frequency', fashion_news_frequency, COUNT(*) FROM raw_staging.customers GROUP BY 2
ORDER BY 1, 3 DESC;

-- Age bands (these become a dim_customer attribute)
SELECT
    CASE WHEN age IS NULL THEN 'unknown'
         WHEN age < 25 THEN '16-24'
         WHEN age < 35 THEN '25-34'
         WHEN age < 45 THEN '35-44'
         WHEN age < 55 THEN '45-54'
         ELSE '55+' END AS age_band,
    COUNT(*) AS customers
FROM raw_staging.customers
GROUP BY 1 ORDER BY 1;

-- ---------------------------------------------------------------------
-- 8. Articles: product hierarchy (drill-down path for the dashboard)
-- ---------------------------------------------------------------------
SELECT index_group_name, product_group_name, COUNT(*) AS articles
FROM raw_staging.articles
GROUP BY 1, 2
ORDER BY 1, 3 DESC;

-- ---------------------------------------------------------------------
-- 9. Monthly trend with seasonality flags  (the "holiday trend" query)
-- ---------------------------------------------------------------------
WITH monthly AS (
    SELECT
        date_trunc('month', t_dat::date)::date AS month,
        COUNT(*)                     AS items,
        COUNT(DISTINCT customer_id)  AS active_customers,
        SUM(price)                   AS revenue,
        AVG(price)                   AS avg_item_price
    FROM raw_staging.transactions
    GROUP BY 1
)
SELECT
    month,
    items,
    active_customers,
    ROUND(revenue::numeric, 2)                                         AS revenue,
    ROUND(100.0 * (revenue / LAG(revenue) OVER (ORDER BY month) - 1)::numeric, 1) AS revenue_mom_pct,
    ROUND(avg_item_price::numeric, 5)                                  AS avg_item_price,
    CASE EXTRACT(MONTH FROM month)
        WHEN 11 THEN 'Black Friday'
        WHEN 12 THEN 'Christmas'
        WHEN 1  THEN 'January clearance'
        WHEN 6  THEN 'Summer sale'
        WHEN 7  THEN 'Summer sale'
        ELSE '' END                                                    AS season_flag
FROM monthly
ORDER BY month;
-- Note: Sept 2019 and Sept 2020 are partial months (window starts/ends on the 22nd).

-- ---------------------------------------------------------------------
-- 10. Daily zoom: Black Friday 2019 (29 Nov) & Christmas run-up
--     Expect a revenue spike but a LOWER avg price (discounting).
-- ---------------------------------------------------------------------
SELECT
    t_dat::date                    AS day,
    to_char(t_dat::date, 'Dy')     AS weekday,
    COUNT(*)                       AS items,
    ROUND(SUM(price)::numeric, 2)  AS revenue,
    ROUND(AVG(price)::numeric, 5)  AS avg_item_price
FROM raw_staging.transactions
WHERE t_dat::date BETWEEN '2019-11-18' AND '2020-01-10'
GROUP BY 1, 2
ORDER BY 1;
