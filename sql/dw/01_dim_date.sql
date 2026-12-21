-- =====================================================================
-- Phase 2 – dim_date: one row per calendar day in the analysis window
-- Rerunnable: drops and rebuilds the table.
-- Event periods come from Phase 1 profiling (see README "Findings").
-- =====================================================================

DROP TABLE IF EXISTS analytics_dw.dim_date CASCADE;

CREATE TABLE analytics_dw.dim_date (
    date_key              INTEGER     PRIMARY KEY,   -- e.g. 20191129 (readable surrogate key)
    full_date             DATE        NOT NULL UNIQUE,
    day_of_week           SMALLINT    NOT NULL,      -- ISO: 1 = Monday … 7 = Sunday
    day_name              TEXT        NOT NULL,
    is_weekend            BOOLEAN     NOT NULL,
    iso_week              SMALLINT    NOT NULL,
    month_num             SMALLINT    NOT NULL,
    month_name            TEXT        NOT NULL,
    year_month            TEXT        NOT NULL,      -- '2019-11' sorts correctly as text
    quarter               SMALLINT    NOT NULL,
    year                  SMALLINT    NOT NULL,
    is_complete_month     BOOLEAN     NOT NULL,      -- false for the partial Sept months
    is_black_week         BOOLEAN     NOT NULL,
    is_christmas_sale     BOOLEAN     NOT NULL,
    is_january_clearance  BOOLEAN     NOT NULL,
    is_summer_sale        BOOLEAN     NOT NULL,
    is_store_closure      BOOLEAN     NOT NULL,
    season_event          TEXT        NOT NULL       -- one readable label per day
);

WITH params AS (
    SELECT DATE '2019-09-22' AS window_start,
           DATE '2020-09-22' AS window_end
),
-- Business calendar: edit dates here, not in the logic below.
-- priority decides the label when periods overlap (lower wins).
events (event_name, start_date, end_date, priority) AS (
    VALUES
        ('Online campaign',     DATE '2019-09-28', DATE '2019-09-28', 1),  -- 5x online spike, no markdown
        ('Easter online spike', DATE '2020-04-11', DATE '2020-04-11', 1),
        ('Black Week',          DATE '2019-11-28', DATE '2019-12-02', 2),  -- Thu–Mon incl. Cyber Monday
        ('Christmas sale',      DATE '2019-12-18', DATE '2019-12-24', 2),
        ('January clearance',   DATE '2019-12-26', DATE '2020-01-12', 2),
        ('Summer sale',         DATE '2020-06-01', DATE '2020-07-31', 3),  -- month-level: lowest avg price
        ('Store closure',       DATE '2020-03-20', DATE '2020-05-05', 4)   -- store sales = 0
),
days AS (
    SELECT gs::date AS d
    FROM params, generate_series(window_start, window_end, INTERVAL '1 day') AS gs
)
INSERT INTO analytics_dw.dim_date
SELECT
    to_char(d, 'YYYYMMDD')::int,
    d,
    EXTRACT(ISODOW  FROM d)::smallint,
    to_char(d, 'FMDay'),
    EXTRACT(ISODOW  FROM d) IN (6, 7),
    EXTRACT(WEEK    FROM d)::smallint,
    EXTRACT(MONTH   FROM d)::smallint,
    to_char(d, 'FMMonth'),
    to_char(d, 'YYYY-MM'),
    EXTRACT(QUARTER FROM d)::smallint,
    EXTRACT(YEAR    FROM d)::smallint,
    -- a month is complete if its first AND last day are inside the window
    date_trunc('month', d)::date >= p.window_start
        AND (date_trunc('month', d) + INTERVAL '1 month - 1 day')::date <= p.window_end,
    EXISTS (SELECT 1 FROM events e WHERE e.event_name = 'Black Week'        AND d BETWEEN e.start_date AND e.end_date),
    EXISTS (SELECT 1 FROM events e WHERE e.event_name = 'Christmas sale'    AND d BETWEEN e.start_date AND e.end_date),
    EXISTS (SELECT 1 FROM events e WHERE e.event_name = 'January clearance' AND d BETWEEN e.start_date AND e.end_date),
    EXISTS (SELECT 1 FROM events e WHERE e.event_name = 'Summer sale'       AND d BETWEEN e.start_date AND e.end_date),
    EXISTS (SELECT 1 FROM events e WHERE e.event_name = 'Store closure'     AND d BETWEEN e.start_date AND e.end_date),
    COALESCE(
        (SELECT e.event_name FROM events e
          WHERE d BETWEEN e.start_date AND e.end_date
          ORDER BY e.priority LIMIT 1),
        'Regular day')
FROM days CROSS JOIN params p;

-- Quick check: expect 367 days, 11 complete months
SELECT COUNT(*) AS days,
       COUNT(DISTINCT year_month) FILTER (WHERE is_complete_month) AS complete_months,
       MIN(full_date) AS first_day, MAX(full_date) AS last_day
FROM analytics_dw.dim_date;

SELECT season_event, COUNT(*) AS days, MIN(full_date) AS from_day, MAX(full_date) AS to_day
FROM analytics_dw.dim_date
GROUP BY season_event
ORDER BY from_day;
