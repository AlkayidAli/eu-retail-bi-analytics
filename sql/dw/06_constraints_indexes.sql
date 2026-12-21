-- =====================================================================
-- Phase 2 – Keys and indexes on fact_sales (added AFTER loading: much faster
-- than checking 13.5M rows one by one during the insert).
-- Rerunnable: drops each constraint/index first if it exists.
-- =====================================================================

SET maintenance_work_mem = '512MB';   -- faster index builds, this session only

-- 1. Primary key = the grain. If any two rows shared the same
--    day/customer/article/channel, this would FAIL – so it also proves the grain.
ALTER TABLE analytics_dw.fact_sales DROP CONSTRAINT IF EXISTS pk_fact_sales;
ALTER TABLE analytics_dw.fact_sales
    ADD CONSTRAINT pk_fact_sales PRIMARY KEY (date_key, customer_key, article_key, channel_key);
-- (date_key is first, so this index also serves date-range filters)

-- 2. Foreign keys: the database now refuses any sale pointing to a
--    date, customer, article or channel that doesn't exist.
ALTER TABLE analytics_dw.fact_sales DROP CONSTRAINT IF EXISTS fk_fact_date;
ALTER TABLE analytics_dw.fact_sales DROP CONSTRAINT IF EXISTS fk_fact_customer;
ALTER TABLE analytics_dw.fact_sales DROP CONSTRAINT IF EXISTS fk_fact_article;
ALTER TABLE analytics_dw.fact_sales DROP CONSTRAINT IF EXISTS fk_fact_channel;

ALTER TABLE analytics_dw.fact_sales
    ADD CONSTRAINT fk_fact_date     FOREIGN KEY (date_key)     REFERENCES analytics_dw.dim_date (date_key),
    ADD CONSTRAINT fk_fact_customer FOREIGN KEY (customer_key) REFERENCES analytics_dw.dim_customer (customer_key),
    ADD CONSTRAINT fk_fact_article  FOREIGN KEY (article_key)  REFERENCES analytics_dw.dim_article (article_key),
    ADD CONSTRAINT fk_fact_channel  FOREIGN KEY (channel_key)  REFERENCES analytics_dw.dim_channel (channel_key);

-- 3. Extra indexes for the common lookups:
--    per-customer history (churn model) and per-article sales (product views).
--    channel_key has only 2 values, so an index on it would not help.
DROP INDEX IF EXISTS analytics_dw.ix_fact_sales_customer;
DROP INDEX IF EXISTS analytics_dw.ix_fact_sales_article;
CREATE INDEX ix_fact_sales_customer ON analytics_dw.fact_sales (customer_key, date_key);
CREATE INDEX ix_fact_sales_article  ON analytics_dw.fact_sales (article_key);

ANALYZE analytics_dw.fact_sales;

SELECT conname AS constraint_name, contype AS type   -- p = primary key, f = foreign key
FROM pg_constraint
WHERE conrelid = 'analytics_dw.fact_sales'::regclass
ORDER BY contype DESC, conname;
