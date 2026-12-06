import assert from "node:assert/strict";
import { publish, read, reader, receipt } from "./fixture-client.ts";
import { verifyModelSpend } from "./model-spend-proof.ts";

const cutoff = 1796000100000;
const totals = { estimatedUsdNano: 310000, implementationUsdNano: 310000, pricedRequests: 1,
  unpricedReceipts: 0, unattributedRequests: 0, usageRequests: 1, reportedTokens: 150 };
const batch = {
  cutoffMs: cutoff, windowStartMs: cutoff - 604800000, pricingRevision: "price-fixture",
  attributionRevision: "activity-fixture", partial: false, unresolvedReceipts: 0,
  summary: {
    totals, categories: [{ activity: "Implement", totals }],
    anomalyCoverage: { status:"outliers", recentGroups:2, eligibleGroups:1, sourcePartial:false },
    providers: [{ provider: "openai", requestCount: 1 }],
    days: [{ dayMs: cutoff - 20000, pointMs: cutoff, daily: totals, cumulative: totals }],
    anomalies: [{ metric: "estimated_usd_nano", category: "Implement", activity: "File editing",
      timestampMs: cutoff - 10000, observed: 310000, baseline: 200000, sampleSize: 5,
      deviationBasisPoints: 5500, reference: { lineSha256: "fixture-usage" } }],
  },
  samples: [{
    sessionId: "session-fixture", timestampMs: cutoff - 10000, eventId: "usage-fixture",
    status: "estimated", estimatedUsdNano: 310000, usageGap: false, activity: "Implement",
    activityStatus: "classified", reference: { lineSha256: "fixture-usage" },
    activityReference: { lineSha256: "fixture-edit" },
  }],
};

assert.equal(read("SELECT count(*) FROM plow_read.spend_latest"), "0");
const original = receipt(batch);
assert.deepEqual(receipt(batch), original);
assert.equal(read("SELECT count(*) FROM plow_read.spend_by_hour"), "0");
assert.equal(read(`
  SELECT d.cumulative = s.totals AND a.totals = s.totals
  FROM plow_read.spend_latest s JOIN plow_read.spend_by_activity a USING (cutoff_ms)
  JOIN plow_read.spend_by_day d USING (cutoff_ms)
`), "t");
assert.equal(read("SELECT activity_reference->>'lineSha256' FROM plow_read.spend_receipts"), "fixture-edit");
assert.equal(read("SELECT source_action IS NULL FROM plow_read.spend_receipts"), "t");
assert.equal(read("SELECT count(*) FROM plow_read.spend_ci_recovery_receipts"), "0");
assert.equal(read("SELECT count(*) FROM plow_read.spend_ci_investigation_receipts"), "0");
assert.equal(read("SELECT available FROM plow_read.spend_ci_investigation_coverage"), "f");
assert.equal(read(`SELECT NOT available AND exact_action_requests IS NULL AND plow_matched_requests IS NULL
  AND observed_receipts IS NULL AND priced_receipts IS NULL AND match_exclusions IS NULL
  AND NOT has_table_privilege('plow_dashboard', 'plow_read.spend_investigation_coverage', 'UPDATE')
  FROM plow_read.spend_investigation_coverage`), "t");
assert.equal(read("SELECT available FROM plow_read.spend_opportunities"), "f");
assert.equal(read("SELECT provider || '|' || request_count || '|' || eligible_requests FROM plow_read.spend_by_provider"), "openai|1|1");
assert.equal(read(`
  SELECT concat_ws('|', coverage.status, coverage.recent_groups, coverage.eligible_groups, coverage.source_partial,
                        spend.priced_requests, spend.unpriced_receipts, spend.unattributed_requests, spend.unattributed_usd_nano)
  FROM plow_read.activity_anomaly_coverage coverage JOIN plow_read.spend_attribution_coverage spend USING (cutoff_ms)
  WHERE coverage.kind='spend'
`), "outliers|2|1|f|1|0|0|0");
assert.equal(read(`
  SELECT concat_ws('|', a.activity, a.observed, a.baseline, a.sample_size, a.deviation_basis_points)
  FROM plow_read.spend_anomalies a JOIN plow_read.spend_receipts r USING (cutoff_ms, reference)
`), "File editing|310000|200000|5|5500");
assert.equal(read("SELECT recent_sample_size IS NULL AND recent_per_observation IS NULL FROM plow_read.spend_anomalies"), "t");
assert.match(publish({ ...batch, partial: true }).stderr, /23505/);
assert.match(publish(batch, reader).stderr, /42501/);

