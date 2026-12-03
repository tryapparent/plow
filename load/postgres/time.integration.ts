import assert from "node:assert/strict";
import { publish, read, reader, receipt } from "./fixture-client.ts";

const cutoff = 1796000100000;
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
assert.equal(read("SELECT recent_sample_size IS NULL AND observed_commit IS NULL FROM plow_read.time_anomalies"), "t");
assert.equal(read(`
  SELECT concat_ws('|', r.thread_key, r.run_key, b.classification, b.segments->0->>'spendActivity',
                        p.cutoff_ms - p.window_start_ms, p.partial)
  FROM plow_read.timeline_publication p
  JOIN plow_read.timeline_runs r USING (cutoff_ms)
  JOIN plow_read.timeline_blocks b USING (cutoff_ms, thread_key, run_key)
`), "fixture:thread|run:example|Implement|Implement|7200000|f");
assert.match(publish({...time, partial: false}, undefined, command).stderr, /23505/);
assert.match(publish(time, reader, command).stderr, /42501/);
const nextTime = { ...time, partial: false, cutoffMs: cutoff + 1, windowStartMs: cutoff + 1 - 86400000,
  summary: { ...time.summary, anomalyRevision: "latest-hour-prior-hourly-total-5-samples-50-percent-v1",
    anomalyCoverage: {status:"outliers",recentGroups:2,eligibleGroups:1},
    anomalies: [{...time.summary.anomalies[0], observed:10000, increase:9000, deviationBasisPoints:90000,
      comparison:{recentSampleSize:10,priorPerObservation:1000,recentPerObservation:1000},
      observedCommit:{repository:"fixture/repo",runId:"125",attempt:"2",headSha:"5".repeat(40)}}],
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
assert.equal(read(`
  SELECT concat_ws('|', recent_sample_size, prior_per_observation, recent_per_observation,
    observed_commit->>'repository', observed_commit->>'runId', observed_commit->>'attempt', observed_commit->>'headSha')
  FROM plow_read.time_anomalies
`), "10|1000|1000|fixture/repo|125|2|" + "5".repeat(40));
console.log("Load time proof passed for cutoff reconciliation, coverage, replay and reader permissions.");
