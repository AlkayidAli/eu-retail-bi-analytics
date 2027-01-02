-- =====================================================================
-- Phase 3 – fact_customer_predictions: churn scores per customer.
-- Filled by ml/score_customers.py (which runs this file first).
-- One row per customer scored at `scored_as_of`.
-- =====================================================================

DROP TABLE IF EXISTS analytics_dw.fact_customer_predictions;

CREATE TABLE analytics_dw.fact_customer_predictions (
    customer_key        INTEGER       NOT NULL,
    scored_as_of        DATE          NOT NULL,   -- features use purchases before this date
    churn_probability   NUMERIC(6,4)  NOT NULL,   -- P(no purchase in the next 90 days)
    risk_decile         SMALLINT      NOT NULL,   -- 1 = riskiest 10% ... 10 = safest 10%
    risk_band           TEXT          NOT NULL,   -- High (>= 0.70) / Medium (0.40-0.70) / Low (< 0.40)
    expected_90d_spend  NUMERIC(12,2) NOT NULL,   -- historical spend rate scaled to 90 days (price x 590)
    revenue_at_risk     NUMERIC(12,2) NOT NULL,   -- churn_probability x expected_90d_spend
    model_version       TEXT          NOT NULL
);