const witnessed = { ...batch, windowStartMs: cutoff + 1 - 86400000, cutoffMs: cutoff + 1,
  summary: {
    ...batch.summary,
    anomalies: batch.summary.anomalies.map(anomaly=>({...anomaly,
      comparison:{recentSampleSize:1,priorPerObservation:200000,recentPerObservation:310000}})),
    hours: [{ hourMs: cutoff - cutoff % 3600000, pointMs: cutoff + 1, hourly: totals, cumulative: totals }],
    ciRecoveryEvidence: [{
      repository: "tryapparent/plow", workflowId: "10", runId: "20", headSha: "a".repeat(40),
      failed: { attempt: 1, lastJobCompletedMs: cutoff - 20000, receipt: "fixture-failed-attempt" },
      recovered: { attempt: 2, lastJobCompletedMs: cutoff - 10000, receipt: "fixture-recovered-attempt" },
    }],
    ciInvestigation: { ciSourcePartial:false, spendSourcePartial:true, targetPartial:false,
      exactActionRequests:4, knownRunTargetRequests:3, matchedRequests:1, pricedRequests:1, estimatedUsdNano:310000,
      coverage: { observedReceipts:6, pricedReceipts:2, ambiguousReceiptIds:1,
        exclusions: { no_exact_action:2, unknown_literal_target:1, unknown_ci_run:1, ambiguous_ci_clock:1 } },
      workflows: [{ repository:"tryapparent/plow", workflowId:"10", matchedRequests:1, pricedRequests:1, estimatedUsdNano:310000 }],
    },
    spendOpportunities: { revision:"ci-recovery-opportunities-v1", unverifiedRuns:1, ambiguousRequests:0, candidates:[
      { repository:"tryapparent/plow", workflowId:"10", recoveredRuns:2, associatedUsdNano:310000 },
      { repository:"fixture/unpriced", workflowId:"30", recoveredRuns:3, associatedUsdNano:null },
    ] },
    ciInvestigationEvidence: [{
      repository: "tryapparent/plow", workflowId: "10", runId: "20", headSha: "a".repeat(40),
      actionTimestampMs: cutoff - 15000, failedAtMs: cutoff - 20000, recoveredAtMs: cutoff - 10000,
      failedAttempt: 1, failedReceipt: "fixture-failed-attempt", recoveredAttempt: 2, recoveredReceipt: "fixture-recovered-attempt",
      requestedAttempt: "1", sessionId: "session-fixture", eventId: "usage-fixture",
    }, {
      repository: "tryapparent/plow", workflowId: "10", runId: "20", headSha: "a".repeat(40),
      actionTimestampMs: cutoff - 15000, failedAtMs: cutoff - 20000, recoveredAtMs: cutoff - 10000,
      requestedAttempt: "1", sessionId: "different-session", eventId: "usage-fixture",
    }],
  },
  samples: batch.samples.map(sample => ({ ...sample,
    sourceAction: { invocationId: "fixture-call", reference: sample.activityReference } })) };
const witnessedReceipt = receipt(witnessed);
assert.deepEqual(receipt(witnessed), witnessedReceipt);
assert.equal(read(`
  SELECT h.hourly = s.totals AND h.cumulative = s.totals AND h.point_ms = s.cutoff_ms
    AND s.cutoff_ms - s.window_start_ms = 86400000
  FROM plow_read.spend_latest s JOIN plow_read.spend_by_hour h USING (cutoff_ms)
`), "t");
assert.equal(read(`SELECT source_action->>'invocationId' FROM plow_read.spend_receipts
  WHERE source_action->'reference' = activity_reference`), "fixture-call");
assert.equal(read(`SELECT concat_ws('|', recent_sample_size, prior_per_observation, recent_per_observation)
  FROM plow_read.spend_anomalies`), "1|200000|310000");
