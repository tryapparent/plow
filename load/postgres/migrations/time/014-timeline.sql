CREATE VIEW plow_read.timeline_publication AS
SELECT cutoff_ms, cutoff_ms - 7200000 AS window_start_ms,
       coalesce((summary->>'timelinePartial')::boolean, true) AS partial,
       published_at
FROM plow_load.critical_path_summary;

CREATE VIEW plow_read.timeline_runs AS
SELECT publication.cutoff_ms, lane."threadKey" AS thread_key, lane."runKey" AS run_key,
       lane.status, lane."startMs" AS start_ms, lane."endMs" AS end_ms, lane.blocks
FROM plow_load.critical_path_summary publication
CROSS JOIN LATERAL jsonb_to_recordset(publication.summary->'timeline') AS lane(
    "threadKey" text, "runKey" text, status text, "startMs" bigint, "endMs" bigint, blocks jsonb
);

CREATE VIEW plow_read.timeline_blocks AS
SELECT run.cutoff_ms, run.thread_key, run.run_key, block."startMs" AS start_ms,
       block."endMs" AS end_ms, block.classification, block."modelMs" AS model_ms, block.segments
FROM plow_read.timeline_runs run
CROSS JOIN LATERAL jsonb_to_recordset(run.blocks) AS block(
    "startMs" bigint, "endMs" bigint, classification text, "modelMs" bigint, segments jsonb
);

GRANT SELECT ON plow_read.timeline_publication, plow_read.timeline_runs, plow_read.timeline_blocks TO plow_reader;
