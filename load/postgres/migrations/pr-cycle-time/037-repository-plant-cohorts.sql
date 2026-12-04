CREATE VIEW plow_read.repository_plant_cohorts AS
SELECT snapshot.cutoff_ms, snapshot.published_at, snapshot.partial AS merge_partial,
       (snapshot.delivery_cycle->>'threadPartial')::boolean AS thread_partial,
       (snapshot.delivery_cycle->>'usagePartial')::boolean AS usage_partial,
       score.repository, score.recent, score.prior,
       coalesce(score.preceding, '50') AS preceding,
       score."plantBps" AS plant_bps, score."qualityBps" AS quality_bps,
       score."timeBeforeBps" AS time_before_bps, score."timeAfterBps" AS time_after_bps,
       score."spendBeforeBps" AS spend_before_bps, score."spendAfterBps" AS spend_after_bps
FROM plow_load.pr_cycle_time snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.delivery_cycle->'plant') AS score(
    repository text, recent jsonb, prior jsonb, preceding text, "plantBps" int, "qualityBps" int,
    "timeBeforeBps" int, "timeAfterBps" int, "spendBeforeBps" int, "spendAfterBps" int
);

GRANT SELECT ON plow_read.repository_plant_cohorts TO plow_reader;

-- Keep the existing default comparison available to readers of older publications.
CREATE OR REPLACE VIEW plow_read.repository_plant AS
SELECT cutoff_ms, published_at, merge_partial, thread_partial, usage_partial, repository, recent, prior,
       plant_bps, quality_bps, time_before_bps, time_after_bps, spend_before_bps, spend_after_bps
FROM plow_read.repository_plant_cohorts
WHERE preceding = '50';
