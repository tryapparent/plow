import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const writer = fileURLToPath(new URL("./publish.ts", import.meta.url));
const env = (PGUSER: string, passwordFile: string) => ({
  ...process.env, PGUSER, PGPASSWORD: readFileSync(passwordFile, "utf8").trimEnd(),
});
const reader = env("plow_dashboard", process.env.PLOW_PG_READER_FILE!);
const ingest = env("plow_ingest", process.env.PLOW_PG_WRITER_FILE!);
const read = (sql: string) => execFileSync("psql", ["-X", "-qAtw", "-v", "ON_ERROR_STOP=1", "-c", sql], {
  env: reader, encoding: "utf8",
}).trim();
const publish = (batch: unknown, identity = ingest, command = "publish-spend") => spawnSync(process.execPath, [writer, command], {
  input: JSON.stringify(batch), encoding: "utf8", env: identity,
});
const receipt = (batch: unknown, command?: string) => {
  const result = publish(batch, ingest, command);
  assert.equal(result.status, 0, result.stderr);
  return JSON.parse(result.stdout);
};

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
assert.match(publish({ ...batch, partial: true }).stderr, /23505/);
assert.match(publish(batch, reader).stderr, /42501/);

const witnessed = { ...batch, windowStartMs: cutoff + 1 - 86400000, cutoffMs: cutoff + 1,
  summary: {
    ...batch.summary,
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
console.log("Load spend proof passed for shared cutoff, readers, receipts, conflicts and replacement.");

const command = "publish-critical-path-summary";
const time = {
  version: 1, cutoffMs: cutoff, windowStartMs: cutoff - 604800000, partial: true, ciPartial: false,
  summary: {
    total: {durationMs: 326000, modelMs: 103250},
    anomalyCoverage: {status:"incomplete_collection",recentGroups:2,eligibleGroups:0},
    categories: [
      {classification: "model_call", durationMs: 103250},
      {classification: "command_execution", durationMs: 222750},
    ],
    points: [{timestampMs: cutoff, cumulative: {durationMs: 326000, modelMs: 103250}}],
    anomalies: [{metric:"runtime_ms",category:"command_execution",activity:"Rust lint",at:cutoff-1000,
      observed:2000,baseline:1000,sampleSize:5,deviationBasisPoints:10000,
      reference:{lineSha256:"fixture-command"}}],
    timelinePartial: false,
    timeline: [{threadKey:"fixture:thread",runKey:"run:example",status:"completed",startMs:cutoff-3000,endMs:cutoff-1000,
      blocks:[{startMs:cutoff-3000,endMs:cutoff-1000,classification:"Implement",modelMs:2000,
        segments:[{startMs:cutoff-3000,endMs:cutoff-1000,classification:"model_call",spendActivity:"Implement"}]}]}],
  },
};
const timeReceipt = receipt(time, command);
assert.deepEqual(receipt(time, command), timeReceipt);
assert.equal(read("SELECT status || '|' || eligible_groups FROM plow_read.activity_anomaly_coverage WHERE kind='time'"),
  "incomplete_collection|0");
assert.equal(read(`
  SELECT d.duration_ms = (s.total->>'durationMs')::bigint
    AND d.model_ms = (s.total->>'modelMs')::bigint
    AND d.model_ms = a.duration_ms
    AND s.partial
  FROM plow_read.critical_path_summary s JOIN plow_read.model_call_share_series d USING (cutoff_ms)
  JOIN plow_read.critical_path_by_activity a USING (cutoff_ms)
  WHERE a.classification = 'model_call' AND d.timestamp_ms = d.cutoff_ms
`), "t");
assert.equal(read(`
  SELECT concat_ws('|', a.metric, a.sample_size, a.reference->>'lineSha256', a.increase_ms IS NULL)
  FROM plow_read.time_anomalies a JOIN plow_read.critical_path_summary s USING (cutoff_ms)
`), "runtime_ms|5|fixture-command|t");
assert.equal(read(`
  SELECT concat_ws('|', r.thread_key, r.run_key, b.classification, b.segments->0->>'spendActivity',
                        p.cutoff_ms - p.window_start_ms, p.partial)
  FROM plow_read.timeline_publication p
  JOIN plow_read.timeline_runs r USING (cutoff_ms)
  JOIN plow_read.timeline_blocks b USING (cutoff_ms, thread_key, run_key)
`), "fixture:thread|run:example|Implement|Implement|7200000|f");
assert.match(publish({...time, partial: false}, ingest, command).stderr, /23505/);
assert.match(publish(time, reader, command).stderr, /42501/);
const nextTime = { ...time, partial: false, cutoffMs: cutoff + 1, windowStartMs: cutoff + 1 - 86400000,
  summary: { ...time.summary, anomalyRevision: "latest-hour-prior-hourly-total-5-samples-50-percent-v1",
    anomalyCoverage: {status:"outliers",recentGroups:2,eligibleGroups:1},
    anomalies: [{...time.summary.anomalies[0], observed:10000, increase:9000, deviationBasisPoints:90000}],
  },
};
const nextTimeReceipt = receipt(nextTime, command);
assert.deepEqual(receipt(nextTime, command), nextTimeReceipt);
assert.deepEqual(receipt(time, command), nextTimeReceipt);
assert.equal(read("SELECT cutoff_ms - window_start_ms FROM plow_read.critical_path_summary"), "86400000");
assert.equal(read(`
  SELECT concat_ws('|', a.observed, a.baseline, a.increase_ms, a.anomaly_revision = s.anomaly_revision)
  FROM plow_read.time_anomalies a JOIN plow_read.critical_path_summary s USING (cutoff_ms)
`), "10000|1000|9000|t");
console.log("Load time proof passed for cutoff reconciliation, coverage, replay and reader permissions.");
