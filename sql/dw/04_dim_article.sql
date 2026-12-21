-- =====================================================================
-- Phase 2 – dim_article: one row per article (all, sold or not).
-- Keeps the readable names, drops duplicate numeric codes, and adds
-- sales-based attributes (sold flag, typical price, price tier).
-- Rerunnable. Takes ~1 min: it scans the transactions once for prices.
-- =====================================================================

DROP TABLE IF EXISTS analytics_dw.dim_article CASCADE;

CREATE TABLE analytics_dw.dim_article (
    article_key           INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    article_id            TEXT     NOT NULL UNIQUE,   -- e.g. 0108775015 (leading zero matters)
    product_code          TEXT     NOT NULL,          -- one product, many colours/variants
    product_name          TEXT     NOT NULL,
    -- Hierarchy 1: WHO/ where it sits in the store
    index_group           TEXT     NOT NULL,          -- Ladieswear, Menswear, Divided, Baby/Children, Sport
    index_name            TEXT     NOT NULL,
    section               TEXT     NOT NULL,
    department            TEXT     NOT NULL,
    -- Hierarchy 2: WHAT kind of product it is
    product_group         TEXT     NOT NULL,          -- Garment Upper body, Accessories, ...
    product_type          TEXT     NOT NULL,          -- T-shirt, Trousers, Hair ties, ...
    garment_group         TEXT     NOT NULL,
    -- Look
    colour_group          TEXT     NOT NULL,          -- detailed: Light Pink, Dark Blue, ...
    colour_master         TEXT     NOT NULL,          -- simple: Pink, Blue, ...
    colour_tone           TEXT     NOT NULL,          -- Light, Dark, Dusty Light, ...
    graphical_appearance  TEXT     NOT NULL,          -- Solid, Stripe, All over pattern, ...
    description           TEXT,                       -- free text, may be NULL
    -- From sales
    has_sales_in_window   BOOLEAN  NOT NULL,
    typical_price_x590    NUMERIC(8,2),               -- median paid price x 590, NULL if never sold
    price_tier            TEXT     NOT NULL,          -- Budget / Mid / Premium / Not sold
    price_tier_sort       SMALLINT NOT NULL
);

WITH prices AS (
    SELECT article_id,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY price) * 590 AS median_price_x590
    FROM raw_staging.transactions
    GROUP BY article_id
),
a AS (
    -- one cleaning rule for every label: trim spaces, empty/NULL -> 'Unknown'
    SELECT
        article_id,
        product_code::text                                                  AS product_code,
        COALESCE(NULLIF(TRIM(prod_name), ''), 'Unknown')                    AS product_name,
        COALESCE(NULLIF(TRIM(index_group_name), ''), 'Unknown')             AS index_group,
        COALESCE(NULLIF(TRIM(index_name), ''), 'Unknown')                   AS index_name,
        COALESCE(NULLIF(TRIM(section_name), ''), 'Unknown')                 AS section,
        COALESCE(NULLIF(TRIM(department_name), ''), 'Unknown')              AS department,
        COALESCE(NULLIF(TRIM(product_group_name), ''), 'Unknown')           AS product_group,
        COALESCE(NULLIF(TRIM(product_type_name), ''), 'Unknown')            AS product_type,
        COALESCE(NULLIF(TRIM(garment_group_name), ''), 'Unknown')           AS garment_group,
        COALESCE(NULLIF(TRIM(colour_group_name), ''), 'Unknown')            AS colour_group,
        COALESCE(NULLIF(TRIM(perceived_colour_master_name), ''), 'Unknown') AS colour_master,
        COALESCE(NULLIF(TRIM(perceived_colour_value_name), ''), 'Unknown')  AS colour_tone,
        COALESCE(NULLIF(TRIM(graphical_appearance_name), ''), 'Unknown')    AS graphical_appearance,
        NULLIF(TRIM(detail_desc), '')                                       AS description
    FROM raw_staging.articles
)
INSERT INTO analytics_dw.dim_article (
    article_id, product_code, product_name, index_group, index_name, section, department,
    product_group, product_type, garment_group, colour_group, colour_master, colour_tone,
    graphical_appearance, description, has_sales_in_window, typical_price_x590,
    price_tier, price_tier_sort
)
SELECT
    a.*,
    p.article_id IS NOT NULL,
    ROUND(p.median_price_x590::numeric, 2),
    -- tiers based on the common price points found in profiling (9.99 / 19.99 / 29.99 ...)
    CASE WHEN p.article_id IS NULL        THEN 'Not sold'
         WHEN p.median_price_x590 < 10    THEN 'Budget (<10)'
         WHEN p.median_price_x590 < 25    THEN 'Mid (10-25)'
         ELSE 'Premium (25+)' END,
    CASE WHEN p.article_id IS NULL        THEN 4
         WHEN p.median_price_x590 < 10    THEN 1
         WHEN p.median_price_x590 < 25    THEN 2
         ELSE 3 END
FROM a
LEFT JOIN prices p USING (article_id)   -- LEFT: keep articles that never sold
ORDER BY a.article_id;                  -- stable keys on every rebuild

-- ---------------------------------------------------------------------
-- Checks.
-- ---------------------------------------------------------------------
SELECT COUNT(*)                                     AS articles,
       COUNT(*) FILTER (WHERE has_sales_in_window)  AS sold_articles,
       COUNT(DISTINCT product_code)                 AS products
FROM analytics_dw.dim_article;

SELECT price_tier, COUNT(*) AS articles,
       MIN(typical_price_x590) AS min_price, MAX(typical_price_x590) AS max_price
FROM analytics_dw.dim_article
GROUP BY price_tier, price_tier_sort  ORDER BY price_tier_sort;

-- The drill-down path for the dashboard
SELECT index_group, product_group, COUNT(*) AS articles
FROM analytics_dw.dim_article
GROUP BY 1, 2 ORDER BY 1, 3 DESC;