assert.equal(read(`SELECT concat_ws('|', r.repository, r.workflow_id, r.run_id, r.attempt, r.outcome, r.source_receipt)
  FROM plow_read.spend_ci_recovery_receipts r JOIN plow_read.spend_latest s USING (cutoff_ms)
  WHERE r.last_job_completed_ms >= r.window_start_ms AND r.last_job_completed_ms < r.cutoff_ms
  ORDER BY r.attempt`), "tryapparent/plow|10|20|1|failure|fixture-failed-attempt\ntryapparent/plow|10|20|2|success|fixture-recovered-attempt");
assert.equal(read(`SELECT concat_ws('|', r.repository, r.run_id, r.requested_attempt, r.session_id, r.event_id,
    r.estimated_usd_nano, r.reference->>'lineSha256', r.source_action->>'invocationId',
    r.failed_attempt, r.failed_receipt, r.recovered_attempt, r.recovered_receipt,
    r.failed_at_ms < r.action_timestamp_ms AND r.action_timestamp_ms < r.recovered_at_ms)
  FROM plow_read.spend_ci_investigation_receipts r JOIN plow_read.spend_latest s USING (cutoff_ms)`),
  "tryapparent/plow|20|1|session-fixture|usage-fixture|310000|fixture-usage|fixture-call|1|fixture-failed-attempt|2|fixture-recovered-attempt|t");
assert.equal(read(`SELECT concat_ws('|', available, ci_source_partial, spend_source_partial, target_partial)
  FROM plow_read.spend_ci_investigation_coverage`), "t|f|t|f");
assert.equal(read(`SELECT concat_ws('|', coverage.available, coverage.window_start_ms = spend.window_start_ms,
    coverage.attribution_revision, coverage.exact_action_requests, coverage.known_run_target_requests,
    coverage.matched_requests, coverage.priced_match_requests, coverage.plow_matched_requests,
    coverage.plow_priced_match_requests, coverage.plow_estimated_usd_nano)
  FROM plow_read.spend_investigation_coverage coverage JOIN plow_read.spend_latest spend USING (cutoff_ms)`),
  "t|t|activity-fixture|4|3|1|1|1|1|310000");
assert.equal(read(`SELECT observed_receipts = 6 AND priced_receipts = 2 AND ambiguous_receipt_ids = 1
    AND match_exclusions = '{"no_exact_action":2,"unknown_literal_target":1,"unknown_ci_run":1,"ambiguous_ci_clock":1}'::jsonb
  FROM plow_read.spend_investigation_coverage`), "t");

assert.equal(read(`SELECT concat_ws('|', position, workflow_id, associated_usd_nano IS NULL, unverified_runs)
  FROM plow_read.spend_opportunities ORDER BY position`), "1|10|f|1\n2|30|t|1");
assert.equal(read(`SELECT concat_ws('|', session_id, event_id, failed_attempt, recovered_attempt,
    attribution_revision, pricing_revision, ranking_revision, estimate_unknown, unverified_runs)
  FROM plow_read.spend_opportunity_receipts`),
  "session-fixture|usage-fixture|1|2|activity-fixture|price-fixture|ci-recovery-opportunities-v1|f|1");

const later = receipt({ ...batch, windowStartMs: batch.windowStartMs + 2, cutoffMs: cutoff + 2,
  partial: true, summary: { totals: {}, categories: [], days: [] }, samples: [] });
assert.equal(later.cutoffMs, cutoff + 2);
assert.deepEqual(receipt(batch), later);
assert.equal(read("SELECT partial FROM plow_read.spend_latest"), "t");
assert.equal(read("SELECT count(*) FROM plow_read.spend_receipts"), "0");
assert.equal(read("SELECT count(*) FROM plow_read.spend_ci_recovery_receipts"), "0");
assert.equal(read("SELECT count(*) FROM plow_read.spend_ci_investigation_receipts"), "0");
assert.equal(read("SELECT count(*) FROM plow_read.spend_anomalies"), "0");
assert.equal(read("SELECT count(*) FROM plow_read.spend_opportunity_receipts"), "0");
assert.equal(read("SELECT count(*) FROM plow_read.spend_by_provider"), "0");
assert.equal(read("SELECT status FROM plow_read.activity_anomaly_coverage WHERE kind='spend'"), "incomplete_collection");
const extendedCutoff = cutoff + 3;
const extendedStart = extendedCutoff - 86400000;
const historicalSession = "historical-session";
const actionStart = extendedStart - 1000;
const usageAt = extendedStart - 1;
const historicalAction = {
  invocationId:"historical-call",
  reference:{plowSource:"codex_history",timestampNs:String(BigInt(actionStart)*1000000n)},
};
const history = {
  windowStartMs: extendedCutoff - 172800000, cutoffMs: extendedStart, partial: false, unresolvedReceipts: 0,
  samples: [
    {...batch.samples[0], eventId:"on-boundary", timestampMs:extendedStart},
    {...batch.samples[0], sessionId:historicalSession, eventId:"historical-usage", timestampMs:usageAt,
      sourceAction:historicalAction},
  ],
};
const extended = {...batch, cutoffMs:extendedCutoff, windowStartMs:extendedStart,
  summary: {...batch.summary, operationHistory: history}};
