-- =====================================================================
-- Phase 2 – dim_channel: the two sales channels
-- channel 2 = Online was confirmed in profiling (Christmas Day: 99.7% channel 2;
-- store sales drop to 0 during the spring 2020 closure).
-- =====================================================================

DROP TABLE IF EXISTS analytics_dw.dim_channel CASCADE;

CREATE TABLE analytics_dw.dim_channel (
    channel_key   SMALLINT PRIMARY KEY,
    channel_id    SMALLINT NOT NULL UNIQUE,   -- code used in the source data
    channel_name  TEXT     NOT NULL
);

INSERT INTO analytics_dw.dim_channel (channel_key, channel_id, channel_name) VALUES
    (1, 1, 'Store'),
    (2, 2, 'Online');

SELECT * FROM analytics_dw.dim_channel;
