import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";

const binary = process.argv[2];
const sessionBinary = process.argv[3];
const clock = 1_800_000_000_000;
const trial = {
  id: "synthetic-trial",
  mode: "prospective",
  intervention: "a".repeat(40),
  registeredMs: clock + 10,
  baselineFromMs: clock,
  baselineToMs: clock + 10,
  outcomeFromMs: clock + 11,
  outcomeToMs: clock + 20,
  minSamples: 2,
  maxRatioBps: 8000,
};

function receipt(id, offset, sampleMs, attempt = 1) {
  return {
    runId: String(id),
    attempt,
    headSha: "a".repeat(40),
    runCreatedMs: clock + offset,
    jobId: "20",
    stepNumber: 5,
    sourceDigest: "b".repeat(64),
    sourceClock: "1800000000000000000",
    sourceHour: "500000",
    sampleMs,
  };
}

function snapshot(cutoff, receipts, readPartial = false) {
  return {
    publication: {
      cutoff_ms: clock + cutoff,
      window_start_ms: clock - 10,
      read_partial: readPartial,
      conflicts: 0,
      rejected: 0,
    },
    receipts,
  };
}

function score(baseline, outcome) {
  return execFileSync(binary, {
    input: JSON.stringify({ trial, baseline, outcome }),
    encoding: "utf8",
  });
}

const baseline = snapshot(10, [receipt(1, 0, 1000), receipt(2, 1, 1200), receipt(3, 10, 5000)]);
const recent = [receipt(4, 11, 900), receipt(5, 12, 1000), receipt(6, 13, null),
  receipt(5, 12, null, 2), receipt(7, 20, 5000)];
const outcome = snapshot(20, recent);
const original = score(baseline, outcome);
const report = JSON.parse(original);
assert.equal(report.status, "missed");
assert.equal(report.baseline.medianMs, 1100);
assert.equal(report.outcome.medianMs, 950);
assert.equal(report.outcome.sampleCount, 2);
assert.equal(report.outcome.receipts[0].sourceDigest, recent[0].sourceDigest);
assert.deepEqual(report.outcome.receipts.map(row => row.disposition),
  ["measured", "measured", "other_attempt", "no_prepared_measurement"]);
assert.equal(score(baseline, snapshot(20, [...recent].reverse())), original);
assert.equal(JSON.parse(score(baseline, snapshot(20, [receipt(4, 11, 800), receipt(5, 12, 960)]))).status, "met");
assert.equal(JSON.parse(score(baseline, snapshot(19, recent))).status, "pending");
assert.equal(JSON.parse(score(baseline, snapshot(20, recent, true))).status, "evidence_gap");
assert.equal(JSON.parse(score(baseline, snapshot(20, [...recent, recent[0]]))).outcome.coverage, "ambiguous_evidence");
assert.equal(JSON.parse(score(baseline, snapshot(20, [recent[0]]))).status, "insufficient_measurements");
assert.equal(JSON.parse(score(snapshot(20, baseline.receipts), outcome)).status, "baseline_after_registration");
assert.equal(JSON.parse(score(snapshot(20, baseline.receipts), null)).status, "baseline_after_registration");
const capped = Array.from({ length: 80 }, (_, i) => receipt(100 + i, 12, 1000));
assert.equal(JSON.parse(score(baseline, snapshot(20, capped))).outcome.coverage, "partial_publication");
console.log("Native advice scorecard verified misses, threshold equality, replay, and incomplete coverage");

const sessionTrial = {
  id: "synthetic-session-trial",
  mode: "prospective",
  registeredMs: clock + 1_000_000,
  baselineFromMs: clock,
  baselineToMs: clock + 900_000,
  outcomeFromMs: clock + 1_100_000,
  outcomeToMs: clock + 2_000_000,
  minSamples: 2,
  maxRatioBps: 8000,
};

function guardGroup(session, offset, spacing, mixed) {
  const start = clock + offset;
  const id = `group-${session}-${offset}`;
  const actions = Array.from({ length: Math.ceil(300_000 / spacing) }, (_, index) => ({
    id: `${id}-action-${index}`,
    evidence_id: `call-${offset}-${index}`,
    start_ms: start + index * spacing,
    end_ms: start + (index + 1) * spacing,
    tool_name: mixed && index % 2 ? "exec" : "wait",
  }));
  return {
    thread_key: session,
    id,
    parent: `run-${offset}`,
    evidence_id: `push-${offset}`,
    start_ms: start,
    end_ms: start + 360_000,
    run_start_ms: start - 1000,
    run_end_ms: start + 361_000,
    run_status: "completed",
    timing_gaps: [],
    actions,
  };
}

function trace(cutoff, observations) {
  return {
    publication: { cutoff_ms: clock + cutoff, window_start_ms: clock - 10, partial: false },
    observations,
  };
}

function sessionScore(baseline, outcome) {
  return execFileSync(sessionBinary, {
    input: JSON.stringify({ trial: sessionTrial, baseline, outcome }),
    encoding: "utf8",
  });
}

const earlier = trace(900_000, [
  guardGroup("session-a", 1000, 38_000, true),
  guardGroup("session-a", 500_000, 32_000, true),
  guardGroup("session-b", 2000, 35_000, true),
]);
const later = trace(2_000_000, [
  guardGroup("session-a", 1_101_000, 60_000, false),
  guardGroup("session-c", 1_102_000, 60_000, false),
  guardGroup("session-d", 1_103_000, 60_000, false),
]);
const sessionReplay = sessionScore(earlier, later);
const sessionResult = JSON.parse(sessionReplay);
assert.equal(sessionResult.status, "met");
assert.equal(sessionResult.baseline.medianTwicePolls, 17);
assert.equal(sessionResult.outcome.medianTwicePolls, 10);
assert.deepEqual(sessionResult.outcome.sessions.map(row => row.sessionKey), ["session-c", "session-d"]);
assert.equal(sessionResult.outcome.sessions[0].actions[0].evidenceId, later.observations[1].actions[0].evidence_id);
const reversed = [...later.observations].reverse().map(group => ({ ...group, actions: [...group.actions].reverse() }));
assert.equal(sessionScore(earlier, trace(2_000_000, reversed)), sessionReplay);
const miss = trace(2_000_000, [guardGroup("session-c", 1_102_000, 44_000, false),
  guardGroup("session-d", 1_103_000, 44_000, false)]);
assert.equal(JSON.parse(sessionScore(earlier, miss)).status, "missed");
assert.equal(JSON.parse(sessionScore(earlier, trace(2_000_000, []))).status, "insufficient_session_history");
assert.equal(JSON.parse(sessionScore(null, later)).status, "insufficient_session_history");
assert.equal(JSON.parse(sessionScore(earlier, trace(1_200_000, []))).status, "pending");
const disputed = { ...later.observations[1], timing_gaps: [{ reason: "codex_conflicting_clocks" }] };
assert.equal(JSON.parse(sessionScore(earlier, trace(2_000_000, [disputed, later.observations[2]]))).status,
  "insufficient_session_history");
console.log("Native session scorecard verified separate sessions, exact actions, a miss, and missing history");
