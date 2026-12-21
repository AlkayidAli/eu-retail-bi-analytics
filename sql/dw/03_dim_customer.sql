-- =====================================================================
-- Phase 2 – dim_customer: one row per registered customer (all 1.37M,
-- including those who bought nothing in the window).
-- Cleaning rules come from Phase 1 profiling (see README "Findings").
-- Rerunnable. Takes ~1 min: it scans the transactions once for activity.
-- =====================================================================

DROP TABLE IF EXISTS analytics_dw.dim_customer CASCADE;

CREATE TABLE analytics_dw.dim_customer (
    customer_key            INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,  -- small surrogate key
    customer_id             TEXT     NOT NULL UNIQUE,   -- 64-char source hash (natural key)
    age                     SMALLINT,                   -- NULL = unknown
    age_band                TEXT     NOT NULL,
    age_band_sort           SMALLINT NOT NULL,          -- so Power BI sorts bands correctly
    club_status             TEXT     NOT NULL,          -- Active / Pre-create / Left club / Unknown
    news_preference         TEXT     NOT NULL,          -- Subscribed / Opted out / Unknown
    news_frequency          TEXT     NOT NULL,          -- detail: Regularly / Monthly / None / Unknown
    is_fashion_news         BOOLEAN  NOT NULL,          -- source FN: only 1 or blank, blank = no
    is_active_comm          BOOLEAN  NOT NULL,          -- source Active: same rule
    postal_code             TEXT,                       -- anonymized hash, kept for possible grouping
    has_purchase_in_window  BOOLEAN  NOT NULL,          -- "customer" vs "active customer"
    first_purchase_date     DATE,                       -- within the window, NULL if none
    last_purchase_date      DATE,
    is_possible_bulk_buyer  BOOLEAN  NOT NULL           -- any line with 20+ units of one article
);

WITH lines AS (
    -- same grain as fact_sales: one customer, one day, one article, one channel
    SELECT customer_id, t_dat::date AS d, COUNT(*) AS qty
    FROM raw_staging.transactions
    GROUP BY customer_id, t_dat, article_id, sales_channel_id
),
activity AS (
    SELECT customer_id,
           MIN(d)   AS first_purchase_date,
           MAX(d)   AS last_purchase_date,
           MAX(qty) AS max_line_qty
    FROM lines
    GROUP BY customer_id
)
INSERT INTO analytics_dw.dim_customer (
    customer_id, age, age_band, age_band_sort, club_status, news_preference,
    news_frequency, is_fashion_news, is_active_comm, postal_code,
    has_purchase_in_window, first_purchase_date, last_purchase_date, is_possible_bulk_buyer
)
SELECT
    c.customer_id,
    c.age::smallint,
    CASE WHEN c.age IS NULL THEN 'Unknown'
         WHEN c.age < 25    THEN '16-24'
         WHEN c.age < 35    THEN '25-34'
         WHEN c.age < 45    THEN '35-44'
         WHEN c.age < 55    THEN '45-54'
         ELSE '55+' END,
    CASE WHEN c.age IS NULL THEN 6
         WHEN c.age < 25    THEN 1
         WHEN c.age < 35    THEN 2
         WHEN c.age < 45    THEN 3
         WHEN c.age < 55    THEN 4
         ELSE 5 END,
    CASE UPPER(c.club_member_status)
         WHEN 'ACTIVE'     THEN 'Active'
         WHEN 'PRE-CREATE' THEN 'Pre-create'
         WHEN 'LEFT CLUB'  THEN 'Left club'
         ELSE 'Unknown' END,
    -- NONE = chose not to receive news; NULL = we don't know. Keep them apart.
    CASE WHEN UPPER(c.fashion_news_frequency) IN ('REGULARLY', 'MONTHLY') THEN 'Subscribed'
         WHEN UPPER(c.fashion_news_frequency) = 'NONE'                    THEN 'Opted out'
         ELSE 'Unknown' END,
    CASE UPPER(c.fashion_news_frequency)
         WHEN 'REGULARLY' THEN 'Regularly'
         WHEN 'MONTHLY'   THEN 'Monthly'
         WHEN 'NONE'      THEN 'None'
         ELSE 'Unknown' END,
    COALESCE(c."FN", 0) = 1,
    COALESCE(c."Active", 0) = 1,
    c.postal_code,
    a.customer_id IS NOT NULL,
    a.first_purchase_date,
    a.last_purchase_date,
    COALESCE(a.max_line_qty, 0) >= 20
FROM raw_staging.customers c
LEFT JOIN activity a USING (customer_id)   -- LEFT: keep customers with no purchases
ORDER BY c.customer_id;                    -- stable order -> same keys on every rebuild

-- ---------------------------------------------------------------------
-- Checks (compare with Phase 1 profiling)
-- Expect: 1,371,980 customers · 995,078 with purchases ·
--         Subscribed 478,258 · Opted out 877,711 · Unknown 16,011
-- ---------------------------------------------------------------------
SELECT COUNT(*)                                        AS customers,
       COUNT(*) FILTER (WHERE has_purchase_in_window)  AS active_customers,
       COUNT(*) FILTER (WHERE is_possible_bulk_buyer)  AS possible_bulk_buyers,
       COUNT(*) FILTER (WHERE is_fashion_news)         AS fashion_news_flag
FROM analytics_dw.dim_customer;

SELECT 'news_preference' AS attribute, news_preference AS value, COUNT(*) FROM analytics_dw.dim_customer GROUP BY 2
UNION ALL
SELECT 'club_status', club_status, COUNT(*) FROM analytics_dw.dim_customer GROUP BY 2
UNION ALL
SELECT 'age_band', age_band, COUNT(*) FROM analytics_dw.dim_customer GROUP BY 2
ORDER BY 1, 3 DESC;
