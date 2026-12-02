CREATE VIEW plow_read.spend_opportunities AS
SELECT publication.window_start_ms, publication.cutoff_ms, publication.published_at,
       publication.attribution_revision, publication.pricing_revision,
       publication.summary#>>'{spendOpportunities,revision}' AS ranking_revision,
       publication.summary ? 'spendOpportunities' AS available,
       publication.partial AS partial_usage,
       (publication.summary#>>'{ciInvestigation,ciSourcePartial}')::boolean AS partial_ci,
       (publication.summary#>>'{ciInvestigation,targetPartial}')::boolean AS partial_targets,
       (publication.summary#>>'{spendOpportunities,unverifiedRuns}')::bigint AS unverified_runs,
       (publication.summary#>>'{spendOpportunities,ambiguousRequests}')::bigint AS ambiguous_requests,
       jsonb_array_length(publication.summary#>'{spendOpportunities,candidates}') AS candidate_count,
       row.position, row.candidate->>'repository' AS repository, row.candidate->>'workflowId' AS workflow_id,
       (row.candidate->>'recoveredRuns')::bigint AS recovered_runs,
       (row.candidate->>'exampleRunId') AS example_run_id,
       (row.candidate->>'failedAttempt')::bigint AS failed_attempt,
       (row.candidate->>'recoveredAtMs')::bigint AS recovered_at_ms,
       (row.candidate->>'matchedRequests')::bigint AS matched_requests,
       (row.candidate->>'pricedRequests')::bigint AS priced_requests,
       (row.candidate->>'pricedRuns')::bigint AS priced_runs,
       (row.candidate->>'associatedUsdNano')::bigint AS associated_usd_nano
FROM plow_load.spend publication
LEFT JOIN LATERAL jsonb_array_elements(publication.summary#>'{spendOpportunities,candidates}')
  WITH ORDINALITY AS row(candidate, position) ON true;

GRANT SELECT ON plow_read.spend_opportunities TO plow_reader;

CREATE VIEW plow_read.spend_opportunity_receipts AS
SELECT receipt.*, opportunity.attribution_revision, opportunity.pricing_revision, opportunity.ranking_revision,
       opportunity.partial_usage, opportunity.partial_ci, opportunity.partial_targets,
       opportunity.unverified_runs, opportunity.ambiguous_requests,
       receipt.estimated_usd_nano IS NULL AS estimate_unknown
FROM plow_read.spend_ci_investigation_receipts receipt
JOIN plow_read.spend_opportunities opportunity USING (cutoff_ms, repository, workflow_id)
WHERE opportunity.position IS NOT NULL;

GRANT SELECT ON plow_read.spend_opportunity_receipts TO plow_reader;
