-- =====================================================================
-- Phase 2 – fact_sales: the centre of the star schema.
-- Grain: one row per day x customer x article x channel ("purchase line").
-- Identical raw rows (the hidden quantity) are collapsed into `quantity`.
-- Rerunnable. Takes a few minutes: it aggregates all ~15M raw rows.
-- =====================================================================

-- More memory for this session's big GROUP BY / joins (only this connection).
SET work_mem = '256MB';

DROP TABLE IF EXISTS analytics_dw.fact_sales CASCADE;

CREATE TABLE analytics_dw.fact_sales (
    date_key           INTEGER          NOT NULL,   -- -> dim_date
    customer_key       INTEGER          NOT NULL,   -- -> dim_customer
    article_key        INTEGER          NOT NULL,   -- -> dim_article
    channel_key        SMALLINT         NOT NULL,   -- -> dim_channel
    quantity           INTEGER          NOT NULL,   -- units bought (count of identical raw rows)
    revenue            DOUBLE PRECISION NOT NULL,   -- sum of normalized prices (as in source)
    revenue_x590       NUMERIC(12,2)    NOT NULL,   -- same, decoded to shelf-price scale
    has_unusual_price  BOOLEAN          NOT NULL    -- any unit priced < 0.59 after x590
);

INSERT INTO analytics_dw.fact_sales
SELECT
    d.date_key,
    c.customer_key,
    a.article_key,
    ch.channel_key,
    l.quantity,
    l.revenue,
    ROUND((l.revenue * 590)::numeric, 2),
    l.min_price < 0.001
FROM (
    -- Step 1: collapse identical rows into purchase lines
    SELECT t_dat,
           customer_id,
           article_id,
           sales_channel_id,
           COUNT(*)   AS quantity,
           SUM(price) AS revenue,
           MIN(price) AS min_price
    FROM raw_staging.transactions
    GROUP BY t_dat, customer_id, article_id, sales_channel_id
) l
-- Step 2: swap source IDs for warehouse keys.
-- Inner joins are safe: profiling found 0 orphans, and 07_validation proves
-- the totals still match the source after these joins.
JOIN analytics_dw.dim_date     d  ON d.full_date    = l.t_dat::date
JOIN analytics_dw.dim_customer c  ON c.customer_id  = l.customer_id
JOIN analytics_dw.dim_article  a  ON a.article_id   = l.article_id
JOIN analytics_dw.dim_channel  ch ON ch.channel_id  = l.sales_channel_id;

-- Refresh planner statistics so queries on the new table are fast
ANALYZE analytics_dw.fact_sales;

-- ---------------------------------------------------------------------
-- Quick checks (full reconciliation is in 07_validation.sql)
-- Expect: total_quantity = 14,932,373 · total_revenue = 421,459.87
--         rows ≈ 13.5M (a little below profiling's 13,564,075, which also grouped by price)
-- ---------------------------------------------------------------------
SELECT COUNT(*)                          AS fact_rows,
       SUM(quantity)                     AS total_quantity,
       ROUND(SUM(revenue)::numeric, 2)   AS total_revenue,
       SUM(revenue_x590)                 AS total_revenue_x590,
       COUNT(*) FILTER (WHERE has_unusual_price) AS unusual_price_lines
FROM analytics_dw.fact_sales;

SELECT ch.channel_name,
       SUM(f.quantity)                        AS units,
       ROUND(SUM(f.revenue)::numeric, 2)      AS revenue
FROM analytics_dw.fact_sales f
JOIN analytics_dw.dim_channel ch USING (channel_key)
GROUP BY ch.channel_name
ORDER BY units DESC;
