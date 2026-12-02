CREATE OR REPLACE VIEW plow_read.spend_receipts AS
SELECT snapshot.cutoff_ms, receipt."sessionId" AS session_id, receipt."timestampMs" AS timestamp_ms,
       receipt."eventId" AS event_id, receipt.status, receipt."estimatedUsdNano" AS estimated_usd_nano,
       receipt."usageGap" AS usage_gap, receipt.activity, receipt."activityStatus" AS activity_status,
       receipt.reference, receipt."activityReference" AS activity_reference,
       receipt."sourceAction" AS source_action
FROM plow_load.spend snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.samples) AS receipt(
    "sessionId" text, "timestampMs" bigint, "eventId" text, status text, "estimatedUsdNano" bigint,
    "usageGap" boolean, activity text, "activityStatus" text, reference jsonb, "activityReference" jsonb,
    "sourceAction" jsonb
);
