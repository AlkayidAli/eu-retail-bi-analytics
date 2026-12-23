-- =====================================================================
-- Phase 3 – Step 1: How long do customers wait between purchases?
-- Goal: choose the churn window (30 / 60 / 90 / ... days) from data, not just guess.
--
-- A "shopping day" = a day on which a customer bought anything (any channel).
-- A "gap" = days between two consecutive shopping days of the same customer.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Query 1. How many shopping days does each customer have?
-- Customers with only ONE shopping day have no gaps at all, so we need
-- to know how many of them there are before trusting the gap numbers.
-- ---------------------------------------------------------------------
WITH shopping_days AS (
    SELECT customer_key, COUNT(DISTINCT date_key) AS n_days
    FROM analytics_dw.fact_sales
    GROUP BY customer_key
)
SELECT
    CASE WHEN n_days = 1  THEN '1 visit (one-time buyer)'
         WHEN n_days = 2  THEN '2 visits'
         WHEN n_days <= 5 THEN '3-5 visits'
         WHEN n_days <= 10 THEN '6-10 visits'
         ELSE '11+ visits' END                              AS visits_in_year,
    COUNT(*)                                              AS customers,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)    AS pct_customers
FROM shopping_days
GROUP BY 1
ORDER BY MIN(n_days);


-- ---------------------------------------------------------------------
-- Query 2. The gaps themselves: typical values (percentiles).
-- LAG() looks at the previous row of the same customer (PARTITION BY),
-- in date order (ORDER BY), so we can subtract "previous visit" from "this visit".
-- ---------------------------------------------------------------------
WITH visits AS (
    SELECT DISTINCT f.customer_key, d.full_date
    FROM analytics_dw.fact_sales f
    JOIN analytics_dw.dim_date d USING (date_key)
),
gaps AS (
    SELECT customer_key,
           full_date - LAG(full_date) OVER (PARTITION BY customer_key ORDER BY full_date) AS gap_days
    FROM visits
)
SELECT
    COUNT(gap_days)                                                AS gaps,
    ROUND(AVG(gap_days), 1)                                        AS avg_gap,
    percentile_cont(0.25) WITHIN GROUP (ORDER BY gap_days)         AS p25,
    percentile_cont(0.50) WITHIN GROUP (ORDER BY gap_days)         AS median,
    percentile_cont(0.75) WITHIN GROUP (ORDER BY gap_days)         AS p75,
    percentile_cont(0.90) WITHIN GROUP (ORDER BY gap_days)         AS p90,
    percentile_cont(0.95) WITHIN GROUP (ORDER BY gap_days)         AS p95
FROM gaps
WHERE gap_days IS NOT NULL;   -- each customer's first visit has no previous visit -> NULL


-- ---------------------------------------------------------------------
-- Query 3. The decision table: "what % of returning customers come back within N days?"
-- Running total (SUM ... OVER ORDER BY) turns a histogram into a cumulative %.
-- ---------------------------------------------------------------------
WITH visits AS (
    SELECT DISTINCT f.customer_key, d.full_date
    FROM analytics_dw.fact_sales f
    JOIN analytics_dw.dim_date d USING (date_key)
),
gaps AS (
    SELECT full_date - LAG(full_date) OVER (PARTITION BY customer_key ORDER BY full_date) AS gap_days
    FROM visits
),
buckets AS (
    SELECT
        CASE WHEN gap_days <= 7   THEN 1
             WHEN gap_days <= 14  THEN 2
             WHEN gap_days <= 30  THEN 3
             WHEN gap_days <= 60  THEN 4
             WHEN gap_days <= 90  THEN 5
             WHEN gap_days <= 120 THEN 6
             WHEN gap_days <= 180 THEN 7
             ELSE 8 END AS bucket_order,
        COUNT(*) AS gaps
    FROM gaps
    WHERE gap_days IS NOT NULL
    GROUP BY 1
)
SELECT
    CASE bucket_order WHEN 1 THEN '1-7 days'    WHEN 2 THEN '8-14 days'
                      WHEN 3 THEN '15-30 days'  WHEN 4 THEN '31-60 days'
                      WHEN 5 THEN '61-90 days'  WHEN 6 THEN '91-120 days'
                      WHEN 7 THEN '121-180 days' ELSE '181+ days' END   AS gap_length,
    gaps,
    ROUND(100.0 * gaps / SUM(gaps) OVER (), 1)                           AS pct_of_gaps,
    ROUND(100.0 * SUM(gaps) OVER (ORDER BY bucket_order)
                / SUM(gaps) OVER (), 1)                                  AS cumulative_pct
FROM buckets
ORDER BY bucket_order;


-- ---------------------------------------------------------------------
-- Query 4. Do frequent and occasional customers behave differently?
-- If the median gap differs a lot by segment, one window may not fit everyone.
-- ---------------------------------------------------------------------
WITH visits AS (
    SELECT DISTINCT f.customer_key, d.full_date
    FROM analytics_dw.fact_sales f
    JOIN analytics_dw.dim_date d USING (date_key)
),
gaps AS (
    SELECT customer_key,
           full_date - LAG(full_date) OVER (PARTITION BY customer_key ORDER BY full_date) AS gap_days,
           COUNT(*) OVER (PARTITION BY customer_key)                                    AS n_days
    FROM visits
)
SELECT
    CASE WHEN n_days = 2  THEN '2 visits'
         WHEN n_days <= 5 THEN '3-5 visits'
         WHEN n_days <= 10 THEN '6-10 visits'
         ELSE '11+ visits' END                                        AS customer_segment,
    COUNT(DISTINCT customer_key)                                    AS customers,
    percentile_cont(0.50) WITHIN GROUP (ORDER BY gap_days)          AS median_gap,
    percentile_cont(0.90) WITHIN GROUP (ORDER BY gap_days)          AS p90_gap
FROM gaps
WHERE gap_days IS NOT NULL
GROUP BY 1
ORDER BY MIN(n_days);