const extendedReceipt = receipt(extended);
assert.deepEqual(receipt(extended), extendedReceipt);
assert.equal(read(`
  SELECT history.window_start_ms = daily.window_start_ms - 86400000 AND history.cutoff_ms = daily.cutoff_ms
  FROM plow_read.operation_spend_publication history JOIN plow_read.spend_latest daily USING (cutoff_ms)
`), "t");
assert.equal(read("SELECT event_id FROM plow_read.spend_receipts"), "usage-fixture");
assert.equal(read("SELECT event_id FROM plow_read.operation_spend_receipts ORDER BY timestamp_ms"),
  "historical-usage\nusage-fixture");
assert.equal(read("SELECT totals->>'estimatedUsdNano' FROM plow_read.spend_latest"), "310000");
const historicalThread = "fixture:historical-operation";
const runKey = "run:historical";
receipt({version:1,windowStartMs:history.windowStartMs,cutoffMs:extendedCutoff,partial:false,ciPartial:false,
  unlinkedCodex:0,threads:[{threadKey:historicalThread,unknown:0,spans:[
    {id:runKey,parent:"",name:"Agent run",source:"t3_history",evidenceId:"historical-run",
      status:"completed",start:actionStart-1,end:usageAt+20,url:""},
    {id:`codex:${historicalSession.length}:${historicalSession}historical-call`,parent:runKey,
      name:"Historical search",source:"codex_history",evidenceId:"historical-call",
      status:"",start:actionStart,end:actionStart+500,url:""},
  ]}]}, "publish-thread-traces");
assert.equal(read(`
  SELECT concat_ws('|', event_id, thread_key, run_key, operation, estimated_usd_nano)
  FROM plow_read.span_operation_spend_allocated WHERE event_id='historical-usage'
`), "historical-usage|fixture:historical-operation|run:historical|Historical search|310000");
const repository = "fixture/operation-spend";
const sequentialSample = {
  repository, prNumber:"1", openedMs:actionStart+500, startedMs:actionStart-10000, mergedMs:usageAt+20,
  threadKey:historicalThread, spendStatus:"ambiguous", sequentialSpendUsdNano:310000,
};
const scenarios = [
  {coverage:"sequential-estimate", priced:1, expected:"true"},
  {coverage:"sequential-estimate", priced:2, expected:"false"},
  {coverage:"partial-sequential-estimate", priced:1, expected:"false"},
  {coverage:"sequential-estimate", expected:"false"},
];
for (const [i, {coverage, priced,expected}] of scenarios.entries()) {
  receipt({cutoffMs:extendedCutoff+i,partial:false,
    days:Array.from({length:28},(_,day)=>({dayMs:1795996800000-day*86400000,mergedCount:0,sampleCount:0})),
    deliveryCycle:{
      samples:[{...sequentialSample,sequentialSpendCoverage:coverage,sequentialPricedRequests:priced}],
      overviewSamples:[{repository,prNumber:"1",rank:1,startMs:actionStart-1}],
    }}, "publish-pr-cycle-time");
  assert.equal(read(`
    SELECT complete_spend::text
    FROM plow_read.pr_overview_spend_coverage('fixture/operation-spend','50')
  `), expected);
}
receipt({...extended, cutoffMs:extendedCutoff+1, windowStartMs:extendedStart+1,
  summary:{...extended.summary,operationHistory:{...history,cutoffMs:extendedStart+1,partial:true}}});
assert.equal(read("SELECT count(*) FROM plow_read.operation_spend_receipts"), "1");
verifyModelSpend(extended);
console.log("Load spend proof passed for shared cutoff, readers, receipts, conflicts and replacement.");
