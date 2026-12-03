import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";

const binary = process.argv[2];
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
