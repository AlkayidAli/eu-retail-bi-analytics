-- =====================================================================
-- Phase 3 – Step 2: customer feature table for the churn model
--
-- 1. analytics_dw.customer_features(cutoff, label_end): the feature logic as a
--    reusable function. One row per customer who bought before `cutoff`.
--    Features use only purchases with full_date < cutoff (no leakage).
--    label_* columns are filled only when label_end is given; NULL otherwise.
-- 2. analytics_dw.churn_features: training table built from the function
--      history 2019-09-22 .. 2020-06-23 | label window 2020-06-24 .. 2020-09-22
--
-- Scoring "today" uses the same function: customer_features('2020-09-23', NULL).
-- Rerunnable. Takes a few minutes.
-- =====================================================================

CREATE OR REPLACE FUNCTION analytics_dw.customer_features(p_cutoff DATE, p_label_end DATE DEFAULT NULL)
RETURNS TABLE (
    customer_key        INTEGER,
    recency_days        INTEGER,
    frequency_visits    INTEGER,
    monetary_spend      NUMERIC,
    n_lines             INTEGER,
    total_units         INTEGER,
    avg_spend_per_visit NUMERIC,
    avg_unit_price      NUMERIC,
    n_articles          INTEGER,
    n_product_groups    INTEGER,
    max_line_qty        INTEGER,
    tenure_days         INTEGER,
    avg_gap_days        NUMERIC,
    recency_ratio       NUMERIC,
    is_one_time_buyer   BOOLEAN,
    online_share        NUMERIC,
    sale_period_share   NUMERIC,
    discount_share      NUMERIC,
    visits_last_30d     INTEGER,
    visits_last_90d     INTEGER,
    spend_last_90d      NUMERIC,
    spend_prev_90d      NUMERIC,
    age                 SMALLINT,
    age_band            TEXT,
    club_status         TEXT,
    news_preference     TEXT,
    is_fashion_news     BOOLEAN,
    is_active_comm      BOOLEAN,
    label_churned       INTEGER,
    label_future_spend  NUMERIC
)
LANGUAGE sql STABLE
SET work_mem = '256MB'
AS $$
    WITH
    params AS (
        SELECT p_cutoff AS cutoff, p_label_end AS label_end
    ),

    -- 1. History: every purchase line BEFORE the cutoff, with its date and context
    hist AS (
        SELECT f.customer_key,
               f.article_key,
               d.full_date,
               f.quantity,
               f.revenue_x590,
               f.revenue_x590 / f.quantity                     AS unit_price,
               (ch.channel_name = 'Online')                    AS is_online,
               (d.is_black_week OR d.is_christmas_sale
                OR d.is_january_clearance OR d.is_summer_sale) AS is_sale_period,
               a.product_group
        FROM analytics_dw.fact_sales  f
        JOIN analytics_dw.dim_date    d  USING (date_key)
        JOIN analytics_dw.dim_channel ch USING (channel_key)
        JOIN analytics_dw.dim_article a  USING (article_key)
        CROSS JOIN params p
        WHERE d.full_date < p.cutoff
    ),

    -- 2. Each article's typical (median) price, from history only.
    --    Used to spot purchases made below the usual price = bought on discount.
    article_price AS (
        SELECT article_key,
               percentile_cont(0.5) WITHIN GROUP (ORDER BY unit_price) AS median_price
        FROM hist
        GROUP BY article_key
    ),

    -- 3. One row per customer: behaviour summarized over the history period
    cust AS (
        SELECT h.customer_key,
               MIN(h.full_date)                                  AS first_visit,
               MAX(h.full_date)                                  AS last_visit,
               COUNT(DISTINCT h.full_date)                       AS n_visits,
               COUNT(*)                                          AS n_lines,
               SUM(h.quantity)                                   AS total_units,
               SUM(h.revenue_x590)                               AS total_spend,
               COUNT(DISTINCT h.article_key)                     AS n_articles,
               COUNT(DISTINCT h.product_group)                   AS n_product_groups,
               MAX(h.quantity)                                   AS max_line_qty,
               SUM(h.quantity) FILTER (WHERE h.is_online)        AS online_units,
               SUM(h.quantity) FILTER (WHERE h.is_sale_period)   AS sale_period_units,
               SUM(h.quantity) FILTER (WHERE h.unit_price < 0.9 * ap.median_price) AS discount_units,
               -- recent trend: last 90 days vs the 90 days before that
               COUNT(DISTINCT h.full_date) FILTER (WHERE h.full_date >= p.cutoff - 30)  AS visits_last_30d,
               COUNT(DISTINCT h.full_date) FILTER (WHERE h.full_date >= p.cutoff - 90)  AS visits_last_90d,
               SUM(h.revenue_x590)         FILTER (WHERE h.full_date >= p.cutoff - 90)  AS spend_last_90d,
               SUM(h.revenue_x590)         FILTER (WHERE h.full_date >= p.cutoff - 180
                                                     AND h.full_date <  p.cutoff - 90)  AS spend_prev_90d
        FROM hist h
        JOIN article_price ap USING (article_key)
        CROSS JOIN params p
        GROUP BY h.customer_key
    ),

    -- 4. The answer: who bought again in the 90-day label window
    future AS (
        SELECT f.customer_key,
               SUM(f.revenue_x590) AS future_spend
        FROM analytics_dw.fact_sales f
        JOIN analytics_dw.dim_date d USING (date_key)
        CROSS JOIN params p
        WHERE d.full_date BETWEEN p.cutoff AND p.label_end
        GROUP BY f.customer_key
    )

    SELECT
        c.customer_key::int,

        -- RFM
        (p.cutoff - c.last_visit)::int                              AS recency_days,
        c.n_visits::int                                             AS frequency_visits,
        ROUND(c.total_spend, 2)                                     AS monetary_spend,
        -- size and spread of shopping
        c.n_lines::int,
        c.total_units::int,
        ROUND(c.total_spend / c.n_visits, 2)                        AS avg_spend_per_visit,
        ROUND(c.total_spend / c.total_units, 2)                     AS avg_unit_price,
        c.n_articles::int,
        c.n_product_groups::int,
        c.max_line_qty::int,
        -- rhythm: average gap = time between first and last visit / number of gaps
        (p.cutoff - c.first_visit)::int                             AS tenure_days,
        CASE WHEN c.n_visits > 1
             THEN ROUND((c.last_visit - c.first_visit)::numeric / (c.n_visits - 1), 1) END
                                                                    AS avg_gap_days,
        CASE WHEN c.n_visits > 1 AND c.last_visit > c.first_visit
             THEN ROUND((p.cutoff - c.last_visit)
                        / ((c.last_visit - c.first_visit)::numeric / (c.n_visits - 1)), 2) END
                                                                    AS recency_ratio,
        (c.n_visits = 1)                                            AS is_one_time_buyer,
        -- how they shop (shares between 0 and 1)
        ROUND(COALESCE(c.online_units, 0)::numeric      / c.total_units, 3) AS online_share,
        ROUND(COALESCE(c.sale_period_units, 0)::numeric / c.total_units, 3) AS sale_period_share,
        ROUND(COALESCE(c.discount_units, 0)::numeric    / c.total_units, 3) AS discount_share,
        -- recent trend
        c.visits_last_30d::int,
        c.visits_last_90d::int,
        ROUND(COALESCE(c.spend_last_90d, 0), 2)                     AS spend_last_90d,
        ROUND(COALESCE(c.spend_prev_90d, 0), 2)                     AS spend_prev_90d,
        -- profile (static attributes from dim_customer)
        dc.age,
        dc.age_band,
        dc.club_status,
        dc.news_preference,
        dc.is_fashion_news,
        dc.is_active_comm,

        -- LABELS (answers, not inputs)
        CASE WHEN p.label_end IS NOT NULL THEN (fu.customer_key IS NULL)::int END     AS label_churned,
        CASE WHEN p.label_end IS NOT NULL THEN ROUND(COALESCE(fu.future_spend, 0), 2) END AS label_future_spend
    FROM cust c
    CROSS JOIN params p
    JOIN analytics_dw.dim_customer dc USING (customer_key)
    LEFT JOIN future fu USING (customer_key);   -- LEFT: no future purchase = churned
