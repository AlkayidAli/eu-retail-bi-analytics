-- =====================================================================
-- Phase 2 – Validation: prove the warehouse matches the source.
-- Every "expected" value is computed live from raw_staging (nothing hard-coded),
-- so this keeps working if the source is reloaded.
-- All rows should say PASS.
-- =====================================================================

SET work_mem = '256MB';

WITH
raw_totals AS (
    SELECT COUNT(*) AS rows, SUM(price) AS revenue,
           COUNT(DISTINCT customer_id) AS buyers, COUNT(DISTINCT article_id) AS articles_sold,
           MIN(t_dat::date) AS first_day, MAX(t_dat::date) AS last_day
    FROM raw_staging.transactions
),
raw_lines AS (
    SELECT COUNT(*) AS n FROM (
        SELECT 1 FROM raw_staging.transactions
        GROUP BY t_dat, customer_id, article_id, sales_channel_id) x
),
fact_totals AS (
    SELECT COUNT(*) AS rows, SUM(quantity) AS quantity, SUM(revenue) AS revenue,
           COUNT(DISTINCT customer_key) AS buyers, COUNT(DISTINCT article_key) AS articles_sold
    FROM analytics_dw.fact_sales
),
month_diff AS (   -- revenue per month must match, not just the grand total
    SELECT COUNT(*) AS bad_months FROM (
        SELECT date_trunc('month', t_dat::date) AS m, SUM(price) AS rev
        FROM raw_staging.transactions GROUP BY 1) r
    FULL JOIN (
        SELECT date_trunc('month', d.full_date) AS m, SUM(f.revenue) AS rev
        FROM analytics_dw.fact_sales f JOIN analytics_dw.dim_date d USING (date_key) GROUP BY 1) f
    USING (m)
    WHERE r.rev IS NULL OR f.rev IS NULL OR ABS(r.rev - f.rev) > 0.0001   -- tiny float rounding allowed
),
channel_diff AS (
    SELECT COUNT(*) AS bad_channels FROM (
        SELECT sales_channel_id AS id, COUNT(*) AS units FROM raw_staging.transactions GROUP BY 1) r
    FULL JOIN (
        SELECT ch.channel_id AS id, SUM(f.quantity) AS units
        FROM analytics_dw.fact_sales f JOIN analytics_dw.dim_channel ch USING (channel_key) GROUP BY 1) f
    USING (id)
    WHERE r.units IS DISTINCT FROM f.units
),
checks (check_name, expected, actual) AS (
    SELECT 'Units: raw rows = SUM(quantity)',        r.rows::text,                 f.quantity::text            FROM raw_totals r, fact_totals f
    UNION ALL
    SELECT 'Revenue: raw = fact',                    ROUND(r.revenue::numeric, 4)::text, ROUND(f.revenue::numeric, 4)::text FROM raw_totals r, fact_totals f
    UNION ALL
    SELECT 'Grain: purchase lines = fact rows',      l.n::text,                    f.rows::text                FROM raw_lines l, fact_totals f
    UNION ALL
    SELECT 'Months with revenue mismatch',           '0',                          bad_months::text            FROM month_diff
    UNION ALL
    SELECT 'Channels with unit mismatch',            '0',                          bad_channels::text          FROM channel_diff
    UNION ALL
    SELECT 'Buyers: raw = fact',                     r.buyers::text,               f.buyers::text              FROM raw_totals r, fact_totals f
    UNION ALL
    SELECT 'Buyers = dim_customer active flag',      f.buyers::text,
           (SELECT COUNT(*) FROM analytics_dw.dim_customer WHERE has_purchase_in_window)::text FROM fact_totals f
    UNION ALL
    SELECT 'Articles sold: raw = fact',              r.articles_sold::text,        f.articles_sold::text       FROM raw_totals r, fact_totals f
    UNION ALL
    SELECT 'Customers: raw = dim_customer',
           (SELECT COUNT(*) FROM raw_staging.customers)::text,
           (SELECT COUNT(*) FROM analytics_dw.dim_customer)::text
    UNION ALL
    SELECT 'Articles: raw = dim_article',
           (SELECT COUNT(*) FROM raw_staging.articles)::text,
           (SELECT COUNT(*) FROM analytics_dw.dim_article)::text
    UNION ALL
    SELECT 'Calendar covers every sales day',
           (r.last_day - r.first_day + 1)::text,
           (SELECT COUNT(*) FROM analytics_dw.dim_date WHERE full_date BETWEEN r.first_day AND r.last_day)::text
    FROM raw_totals r
    UNION ALL
    SELECT 'Constraints on fact_sales (1 PK + 4 FK)', '5',
           (SELECT COUNT(*) FROM pg_constraint
             WHERE conrelid = 'analytics_dw.fact_sales'::regclass AND contype IN ('p', 'f'))::text
)
SELECT check_name, expected, actual,
       CASE WHEN expected = actual THEN 'PASS' ELSE 'FAIL' END AS status
FROM checks;
