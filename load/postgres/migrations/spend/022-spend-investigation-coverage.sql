CREATE VIEW plow_read.spend_investigation_coverage AS
SELECT publication.window_start_ms, publication.cutoff_ms, publication.published_at,
       publication.attribution_revision, publication.pricing_revision,
       publication.summary ? 'ciInvestigation' AS available,
       investigation."ciSourcePartial" AS ci_source_partial,
       investigation."spendSourcePartial" AS spend_source_partial,
       investigation."targetPartial" AS target_partial,
       investigation."exactActionRequests" AS exact_action_requests,
       investigation."knownRunTargetRequests" AS known_run_target_requests,
       investigation."matchedRequests" AS matched_requests,
       investigation."pricedRequests" AS priced_match_requests,
       investigation."estimatedUsdNano" AS estimated_usd_nano,
       CASE WHEN investigation.workflows IS NOT NULL THEN coalesce(plow.matched_requests, 0) END AS plow_matched_requests,
       CASE WHEN investigation.workflows IS NOT NULL THEN coalesce(plow.priced_match_requests, 0) END AS plow_priced_match_requests,
       plow.estimated_usd_nano AS plow_estimated_usd_nano
FROM plow_load.spend publication
LEFT JOIN LATERAL jsonb_to_record(publication.summary->'ciInvestigation') AS investigation(
    "ciSourcePartial" boolean, "spendSourcePartial" boolean, "targetPartial" boolean,
    "exactActionRequests" bigint, "knownRunTargetRequests" bigint, "matchedRequests" bigint,
    "pricedRequests" bigint, "estimatedUsdNano" bigint, workflows jsonb
) ON true
LEFT JOIN LATERAL (
    SELECT sum(workflow."matchedRequests")::bigint AS matched_requests,
           sum(workflow."pricedRequests")::bigint AS priced_match_requests,
           sum(workflow."estimatedUsdNano")::bigint AS estimated_usd_nano
    FROM jsonb_to_recordset(investigation.workflows) AS workflow(
        repository text, "matchedRequests" bigint, "pricedRequests" bigint, "estimatedUsdNano" bigint
    )
    WHERE workflow.repository = 'tryapparent/plow'
) AS plow ON true;

GRANT SELECT ON plow_read.spend_investigation_coverage TO plow_reader;
