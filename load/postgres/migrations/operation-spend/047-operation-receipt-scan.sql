-- A single receipt expansion keeps the daily-only scan on the same plan shape
-- as the original view. Only a certified historical slice supplies more rows.
CREATE OR REPLACE VIEW plow_read.operation_spend_receipts AS
SELECT snapshot.cutoff_ms, receipt."sessionId" AS session_id, receipt."timestampMs" AS timestamp_ms,
       receipt."eventId" AS event_id, receipt.status, receipt."estimatedUsdNano" AS estimated_usd_nano,
       receipt."usageGap" AS usage_gap, receipt.activity, receipt."activityStatus" AS activity_status,
       receipt.reference, receipt."activityReference" AS activity_reference,
       receipt."sourceAction" AS source_action
FROM plow_load.spend snapshot
JOIN plow_read.operation_spend_publication history USING (cutoff_ms)
CROSS JOIN LATERAL jsonb_to_recordset(
    CASE WHEN history.window_start_ms < snapshot.window_start_ms THEN
        snapshot.samples || jsonb_path_query_array(snapshot.summary->'operationHistory'->'samples',
            '$[*] ? (@.timestampMs >= $from && @.timestampMs < $to)',
            jsonb_build_object('from', history.window_start_ms, 'to', snapshot.window_start_ms))
    ELSE snapshot.samples END
) AS receipt(
    "sessionId" text, "timestampMs" bigint, "eventId" text, status text, "estimatedUsdNano" bigint,
    "usageGap" boolean, activity text, "activityStatus" text, reference jsonb, "activityReference" jsonb,
    "sourceAction" jsonb
);
