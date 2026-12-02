CREATE VIEW plow_read.spend_by_hour AS
SELECT snapshot.cutoff_ms, hour."hourMs" AS hour_ms, hour."pointMs" AS point_ms, hour.hourly, hour.cumulative
FROM plow_load.spend snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.summary->'hours') AS hour(
    "hourMs" bigint, "pointMs" bigint, hourly jsonb, cumulative jsonb
);

GRANT SELECT ON plow_read.spend_by_hour TO plow_reader;