$$;


-- Training table: features up to 2020-06-23, label = no purchase 2020-06-24 .. 2020-09-22
DROP TABLE IF EXISTS analytics_dw.churn_features;

CREATE TABLE analytics_dw.churn_features AS
SELECT * FROM analytics_dw.customer_features(DATE '2020-06-24', DATE '2020-09-22');

ALTER TABLE analytics_dw.churn_features ADD PRIMARY KEY (customer_key);
ANALYZE analytics_dw.churn_features;

-- ---------------------------------------------------------------------
-- Checks
-- ---------------------------------------------------------------------
-- A. Size and churn rate
SELECT COUNT(*)                                           AS customers,
       SUM(label_churned)                                 AS churned,
       ROUND(100.0 * AVG(label_churned), 1)               AS churn_rate_pct,
       ROUND(100.0 * AVG(is_one_time_buyer::int), 1)      AS one_time_buyer_pct
FROM analytics_dw.churn_features;

-- B. Leakage check: nobody's last visit may be on/after the cutoff -> min recency must be >= 1
SELECT MIN(recency_days) AS min_recency_must_be_ge_1,
       MAX(recency_days) AS max_recency,
       MAX(tenure_days)  AS max_tenure
FROM analytics_dw.churn_features;

-- C. Does churn rate rise with recency? (it should – this is the strongest signal)
SELECT CASE WHEN recency_days <= 30  THEN '1: 0-30 days'
            WHEN recency_days <= 90  THEN '2: 31-90 days'
            WHEN recency_days <= 180 THEN '3: 91-180 days'
            ELSE '4: 181+ days' END            AS days_since_last_visit,
       COUNT(*)                                AS customers,
       ROUND(100.0 * AVG(label_churned), 1)    AS churn_rate_pct
FROM analytics_dw.churn_features
GROUP BY 1 ORDER BY 1;

-- D. Missing values (only avg_gap_days / recency_ratio for one-time buyers, and age)
SELECT COUNT(*) FILTER (WHERE avg_gap_days IS NULL)  AS null_avg_gap,
       COUNT(*) FILTER (WHERE recency_ratio IS NULL) AS null_recency_ratio,
       COUNT(*) FILTER (WHERE age IS NULL)           AS null_age
FROM analytics_dw.churn_features;
